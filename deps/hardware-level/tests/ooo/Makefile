IVERILOG ?= iverilog
VVP ?= vvp

CORE_DIR := ../../src/alkaid/rtl/core
BUILD_DIR := build

.PHONY: all test clean

all: test

test: $(BUILD_DIR)/tb_ooo_prf.vvp \
      $(BUILD_DIR)/tb_ooo_commit_gpr.vvp \
      $(BUILD_DIR)/tb_ooo_ifu.vvp \
      $(BUILD_DIR)/tb_ooo_fetch_queue.vvp \
      $(BUILD_DIR)/tb_ooo_rename.vvp \
      $(BUILD_DIR)/tb_ooo_issue_queue.vvp \
      $(BUILD_DIR)/tb_ooo_rob.vvp \
      $(BUILD_DIR)/tb_ooo_load_unit.vvp \
      $(BUILD_DIR)/tb_ooo_store_unit.vvp \
      $(BUILD_DIR)/tb_axi_interconnect_write_order.vvp \
      $(BUILD_DIR)/tb_ooo_int_backend.vvp \
      $(BUILD_DIR)/tb_ooo_alu_pipeline.vvp \
      $(BUILD_DIR)/tb_ooo_serial_exec.vvp \
      $(BUILD_DIR)/tb_ooo_hybrid_pipeline.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_prf.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_commit_gpr.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_ifu.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_fetch_queue.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_rename.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_issue_queue.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_rob.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_load_unit.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_store_unit.vvp
	$(VVP) $(BUILD_DIR)/tb_axi_interconnect_write_order.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_int_backend.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_alu_pipeline.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_serial_exec.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_hybrid_pipeline.vvp

$(BUILD_DIR):
	mkdir -p $@

$(BUILD_DIR)/tb_ooo_prf.vvp: tb_ooo_prf.sv $(CORE_DIR)/ooo_prf.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_prf -o $@ $^

$(BUILD_DIR)/tb_ooo_commit_gpr.vvp: tb_ooo_commit_gpr.sv $(CORE_DIR)/ooo_commit_gpr.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_commit_gpr -o $@ $^

$(BUILD_DIR)/tb_ooo_ifu.vvp: tb_ooo_ifu.sv $(CORE_DIR)/ooo_ifu.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_ifu -o $@ $^

$(BUILD_DIR)/tb_ooo_fetch_queue.vvp: tb_ooo_fetch_queue.sv $(CORE_DIR)/ooo_fetch_queue.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_fetch_queue -o $@ $^

$(BUILD_DIR)/tb_ooo_rename.vvp: tb_ooo_rename.sv $(CORE_DIR)/ooo_rename.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_rename -o $@ $^

$(BUILD_DIR)/tb_ooo_issue_queue.vvp: tb_ooo_issue_queue.sv $(CORE_DIR)/ooo_issue_queue.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_issue_queue -o $@ $^

$(BUILD_DIR)/tb_ooo_rob.vvp: tb_ooo_rob.sv $(CORE_DIR)/ooo_rob.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_rob -o $@ $^

$(BUILD_DIR)/tb_ooo_load_unit.vvp: tb_ooo_load_unit.sv $(CORE_DIR)/ooo_load_unit.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_load_unit -o $@ $^

$(BUILD_DIR)/tb_ooo_store_unit.vvp: tb_ooo_store_unit.sv $(CORE_DIR)/ooo_store_unit.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_store_unit -o $@ $^

$(BUILD_DIR)/tb_axi_interconnect_write_order.vvp: tb_axi_interconnect_write_order.sv \
                                                  $(CORE_DIR)/../subsys/axi_interconnect.sv \
                                                  $(CORE_DIR)/../utils/gnrl_dff.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_axi_interconnect_write_order -o $@ $^

