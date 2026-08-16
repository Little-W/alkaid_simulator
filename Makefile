SIM_ROOT_DIR     := ${PWD}
include $(SIM_ROOT_DIR)/make.conf

# Use all available host CPUs for Verilator-generated builds by default.  Keep
# this as an exported setting so recursive simulation makefiles use the same
# limit; override with VERILATOR_COMPILE_JOBS=N on memory-constrained hosts.
VERILATOR_COMPILE_JOBS ?= $(shell nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
export VERILATOR_COMPILE_JOBS

DUMMY_TEST_PROGRAM     := ${BUILD_DIR}/dummy_test/dummy_test
DHRY_ITERS ?= 2000
BRANCH_STATS ?= 0
BRANCH_DBG ?= 0
PC_WRITE_TOHOST ?= 0
RISCV_DV_VERILATOR_BUILD_DIR ?= ${BUILD_DIR}/riscv_dv_verilator
RISCV_DV_VERILATOR_EXEC := ${RISCV_DV_VERILATOR_BUILD_DIR}/alkaid_exec_verilator/Vtb_top
RISCV_DV_IMAGE ?=
RISCV_DV_TOHOST ?=
RISCV_DV_RUN_NAME ?= alkaid_riscv_dv
RISCV_DV_TIMEOUT ?= 180s
RISCV_DV_PLUSARGS ?=
CORE_NAME = $(shell echo $(CORE) | tr a-z A-Z)
core_name = $(shell echo $(CORE) | tr A-Z a-z)

# 定义各类测试集合
UM_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}um-p*.dump))
UI_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}ui-p*.dump))
MI_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}mi-p*.dump))
UC_TESTS := $(if $(filter 1,$(ENABLE_C)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uc-p*.dump)),)
UA_TESTS := $(if $(filter 1,$(ENABLE_A)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}ua-p*.dump)),)
UZ_TESTS := $(if $(filter 1,$(ENABLE_ZBA)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzba-p*.dump)),) $(if $(filter 1,$(ENABLE_ZBB)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzbb-p*.dump)),) $(if $(filter 1,$(ENABLE_ZBS)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzbs-p*.dump)),) $(if $(filter 1,$(ENABLE_ZBC)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzbc-p*.dump)),)

# SELF_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uc-p*.dump))
SELF_TESTS += $(UM_TESTS)
SELF_TESTS += $(UA_TESTS)
SELF_TESTS += $(UC_TESTS)
SELF_TESTS += $(UI_TESTS)
SELF_TESTS += $(MI_TESTS)
SELF_TESTS += $(UZ_TESTS)

