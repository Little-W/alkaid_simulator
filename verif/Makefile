SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

VERIF_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
ROOT := $(abspath $(VERIF_DIR)/..)
BUILD := $(ROOT)/build/verif
RTL_ROOT := $(ROOT)/deps/hardware-level/src/alkaid/rtl
CORE_RTL := $(RTL_ROOT)/core
TB_TOP := $(ROOT)/deps/hardware-level/src/alkaid/tb_verilator/tb_top.sv
RUN_SIMV := $(VERIF_DIR)/scripts/run_simv.sh
RUN_URG := $(VERIF_DIR)/scripts/run_urg.sh
RUN_VERDI_COV := $(VERIF_DIR)/scripts/run_verdi_cov.sh

COVERAGE_METRICS := line+cond+branch+fsm+tgl+assert
RTL_FILES := $(shell find $(RTL_ROOT) -type f \( -name '*.v' -o -name '*.sv' \) | sort)
COVERAGE_VARIANT ?= soc
COVERAGE_VARIANTS := soc multi

ifneq ($(words $(COVERAGE_VARIANT)),1)
$(error COVERAGE_VARIANT必须为soc或multi)
endif
ifeq ($(filter $(COVERAGE_VARIANT),$(COVERAGE_VARIANTS)),)
$(error COVERAGE_VARIANT必须为soc或multi)
endif

ifeq ($(COVERAGE_VARIANT),soc)
MODULE_SYSTEM_VDB := $(BUILD)/coverage/module_system/module_system_union.vdb
MODULE_SYSTEM_PREREQUISITES := module-coverage soc-reference-coverage
MODULE_SYSTEM_VERDI_ARGS := \
	-hier $(VERIF_DIR)/coverage/soc_core.cm_hier \
	-elfile $(BUILD)/coverage/module_system/soc_line_waivers.el \
	-excl_strict
else
MODULE_SYSTEM_VDB := $(BUILD)/coverage/module_system/module_system_multi.vdb
MODULE_SYSTEM_PREREQUISITES := module-coverage soc-reference-coverage
MODULE_SYSTEM_VERDI_ARGS :=
endif

RTL_DEFINES := \
	+define+XLEN=32 \
	+define+ENABLE_C=0 +define+ENABLE_A=0 \
	+define+ENABLE_ZBA=0 +define+ENABLE_ZBB=0 +define+ENABLE_ZBS=0 \
	+define+ENABLE_MISALIGNED_DATA=0 \
	+define+ENABLE_LSU_HOT_CACHE=0 \
	+define+LSU_HOT_CACHE_DEPTH=2 +define+LSU_HOT_CACHE_WAYS=1 \
	+define+INIT_ITCM=0 +define+INIT_DTCM=0 \
	+define+BPU_BHT_ENTRIES=32 \
	+define+ENABLE_BPU_LOOP_PRED=1 \
	+define+BPU_LOOP_ENTRIES=8 \
	+define+BPU_LOOP_TAG_WIDTH=10 \
	+define+BPU_LOOP_COUNT_WIDTH=5 \
	+define+ENABLE_BPU_CORR_PRED=1 \
	+define+BPU_CORR_HISTORY_ENTRIES=32 \
	+define+BPU_CORR_HISTORY_BITS=2 \
	+define+BPU_CORR_PHT_ENTRIES=128 \
	+define+BPU_JALR_ENTRIES=8 \
	+define+BPU_RAS_DEPTH=2 \
	+define+ENABLE_BPU_ENHANCED=0 +define+ENABLE_BPU_TAGE=0 \
	+define+BPU_BTB_SETS=128 \
	+define+BPU_GSHARE_ENTRIES=256 +define+BPU_GHR_BITS=2 \
	+define+BPU_ENH_RAS_DEPTH=2 \
	+define+BPU_TAGE_TABLES=4 +define+BPU_TAGE_ENTRIES=128 \
	+define+BPU_TAGE_TAG_WIDTH=7 \
	+define+BPU_TAGE_HIST0=4 +define+BPU_TAGE_HIST1=8 \
	+define+BPU_TAGE_HIST2=12 +define+BPU_TAGE_HIST3=16 \
	+define+ENABLE_UART_SIM