$(BUILD_DIR)/tb_ooo_int_backend.vvp: tb_ooo_int_backend.sv \
                                    $(CORE_DIR)/ooo_int_backend.sv \
                                    $(CORE_DIR)/ooo_load_unit.sv \
                                    $(CORE_DIR)/ooo_store_unit.sv \
                                    $(CORE_DIR)/ooo_alu.sv \
                                    $(CORE_DIR)/ooo_prf.sv \
                                    $(CORE_DIR)/ooo_rename.sv \
                                    $(CORE_DIR)/ooo_issue_queue.sv \
                                    $(CORE_DIR)/ooo_rob.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_int_backend -o $@ $^

$(BUILD_DIR)/tb_ooo_alu_pipeline.vvp: tb_ooo_alu_pipeline.sv \
                                    $(CORE_DIR)/ooo_alu_pipeline.sv \
                                    $(CORE_DIR)/ooo_dual_decode.sv \
                                    $(CORE_DIR)/ooo_int_backend.sv \
                                    $(CORE_DIR)/ooo_load_unit.sv \
                                    $(CORE_DIR)/ooo_store_unit.sv \
                                    $(CORE_DIR)/ooo_alu.sv \
                                    $(CORE_DIR)/ooo_prf.sv \
                                    $(CORE_DIR)/ooo_rename.sv \
                                    $(CORE_DIR)/ooo_issue_queue.sv \
                                    $(CORE_DIR)/ooo_rob.sv \
                                    $(CORE_DIR)/idu_decode.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_alu_pipeline -o $@ $^

$(BUILD_DIR)/tb_ooo_serial_exec.vvp: tb_ooo_serial_exec.sv \
                                    $(CORE_DIR)/ooo_serial_exec.sv \
                                    $(CORE_DIR)/ooo_alu.sv \
                                    $(CORE_DIR)/idu_decode.sv \
                                    $(CORE_DIR)/dispatch_logic.sv \
                                    $(CORE_DIR)/agu.sv \
                                    $(CORE_DIR)/exu_mul.sv \
                                    $(CORE_DIR)/mul.sv \
                                    $(CORE_DIR)/exu_div.sv \
                                    $(CORE_DIR)/div.sv \
                                    $(CORE_DIR)/exu_lsu.sv \
                                    $(CORE_DIR)/../utils/gnrl_dff.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_serial_exec -o $@ $^

$(BUILD_DIR)/tb_ooo_hybrid_pipeline.vvp: tb_ooo_hybrid_pipeline.sv \
                                       $(CORE_DIR)/ooo_hybrid_pipeline.sv \
                                       $(CORE_DIR)/ooo_fetch_queue.sv \
                                       $(CORE_DIR)/ooo_dual_decode.sv \
                                       $(CORE_DIR)/ooo_int_backend.sv \
                                       $(CORE_DIR)/ooo_load_unit.sv \
                                       $(CORE_DIR)/ooo_store_unit.sv \
                                       $(CORE_DIR)/ooo_commit_gpr.sv \
                                       $(CORE_DIR)/ooo_serial_exec.sv \
                                       $(CORE_DIR)/ooo_alu.sv \
                                       $(CORE_DIR)/ooo_prf.sv \
                                       $(CORE_DIR)/ooo_rename.sv \
                                       $(CORE_DIR)/ooo_issue_queue.sv \
                                       $(CORE_DIR)/ooo_rob.sv \
                                       $(CORE_DIR)/idu_decode.sv \
                                       $(CORE_DIR)/dispatch_logic.sv \
                                       $(CORE_DIR)/agu.sv \
                                       $(CORE_DIR)/exu_mul.sv \
                                       $(CORE_DIR)/mul.sv \
                                       $(CORE_DIR)/exu_div.sv \
                                       $(CORE_DIR)/div.sv \
                                       $(CORE_DIR)/exu_lsu.sv \
                                       $(CORE_DIR)/../utils/gnrl_dff.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_hybrid_pipeline -o $@ $^

clean:
	rm -rf $(BUILD_DIR)