# 添加ASM编译目录设置
ASM_BUILD_DIR := ${BUILD_DIR}/asm_compiled
ASM_SRC_DIR := ${SIM_ROOT_DIR}/c_src
C_SRC_DIR := ${SIM_ROOT_DIR}/c_src
RT_THREAD_ROOT := ${SIM_ROOT_DIR}/deps/software-level/rt-thread
BPU_LEGACY_RTL_DEFINES := BPU_BHT_ENTRIES=${BPU_BHT_ENTRIES} ENABLE_BPU_LOOP_PRED=${ENABLE_BPU_LOOP_PRED} BPU_LOOP_ENTRIES=${BPU_LOOP_ENTRIES} BPU_LOOP_TAG_WIDTH=${BPU_LOOP_TAG_WIDTH} BPU_LOOP_COUNT_WIDTH=${BPU_LOOP_COUNT_WIDTH} ENABLE_BPU_CORR_PRED=${ENABLE_BPU_CORR_PRED} BPU_CORR_HISTORY_ENTRIES=${BPU_CORR_HISTORY_ENTRIES} BPU_CORR_HISTORY_BITS=${BPU_CORR_HISTORY_BITS} BPU_CORR_PHT_ENTRIES=${BPU_CORR_PHT_ENTRIES} BPU_JALR_ENTRIES=${BPU_JALR_ENTRIES} BPU_RAS_DEPTH=${BPU_RAS_DEPTH}
BPU_ENH_RTL_DEFINES := ENABLE_BPU_ENHANCED=${ENABLE_BPU_ENHANCED} ENABLE_BPU_TAGE=${ENABLE_BPU_TAGE} BPU_BTB_SETS=${BPU_BTB_SETS} BPU_GSHARE_ENTRIES=${BPU_GSHARE_ENTRIES} BPU_GHR_BITS=${BPU_GHR_BITS} BPU_ENH_RAS_DEPTH=${BPU_ENH_RAS_DEPTH} BPU_TAGE_TABLES=${BPU_TAGE_TABLES} BPU_TAGE_ENTRIES=${BPU_TAGE_ENTRIES} BPU_TAGE_TAG_WIDTH=${BPU_TAGE_TAG_WIDTH} BPU_TAGE_HIST0=${BPU_TAGE_HIST0} BPU_TAGE_HIST1=${BPU_TAGE_HIST1} BPU_TAGE_HIST2=${BPU_TAGE_HIST2} BPU_TAGE_HIST3=${BPU_TAGE_HIST3}
BPU_RTL_DEFINES := ${BPU_LEGACY_RTL_DEFINES} ${BPU_ENH_RTL_DEFINES}
MEM_INIT_RTL_DEFINES := INIT_ITCM=${INIT_ITCM} INIT_DTCM=${INIT_DTCM}
PERIP_RTL_DEFINES := ENABLE_PERIP_TIMER=${ENABLE_PERIP_TIMER} ENABLE_PERIP_SPI=${ENABLE_PERIP_SPI} ENABLE_PERIP_I2C0=${ENABLE_PERIP_I2C0} ENABLE_PERIP_I2C1=${ENABLE_PERIP_I2C1} ENABLE_PERIP_UART0=${ENABLE_PERIP_UART0} ENABLE_PERIP_UART1=${ENABLE_PERIP_UART1} ENABLE_PERIP_GPIO0=${ENABLE_PERIP_GPIO0} ENABLE_PERIP_GPIO1=${ENABLE_PERIP_GPIO1}
PYTHON ?= python3
VERILATOR ?= verilator
RTL_STRUCTURE_DIR ?= ${BUILD_DIR}/rtl-structure
RTL_STRUCTURE_TOP ?= alkaid_soc_top
RTL_STRUCTURE_FLIST ?= ${RTL_STRUCTURE_DIR}/${RTL_STRUCTURE_TOP}.f
RTL_STRUCTURE_METADATA ?= ${RTL_STRUCTURE_DIR}/${RTL_STRUCTURE_TOP}.sources.json
RTL_STRUCTURE_TREE_DIR ?= ${RTL_STRUCTURE_DIR}/verilator-tree
RTL_STRUCTURE_TREE_JSON ?= ${RTL_STRUCTURE_TREE_DIR}/final.tree.json
# Verilator prefixes the top module with `V` when it writes tree metadata.
# The metadata preserves source attributes (such as ram_style) that are
# intentionally absent from the optimized tree JSON.
RTL_STRUCTURE_TREE_META ?= ${RTL_STRUCTURE_TREE_DIR}/V${RTL_STRUCTURE_TOP}.tree.meta.json
RTL_STRUCTURE_REPORT ?= ${RTL_STRUCTURE_DIR}/${RTL_STRUCTURE_TOP}.structure.json
RTL_STRUCTURE_TIMING_PATHS_TOP ?= 20
RTL_STRUCTURE_TIMING_PATHS_DEDUP ?= structural
RTL_STRUCTURE_TIMING_PATHS_MD ?= ${RTL_STRUCTURE_DIR}/${RTL_STRUCTURE_TOP}.timing_paths.md
RTL_STRUCTURE_TARGET_PERIOD_NS ?= ${PIPELINE_DERIVED_CLK_PERIOD_NS}

alkaid:
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ] ; \
	then \
	rm -f ${BUILD_DIR}/Makefile; \
	ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@mkdir -p ${BUILD_DIR}/${CORE}_tb/
	@rm -rf ${BUILD_DIR}/${CORE}_tb/tb ${BUILD_DIR}/${CORE}_tb/tb_verilator
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb/ ${BUILD_DIR}/${CORE}_tb/tb
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb_verilator ${BUILD_DIR}/${CORE}_tb/tb_verilator
	make compile SIM_ROOT_DIR=${SIM_ROOT_DIR} SIM_TOOL=${SIM_TOOL} SIM_OPTIONS_COMMON=${SIM_OPTIONS_COMMON} PC_WRITE_TOHOST=0 -C ${BUILD_DIR}

alkaid_no_timeout:
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ] ; \
	then \
	rm -f ${BUILD_DIR}/Makefile; \
	ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@mkdir -p ${BUILD_DIR}/${CORE}_tb/
	@rm -rf ${BUILD_DIR}/${CORE}_tb/tb ${BUILD_DIR}/${CORE}_tb/tb_verilator
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb/ ${BUILD_DIR}/${CORE}_tb/tb
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb_verilator ${BUILD_DIR}/${CORE}_tb/tb_verilator
	@echo "Inserting DISABLE_TIMEOUT macro into tb_top.sv"
	@sed -i '1i`define DISABLE_TIMEOUT' ${BUILD_DIR}/${CORE}_tb/tb_verilator/tb_top.sv
	make compile SIM_ROOT_DIR=${SIM_ROOT_DIR} SIM_TOOL=${SIM_TOOL} SIM_OPTIONS_COMMON=${SIM_OPTIONS_COMMON} PC_WRITE_TOHOST=0 ENABLE_UART_SIM=1 -C ${BUILD_DIR}

alkaid_test:
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ] ; \
	then \
	rm -f ${BUILD_DIR}/Makefile; \
	ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@mkdir -p ${BUILD_DIR}/${CORE}_tb/
	@rm -rf ${BUILD_DIR}/${CORE}_tb/tb ${BUILD_DIR}/${CORE}_tb/tb_verilator
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb/ ${BUILD_DIR}/${CORE}_tb/tb
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb_verilator ${BUILD_DIR}/${CORE}_tb/tb_verilator
	make compile SIM_ROOT_DIR=${SIM_ROOT_DIR} SIM_TOOL=${SIM_TOOL} SIM_OPTIONS_COMMON=${SIM_OPTIONS_COMMON} PC_WRITE_TOHOST=1 -C ${BUILD_DIR}

