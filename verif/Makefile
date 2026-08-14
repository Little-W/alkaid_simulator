SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

VERIF_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
ROOT := $(abspath $(VERIF_DIR)/..)
VERIF_BUILD_ROOT ?= $(ROOT)/build/verif
BUILD := $(abspath $(VERIF_BUILD_ROOT))
RTL_ROOT := $(ROOT)/deps/hardware-level/src/alkaid/rtl
CORE_RTL := $(RTL_ROOT)/core
TB_TOP := $(ROOT)/deps/hardware-level/src/alkaid/tb_verilator/tb_top.sv
RUN_SIMV := $(VERIF_DIR)/scripts/run_simv.sh
RUN_URG := $(VERIF_DIR)/scripts/run_urg.sh
RUN_VERDI_COV := $(VERIF_DIR)/scripts/run_verdi_cov.sh
VERDI_GUI_CONF := $(ROOT)/build/verif/verdi_cov/vdCov.conf
MERGE_ALL_BUILD := $(ROOT)/build/verif/coverage/merge_all
MERGE_ALL_VDB := $(MERGE_ALL_BUILD)/pipeline_matrix.vdb
MERGE_ALL_HIER := $(MERGE_ALL_BUILD)/owned_soc.cm_hier

COVERAGE_METRICS := line+cond+branch+fsm+tgl+assert
# vdCov accepts one -metric option per coverage family.  Keep this list
# separate from VCS's plus-delimited -cm value so every Verdi pane is loaded.
VERDI_COVERAGE_METRICS := \
	-metric line \
	-metric cond \
	-metric branch \
	-metric fsm \
	-metric tgl \
	-metric assert \
	-metric group \
	-group ratio
SOC_WAIVER_ELFILE := $(BUILD)/coverage/module_system/soc_line_waivers.el
SOC_WAIVER_ELFILELIST := $(BUILD)/coverage/module_system/soc_line_waivers.elfilelist
SOC_OWNED_HIER := $(BUILD)/coverage/module_system/owned_soc.cm_hier
RTL_FILES := $(shell find $(RTL_ROOT) -type f \( -name '*.v' -o -name '*.sv' \) | sort)
COVERAGE_VARIANT ?= soc
COVERAGE_VARIANTS := soc multi
MODULE_SYSTEM_MINIMUM_LINE ?= 94.5
MODULE_SYSTEM_MINIMUM_MODULE_LINE ?= 94.5
PIPELINE_STAGES ?= 5
PIPELINE_CONFIG_TAG := p$(PIPELINE_STAGES)
PIPELINE_STAGES_SUPPORTED := 3 4 5

ifneq ($(filter $(PIPELINE_STAGES_SUPPORTED),$(PIPELINE_STAGES)),$(PIPELINE_STAGES))
$(error PIPELINE_STAGES必须为3、4或5)
endif

ifneq ($(words $(COVERAGE_VARIANT)),1)
$(error COVERAGE_VARIANT必须为soc或multi)
endif
ifeq ($(filter $(COVERAGE_VARIANT),$(COVERAGE_VARIANTS)),)
$(error COVERAGE_VARIANT必须为soc或multi)
endif

ifeq ($(COVERAGE_VARIANT),soc)
MODULE_SYSTEM_VDB := $(BUILD)/coverage/module_system/module_system_union_rv32_single.vdb
MODULE_SYSTEM_PREREQUISITES := module-coverage soc-reference-coverage
MODULE_SYSTEM_VERDI_ARGS := \
	-hier $(SOC_OWNED_HIER) \
	-elfilelist $(SOC_WAIVER_ELFILELIST) \
	-excl_propagation \
	-excl_strict
else
MODULE_SYSTEM_VDB := $(BUILD)/coverage/module_system/module_system_multi.vdb
MODULE_SYSTEM_PREREQUISITES := module-coverage soc-reference-coverage
MODULE_SYSTEM_VERDI_ARGS :=
endif