RTL_INCLUDES := \
	+incdir+$(CORE_RTL) \
	+incdir+$(RTL_ROOT)/perips \
	+incdir+$(RTL_ROOT)/perips/apb_i2c

VCS_COMMON := -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps \
	-debug_access+all -cm $(COVERAGE_METRICS) -cm_instr strict_check

UNIT_BUILD := $(BUILD)/uvm/unit
UNIT_SIMV := $(UNIT_BUILD)/simv
UNIT_TESTS := \
	alkaid_gpr_test \
	alkaid_rvc_test \
	alkaid_plic_arbiter_test

EXU_BUILD := $(BUILD)/exu_feature
EXU_SIMV := $(EXU_BUILD)/simv
EXU_FEATURE_DEFINES := \
	+define+XLEN=32 \
	+define+ENABLE_C=1 +define+ENABLE_A=1 \
	+define+ENABLE_ZBA=1 +define+ENABLE_ZBB=1 +define+ENABLE_ZBS=1 \
	+define+ENABLE_MISALIGNED_DATA=1 \
	+define+ENABLE_LSU_HOT_CACHE=1 \
	+define+LSU_HOT_CACHE_DEPTH=4 +define+LSU_HOT_CACHE_WAYS=2 \
	+define+ENABLE_BPU_ENHANCED=1 +define+ENABLE_BPU_TAGE=1
EXU_SOURCES := \
	$(RTL_ROOT)/utils/gnrl_dff.sv \
	$(CORE_RTL)/mul.sv \
	$(CORE_RTL)/div.sv \
	$(CORE_RTL)/exu_bypass_bank.sv \
	$(CORE_RTL)/exu_alu.sv \
	$(CORE_RTL)/exu_bru.sv \
	$(CORE_RTL)/exu_csr_unit.sv \
	$(CORE_RTL)/exu_lsu.sv \
	$(CORE_RTL)/exu_mul.sv \
	$(CORE_RTL)/exu_div.sv \
	$(CORE_RTL)/exu.sv
EXU_TB := $(VERIF_DIR)/tb/exu_feature_tb.sv

MUL_RV64_BUILD := $(BUILD)/mul_rv64
MUL_RV64_SIMV := $(MUL_RV64_BUILD)/simv
MUL_RV64_TB := $(VERIF_DIR)/tb/mul_rv64_tb.sv
MUL_RV64_MINIMUM := 55
MUL_RV64_SEGMENTED_BUILD := $(BUILD)/mul_rv64_segmented
MUL_RV64_SEGMENTED_SIMV := $(MUL_RV64_SEGMENTED_BUILD)/simv
MUL_AREA_RECOVERY_BUILD := $(BUILD)/mul_area_recovery
MUL_AREA_RECOVERY_SIMV := $(MUL_AREA_RECOVERY_BUILD)/simv
MUL_AREA_RECOVERY_TB := $(VERIF_DIR)/tb/mul_area_recovery_tb.sv
MUL_AREA_RECOVERY_MINIMUM := 7

COV_DIRECTED_ROOT := $(BUILD)/coverage_directed
EXU_LSU_RECOVERY_BUILD := $(COV_DIRECTED_ROOT)/exu_lsu_state_recovery
COV_DIRECTED_CASES := \
	reg_wb_fifo \
	ifu_axi_master \
	dispatch_pipe \
	dispatch \
	hdu \
	sbpu
COV_DIRECTED_DEFINES := \
	+define+XLEN=32 +define+ENABLE_C=0 +define+ENABLE_A=0 \
	+define+ENABLE_ZBA=0 +define+ENABLE_ZBB=0 +define+ENABLE_ZBS=0 \
	+define+ENABLE_MISALIGNED_DATA=0 \
	+define+ENABLE_LSU_HOT_CACHE=0
COV_DIRECTED_reg_wb_fifo_SOURCES := \
	$(RTL_ROOT)/utils/reg_wb_fifo.sv
COV_DIRECTED_ifu_axi_master_SOURCES := \
	$(CORE_RTL)/ifu_axi_master.sv