riscv_dv_verilator_compile:
	@mkdir -p ${RISCV_DV_VERILATOR_BUILD_DIR}/${CORE}_tb/tb_verilator
	@mkdir -p ${RISCV_DV_VERILATOR_BUILD_DIR}/.ccache/tmp
	@cp -a ${HARDWARE_SRC_DIR}/${CORE}/tb_verilator/. \
		${RISCV_DV_VERILATOR_BUILD_DIR}/${CORE}_tb/tb_verilator/
	@ln -sfn ${HARDWARE_DEPS_ROOT}/Makefile \
		${RISCV_DV_VERILATOR_BUILD_DIR}/Makefile
	@make compile \
		SIM_ROOT_DIR=${SIM_ROOT_DIR} \
		BUILD_DIR=${RISCV_DV_VERILATOR_BUILD_DIR} \
		CCACHE_DIR=${RISCV_DV_VERILATOR_BUILD_DIR}/.ccache \
		CCACHE_TEMPDIR=${RISCV_DV_VERILATOR_BUILD_DIR}/.ccache/tmp \
		SIM_TOOL=verilator5 ENABLE_UART_SIM=0 PC_WRITE_TOHOST=0 \
		DUMPWAVE=0 SIM_OPTIONS_COMMON=--coverage VERILATOR_CXX_OPT=-O1 \
		-C ${RISCV_DV_VERILATOR_BUILD_DIR}

riscv_dv_verilator_run: riscv_dv_verilator_compile
	@test -n "${RISCV_DV_IMAGE}" || \
		(echo "RISCV_DV_IMAGE is required"; exit 2)
	@test -n "${RISCV_DV_TOHOST}" || \
		(echo "RISCV_DV_TOHOST is required"; exit 2)
	@run_dir="${RISCV_DV_VERILATOR_BUILD_DIR}/runs/${RISCV_DV_RUN_NAME}"; \
	mkdir -p "$$run_dir"; \
	rm -f -- "$$run_dir/coverage.dat" "$$run_dir/run.log"; \
	cd "$$run_dir"; \
	timeout --foreground ${RISCV_DV_TIMEOUT} ${RISCV_DV_VERILATOR_EXEC} \
		+itcm_init=${RISCV_DV_IMAGE} \
		+tohost_addr=${RISCV_DV_TOHOST} \
		+commit_dbg +mem_write_dbg ${RISCV_DV_PLUSARGS} \
		> run.log 2>&1

test: alkaid_test compile_test_src
	@if [ ! -e ${BUILD_DIR}/test_compiled ] ; \
	then	\
		echo ;	\
		echo "****************************************" ;	\
		echo '    do "make compile_test_src" first';	\
		echo "****************************************" ;	\
		echo ;	\
	else	\
		if [ ! -z "$(TESTCASE)" ] ; then \
			TEST_PROGRAM_PATH=${BUILD_DIR}/test_compiled/$(TESTCASE); \
			make test SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} SIM_TOOL=${SIM_TOOL} TEST_PROGRAM=$$TEST_PROGRAM_PATH -C ${BUILD_DIR} ;	\
		else \
			make test SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR} ;	\
		fi; \
		if [ -e "${BUILD_DIR}/dump.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/dump.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi \
		fi; \
		if [ -e "${BUILD_DIR}/run.log" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${BUILD_DIR}/run.log & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${BUILD_DIR}/run.log & \
			else \
				echo "vim/gvim not found, skipping log view"; \
			fi \
		fi \
	fi

compile_test_src:
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} USE_OPEN_GNU_GCC=${USE_OPEN_GNU_GCC} ENABLE_ZBA=${ENABLE_ZBA} ENABLE_ZBB=${ENABLE_ZBB} ENABLE_ZBS=${ENABLE_ZBS} ENABLE_ZBC=${ENABLE_ZBC} ENABLE_C=${ENABLE_C} ENABLE_A=${ENABLE_A} ENABLE_MISALIGNED_DATA=${ENABLE_MISALIGNED_DATA} -j$(nproc) -C ${ISA_TEST_DIR}/test_src/
	@echo "Processing .verilog files for dual memory layout..."
	@if [ -d ${BUILD_DIR}/test_compiled ]; then \
		find ${BUILD_DIR}/test_compiled/ -maxdepth 1 -name "rv${XLEN}*.verilog" \
			! -name "*_ilm.verilog" ! -name "*_itcm.verilog" \
			! -name "*_dtcm.verilog" ! -name "*_extram.verilog" \
			! -name "*_ram.verilog" \
			-exec ${SIM_ROOT_DIR}/deps/tools/split_memory.sh {} --force \; ; \
	fi
	@echo "Memory splitting completed"

