IVERILOG ?= iverilog
VVP ?= vvp

CORE_DIR := ../../src/alkaid/rtl/core
BUILD_DIR := build

.PHONY: all test clean

all: test

test: $(BUILD_DIR)/tb_ooo_prf.vvp \
      $(BUILD_DIR)/tb_ooo_rename.vvp \
      $(BUILD_DIR)/tb_ooo_issue_queue.vvp \
      $(BUILD_DIR)/tb_ooo_rob.vvp \
      $(BUILD_DIR)/tb_ooo_int_backend.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_prf.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_rename.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_issue_queue.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_rob.vvp
	$(VVP) $(BUILD_DIR)/tb_ooo_int_backend.vvp

$(BUILD_DIR):
	mkdir -p $@

$(BUILD_DIR)/tb_ooo_prf.vvp: tb_ooo_prf.sv $(CORE_DIR)/ooo_prf.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_prf -o $@ $^

$(BUILD_DIR)/tb_ooo_rename.vvp: tb_ooo_rename.sv $(CORE_DIR)/ooo_rename.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_rename -o $@ $^

$(BUILD_DIR)/tb_ooo_issue_queue.vvp: tb_ooo_issue_queue.sv $(CORE_DIR)/ooo_issue_queue.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_issue_queue -o $@ $^

$(BUILD_DIR)/tb_ooo_rob.vvp: tb_ooo_rob.sv $(CORE_DIR)/ooo_rob.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_rob -o $@ $^

$(BUILD_DIR)/tb_ooo_int_backend.vvp: tb_ooo_int_backend.sv \
                                    $(CORE_DIR)/ooo_int_backend.sv \
                                    $(CORE_DIR)/ooo_alu.sv \
                                    $(CORE_DIR)/ooo_prf.sv \
                                    $(CORE_DIR)/ooo_rename.sv \
                                    $(CORE_DIR)/ooo_issue_queue.sv \
                                    $(CORE_DIR)/ooo_rob.sv | $(BUILD_DIR)
	$(IVERILOG) -g2012 -I $(CORE_DIR) -s tb_ooo_int_backend -o $@ $^

clean:
	rm -rf $(BUILD_DIR)