COV_DIRECTED_dispatch_pipe_SOURCES := \
	$(CORE_RTL)/hot_cache_pending_match.sv \
	$(CORE_RTL)/dispatch_pipe.sv
COV_DIRECTED_dispatch_SOURCES := \
	$(CORE_RTL)/hot_cache_pending_match.sv \
	$(CORE_RTL)/hdu.sv \
	$(CORE_RTL)/agu.sv \
	$(CORE_RTL)/dispatch_logic.sv \
	$(CORE_RTL)/dispatch_pipe.sv \
	$(CORE_RTL)/dispatch.sv
COV_DIRECTED_hdu_SOURCES := \
	$(CORE_RTL)/hdu.sv
COV_DIRECTED_sbpu_SOURCES := \
	$(CORE_RTL)/sbpu.sv
COV_DIRECTED_MIN_reg_wb_fifo := 11
COV_DIRECTED_MIN_ifu_axi_master := 6
COV_DIRECTED_MIN_dispatch_pipe := 3
COV_DIRECTED_MIN_dispatch := 2
COV_DIRECTED_MIN_hdu := 7
COV_DIRECTED_MIN_sbpu := 12

COV_DIRECTED_COMPILE_TARGETS := $(addsuffix -compile,$(addprefix coverage-directed-,$(COV_DIRECTED_CASES)))
COV_DIRECTED_REGRESS_TARGETS := $(addsuffix -regress,$(addprefix coverage-directed-,$(COV_DIRECTED_CASES)))
COV_DIRECTED_COVERAGE_TARGETS := $(addsuffix -coverage,$(addprefix coverage-directed-,$(COV_DIRECTED_CASES)))

SYSTEM_BUILD := $(BUILD)/uvm/system
SYSTEM_SIMV := $(SYSTEM_BUILD)/simv
SOC_REFERENCE_BUILD := $(BUILD)/coverage/soc_reference
SOC_REFERENCE_SIMV := $(SOC_REFERENCE_BUILD)/simv
URG_SMOKE_BUILD := $(BUILD)/urg_smoke
URG_SMOKE_SIMV := $(URG_SMOKE_BUILD)/simv

.PHONY: all module-coverage unit-compile unit-regress unit-coverage \
	exu-compile exu-regress exu-coverage \
	exu-lsu-state-recovery-regress exu-lsu-state-recovery-coverage \
	mul-rv64-compile mul-rv64-regress mul-rv64-coverage \
	mul-rv64-segmented-compile mul-rv64-segmented-regress \
	mul-rv64-segmented-coverage \
	mul-area-recovery-compile mul-area-recovery-regress \
	mul-area-recovery-coverage \
	coverage-directed-compile coverage-directed-regress \
	coverage-directed-coverage $(COV_DIRECTED_COMPILE_TARGETS) \
	$(COV_DIRECTED_REGRESS_TARGETS) $(COV_DIRECTED_COVERAGE_TARGETS) \
	non-dead-line-coverage \
	soc-reference-compile soc-reference-run soc-reference-coverage \
	system-compile system-run module-system-coverage \
	module-system-coverage-verdi \
	urg-smoke clean-generated

all: module-coverage system-compile

module-coverage: unit-coverage mul-rv64-coverage \
	mul-rv64-segmented-coverage mul-area-recovery-coverage \
	exu-coverage exu-lsu-state-recovery-coverage \
	coverage-directed-coverage

unit-compile: $(UNIT_SIMV)