asm: alkaid
	@mkdir -p ${ASM_BUILD_DIR}
	@echo "Compiling assembly files from ${ASM_SRC_DIR}"
	@if [ ! -d ${ASM_SRC_DIR} ] ; \
	then \
		echo "Error: ${ASM_SRC_DIR} directory not found"; \
		exit 1; \
	fi
	make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} -C ${ASM_SRC_DIR}
	@echo "Assembly compilation completed"

run: alkaid
	@if [ -z "$(PROGRAM_NAME)" ] ; \
	then \
		echo "Error: Please specify a program with PROGRAM_NAME=<filename>"; \
		echo "Example: make run PROGRAM_NAME=test"; \
		exit 1; \
	fi
	
	@if [ ! -e "${ASM_BUILD_DIR}/$(PROGRAM_NAME).verilog" ] ; \
	then \
		echo "Error: Program files not found at ${ASM_BUILD_DIR}/$(PROGRAM_NAME)"; \
		echo "Please compile it first with 'make asm'"; \
		exit 1; \
	fi
	
	@echo "Running $(PROGRAM_NAME)"
	@make run SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=1 PROGRAM="${ASM_BUILD_DIR}/$(PROGRAM_NAME)" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
	
	@# 打开波形和日志文件
	@if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; \
	then \
		if command -v gtkwave > /dev/null 2>&1; then \
			gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
		else \
			echo "gtkwave not found, skipping waveform display"; \
		fi \
	fi
	
	@if [ -e "${ASM_BUILD_DIR}/$(PROGRAM_NAME).dump" ] ; \
	then \
		if command -v gvim > /dev/null 2>&1; then \
			gvim ${ASM_BUILD_DIR}/$(PROGRAM_NAME).dump & \
		elif command -v vim > /dev/null 2>&1; then \
			vim ${ASM_BUILD_DIR}/$(PROGRAM_NAME).dump & \
		else \
			echo "vim/gvim not found, skipping asm view"; \
		fi \
	fi

test_all: alkaid_test compile_test_src
	@if [ ! -e ${BUILD_DIR}/test_compiled ] ; then \
		echo -e "\n" ; \
		echo "****************************************" ; \
		echo '    do "make compile_test_src" first' ; \
		echo "****************************************" ; \
		echo -e "\n" ; \
	else \
		echo "清理之前的测试日志..." ; \
		rm -rf ${BUILD_DIR}/test_out ; \
		mkdir -p ${BUILD_DIR}/test_out ; \
		echo "TESTCASE值是: '$(TESTCASE)'" ; \
		TESTCASE_VALUE="$(TESTCASE)" ; \
		# 编译后重新定义各类测试集合 \
		UM_TESTS=$$(ls ${BUILD_DIR}/test_compiled/rv${XLEN}um-p*.dump 2>/dev/null | sed 's/\.dump$$//') ; \
		UA_TESTS=$$(if [ "$(ENABLE_A)" = "1" ]; then ls ${BUILD_DIR}/test_compiled/rv${XLEN}ua-p*.dump 2>/dev/null | sed 's/\.dump$$//'; fi) ; \
		UC_TESTS=$$(if [ "$(ENABLE_C)" = "1" ]; then ls ${BUILD_DIR}/test_compiled/rv${XLEN}uc-p*.dump 2>/dev/null | sed 's/\.dump$$//'; fi) ; \
		UI_TESTS=$$(ls ${BUILD_DIR}/test_compiled/rv${XLEN}ui-p*.dump 2>/dev/null | sed 's/\.dump$$//') ; \
		if [ "$(ENABLE_MISALIGNED_DATA)" != "1" ]; then \
			UI_TESTS=$$(printf '%s\n' $$UI_TESTS | grep -v '/rv${XLEN}ui-p-ma_data$$' || true) ; \
		fi ; \
		MI_TESTS=$$(ls ${BUILD_DIR}/test_compiled/rv${XLEN}mi-p*.dump 2>/dev/null | sed 's/\.dump$$//') ; \
		ZBA_TESTS=$$(if [ "$(ENABLE_ZBA)" = "1" ]; then ls ${BUILD_DIR}/test_compiled/rv${XLEN}uzba-p*.dump 2>/dev/null | sed 's/\.dump$$//'; fi) ; \
		ZBB_TESTS=$$(if [ "$(ENABLE_ZBB)" = "1" ]; then ls ${BUILD_DIR}/test_compiled/rv${XLEN}uzbb-p*.dump 2>/dev/null | sed 's/\.dump$$//'; fi) ; \
		ZBS_TESTS=$$(if [ "$(ENABLE_ZBS)" = "1" ]; then ls ${BUILD_DIR}/test_compiled/rv${XLEN}uzbs-p*.dump 2>/dev/null | sed 's/\.dump$$//'; fi) ; \
		ZBC_TESTS=$$(if [ "$(ENABLE_ZBC)" = "1" ]; then ls ${BUILD_DIR}/test_compiled/rv${XLEN}uzbc-p*.dump 2>/dev/null | sed 's/\.dump$$//'; fi) ; \
		UZ_TESTS="$$ZBA_TESTS $$ZBB_TESTS $$ZBS_TESTS $$ZBC_TESTS" ; \
		SELF_TESTS="$$UM_TESTS $$UA_TESTS $$UC_TESTS $$UI_TESTS $$MI_TESTS $$UZ_TESTS" ; \
		if [ -n "$$TESTCASE_VALUE" ] ; then \
			TESTS_TO_RUN="" ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "um" > /dev/null; then \
				echo "包含um测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$UM_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "ua" > /dev/null; then \
				echo "包含ua测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$UA_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "uc" > /dev/null; then \
				echo "包含uc测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$UC_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "ui" > /dev/null; then \
				echo "包含ui测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$UI_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "mi" > /dev/null; then \
				echo "包含mi测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$MI_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "uz" > /dev/null; then \
				echo "包含uz测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$UZ_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "zba" > /dev/null; then \
				echo "包含zba测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$ZBA_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "zbb" > /dev/null; then \
				echo "包含zbb测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$ZBB_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "zbs" > /dev/null; then \
				echo "包含zbs测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$ZBS_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "zbc" > /dev/null; then \
				echo "包含zbc测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$ZBC_TESTS" ; \
			fi ; \
			echo "Running selected test categories: $$TESTCASE_VALUE" ; \
			echo "测试集合: $$TESTS_TO_RUN" ; \
			for tst in $$TESTS_TO_RUN; do \
				make test DUMPWAVE=0 SIM_ROOT_DIR=${SIM_ROOT_DIR} TEST_PROGRAM=$$tst SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR} ; \
			done ; \
		else \
			echo "运行所有测试" ; \
			for tst in $$SELF_TESTS; do \
				make test DUMPWAVE=0 SIM_ROOT_DIR=${SIM_ROOT_DIR} TEST_PROGRAM=$$tst SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR} ; \
			done ; \
		fi ; \
		rm -rf ${BUILD_DIR}/regress.res ; \
		find ${BUILD_DIR}/test_out/ -name "rv${XLEN}*.log" -exec ${SIM_ROOT_DIR}/deps/tools/find_test_fail.sh {} \; ; \
	fi