RTL_DEFINES := \
	+define+XLEN=32 \
	+define+PIPELINE_STAGES=$(PIPELINE_STAGES) \
	+define+ENABLE_C=0 +define+ENABLE_A=0 \
	+define+ENABLE_ZBA=0 +define+ENABLE_ZBB=0 +define+ENABLE_ZBS=0 +define+ENABLE_ZBC=0 \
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
EXU_FEATURE_DUT_PIPELINE_STAGES ?= 5
EXU_ZBC_P3_BUILD ?= $(BUILD)/zbc_p3
EXU_FEATURE_DEFINES := \
	+define+XLEN=32 \
	+define+PIPELINE_STAGES=$(PIPELINE_STAGES) \
	+define+EXU_FEATURE_DUT_PIPELINE_STAGES=$(EXU_FEATURE_DUT_PIPELINE_STAGES) \
	+define+ENABLE_C=1 +define+ENABLE_A=1 \
	+define+ENABLE_ZBA=1 +define+ENABLE_ZBB=1 +define+ENABLE_ZBS=1 +define+ENABLE_ZBC=1 \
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
MUL_RV32_SINGLE_BUILD := $(BUILD)/mul_rv32_single
MUL_RV32_SINGLE_SIMV := $(MUL_RV32_SINGLE_BUILD)/simv
MUL_RV32_SINGLE_TB := $(VERIF_DIR)/tb/mul_rv32_single_tb.sv
MUL_RV32_SINGLE_MINIMUM := 2
RVC_RV64_BUILD := $(BUILD)/rvc_rv64
RVC_RV64_SIMV := $(RVC_RV64_BUILD)/simv
RVC_RV64_TB := $(VERIF_DIR)/tb/rvc_rv64_cov_tb.sv
RVC_RV64_MINIMUM := 7
PERF_PROBE_BUILD := $(BUILD)/perf_probe
PERF_PROBE_SIMV := $(PERF_PROBE_BUILD)/simv
PERF_PROBE_TB := $(VERIF_DIR)/tb/exu_perf_probe_cov_tb.sv
PERF_PROBE_MINIMUM := 20
IFU_ENHANCED_RECOVERY_BUILD := $(BUILD)/ifu_enhanced_recovery
IFU_ENHANCED_RECOVERY_TB := $(VERIF_DIR)/tb/ifu_enhanced_recovery_cov_tb.sv
IFU_ENHANCED_RECOVERY_BIN := $(IFU_ENHANCED_RECOVERY_BUILD)/obj_dir/Vifu_enhanced_recovery_cov_tb
IFU_ENHANCED_RECOVERY_SOURCES := \
	$(RTL_ROOT)/utils/gnrl_dff.sv \
	$(RTL_ROOT)/utils/gnrl_ram_1r1w_async.sv \
	$(RTL_ROOT)/utils/gnrl_ram_2r1w_async.sv \
	$(RTL_ROOT)/utils/gnrl_ram_4r1w_async.sv \
	$(CORE_RTL)/rvc_decompressor.sv \
	$(CORE_RTL)/ifu_c_stream.sv \
	$(CORE_RTL)/ifu_axi_master.sv \
	$(CORE_RTL)/ifu_ifetch.sv \
	$(CORE_RTL)/ifu_pipe.sv \
	$(CORE_RTL)/enhanced_bpu.sv \
	$(CORE_RTL)/ifu.sv

COV_DIRECTED_ROOT := $(BUILD)/coverage_directed
EXU_LSU_RECOVERY_BUILD := $(COV_DIRECTED_ROOT)/exu_lsu_state_recovery
ifeq ($(PIPELINE_STAGES),3)
PIPELINE_STAGE_COV_DEFINE := +define+PIPELINE_STAGES_3
else
PIPELINE_STAGE_COV_DEFINE := +define+PIPELINE_STAGES_NON3
endif
COV_DIRECTED_CASES := \
	reg_wb_fifo \
	ifu_axi_master \
	dispatch_pipe \
	dispatch \
	dispatch_hot_cache \
	hdu \
	sbpu \
	enhanced_bpu
