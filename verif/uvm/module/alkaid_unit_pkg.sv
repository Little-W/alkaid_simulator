`include "uvm_macros.svh"
`include "defines.svh"

package alkaid_unit_pkg;
    import uvm_pkg::*;

    class alkaid_unit_test_base extends uvm_test;
        `uvm_component_utils(alkaid_unit_test_base)

        virtual alkaid_unit_if vif;

        function new(string name = "alkaid_unit_test_base",
                     uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual alkaid_unit_if)::get(
                    this, "", "vif", vif)) begin
                `uvm_fatal("NOVIF", "alkaid_unit_if was not configured")
            end
        endfunction

        task reset_duts();
            vif.rst_n = 1'b0;
            vif.mul_a = '0;
            vif.mul_b = '0;
            vif.mul_operand_capture = 1'b0;
            vif.mul_valid_in = 1'b0;
            vif.mul_ctrl_ready = 1'b1;
            vif.mul_op = '0;
            vif.mul_rd_in = '0;
            vif.mul_cid_in = '0;
            vif.div_a = '0;
            vif.div_b = '0;
            vif.div_start = 1'b0;
            vif.div_ctrl_ready = 1'b1;
            vif.div_op = '0;
            vif.gpr_we = 1'b0;
            vif.gpr_waddr = '0;
            vif.gpr_wdata = '0;
            vif.gpr_raddr1 = '0;
            vif.gpr_raddr2 = '0;
            vif.agu_op_mem = 1'b0;
            vif.agu_info = '0;
            vif.agu_addr_in = '0;
            vif.rvc_in = '0;
            vif.hot_lookup_cacheable = 1'b0;
            vif.hot_lookup_idx = '0;
            vif.hot_lookup_tag = '0;
            vif.hot_stored_valid0 = 1'b0;
            vif.hot_stored_tag0 = '0;
            vif.hot_stored_valid1 = 1'b0;
            vif.hot_stored_tag1 = '0;
            vif.hot_pending_valid = 1'b0;
            vif.hot_pending_clear = 1'b0;
            vif.hot_pending_full = 1'b0;
            vif.hot_pending_idx = '0;
            vif.hot_pending_tag = '0;
            vif.hot_pending_way = 1'b0;
            vif.plic_valid = '0;
            foreach (vif.plic_pri[i]) vif.plic_pri[i] = '0;
            repeat (4) @(posedge vif.clk);
            vif.rst_n = 1'b1;
            repeat (2) @(posedge vif.clk);
        endtask

        virtual task execute();
        endtask

        virtual function real functional_coverage();
            return 100.0;
        endfunction

        task run_phase(uvm_phase phase);
            real cov;
            phase.raise_objection(this);
            reset_duts();
            execute();
            cov = functional_coverage();
            `uvm_info("COVERAGE",
                      $sformatf("%s functional coverage = %.2f%%",
                                get_type_name(), cov),
                      UVM_LOW)
            if (cov < 99.0) begin
                `uvm_fatal("COVGATE",
                           $sformatf("functional coverage %.2f%% is below 99%%",
                                     cov))
            end
            phase.drop_objection(this);
        endtask
    endclass

    class alkaid_mul_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_mul_test)

        covergroup mul_cg with function sample(
            bit [3:0] op, bit a_neg, bit b_neg, bit corner);
            option.per_instance = 1;
            cp_op: coverpoint op {
                bins mul    = {4'b0001};
                bins mulh   = {4'b0010};
                bins mulhsu = {4'b0100};
                bins mulhu  = {4'b1000};
            }
            cp_a_sign: coverpoint a_neg;
            cp_b_sign: coverpoint b_neg;
            cp_corner: coverpoint corner;
            cx_op_sign: cross cp_op, cp_a_sign, cp_b_sign;
        endgroup

        function new(string name = "alkaid_mul_test",
                     uvm_component parent = null);
            super.new(name, parent);
            mul_cg = new;
        endfunction

        function automatic logic [31:0] mul_ref(
            logic [3:0] op, logic [31:0] a, logic [31:0] b);
            logic signed [63:0] ss;
            logic signed [64:0] su;
            logic [63:0] uu;
            begin
                ss = $signed(a) * $signed(b);
                su = $signed(a) * $signed({1'b0, b});
                uu = a * b;
                case (op)
                    4'b0001: mul_ref = uu[31:0];
                    4'b0010: mul_ref = ss[63:32];
                    4'b0100: mul_ref = su[63:32];
                    4'b1000: mul_ref = uu[63:32];
                    default: mul_ref = '0;
                endcase
            end
        endfunction

        task automatic check_one(
            logic [3:0] op, logic [31:0] a, logic [31:0] b,
            bit corner, int token);
            logic [31:0] expected;
            int timeout;
            expected = mul_ref(op, a, b);
            while (!vif.mul_ready) @(posedge vif.clk);
            @(negedge vif.clk);
            vif.mul_a = a;
            vif.mul_b = b;
            vif.mul_op = op;
            vif.mul_rd_in = token[4:0];
            vif.mul_cid_in = token[`COMMIT_ID_WIDTH-1:0];
            vif.mul_operand_capture = 1'b1;
            vif.mul_valid_in = 1'b1;
            @(negedge vif.clk);
            vif.mul_operand_capture = 1'b0;
            vif.mul_valid_in = 1'b0;
            timeout = 0;
            while (!vif.mul_valid_out && timeout < 20) begin
                @(posedge vif.clk);
                timeout++;
            end
            if (!vif.mul_valid_out) begin
                `uvm_fatal("MULTIMEOUT", "multiplier result timed out")
            end
            if (vif.mul_result !== expected ||
                vif.mul_rd_out !== token[4:0] ||
                vif.mul_cid_out !== token[`COMMIT_ID_WIDTH-1:0]) begin
                `uvm_error("MULMISMATCH",
                           $sformatf("op=%b a=%08x b=%08x got=%08x expected=%08x",
                                     op, a, b, vif.mul_result, expected))
            end
            mul_cg.sample(op, a[31], b[31], corner);
            @(posedge vif.clk);
        endtask

        virtual task execute();
            logic [31:0] values[8] = '{
                32'h0000_0000, 32'h0000_0001, 32'hffff_ffff,
                32'h7fff_ffff, 32'h8000_0000, 32'h0001_0001,
                32'hffff_0001, 32'h55aa_a55a
            };
            logic [3:0] ops[4] = '{
                4'b0001, 4'b0010, 4'b0100, 4'b1000
            };
            int token = 1;
            foreach (ops[o]) begin
                foreach (values[a]) begin
                    foreach (values[b]) begin
                        check_one(ops[o], values[a], values[b], 1'b1, token);
                        token++;
                    end
                end
            end
            repeat (256) begin
                logic [31:0] a = $urandom;
                logic [31:0] b = $urandom;
                logic [3:0] op = ops[$urandom_range(0, 3)];
                check_one(op, a, b, 1'b0, token);
                token++;
            end
        endtask

        virtual function real functional_coverage();
            return mul_cg.get_inst_coverage();
        endfunction
    endclass

    class alkaid_div_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_div_test)

        covergroup div_cg with function sample(
            bit [4:0] op, bit a_neg, bit b_neg, bit divzero, bit corner);
            option.per_instance = 1;
            cp_op: coverpoint op {
                bins div  = {5'b00001};
                bins divu = {5'b00010};
                bins rem  = {5'b00100};
                bins remu = {5'b01000};
            }
            cp_a_sign: coverpoint a_neg;
            cp_b_sign: coverpoint b_neg;
            cp_zero: coverpoint divzero;
            cp_corner: coverpoint corner;
            cx_op_sign: cross cp_op, cp_a_sign, cp_b_sign;
            cx_op_zero: cross cp_op, cp_zero;
        endgroup

        function new(string name = "alkaid_div_test",
                     uvm_component parent = null);
            super.new(name, parent);
            div_cg = new;
        endfunction

        function automatic logic [31:0] div_ref(
            logic [4:0] op, logic [31:0] a, logic [31:0] b);
            logic signed [31:0] sa;
            logic signed [31:0] sb;
            begin
                sa = $signed(a);
                sb = $signed(b);
                if (b == 0) begin
                    div_ref = (op inside {5'b00001, 5'b00010}) ?
                              32'hffff_ffff : a;
                end else if ((op == 5'b00001) &&
                             (a == 32'h8000_0000) &&
                             (b == 32'hffff_ffff)) begin
                    div_ref = 32'h8000_0000;
                end else if ((op == 5'b00100) &&
                             (a == 32'h8000_0000) &&
                             (b == 32'hffff_ffff)) begin
                    div_ref = 32'h0000_0000;
                end else begin
                    case (op)
                        5'b00001: div_ref = sa / sb;
                        5'b00010: div_ref = a / b;
                        5'b00100: div_ref = sa % sb;
                        default:  div_ref = a % b;
                    endcase
                end
            end
        endfunction

        task automatic check_one(
            logic [4:0] op, logic [31:0] a, logic [31:0] b, bit corner);
            logic [31:0] expected = div_ref(op, a, b);
            int timeout = 0;
            while (vif.div_busy) @(posedge vif.clk);
            @(negedge vif.clk);
            vif.div_a = a;
            vif.div_b = b;
            vif.div_op = op;
            vif.div_start = 1'b1;
            @(negedge vif.clk);
            vif.div_start = 1'b0;
            while (!vif.div_valid && timeout < 80) begin
                @(posedge vif.clk);
                timeout++;
            end
            if (!vif.div_valid) begin
                `uvm_fatal("DIVTIMEOUT", "divider result timed out")
            end
            if (vif.div_result !== expected) begin
                `uvm_error("DIVMISMATCH",
                           $sformatf("op=%b a=%08x b=%08x got=%08x expected=%08x",
                                     op, a, b, vif.div_result, expected))
            end
            div_cg.sample(op, a[31], b[31], b == 0, corner);
            @(posedge vif.clk);
        endtask

        virtual task execute();
            logic [31:0] values[8] = '{
                32'h0000_0000, 32'h0000_0001, 32'h0000_0002,
                32'hffff_ffff, 32'h7fff_ffff, 32'h8000_0000,
                32'hffff_0001, 32'h55aa_a55a
            };
            logic [4:0] ops[4] = '{
                5'b00001, 5'b00010, 5'b00100, 5'b01000
            };
            foreach (ops[o]) begin
                foreach (values[a]) begin
                    foreach (values[b]) begin
                        check_one(ops[o], values[a], values[b], 1'b1);
                    end
                end
            end
            repeat (128) begin
                check_one(ops[$urandom_range(0, 3)], $urandom, $urandom, 1'b0);
            end
        endtask

        virtual function real functional_coverage();
            return div_cg.get_inst_coverage();
        endfunction
    endclass

    class alkaid_gpr_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_gpr_test)

        covergroup gpr_cg with function sample(
            bit [4:0] addr, bit port2, bit forwarding, bit x0);
            option.per_instance = 1;
            cp_addr: coverpoint addr { bins all_regs[] = {[0:31]}; }
            cp_port: coverpoint port2;
            cp_forward: coverpoint forwarding;
            cp_x0: coverpoint x0;
        endgroup

        function new(string name = "alkaid_gpr_test",
                     uvm_component parent = null);
            super.new(name, parent);
            gpr_cg = new;
        endfunction

        virtual task execute();
            for (int addr = 1; addr < 32; addr++) begin
                @(negedge vif.clk);
                vif.gpr_we = 1'b1;
                vif.gpr_waddr = addr[4:0];
                vif.gpr_wdata = 32'hc000_0000 ^ (addr * 32'h0101_0101);
                vif.gpr_raddr1 = addr[4:0];
                vif.gpr_raddr2 = addr[4:0];
                #1;
                if (vif.gpr_rdata1 !== vif.gpr_wdata ||
                    vif.gpr_rdata2 !== vif.gpr_wdata) begin
                    `uvm_error("GPRFWD", $sformatf("x%0d forwarding failed", addr))
                end
                gpr_cg.sample(addr[4:0], 1'b0, 1'b1, 1'b0);
                gpr_cg.sample(addr[4:0], 1'b1, 1'b1, 1'b0);
                @(posedge vif.clk);
                @(negedge vif.clk);
                vif.gpr_we = 1'b0;
                #1;
                if (vif.gpr_rdata1 !==
                        (32'hc000_0000 ^ (addr * 32'h0101_0101)) ||
                    vif.gpr_rdata2 !==
                        (32'hc000_0000 ^ (addr * 32'h0101_0101))) begin
                    `uvm_error("GPRREAD", $sformatf("x%0d readback failed", addr))
                end
                gpr_cg.sample(addr[4:0], 1'b0, 1'b0, 1'b0);
                gpr_cg.sample(addr[4:0], 1'b1, 1'b0, 1'b0);
            end
            @(negedge vif.clk);
            vif.gpr_we = 1'b1;
            vif.gpr_waddr = 5'd0;
            vif.gpr_wdata = 32'hffff_ffff;
            vif.gpr_raddr1 = 5'd0;
            vif.gpr_raddr2 = 5'd0;
            #1;
            if (vif.gpr_rdata1 !== 0 || vif.gpr_rdata2 !== 0) begin
                `uvm_error("GPRX0", "x0 is not hard-wired to zero")
            end
            gpr_cg.sample(5'd0, 1'b0, 1'b1, 1'b1);
            gpr_cg.sample(5'd0, 1'b1, 1'b0, 1'b1);
        endtask

        virtual function real functional_coverage();
            return gpr_cg.get_inst_coverage();
        endfunction
    endclass

    class alkaid_agu_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_agu_test)

        covergroup agu_cg with function sample(
            int kind, bit [1:0] offset, bit misaligned);
            option.per_instance = 1;
            cp_kind: coverpoint kind { bins ops[] = {[0:7]}; }
            cp_offset: coverpoint offset;
            cp_misaligned: coverpoint misaligned;
            cx_kind_offset: cross cp_kind, cp_offset;
        endgroup

        function new(string name = "alkaid_agu_test",
                     uvm_component parent = null);
            super.new(name, parent);
            agu_cg = new;
        endfunction

        task automatic check_one(int kind, bit [1:0] offset);
            logic [`DECINFO_WIDTH-1:0] info = '0;
            logic [3:0] expected_mask = '0;
            bit expected_misaligned = 0;
            bit is_load = kind < 5;
            bit is_store = !is_load;
            case (kind)
                0: info[`DECINFO_MEM_LB] = 1'b1;
                1: begin
                    info[`DECINFO_MEM_LH] = 1'b1;
                    expected_misaligned = offset[0];
                end
                2: begin
                    info[`DECINFO_MEM_LW] = 1'b1;
                    expected_misaligned = offset != 0;
                end
                3: info[`DECINFO_MEM_LBU] = 1'b1;
                4: begin
                    info[`DECINFO_MEM_LHU] = 1'b1;
                    expected_misaligned = offset[0];
                end
                5: begin
                    info[`DECINFO_MEM_SB] = 1'b1;
                    expected_mask = 4'b0001 << offset;
                end
                6: begin
                    info[`DECINFO_MEM_SH] = 1'b1;
                    expected_mask = 4'b0011 << offset;
                    expected_misaligned = offset[0];
                end
                default: begin
                    info[`DECINFO_MEM_SW] = 1'b1;
                    expected_mask = 4'b1111;
                    expected_misaligned = offset != 0;
                end
            endcase
            info[`DECINFO_MEM_OP_LOAD] = is_load;
            info[`DECINFO_MEM_OP_STORE] = is_store;
            vif.agu_op_mem = 1'b1;
            vif.agu_info = info;
            vif.agu_addr_in = 32'h8010_0100 + offset;
            #1;
            if (vif.agu_addr_out !== vif.agu_addr_in ||
                vif.agu_load !== is_load ||
                vif.agu_store !== is_store ||
                vif.agu_wmask !== expected_mask ||
                vif.agu_misaligned_load !==
                    (is_load && expected_misaligned) ||
                vif.agu_misaligned_store !==
                    (is_store && expected_misaligned)) begin
                `uvm_error("AGUMISMATCH",
                           $sformatf("kind=%0d off=%0d mask=%b ml=%b ms=%b",
                                     kind, offset, vif.agu_wmask,
                                     vif.agu_misaligned_load,
                                     vif.agu_misaligned_store))
            end
            agu_cg.sample(kind, offset, expected_misaligned);
        endtask

        virtual task execute();
            for (int kind = 0; kind < 8; kind++) begin
                for (int offset = 0; offset < 4; offset++) begin
                    check_one(kind, offset[1:0]);
                end
            end
            vif.agu_op_mem = 1'b0;
            #1;
            if (vif.agu_addr_out !== 0 || vif.agu_wmask !== 0) begin
                `uvm_error("AGUIDLE", "inactive AGU did not drive zero address/mask")
            end
        endtask

        virtual function real functional_coverage();
            return agu_cg.get_inst_coverage();
        endfunction
    endclass

    class alkaid_rvc_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_rvc_test)

        covergroup rvc_cg with function sample(
            bit [1:0] quadrant, bit [2:0] funct3, bit legal);
            option.per_instance = 1;
            cp_quadrant: coverpoint quadrant {
                bins compressed[] = {0, 1, 2};
                ignore_bins native = {3};
            }
            cp_funct3: coverpoint funct3;
            cp_legal: coverpoint legal;
            cx_decode: cross cp_quadrant, cp_funct3;
        endgroup

        function new(string name = "alkaid_rvc_test",
                     uvm_component parent = null);
            super.new(name, parent);
            rvc_cg = new;
        endfunction

        task automatic check_directed(logic [15:0] inst,
                                      logic [31:0] expected);
            vif.rvc_in = inst;
            #1;
            if (vif.rvc_out !== expected) begin
                `uvm_error("RVCMISMATCH",
                           $sformatf("c=%04x got=%08x expected=%08x",
                                     inst, vif.rvc_out, expected))
            end
        endtask

        virtual task execute();
            check_directed(16'h0001, 32'h0000_0013); // c.nop
            check_directed(16'h9002, 32'h0010_0073); // c.ebreak
            check_directed(16'h8082, 32'h0000_8067); // c.jr x1
            check_directed(16'h9082, 32'h0000_80e7); // c.jalr x1
            check_directed(16'h808a, 32'h0020_00b3); // c.mv x1,x2
            check_directed(16'h908a, 32'h0020_80b3); // c.add x1,x2
            check_directed(16'h4285, 32'h0010_0293); // c.li x5,1
            check_directed(16'h12fd, 32'hfff2_8293); // c.addi x5,-1

            for (int inst = 0; inst < 65536; inst++) begin
                vif.rvc_in = inst[15:0];
                #0;
                if (vif.rvc_out === 32'hxxxx_xxxx) begin
                    `uvm_error("RVCX", $sformatf("X output for %04x", inst))
                end
                if (inst[1:0] != 2'b11) begin
                    rvc_cg.sample(inst[1:0], inst[15:13],
                                  vif.rvc_out != `INST_NONE);
                end
            end
        endtask

        virtual function real functional_coverage();
            return rvc_cg.get_inst_coverage();
        endfunction
    endclass

    class alkaid_hot_cache_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_hot_cache_test)

        covergroup hot_cg with function sample(
            bit cacheable, bit pending, bit clear, bit full, bit way,
            bit match0, bit match1);
            option.per_instance = 1;
            cp_cacheable: coverpoint cacheable;
            cp_pending: coverpoint pending;
            cp_clear: coverpoint clear;
            cp_full: coverpoint full;
            cp_way: coverpoint way;
            cp_result: coverpoint {match1, match0};
            cx_pending_action: cross cp_pending, cp_clear, cp_way;
        endgroup

        function new(string name = "alkaid_hot_cache_test",
                     uvm_component parent = null);
            super.new(name, parent);
            hot_cg = new;
        endfunction

        virtual task execute();
            for (int vector = 0; vector < 256; vector++) begin
                bit cacheable = vector[0];
                bit pending = vector[1];
                bit clear = vector[2];
                bit full = vector[3];
                bit way = vector[4];
                bit same_set = vector[5];
                bit pending_tag_match = vector[6];
                bit stored_tag_match = vector[7];
                bit pending_same;
                bit pending_write;
                bit replace0;
                bit replace1;
                bit expected0;
                bit expected1;
                vif.hot_lookup_cacheable = cacheable;
                vif.hot_lookup_idx = 3'd3;
                vif.hot_lookup_tag = 4'ha;
                vif.hot_stored_valid0 = 1'b1;
                vif.hot_stored_tag0 = stored_tag_match ? 4'ha : 4'h5;
                vif.hot_stored_valid1 = 1'b1;
                vif.hot_stored_tag1 = stored_tag_match ? 4'ha : 4'h6;
                vif.hot_pending_valid = pending;
                vif.hot_pending_clear = clear;
                vif.hot_pending_full = full;
                vif.hot_pending_idx = same_set ? 3'd3 : 3'd4;
                vif.hot_pending_tag = pending_tag_match ? 4'ha : 4'h7;
                vif.hot_pending_way = way;
                #1;
                pending_same = pending && (full || same_set);
                pending_write = pending_same && !clear;
                replace0 = pending_same && (clear || (pending_write && !way));
                replace1 = pending_same && (clear || (pending_write && way));
                expected0 = cacheable &&
                    ((stored_tag_match && !replace0) ||
                     (pending_write && !way && pending_tag_match));
                expected1 = cacheable &&
                    ((stored_tag_match && !replace1) ||
                     (pending_write && way && pending_tag_match));
                if (vif.hot_match0 !== expected0 ||
                    vif.hot_match1 !== expected1) begin
                    `uvm_error("HOTMISMATCH",
                               $sformatf("vector=%02x got=%b%b expected=%b%b",
                                         vector, vif.hot_match1, vif.hot_match0,
                                         expected1, expected0))
                end
                hot_cg.sample(cacheable, pending, clear, full, way,
                              vif.hot_match0, vif.hot_match1);
            end
        endtask

        virtual function real functional_coverage();
            return hot_cg.get_inst_coverage();
        endfunction
    endclass

    class alkaid_plic_arbiter_test extends alkaid_unit_test_base;
        `uvm_component_utils(alkaid_plic_arbiter_test)

        covergroup plic_cg with function sample(
            int winner, int valid_count, bit tie, bit no_valid);
            option.per_instance = 1;
            cp_winner: coverpoint winner {
                bins sources[] = {[0:7]};
                ignore_bins none = {-1};
            }
            cp_count: coverpoint valid_count {
                bins none = {0};
                bins one = {1};
                bins several = {[2:7]};
                bins all = {8};
            }
            cp_tie: coverpoint tie;
            cp_empty: coverpoint no_valid;
        endgroup

        function new(string name = "alkaid_plic_arbiter_test",
                     uvm_component parent = null);
            super.new(name, parent);
            plic_cg = new;
        endfunction

        task automatic apply_and_check(
            logic [7:0] valid, logic [7:0] priorities[8]);
            int expected_id = -1;
            int expected_pri = -1;
            int count = 0;
            bit tie = 0;
            for (int i = 0; i < 8; i++) begin
                vif.plic_pri[i] = priorities[i];
                if (valid[i]) begin
                    count++;
                    if ((expected_id == -1) ||
                        (priorities[i] > expected_pri)) begin
                        expected_pri = priorities[i];
                        expected_id = i;
                        tie = 0;
                    end else if (priorities[i] == expected_pri) begin
                        tie = 1;
                    end
                end
            end
            vif.plic_valid = valid;
            repeat (5) @(posedge vif.clk);
            #1;
            if (vif.plic_out_valid !== (count != 0)) begin
                `uvm_error("PLICVALID", "arbiter valid mismatch")
            end
            if ((count != 0) && vif.plic_id !== expected_id[2:0]) begin
                `uvm_error("PLICID",
                           $sformatf("valid=%02x got=%0d expected=%0d",
                                     valid, vif.plic_id, expected_id))
            end
            plic_cg.sample(expected_id, count, tie, count == 0);
        endtask

        virtual task execute();
            logic [7:0] priorities[8];
            foreach (priorities[i]) priorities[i] = i + 1;
            apply_and_check(8'h00, priorities);
            apply_and_check(8'h01, priorities);
            for (int winner = 0; winner < 8; winner++) begin
                foreach (priorities[i]) priorities[i] = 8'd10;
                priorities[winner] = 8'd200;
                apply_and_check(8'hff, priorities);
            end
            foreach (priorities[i]) priorities[i] = 8'd42;
            apply_and_check(8'hff, priorities);
            for (int iteration = 0; iteration < 64; iteration++) begin
                logic [7:0] valid = $urandom;
                foreach (priorities[i]) priorities[i] = $urandom;
                apply_and_check(valid, priorities);
            end
        endtask

        virtual function real functional_coverage();
            return plic_cg.get_inst_coverage();
        endfunction
    endclass
endpackage