debug_env:
	@rm -f ${BUILD_DIR}/Makefile
	@ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile
	
debug_sim: debug_env
	@mkdir -p ${BUILD_DIR}/${CORE}_tb/
	@rm -rf ${BUILD_DIR}/${CORE}_tb/tb ${BUILD_DIR}/${CORE}_tb/tb_verilator
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb/ ${BUILD_DIR}/${CORE}_tb/tb
	@cp -rf ${HARDWARE_SRC_DIR}/${CORE}/tb_verilator ${BUILD_DIR}/${CORE}_tb/tb_verilator
	make debug_sim SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM=${DUMMY_TEST_PROGRAM} SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}

debug_openocd: 
	make debug_openocd SIM_ROOT_DIR=${SIM_ROOT_DIR} -C ${BUILD_DIR}

debug_gdb: 
	@mkdir -p ${BUILD_DIR}
	@rm -f ${BUILD_DIR}/Makefile
	@ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile
	make debug_gdb SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM=${PROGRAM} SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}

clean:
	@rm -rf build
	@rm -rf "${RT_THREAD_ROOT}/bsp/build"
	@echo "Clean done."

# Elaborate the native RTL directly with Verilator and summarize hierarchy,
# combinational depth, fanout and register boundaries.  Unlike the Ydrasil
# reference flow this source generator does not need Bender, so it works from
# a fresh Alkaid checkout as well as from CI.
rtl-structure-flist:
	@mkdir -p ${RTL_STRUCTURE_DIR}
	@${PYTHON} ${SIM_ROOT_DIR}/deps/tools/prepare_rtl_structure_sources.py \
		--repo-root ${SIM_ROOT_DIR} --out ${RTL_STRUCTURE_FLIST} --metadata ${RTL_STRUCTURE_METADATA}

rtl-xml: rtl-structure-flist
	@mkdir -p ${RTL_STRUCTURE_TREE_DIR}
	@echo "[RTL] Verilator elaboration tree: top=${RTL_STRUCTURE_TOP}"
	@set +e; ${VERILATOR} --lint-only --timing --sv --dump-tree-json --report-unoptflat \
		-Wno-fatal --error-limit 50 --top-module ${RTL_STRUCTURE_TOP} \
		-f ${RTL_STRUCTURE_FLIST} --Mdir ${RTL_STRUCTURE_TREE_DIR} \
		>${RTL_STRUCTURE_DIR}/verilator-tree.log 2>&1; rc=$$?; \
		if [ "$$rc" -ne 0 ]; then cat ${RTL_STRUCTURE_DIR}/verilator-tree.log >&2; exit $$rc; fi; \
		# The final Verilator tree is fully inlined and loses MODULE/CELL/ALWAYS boundaries. \
		# Prefer the last pre-inline DFG tree so the structural analyzer retains hierarchy. \
		final=$$(find ${RTL_STRUCTURE_TREE_DIR} -type f -name '*_033_dfg-optimize.tree.json' -print -quit); \
		if [ -z "$$final" ]; then final=$$(find ${RTL_STRUCTURE_TREE_DIR} -type f -name '*_030_dfg-optimize.tree.json' -print -quit); fi; \
		if [ -z "$$final" ]; then final=$$(find ${RTL_STRUCTURE_TREE_DIR} -type f -name '*_029_dfg-extract.tree.json' -print -quit); fi; \
		if [ -z "$$final" ]; then final=$$(find ${RTL_STRUCTURE_TREE_DIR} -type f -name '*_990_final.tree.json' -print -quit); fi; \
		if [ -z "$$final" ]; then cat ${RTL_STRUCTURE_DIR}/verilator-tree.log >&2; exit $$rc; fi; \
		cp "$$final" ${RTL_STRUCTURE_TREE_JSON}; \
		echo "[RTL] tree JSON: ${RTL_STRUCTURE_TREE_JSON}"