COV_DIRECTED_DEFINES := \
	+define+XLEN=32 +define+PIPELINE_STAGES=$(PIPELINE_STAGES) \
	$(PIPELINE_STAGE_COV_DEFINE) \
	+define+ENABLE_C=0 +define+ENABLE_A=0 \
	+define+ENABLE_ZBA=0 +define+ENABLE_ZBB=0 +define+ENABLE_ZBS=0 +define+ENABLE_ZBC=0 \
	+define+ENABLE_MISALIGNED_DATA=0 \
	+define+ENABLE_LSU_HOT_CACHE=0
COV_DIRECTED_dispatch_hot_cache_DEFINES := \
	+define+XLEN=32 +define+PIPELINE_STAGES=5 \
	+define+PIPELINE_STAGES_NON3 \
	+define+ENABLE_C=0 +define+ENABLE_A=0 \
	+define+ENABLE_ZBA=1 +define+ENABLE_ZBB=1 +define+ENABLE_ZBS=1 +define+ENABLE_ZBC=1 \
	+define+ENABLE_MISALIGNED_DATA=1 \
	+define+ENABLE_LSU_HOT_CACHE=1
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
COV_DIRECTED_dispatch_hot_cache_SOURCES := \
	$(COV_DIRECTED_dispatch_SOURCES)
COV_DIRECTED_hdu_SOURCES := \
	$(CORE_RTL)/hdu.sv
COV_DIRECTED_sbpu_SOURCES := \
	$(CORE_RTL)/sbpu.sv
COV_DIRECTED_enhanced_bpu_SOURCES := \
	$(RTL_ROOT)/utils/gnrl_ram_1r1w_async.sv \
	$(RTL_ROOT)/utils/gnrl_ram_2r1w_async.sv \
	$(RTL_ROOT)/utils/gnrl_ram_4r1w_async.sv \
	$(CORE_RTL)/enhanced_bpu.sv
COV_DIRECTED_MIN_reg_wb_fifo := 11
COV_DIRECTED_MIN_ifu_axi_master := 6
COV_DIRECTED_MIN_dispatch_pipe := 3
COV_DIRECTED_MIN_dispatch := 2
COV_DIRECTED_MIN_dispatch_hot_cache := 17
COV_DIRECTED_MIN_hdu := 7
COV_DIRECTED_MIN_sbpu := 12
COV_DIRECTED_MIN_enhanced_bpu := 10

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
	exu-compile exu-regress exu-coverage exu-zbc-p3-regress \
	exu-lsu-state-recovery-regress exu-lsu-state-recovery-coverage \
	mul-rv64-compile mul-rv64-regress mul-rv64-coverage \
	mul-rv64-segmented-compile mul-rv64-segmented-regress \
	mul-rv64-segmented-coverage \
	mul-area-recovery-compile mul-area-recovery-regress \
	mul-area-recovery-coverage \
	mul-rv32-single-compile mul-rv32-single-regress \
	mul-rv32-single-coverage \
	rvc-rv64-compile rvc-rv64-regress rvc-rv64-coverage \
	perf-probe-compile perf-probe-regress perf-probe-coverage \
	ifu-enhanced-recovery-regress \
	coverage-directed-compile coverage-directed-regress \
	coverage-directed-coverage $(COV_DIRECTED_COMPILE_TARGETS) \
	$(COV_DIRECTED_REGRESS_TARGETS) $(COV_DIRECTED_COVERAGE_TARGETS) \
	non-dead-line-coverage \
	soc-reference-compile soc-reference-run soc-reference-coverage \
	system-compile system-run module-system-coverage module-system-merge-existing \
	module-system-waiver-refresh \
	module-system-coverage-verdi \
	pipeline-module-coverage pipeline-system-coverage \
	pipeline-soc-reference-coverage pipeline-coverage \
	merge_profile_multi merge_all_vdb merge_all merge_soc pipeline-coverage-merge \
	merge-all-verdi merge-soc-verdi merge-soc-raw-verdi \
	merge-all-coverage-verdi merge-soc-coverage-verdi \
	merge_all_verdi merge_soc_verdi merge_soc_raw_verdi \
	merge_all_coverage_verdi merge_soc_coverage_verdi \
	urg-smoke clean-generated

all: module-coverage system-compile