$(UNIT_SIMV): \
	$(VERIF_DIR)/Makefile \
	$(VERIF_DIR)/uvm/module/alkaid_unit_if.sv \
	$(VERIF_DIR)/uvm/module/alkaid_unit_pkg.sv \
	$(VERIF_DIR)/uvm/module/alkaid_unit_tb.sv \
	$(CORE_RTL)/mul.sv $(CORE_RTL)/div.sv $(CORE_RTL)/gpr.sv \
	$(CORE_RTL)/agu.sv $(CORE_RTL)/rvc_decompressor.sv \
	$(CORE_RTL)/hot_cache_pending_match.sv \
	$(CORE_RTL)/plic_priority_arbiter.sv
	mkdir -p $(UNIT_BUILD)
	cd $(UNIT_BUILD) && vcs $(VCS_COMMON) -cm_dir $(UNIT_BUILD)/compile.vdb \
		+define+XLEN=32 +define+ENABLE_C=0 +define+ENABLE_A=0 \
		+define+ENABLE_ZBA=0 +define+ENABLE_ZBB=0 +define+ENABLE_ZBS=0 \
		+define+ENABLE_MISALIGNED_DATA=0 \
		+define+ENABLE_LSU_HOT_CACHE=0 \
		+incdir+$(CORE_RTL) \
		$(VERIF_DIR)/uvm/module/alkaid_unit_if.sv \
		$(VERIF_DIR)/uvm/module/alkaid_unit_pkg.sv \
		$(CORE_RTL)/mul.sv $(CORE_RTL)/div.sv $(CORE_RTL)/gpr.sv \
		$(CORE_RTL)/agu.sv $(CORE_RTL)/rvc_decompressor.sv \
		$(CORE_RTL)/hot_cache_pending_match.sv \
		$(CORE_RTL)/plic_priority_arbiter.sv \
		$(VERIF_DIR)/uvm/module/alkaid_unit_tb.sv \
		-top alkaid_unit_tb -o $@ -l $(UNIT_BUILD)/compile.log

unit-regress: $(UNIT_SIMV)
	for test_name in $(UNIT_TESTS); do \
		run_dir="$(UNIT_BUILD)/runs/$$test_name"; \
		mkdir -p "$$run_dir"; \
		rm -rf -- "$$run_dir/test.vdb"; \
		$(RUN_SIMV) $(UNIT_SIMV) \
			+UVM_TESTNAME="$$test_name" +UVM_NO_RELNOTES \
			+ntb_random_seed=1 \
			-cm $(COVERAGE_METRICS) -cm_name "$$test_name" \
			-cm_dir "$$run_dir/test.vdb" \
			-l "$$run_dir/run.log" -no_save; \
	done
	python3 $(VERIF_DIR)/scripts/check_uvm_coverage.py \
		--minimum 99 $(foreach test,$(UNIT_TESTS),$(UNIT_BUILD)/runs/$(test)/run.log)

unit-coverage: unit-regress
	mkdir -p $(BUILD)/coverage/unit
	run_vdbs=(); \
	for test_name in $(UNIT_TESTS); do \
		run_vdbs+=("$(UNIT_BUILD)/runs/$$test_name/test.vdb"); \
	done; \
	$(RUN_URG) -full64 -dir $(UNIT_BUILD)/compile.vdb "$${run_vdbs[@]}" \
		-report $(BUILD)/coverage/unit/report -format text
	python3 $(VERIF_DIR)/scripts/check_urg_coverage.py \
		--dashboard $(BUILD)/coverage/unit/report/dashboard.txt \
		--metric group --minimum 99

exu-compile: $(EXU_SIMV)

$(EXU_SIMV): $(VERIF_DIR)/Makefile $(EXU_SOURCES) $(EXU_TB)
	mkdir -p $(EXU_BUILD)
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(EXU_BUILD)/compile.vdb \
		$(EXU_FEATURE_DEFINES) \
		+incdir+$(CORE_RTL) \
		$(EXU_SOURCES) $(EXU_TB) \
		-top exu_feature_tb -o $@ -l $(EXU_BUILD)/compile.log