rtl-structure: rtl-xml
	@${PYTHON} ${SIM_ROOT_DIR}/deps/tools/analyze_rtl_structure.py \
		--input ${RTL_STRUCTURE_TREE_JSON} --output ${RTL_STRUCTURE_REPORT} \
		--top ${RTL_STRUCTURE_TOP} --tree-meta ${RTL_STRUCTURE_TREE_META} \
		--timing-paths-top ${RTL_STRUCTURE_TIMING_PATHS_TOP} \
		--timing-paths-dedup ${RTL_STRUCTURE_TIMING_PATHS_DEDUP} \
		--timing-paths-markdown ${RTL_STRUCTURE_TIMING_PATHS_MD} \
		--target-period-ns ${RTL_STRUCTURE_TARGET_PERIOD_NS}

c_src:
	@mkdir -p ${BUILD_DIR}/bsp_tmp
	@if [ ! -h ${BUILD_DIR}/bsp_tmp/Makefile ]; then \
		ln -sf ${SIM_ROOT_DIR}/deps/software-level/bsp/bsp.mk ${BUILD_DIR}/bsp_tmp/Makefile; \
	fi
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp C_SRC_DIR=${C_SRC_DIR} BUILD_DIR=${BUILD_DIR}/bsp_tmp -C ${BUILD_DIR}/bsp_tmp

run_csrc: c_src sim_csrc