module-coverage: unit-coverage mul-rv64-coverage \
	mul-rv64-segmented-coverage mul-area-recovery-coverage \
	mul-rv32-single-coverage \
	rvc-rv64-coverage \
	exu-coverage exu-lsu-state-recovery-coverage perf-probe-coverage \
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
		+define+ENABLE_ZBA=0 +define+ENABLE_ZBB=0 +define+ENABLE_ZBS=0 +define+ENABLE_ZBC=0 \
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

# The regular EXU feature regression retains its historical five-stage DUT.
# Build a separate P3 elaboration for the Zbc ticket/writeback directed test.
exu-zbc-p3-regress:
	$(MAKE) -f $(VERIF_DIR)/Makefile exu-compile \
		PIPELINE_STAGES=3 \
		EXU_FEATURE_DUT_PIPELINE_STAGES=3 \
		VERIF_BUILD_ROOT=$(EXU_ZBC_P3_BUILD)
	$(RUN_SIMV) $(EXU_ZBC_P3_BUILD)/exu_feature/simv \
		+EXU_ZBC_P3_ONLY \
		-l $(EXU_ZBC_P3_BUILD)/exu_feature/zbc_p3.run.log -no_save
	rg -q '^EXU_ZBC_P3_TEST_PASS pass=[0-9]+ fail=0$$' \
		$(EXU_ZBC_P3_BUILD)/exu_feature/zbc_p3.run.log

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

mul-rv32-single-compile: $(MUL_RV32_SINGLE_SIMV)

$(MUL_RV32_SINGLE_SIMV): $(VERIF_DIR)/Makefile \
		$(CORE_RTL)/mul.sv $(MUL_RV32_SINGLE_TB) \
		$(VERIF_DIR)/tb/coverage_check_tasks.svh
	mkdir -p $(MUL_RV32_SINGLE_BUILD)
	cd $(MUL_RV32_SINGLE_BUILD) && \
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(MUL_RV32_SINGLE_BUILD)/compile.vdb \
		+define+XLEN=32 \
		+incdir+$(CORE_RTL) +incdir+$(VERIF_DIR)/tb \
		$(CORE_RTL)/mul.sv $(MUL_RV32_SINGLE_TB) \
		-top mul_rv32_single_tb -o $@ \
		-l $(MUL_RV32_SINGLE_BUILD)/compile.log