exu-regress: $(EXU_SIMV)
	$(RUN_SIMV) $(EXU_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name exu_feature \
		-cm_dir $(EXU_BUILD)/test.vdb \
		-l $(EXU_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_exu_feature.py \
		--minimum 99 $(EXU_BUILD)/run.log

exu-coverage: exu-regress
	mkdir -p $(BUILD)/coverage/exu
	$(RUN_URG) -full64 -dir $(EXU_BUILD)/compile.vdb \
		$(EXU_BUILD)/test.vdb \
		-report $(BUILD)/coverage/exu/report -format text
	python3 $(VERIF_DIR)/scripts/check_urg_coverage.py \
		--dashboard $(BUILD)/coverage/exu/report/dashboard.txt \
		--metric group --minimum 99

exu-lsu-state-recovery-regress: $(EXU_SIMV)
	mkdir -p $(EXU_LSU_RECOVERY_BUILD)
	$(RUN_SIMV) $(EXU_SIMV) \
		+EXU_LSU_STATE_RECOVERY_COV \
		-cm $(COVERAGE_METRICS) -cm_name exu_lsu_state_recovery \
		-cm_dir $(EXU_LSU_RECOVERY_BUILD)/test.vdb \
		-l $(EXU_LSU_RECOVERY_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_exu_feature.py \
		--minimum 99 $(EXU_LSU_RECOVERY_BUILD)/run.log

exu-lsu-state-recovery-coverage: exu-lsu-state-recovery-regress
	mkdir -p $(BUILD)/coverage/coverage_directed/exu_lsu_state_recovery
	$(RUN_URG) -full64 \
		-dir $(EXU_BUILD)/compile.vdb \
		$(EXU_LSU_RECOVERY_BUILD)/test.vdb \
		-report $(BUILD)/coverage/coverage_directed/exu_lsu_state_recovery/report \
		-format text -show ratios

mul-rv64-compile: $(MUL_RV64_SIMV)

$(MUL_RV64_SIMV): $(VERIF_DIR)/Makefile $(CORE_RTL)/mul.sv \
		$(MUL_RV64_TB) $(VERIF_DIR)/tb/coverage_check_tasks.svh
	mkdir -p $(MUL_RV64_BUILD)
	cd $(MUL_RV64_BUILD) && \
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(MUL_RV64_BUILD)/compile.vdb \
		+define+XLEN=64 \
		+incdir+$(CORE_RTL) +incdir+$(VERIF_DIR)/tb \
		$(CORE_RTL)/mul.sv $(MUL_RV64_TB) \
		-top mul_rv64_tb -o $@ \
		-l $(MUL_RV64_BUILD)/compile.log

mul-rv64-regress: $(MUL_RV64_SIMV)
	$(RUN_SIMV) $(MUL_RV64_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name mul_rv64 \
		-cm_dir $(MUL_RV64_BUILD)/test.vdb \
		-l $(MUL_RV64_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module mul_rv64 --minimum $(MUL_RV64_MINIMUM) \
		$(MUL_RV64_BUILD)/run.log

mul-rv64-coverage: mul-rv64-regress
	mkdir -p $(BUILD)/coverage/mul_rv64
	$(RUN_URG) -full64 \
		-dir $(MUL_RV64_BUILD)/compile.vdb \
		$(MUL_RV64_BUILD)/test.vdb \
		-report $(BUILD)/coverage/mul_rv64/report \
		-format text -show ratios

mul-rv64-segmented-compile: $(MUL_RV64_SEGMENTED_SIMV)

$(MUL_RV64_SEGMENTED_SIMV): $(VERIF_DIR)/Makefile \
		$(CORE_RTL)/mul.sv $(MUL_RV64_TB) \
		$(VERIF_DIR)/tb/coverage_check_tasks.svh
	mkdir -p $(MUL_RV64_SEGMENTED_BUILD)
	cd $(MUL_RV64_SEGMENTED_BUILD) && \
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(MUL_RV64_SEGMENTED_BUILD)/compile.vdb \
		+define+XLEN=64 +define+MUL_SEGMENTED_RV64_COV \
		+incdir+$(CORE_RTL) +incdir+$(VERIF_DIR)/tb \
		$(CORE_RTL)/mul.sv $(MUL_RV64_TB) \
		-top mul_rv64_segmented_tb -o $@ \
		-l $(MUL_RV64_SEGMENTED_BUILD)/compile.log

mul-rv64-segmented-regress: $(MUL_RV64_SEGMENTED_SIMV)
	$(RUN_SIMV) $(MUL_RV64_SEGMENTED_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name mul_rv64_segmented \
		-cm_dir $(MUL_RV64_SEGMENTED_BUILD)/test.vdb \
		-l $(MUL_RV64_SEGMENTED_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module mul_rv64_segmented --minimum $(MUL_RV64_MINIMUM) \
		$(MUL_RV64_SEGMENTED_BUILD)/run.log

mul-rv64-segmented-coverage: mul-rv64-segmented-regress
	mkdir -p $(BUILD)/coverage/mul_rv64_segmented
	$(RUN_URG) -full64 \
		-dir $(MUL_RV64_SEGMENTED_BUILD)/compile.vdb \
		$(MUL_RV64_SEGMENTED_BUILD)/test.vdb \
		-report $(BUILD)/coverage/mul_rv64_segmented/report \
		-format text -show ratios

mul-area-recovery-compile: $(MUL_AREA_RECOVERY_SIMV)

$(MUL_AREA_RECOVERY_SIMV): $(VERIF_DIR)/Makefile \
		$(CORE_RTL)/mul.sv $(MUL_AREA_RECOVERY_TB) \
		$(VERIF_DIR)/tb/coverage_check_tasks.svh
	mkdir -p $(MUL_AREA_RECOVERY_BUILD)
	cd $(MUL_AREA_RECOVERY_BUILD) && \
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(MUL_AREA_RECOVERY_BUILD)/compile.vdb \
		+define+XLEN=32 \
		+incdir+$(CORE_RTL) +incdir+$(VERIF_DIR)/tb \
		$(CORE_RTL)/mul.sv $(MUL_AREA_RECOVERY_TB) \
		-top mul_area_recovery_tb -o $@ \
		-l $(MUL_AREA_RECOVERY_BUILD)/compile.log

mul-area-recovery-regress: $(MUL_AREA_RECOVERY_SIMV)
	$(RUN_SIMV) $(MUL_AREA_RECOVERY_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name mul_area_recovery \
		-cm_dir $(MUL_AREA_RECOVERY_BUILD)/test.vdb \
		-l $(MUL_AREA_RECOVERY_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module mul_area_recovery \
		--minimum $(MUL_AREA_RECOVERY_MINIMUM) \
		$(MUL_AREA_RECOVERY_BUILD)/run.log

mul-area-recovery-coverage: mul-area-recovery-regress
	mkdir -p $(BUILD)/coverage/mul_area_recovery
	$(RUN_URG) -full64 \
		-dir $(MUL_AREA_RECOVERY_BUILD)/compile.vdb \
		$(MUL_AREA_RECOVERY_BUILD)/test.vdb \
		-report $(BUILD)/coverage/mul_area_recovery/report \
		-format text -show ratios

define DEFINE_COV_DIRECTED_CASE
COV_DIRECTED_$(1)_BUILD := $(COV_DIRECTED_ROOT)/$(1)
COV_DIRECTED_$(1)_SIMV := $$(COV_DIRECTED_$(1)_BUILD)/simv

coverage-directed-$(1)-compile: $$(COV_DIRECTED_$(1)_SIMV)

$$(COV_DIRECTED_$(1)_SIMV): $(VERIF_DIR)/Makefile \
		$$(COV_DIRECTED_$(1)_SOURCES) \
		$(VERIF_DIR)/tb/$(1)_cov_tb.sv \
	$(VERIF_DIR)/tb/coverage_check_tasks.svh
	mkdir -p $$(COV_DIRECTED_$(1)_BUILD)
	cd $$(COV_DIRECTED_$(1)_BUILD) && \
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $$(COV_DIRECTED_$(1)_BUILD)/compile.vdb \
		-suppress=TFIPC \
		$(COV_DIRECTED_DEFINES) \
		+incdir+$(CORE_RTL) +incdir+$(VERIF_DIR)/tb \
		$$(COV_DIRECTED_$(1)_SOURCES) \
		$(VERIF_DIR)/tb/$(1)_cov_tb.sv \
		-top $(1)_cov_tb -o $$@ \
		-l $$(COV_DIRECTED_$(1)_BUILD)/compile.log

coverage-directed-$(1)-regress: $$(COV_DIRECTED_$(1)_SIMV)
	$(RUN_SIMV) $$(COV_DIRECTED_$(1)_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name $(1)_cov \
		-cm_dir $$(COV_DIRECTED_$(1)_BUILD)/test.vdb \
		-l $$(COV_DIRECTED_$(1)_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module $(1) --minimum $$(COV_DIRECTED_MIN_$(1)) \
		$$(COV_DIRECTED_$(1)_BUILD)/run.log

coverage-directed-$(1)-coverage: coverage-directed-$(1)-regress
	mkdir -p $(BUILD)/coverage/coverage_directed/$(1)
	$(RUN_URG) -full64 \
		-dir $$(COV_DIRECTED_$(1)_BUILD)/compile.vdb \
		$$(COV_DIRECTED_$(1)_BUILD)/test.vdb \
		-report $(BUILD)/coverage/coverage_directed/$(1)/report \
		-format text -show ratios
endef

$(foreach case,$(COV_DIRECTED_CASES),$(eval $(call DEFINE_COV_DIRECTED_CASE,$(case))))

coverage-directed-compile: $(COV_DIRECTED_COMPILE_TARGETS)

coverage-directed-regress: $(COV_DIRECTED_REGRESS_TARGETS)

coverage-directed-coverage: $(COV_DIRECTED_COVERAGE_TARGETS)

non-dead-line-coverage: module-coverage
	python3 $(VERIF_DIR)/scripts/check_non_dead_line_coverage.py \
		--baseline-report $(BUILD)/riscv_dv/regression/coverage/core_functional_raw/modinfo.txt \
		--report $(BUILD)/coverage/exu/report/modinfo.txt \
		--report $(BUILD)/coverage/coverage_directed/exu_lsu_state_recovery/report/modinfo.txt \
		--report $(BUILD)/coverage/mul_rv64_segmented/report/modinfo.txt \
		--report $(BUILD)/coverage/mul_area_recovery/report/modinfo.txt \
		$(foreach case,$(COV_DIRECTED_CASES),--report $(BUILD)/coverage/coverage_directed/$(case)/report/modinfo.txt) \
		--output $(BUILD)/coverage/module_system/non_dead_line_manifest.json

system-compile: $(SYSTEM_SIMV)

$(SYSTEM_SIMV): \
	$(VERIF_DIR)/Makefile \
	$(VERIF_DIR)/uvm/system/alkaid_retire_if.sv \
	$(VERIF_DIR)/uvm/system/alkaid_system_pkg.sv \
	$(VERIF_DIR)/uvm/system/alkaid_system_uvm_top.sv \
	$(RTL_FILES) $(TB_TOP)
	mkdir -p $(SYSTEM_BUILD)
	cd $(SYSTEM_BUILD) && vcs $(VCS_COMMON) -suppress=IPCWM \
		-cm_dir $(SYSTEM_BUILD)/compile.vdb \
		+define+ALKAID_DEFER_TOHOST_FINISH $(RTL_DEFINES) $(RTL_INCLUDES) \
		$(VERIF_DIR)/uvm/system/alkaid_retire_if.sv \
		$(VERIF_DIR)/uvm/system/alkaid_system_pkg.sv \
		$(RTL_FILES) $(TB_TOP) \
		$(VERIF_DIR)/uvm/system/alkaid_system_uvm_top.sv \
		-top alkaid_system_uvm_top -o $@ \
		-l $(SYSTEM_BUILD)/compile.log

# 示例：
#   make -f verif/Makefile system-run \
#     IMAGE_PREFIX=/abs/path/test TOHOST=80100000 RUN_NAME=test
IMAGE_PREFIX ?=
TOHOST ?=
RUN_NAME ?= alkaid_system
UVM_TEST ?= alkaid_core_system_test
SIM_TIMEOUT ?= 180s

system-run: $(SYSTEM_SIMV)
	test -n "$(IMAGE_PREFIX)"
	test -n "$(TOHOST)"
	run_dir="$(SYSTEM_BUILD)/runs/$(RUN_NAME)"; \
	mkdir -p "$$run_dir"; \
	rm -rf -- "$$run_dir/test.vdb"; \
	timeout --foreground $(SIM_TIMEOUT) $(RUN_SIMV) $(SYSTEM_SIMV) \
		+UVM_TESTNAME=$(UVM_TEST) +UVM_NO_RELNOTES \
		+itcm_init=$(IMAGE_PREFIX) +tohost_addr=$(TOHOST) \
		+commit_dbg +mem_write_dbg +ntb_random_seed=1 \
		-cm $(COVERAGE_METRICS) -cm_name $(RUN_NAME) \
		-cm_dir "$$run_dir/test.vdb" \
		-l "$$run_dir/run.log" -no_save

soc-reference-compile: $(SOC_REFERENCE_SIMV)

$(SOC_REFERENCE_SIMV): $(VERIF_DIR)/Makefile $(RTL_FILES)
	mkdir -p $(SOC_REFERENCE_BUILD)
	cd $(SOC_REFERENCE_BUILD) && vcs -full64 -sverilog \
		-timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(SOC_REFERENCE_BUILD)/compile.vdb \
		-suppress=TFIPC \
		$(RTL_DEFINES) $(RTL_INCLUDES) \
		$(RTL_FILES) \
		-top alkaid_soc_top -o $@ \
		-l $(SOC_REFERENCE_BUILD)/compile.log

soc-reference-run: $(SOC_REFERENCE_SIMV)
	rm -rf -- $(SOC_REFERENCE_BUILD)/test.vdb
	$(RUN_SIMV) $(SOC_REFERENCE_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name soc_reference \
		-cm_dir $(SOC_REFERENCE_BUILD)/test.vdb \
		-l $(SOC_REFERENCE_BUILD)/run.log -no_save

soc-reference-coverage: soc-reference-run
	rm -rf -- $(SOC_REFERENCE_BUILD)/report
	$(RUN_URG) -full64 \
		-dir $(SOC_REFERENCE_BUILD)/compile.vdb \
		$(SOC_REFERENCE_BUILD)/test.vdb \
		-report $(SOC_REFERENCE_BUILD)/report \
		-format text -show ratios

module-system-coverage: $(MODULE_SYSTEM_PREREQUISITES)
	if [[ "$(COVERAGE_VARIANT)" == "multi" ]]; then \
		python3 $(VERIF_DIR)/scripts/merge_module_system_coverage.py \
			--variant soc; \
	fi
	python3 $(VERIF_DIR)/scripts/merge_module_system_coverage.py \
		--variant $(COVERAGE_VARIANT)

module-system-coverage-verdi:
	test -d $(MODULE_SYSTEM_VDB)
	if [[ "$(COVERAGE_VARIANT)" == "soc" ]]; then \
		test -f $(BUILD)/coverage/module_system/soc_line_waivers.el; \
	fi
	$(RUN_VERDI_COV) -cov \
		-covdir $(MODULE_SYSTEM_VDB) \
		-metric line $(MODULE_SYSTEM_VERDI_ARGS)

$(URG_SMOKE_SIMV): $(VERIF_DIR)/Makefile $(VERIF_DIR)/smoke/urg_smoke.sv
	mkdir -p $(URG_SMOKE_BUILD)
	cd $(URG_SMOKE_BUILD) && vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm line+cond+branch+tgl \
		-cm_dir $(URG_SMOKE_BUILD)/compile.vdb \
		$(VERIF_DIR)/smoke/urg_smoke.sv \
		-top urg_smoke -o $@ -l $(URG_SMOKE_BUILD)/compile.log

urg-smoke: $(URG_SMOKE_SIMV)
	rm -rf -- $(URG_SMOKE_BUILD)/test.vdb $(URG_SMOKE_BUILD)/report
	$(RUN_SIMV) $(URG_SMOKE_SIMV) \
		-cm line+cond+branch+tgl -cm_name urg_smoke \
		-cm_dir $(URG_SMOKE_BUILD)/test.vdb \
		-l $(URG_SMOKE_BUILD)/run.log -no_save
	$(RUN_URG) -full64 \
		-dir $(URG_SMOKE_BUILD)/compile.vdb $(URG_SMOKE_BUILD)/test.vdb \
		-report $(URG_SMOKE_BUILD)/report -format text

clean-generated:
	@echo "Generated results are under $(BUILD); remove them explicitly if desired."