coremark: alkaid_no_timeout
	@rm -rf ${BUILD_DIR}/coremark_tmp
	@mkdir -p ${BUILD_DIR}/coremark_tmp
	@cp -f ${SIM_ROOT_DIR}/deps/software-level/bsp/bsp.mk ${BUILD_DIR}/coremark_tmp/Makefile
	@ln -sf ${SIM_ROOT_DIR}/deps/software-level/test/coremark/coremark.mk ${BUILD_DIR}/coremark_tmp/coremark.mk
	@echo '' >> ${BUILD_DIR}/coremark_tmp/Makefile
	@echo 'include coremark.mk' >> ${BUILD_DIR}/coremark_tmp/Makefile
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp C_SRC_DIR=${SIM_ROOT_DIR}/deps/software-level/test/coremark BUILD_DIR=${BUILD_DIR}/coremark_tmp -C ${BUILD_DIR}/coremark_tmp
	@echo "Splitting coremark.verilog for ITCM/DTCM..."
	@if [ -e ${BUILD_DIR}/coremark_tmp/main.verilog ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh ${BUILD_DIR}/coremark_tmp/main.verilog --force; \
		echo "Memory splitting completed"; \
	else \
		echo "coremark.verilog not found, skip memory split"; \
	fi
	@echo "------ Running coremark simulation ------"
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/coremark_tmp/main_itcm.verilog ] ; then \
		echo "Error: ITCM file not found, please check coremark build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/coremark_tmp/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/coremark_tmp/main_dtcm.verilog"
		COREMARK_START_PC=$$(${OBJDUMP} -d ${BUILD_DIR}/coremark_tmp/test | awk '/^[[:xdigit:]]+ <main>:/ {in_main=1} in_main && /<start_time>/ {addr=$$1; sub(/:/, "", addr); print addr; exit}'); \
		COREMARK_STOP_PC=$$(${OBJDUMP} -d ${BUILD_DIR}/coremark_tmp/test | awk '/^[[:xdigit:]]+ <main>:/ {in_main=1} in_main && /<stop_time>/ {addr=$$1; sub(/:/, "", addr); print addr; exit}'); \
	COREMARK_PLUSARGS=""; \
	if [ -n "$$COREMARK_START_PC" ] && [ -n "$$COREMARK_STOP_PC" ]; then \
		COREMARK_PLUSARGS="+coremark_start_pc=$$COREMARK_START_PC +coremark_stop_pc=$$COREMARK_STOP_PC"; \
		echo "CoreMark timed probe PCs: start=$$COREMARK_START_PC stop=$$COREMARK_STOP_PC"; \
	elif [ "${BRANCH_STATS}" = "1" ] || [ "${BRANCH_DBG}" = "1" ]; then \
		echo "Error: failed to find CoreMark timed probe PCs"; \
		exit 1; \
	fi; \
	if [ "${BRANCH_STATS}" = "1" ]; then \
		COREMARK_PLUSARGS="$$COREMARK_PLUSARGS +branch_stats_live"; \
	fi; \
	if [ "${BRANCH_DBG}" = "1" ]; then \
		COREMARK_PLUSARGS="$$COREMARK_PLUSARGS +branch_dbg"; \
	fi; \
	make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/coremark_tmp/main" SIM_TOOL=${SIM_TOOL} PC_WRITE_TOHOST=${PC_WRITE_TOHOST} TEST_PLUSARGS="$$COREMARK_PLUSARGS ${TEST_PLUSARGS}" compile run -C ${BUILD_DIR}
	@if [ "${SIM_DEBUG}" = "1" ]; then \
		if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi \
		fi; \
		if [ -e "${BUILD_DIR}/coremark_tmp/main.dump" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${BUILD_DIR}/coremark_tmp/main.dump & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${BUILD_DIR}/coremark_tmp/main.dump & \
			else \
				echo "vim/gvim not found, skipping dump view"; \
			fi \
		fi; \
	fi

dhrystone: alkaid_no_timeout
	@mkdir -p ${BUILD_DIR}/dhrystone_tmp
	@cp -f ${SIM_ROOT_DIR}/deps/software-level/bsp/bsp.mk ${BUILD_DIR}/dhrystone_tmp/Makefile
	@ln -sf ${SIM_ROOT_DIR}/deps/software-level/test/dhrystone/dhrystone.mk ${BUILD_DIR}/dhrystone_tmp/dhrystone.mk
	@echo '' >> ${BUILD_DIR}/dhrystone_tmp/Makefile
	@echo 'include dhrystone.mk' >> ${BUILD_DIR}/dhrystone_tmp/Makefile
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp C_SRC_DIR=${SIM_ROOT_DIR}/deps/software-level/test/dhrystone BUILD_DIR=${BUILD_DIR}/dhrystone_tmp DHRY_ITERS=${DHRY_ITERS} -C ${BUILD_DIR}/dhrystone_tmp
	@echo "------ Running dhrystone simulation ------"
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/dhrystone_tmp/main_itcm.verilog ] ; then \
		echo "Error: ITCM file not found, please check dhrystone build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/dhrystone_tmp/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/dhrystone_tmp/main_dtcm.verilog"
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/dhrystone_tmp/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
	@if [ "${SIM_DEBUG}" = "1" ]; then \
		if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi \
		fi; \
		if [ -e "${BUILD_DIR}/dhrystone_tmp/main.dump" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${BUILD_DIR}/dhrystone_tmp/main.dump & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${BUILD_DIR}/dhrystone_tmp/main.dump & \
			else \
				echo "vim/gvim not found, skipping dump view"; \
			fi \
		fi; \
	fi

sim_csrc: alkaid_no_timeout
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/bsp_tmp/main_itcm.verilog ] ; \
	then \
		echo "Error: ITCM file not found, please check c_src build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/bsp_tmp/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/bsp_tmp/main_dtcm.verilog"
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/bsp_tmp/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
	@if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
		if command -v gtkwave > /dev/null 2>&1; then \
			gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
		else \
			echo "gtkwave not found, skipping waveform display"; \
		fi \
	fi
	@if [ -e "${BUILD_DIR}/bsp_tmp/main.dump" ] ; then \
		if command -v gvim > /dev/null 2>&1; then \
			gvim ${BUILD_DIR}/bsp_tmp/main.dump & \
		elif command -v vim > /dev/null 2>&1; then \
			vim ${BUILD_DIR}/bsp_tmp/main.dump & \
		else \
			echo "vim/gvim not found, skipping dump view"; \
		fi \
	fi

build_rt_thread: alkaid_no_timeout
	@mkdir -p ${BUILD_DIR}/rt_thread_tmp
	@cp -f ${SIM_ROOT_DIR}/deps/software-level/rt-thread/rt_thread.mk ${BUILD_DIR}/rt_thread_tmp/Makefile
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp RT_THREAD_ROOT=${SIM_ROOT_DIR}/deps/software-level/rt-thread BUILD_DIR=${BUILD_DIR}/rt_thread_tmp RT_THREAD_ROOT=${RT_THREAD_ROOT} -C ${BUILD_DIR}/rt_thread_tmp