mul-rv32-single-regress: $(MUL_RV32_SINGLE_SIMV)
	$(RUN_SIMV) $(MUL_RV32_SINGLE_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name mul_rv32_single \
		-cm_dir $(MUL_RV32_SINGLE_BUILD)/test.vdb \
		-l $(MUL_RV32_SINGLE_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module mul_rv32_single --minimum $(MUL_RV32_SINGLE_MINIMUM) \
		$(MUL_RV32_SINGLE_BUILD)/run.log

mul-rv32-single-coverage: mul-rv32-single-regress
	mkdir -p $(BUILD)/coverage/mul_rv32_single
	$(RUN_URG) -full64 \
		-dir $(MUL_RV32_SINGLE_BUILD)/compile.vdb \
		$(MUL_RV32_SINGLE_BUILD)/test.vdb \
		-report $(BUILD)/coverage/mul_rv32_single/report \
		-format text -show ratios

rvc-rv64-compile: $(RVC_RV64_SIMV)

$(RVC_RV64_SIMV): $(VERIF_DIR)/Makefile \
		$(CORE_RTL)/rvc_decompressor.sv $(RVC_RV64_TB)
	mkdir -p $(RVC_RV64_BUILD)
	cd $(RVC_RV64_BUILD) && \
	vcs -full64 -sverilog -timescale=1ns/1ps \
		-cm $(COVERAGE_METRICS) -cm_instr strict_check \
		-cm_dir $(RVC_RV64_BUILD)/compile.vdb \
		+incdir+$(CORE_RTL) \
		$(CORE_RTL)/rvc_decompressor.sv $(RVC_RV64_TB) \
		-top rvc_rv64_cov_tb -o $@ \
		-l $(RVC_RV64_BUILD)/compile.log

rvc-rv64-regress: $(RVC_RV64_SIMV)
	$(RUN_SIMV) $(RVC_RV64_SIMV) \
		-cm $(COVERAGE_METRICS) -cm_name rvc_rv64 \
		-cm_dir $(RVC_RV64_BUILD)/test.vdb \
		-l $(RVC_RV64_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module rvc_rv64 --minimum $(RVC_RV64_MINIMUM) \
		$(RVC_RV64_BUILD)/run.log

rvc-rv64-coverage: rvc-rv64-regress
	mkdir -p $(BUILD)/coverage/rvc_rv64
	$(RUN_URG) -full64 \
		-dir $(RVC_RV64_BUILD)/compile.vdb \
		$(RVC_RV64_BUILD)/test.vdb \
		-report $(BUILD)/coverage/rvc_rv64/report \
		-format text -show ratios

perf-probe-compile: $(PERF_PROBE_SIMV)

$(PERF_PROBE_SIMV): $(VERIF_DIR)/Makefile $(RTL_FILES) \
		$(TB_TOP) $(PERF_PROBE_TB)
	mkdir -p $(PERF_PROBE_BUILD)
	cd $(PERF_PROBE_BUILD) && vcs $(VCS_COMMON) -suppress=IPCWM \
		-cm_dir $(PERF_PROBE_BUILD)/compile.vdb \
		$(RTL_DEFINES) $(RTL_INCLUDES) \
		$(RTL_FILES) $(TB_TOP) $(PERF_PROBE_TB) \
		-top exu_perf_probe_cov_tb -o $@ \
		-l $(PERF_PROBE_BUILD)/compile.log

perf-probe-regress: $(PERF_PROBE_SIMV)
	rm -rf -- $(PERF_PROBE_BUILD)/test.vdb
	rm -f -- $(PERF_PROBE_BUILD)/run.log
	$(RUN_SIMV) $(PERF_PROBE_SIMV) +lsu_dbg \
		-cm $(COVERAGE_METRICS) -cm_name perf_probe \
		-cm_dir $(PERF_PROBE_BUILD)/test.vdb \
		-l $(PERF_PROBE_BUILD)/run.log -no_save
	python3 $(VERIF_DIR)/scripts/check_coverage_directed.py \
		--module perf_probe --minimum $(PERF_PROBE_MINIMUM) \
		$(PERF_PROBE_BUILD)/run.log
	grep -q 'LSU_DBG AR' $(PERF_PROBE_BUILD)/run.log
	grep -q 'LSU_DBG R' $(PERF_PROBE_BUILD)/run.log

perf-probe-coverage: perf-probe-regress
	mkdir -p $(BUILD)/coverage/perf_probe
	$(RUN_URG) -full64 \
		-dir $(PERF_PROBE_BUILD)/compile.vdb \
		$(PERF_PROBE_BUILD)/test.vdb \
		-hier $(VERIF_DIR)/coverage/perf_probe.cm_hier \
		-report $(BUILD)/coverage/perf_probe/report \
		-format text -show ratios
	python3 $(VERIF_DIR)/scripts/check_urg_coverage.py \
		--dashboard $(BUILD)/coverage/perf_probe/report/dashboard.txt \
		--scope module-definition \
		--metric line --minimum 100

# Keep this directed IFU timing test lightweight and independent of the VCS
# coverage suite.  Verilator is sufficient here because the test only checks
# cycle-accurate RTL state and AXI handshakes.
ifu-enhanced-recovery-regress: $(VERIF_DIR)/Makefile \
		$(IFU_ENHANCED_RECOVERY_SOURCES) $(IFU_ENHANCED_RECOVERY_TB) \
		$(VERIF_DIR)/tb/coverage_check_tasks.svh
	mkdir -p $(IFU_ENHANCED_RECOVERY_BUILD)
	verilator --binary --timing --timescale 1ns/1ps --sv --Wno-fatal \
		--top-module ifu_enhanced_recovery_cov_tb \
		--Mdir $(IFU_ENHANCED_RECOVERY_BUILD)/obj_dir \
		+incdir+$(CORE_RTL) +incdir+$(VERIF_DIR)/tb \
		$(IFU_ENHANCED_RECOVERY_SOURCES) $(IFU_ENHANCED_RECOVERY_TB)
	$(IFU_ENHANCED_RECOVERY_BIN)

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
		$(if $(COV_DIRECTED_$(1)_DEFINES),$(COV_DIRECTED_$(1)_DEFINES),$(COV_DIRECTED_DEFINES)) \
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
		$(MAKE) -f $(VERIF_DIR)/Makefile module-system-merge-existing \
			COVERAGE_VARIANT=soc; \
	fi
	$(MAKE) -f $(VERIF_DIR)/Makefile module-system-merge-existing \
		COVERAGE_VARIANT=$(COVERAGE_VARIANT)

# Merge pre-existing passing VDBs without running module or system simulations.
module-system-merge-existing:
	python3 $(VERIF_DIR)/scripts/merge_module_system_coverage.py \
		--variant $(COVERAGE_VARIANT) \
		--minimum-line $(MODULE_SYSTEM_MINIMUM_LINE) \
		--minimum-module-line $(MODULE_SYSTEM_MINIMUM_MODULE_LINE)

# Rebuild raw/waived reports and all same-source-line metric exclusions from
# an existing product VDB.  This does not start a simulation or recreate the
# first-stage VDB merges, so transient URG/license failures can be retried.
module-system-waiver-refresh:
	python3 $(VERIF_DIR)/scripts/merge_module_system_coverage.py \
		--variant soc \
		--waiver-only \
		--minimum-line 0 \
		--minimum-module-line 0

module-system-coverage-verdi:
	test -d $(MODULE_SYSTEM_VDB)
	if [[ "$(COVERAGE_VARIANT)" == "soc" ]]; then \
		test -f $(SOC_WAIVER_ELFILE); \
		test -f $(SOC_WAIVER_ELFILELIST); \
		test -f $(SOC_OWNED_HIER); \
	fi
	$(RUN_VERDI_COV) -cov \
		-covdir $(MODULE_SYSTEM_VDB) \
		$(VERDI_COVERAGE_METRICS) \
		-guiConf $(VERDI_GUI_CONF) $(MODULE_SYSTEM_VERDI_ARGS)

# Open the cross-profile raw union produced by merge_all.  This view never
# loads a waiver and uses the source/module-definition hierarchy used by the
# merge_all line gate.
merge-all-verdi merge_all_verdi merge-all-coverage-verdi merge_all_coverage_verdi:
	test -d $(MERGE_ALL_VDB)
	test -f $(MERGE_ALL_BUILD)/manifest.json
	test -f $(MERGE_ALL_HIER)
	$(RUN_VERDI_COV) -cov \
		-covdir $(MERGE_ALL_VDB) \
		$(VERDI_COVERAGE_METRICS) \
		-guiConf $(VERDI_GUI_CONF) \
		-hier $(MERGE_ALL_HIER)

# Open one profile's SoC product view with its generated line waiver.  Set
# PIPELINE_STAGES and VERIF_BUILD_ROOT to choose p3, p4, or p5.
merge-soc-verdi merge_soc_verdi merge-soc-coverage-verdi merge_soc_coverage_verdi:
	test "$(COVERAGE_VARIANT)" = soc
	test -d $(MODULE_SYSTEM_VDB)
	test -f $(SOC_WAIVER_ELFILE)
	test -f $(SOC_WAIVER_ELFILELIST)
	test -f $(SOC_OWNED_HIER)
	$(RUN_VERDI_COV) -cov \
		-covdir $(MODULE_SYSTEM_VDB) \
		$(VERDI_COVERAGE_METRICS) \
		-guiConf $(VERDI_GUI_CONF) \
		-hier $(SOC_OWNED_HIER) \
		-elfilelist $(SOC_WAIVER_ELFILELIST) \
		-excl_propagation \
		-excl_strict

# Open the same profile-local SoC VDB without exclusions for raw-line review.
merge-soc-raw-verdi merge_soc_raw_verdi:
	test "$(COVERAGE_VARIANT)" = soc
	test -d $(MODULE_SYSTEM_VDB)
	test -f $(SOC_OWNED_HIER)
	$(RUN_VERDI_COV) -cov \
		-covdir $(MODULE_SYSTEM_VDB) \
		$(VERDI_COVERAGE_METRICS) \
		-guiConf $(VERDI_GUI_CONF) \
		-hier $(SOC_OWNED_HIER)

# Run the complete module-level suite once for every supported pipeline.  Each
# invocation has its own VDB root, so elaboration-specific line/function data
# cannot overwrite another profile.
pipeline-module-coverage:
	@set -e; \
	for stage in $(PIPELINE_STAGES_SUPPORTED); do \
		$(MAKE) -f $(VERIF_DIR)/Makefile module-coverage \
			PIPELINE_STAGES=$$stage \
			VERIF_BUILD_ROOT=$(ROOT)/build/verif/pipelines/p$$stage; \
	done

pipeline-system-coverage:
	@set -e; \
	for stage in $(PIPELINE_STAGES_SUPPORTED); do \
		python3 $(VERIF_DIR)/scripts/riscv_dv_regress.py \
			--pipeline-stages $$stage \
			--build-root $(ROOT)/build/verif/pipelines/p$$stage \
			--minimum-coverage 97; \
	done

# Build the profile-local SoC reference databases once.  The merge targets
# below consume these VDBs directly and therefore do not rerun module or
# system simulations when only a coverage merge is being retried.
pipeline-soc-reference-coverage:
	@set -e; \
	for stage in $(PIPELINE_STAGES_SUPPORTED); do \
		$(MAKE) -f $(VERIF_DIR)/Makefile soc-reference-coverage \
			PIPELINE_STAGES=$$stage \
			VERIF_BUILD_ROOT=$(ROOT)/build/verif/pipelines/p$$stage; \
	done

## Merge one profile's existing VDBs.  This is intentionally separate from
## module-coverage/system regressions so interrupted URG work can be retried
## without rebuilding passing simulations.
merge_profile_multi:
	$(MAKE) -f $(VERIF_DIR)/Makefile module-system-merge-existing \
		PIPELINE_STAGES=$(PIPELINE_STAGES) \
		VERIF_BUILD_ROOT=$(BUILD) \
		COVERAGE_VARIANT=multi \
		MODULE_SYSTEM_MINIMUM_LINE=0 \
		MODULE_SYSTEM_MINIMUM_MODULE_LINE=0

## Merge existing p3/p4/p5 multi VDBs only.  No waiver-related option is
## passed to this raw matrix gate.
merge_all_vdb:
	python3 $(VERIF_DIR)/scripts/merge_pipeline_coverage.py \
		--mode all \
		--build-root $(ROOT)/build/verif/pipelines/p3 \
		--build-root $(ROOT)/build/verif/pipelines/p4 \
		--build-root $(ROOT)/build/verif/pipelines/p5 \
		--output $(ROOT)/build/verif/coverage/merge_all

pipeline-coverage: merge_soc merge_all

merge_soc: pipeline-module-coverage pipeline-system-coverage pipeline-soc-reference-coverage
	@set -e; \
	for stage in $(PIPELINE_STAGES_SUPPORTED); do \
		$(MAKE) -f $(VERIF_DIR)/Makefile module-system-merge-existing \
			PIPELINE_STAGES=$$stage \
			VERIF_BUILD_ROOT=$(ROOT)/build/verif/pipelines/p$$stage \
			COVERAGE_VARIANT=soc \
			MODULE_SYSTEM_MINIMUM_LINE=0 \
			MODULE_SYSTEM_MINIMUM_MODULE_LINE=0; \
	done

merge_all: pipeline-module-coverage pipeline-system-coverage
	@set -e; \
	for stage in $(PIPELINE_STAGES_SUPPORTED); do \
		$(MAKE) -f $(VERIF_DIR)/Makefile merge_profile_multi \
			PIPELINE_STAGES=$$stage \
			VERIF_BUILD_ROOT=$(ROOT)/build/verif/pipelines/p$$stage; \
	done
	$(MAKE) -f $(VERIF_DIR)/Makefile merge_all_vdb

# Backward-compatible name for the raw cross-profile merge.  Keep one output
# location so reports cannot accidentally refer to an older pipeline_matrix.
pipeline-coverage-merge: merge_all_vdb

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