sim_rt_thread: build_rt_thread
	@echo "Splitting rt_thread.verilog for ITCM/DTCM..."
	@if [ -e ${BUILD_DIR}/rt_thread_tmp/main.verilog ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh ${BUILD_DIR}/rt_thread_tmp/main.verilog --force; \
		echo "Memory splitting completed"; \
	else \
		echo "rt_thread.verilog not found, skip memory split"; \
	fi
	@echo "------ Running rt_thread simulation ------"
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/rt_thread_tmp/main_itcm.verilog ] ; then \
		echo "Error: ITCM file not found, please check rt_thread build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/rt_thread_tmp/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/rt_thread_tmp/main_dtcm.verilog"
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/rt_thread_tmp/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
	@if [ "${SIM_DEBUG}" = "1" ]; then \
		if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi \
		fi; \
		if [ -e "${BUILD_DIR}/rt_thread_tmp/main.dump" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${BUILD_DIR}/rt_thread_tmp/main.dump & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${BUILD_DIR}/rt_thread_tmp/main.dump & \
			else \
				echo "vim/gvim not found, skipping dump view"; \
			fi \
		fi; \
	fi

rt_thread: sim_rt_thread

menuconfig:
	@if [ -z "$(RT_THREAD_ROOT)" ]; then \
		echo "请先设置RT_THREAD_ROOT环境变量"; \
		exit 1; \
	fi
	@echo "RT_THREAD_ROOT: $(RT_THREAD_ROOT)"
	@export SIM_ROOT_DIR=$(SIM_ROOT_DIR) && cd $(RT_THREAD_ROOT)/bsp && source $(abspath ${SIM_ROOT_DIR}/deps/tools/env_tools/env.sh) && menuconfig

pkgs_update:
	@if [ -z "$(RT_THREAD_ROOT)" ]; then \
		echo "请先设置RT_THREAD_ROOT环境变量"; \
		exit 1; \
	fi
	@echo "RT_THREAD_ROOT: $(RT_THREAD_ROOT)"
	@export SIM_ROOT_DIR=$(SIM_ROOT_DIR) && cd $(RT_THREAD_ROOT)/bsp && source $(abspath ${SIM_ROOT_DIR}/deps/tools/env_tools/env.sh) && pkgs --update

rt_thread_nano: alkaid_no_timeout
	@rm -rf ${BUILD_DIR}/rt_thread_nano_tmp
	@mkdir -p ${BUILD_DIR}/rt_thread_nano_tmp
	@cp -f ${SIM_ROOT_DIR}/deps/software-level/rt-thread-nano/rtthread_nano.mk ${BUILD_DIR}/rt_thread_nano_tmp/Makefile
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp RT_THREAD_NANO_ROOT=${SIM_ROOT_DIR}/deps/software-level/rt-thread-nano BUILD_DIR=${BUILD_DIR}/rt_thread_nano_tmp RT_THREAD_NANO_ROOT=${SIM_ROOT_DIR}/deps/software-level/rt-thread-nano -C ${BUILD_DIR}/rt_thread_nano_tmp
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/rt_thread_nano_tmp/main_itcm.verilog ] ; \
	then \
		echo "Error: ITCM file not found, please check rt_thread_nano build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/rt_thread_nano_tmp/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/rt_thread_nano_tmp/main_dtcm.verilog"
	@RTT_COREMARK_PLUSARGS="${TEST_PLUSARGS}"; \
	if [ "${BRANCH_STATS}" = "1" ] || [ "${BRANCH_DBG}" = "1" ]; then \
		RTT_COREMARK_START_PC=$$(awk '/^[[:xdigit:]]+ <core_mark>:/ {in_core=1} in_core && /<start_time>/ {addr=$$1; sub(/:/, "", addr); print addr; exit}' ${BUILD_DIR}/rt_thread_nano_tmp/main.dump); \
		RTT_COREMARK_STOP_PC=$$(awk '/^[[:xdigit:]]+ <core_mark>:/ {in_core=1} in_core && /<stop_time>/ {addr=$$1; sub(/:/, "", addr); print addr; exit}' ${BUILD_DIR}/rt_thread_nano_tmp/main.dump); \
		if [ -z "$$RTT_COREMARK_START_PC" ] || [ -z "$$RTT_COREMARK_STOP_PC" ]; then \
			echo "Error: failed to find RT-Thread Nano CoreMark timed probe PCs"; \
			exit 1; \
		fi; \
		RTT_COREMARK_PLUSARGS="+coremark_start_pc=$$RTT_COREMARK_START_PC +coremark_stop_pc=$$RTT_COREMARK_STOP_PC $$RTT_COREMARK_PLUSARGS"; \
		echo "RT-Thread Nano CoreMark timed probe PCs: start=$$RTT_COREMARK_START_PC stop=$$RTT_COREMARK_STOP_PC"; \
	fi; \
	if [ "${BRANCH_STATS}" = "1" ]; then \
		RTT_COREMARK_PLUSARGS="$$RTT_COREMARK_PLUSARGS +branch_stats_live"; \
	fi; \
	if [ "${BRANCH_DBG}" = "1" ]; then \
		RTT_COREMARK_PLUSARGS="$$RTT_COREMARK_PLUSARGS +branch_dbg"; \
	fi; \
	make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/rt_thread_nano_tmp/main" SIM_TOOL=${SIM_TOOL} TEST_PLUSARGS="$$RTT_COREMARK_PLUSARGS" -C ${BUILD_DIR}

.PHONY: compile install clean all alkaid test test_all compile_test_src debug_gdb debug_openocd debug_sim asm run c_src run_csrc sim_csrc coremark dhrystone alkaid_no_timeout rt_thread build_rt_thread sim_rt_thread menuconfig pkgs_update riscv_dv_verilator_compile riscv_dv_verilator_run rtl-structure-flist rtl-xml rtl-structure
