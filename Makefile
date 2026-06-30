SIM_ROOT_DIR     := ${PWD}
include $(SIM_ROOT_DIR)/make.conf

DUMMY_TEST_PROGRAM     := ${BUILD_DIR}/dummy_test/dummy_test
CORE_NAME = $(shell echo $(CORE) | tr a-z A-Z)
core_name = $(shell echo $(CORE) | tr A-Z a-z)

# 定义各类测试集合
UM_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}um-p*.dump))
UI_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}ui-p*.dump))
MI_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}mi-p*.dump))
UC_TESTS := $(if $(filter 1,$(ENABLE_C)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uc-p*.dump)),)
UA_TESTS := $(if $(filter 1,$(ENABLE_A)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}ua-p*.dump)),)
UZ_TESTS := $(if $(filter 1,$(ENABLE_ZBA)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzba-p*.dump)),) $(if $(filter 1,$(ENABLE_ZBB)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzbb-p*.dump)),) $(if $(filter 1,$(ENABLE_ZBS)),$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uzbs-p*.dump)),)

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
VIVADO_CMD ?= /home/yusen/opt/Xilinx/Vivado/2024.2/bin/vivado
VIVADO_SYN_DIRECTIVE ?=
VIVADO_SYN_RESOURCE_SHARING ?=
VIVADO_SYN_NO_LC ?=
VIVADO_MAX_THREADS ?= 2
VIVADO_OPT_DIRECTIVE ?= ExploreArea
VIVADO_PLACE_DIRECTIVE ?= ExtraTimingOpt
VIVADO_PHYS_OPT_DIRECTIVE ?= AggressiveExplore
VIVADO_ROUTE_DIRECTIVE ?= Explore
VIVADO_POST_ROUTE_PHYS_OPT_DIRECTIVE ?= AggressiveExplore
BPU_LEGACY_RTL_DEFINES := BPU_BHT_ENTRIES=${BPU_BHT_ENTRIES} ENABLE_BPU_LOOP_PRED=${ENABLE_BPU_LOOP_PRED} BPU_LOOP_ENTRIES=${BPU_LOOP_ENTRIES} BPU_LOOP_TAG_WIDTH=${BPU_LOOP_TAG_WIDTH} BPU_LOOP_COUNT_WIDTH=${BPU_LOOP_COUNT_WIDTH} ENABLE_BPU_CORR_PRED=${ENABLE_BPU_CORR_PRED} BPU_CORR_HISTORY_ENTRIES=${BPU_CORR_HISTORY_ENTRIES} BPU_CORR_HISTORY_BITS=${BPU_CORR_HISTORY_BITS} BPU_CORR_PHT_ENTRIES=${BPU_CORR_PHT_ENTRIES} BPU_JALR_ENTRIES=${BPU_JALR_ENTRIES} BPU_RAS_DEPTH=${BPU_RAS_DEPTH}
BPU_ENH_RTL_DEFINES := ENABLE_BPU_ENHANCED=${ENABLE_BPU_ENHANCED} ENABLE_BPU_TAGE=${ENABLE_BPU_TAGE} BPU_BTB_SETS=${BPU_BTB_SETS} BPU_GSHARE_ENTRIES=${BPU_GSHARE_ENTRIES} BPU_GHR_BITS=${BPU_GHR_BITS} BPU_ENH_RAS_DEPTH=${BPU_ENH_RAS_DEPTH} BPU_TAGE_TABLES=${BPU_TAGE_TABLES} BPU_TAGE_ENTRIES=${BPU_TAGE_ENTRIES} BPU_TAGE_TAG_WIDTH=${BPU_TAGE_TAG_WIDTH} BPU_TAGE_HIST0=${BPU_TAGE_HIST0} BPU_TAGE_HIST1=${BPU_TAGE_HIST1} BPU_TAGE_HIST2=${BPU_TAGE_HIST2} BPU_TAGE_HIST3=${BPU_TAGE_HIST3}
BPU_RTL_DEFINES := ${BPU_LEGACY_RTL_DEFINES} ${BPU_ENH_RTL_DEFINES}
MEM_INIT_RTL_DEFINES := INIT_ITCM=${INIT_ITCM} INIT_DTCM=${INIT_DTCM}
PERIP_RTL_DEFINES := ENABLE_PERIP_TIMER=${ENABLE_PERIP_TIMER} ENABLE_PERIP_SPI=${ENABLE_PERIP_SPI} ENABLE_PERIP_I2C0=${ENABLE_PERIP_I2C0} ENABLE_PERIP_I2C1=${ENABLE_PERIP_I2C1} ENABLE_PERIP_UART0=${ENABLE_PERIP_UART0} ENABLE_PERIP_UART1=${ENABLE_PERIP_UART1} ENABLE_PERIP_GPIO0=${ENABLE_PERIP_GPIO0} ENABLE_PERIP_GPIO1=${ENABLE_PERIP_GPIO1}
VIVADO_MEM_INIT_ENV := VIVADO_ITCM_INIT_FILE="${ITCM_INIT_FILE}" VIVADO_DTCM_INIT_FILE="${DTCM_INIT_FILE}"
VIVADO_VERILOG_DEFINE ?= XLEN=${XLEN} ENABLE_ZBA=${ENABLE_ZBA} ENABLE_ZBB=${ENABLE_ZBB} ENABLE_ZBS=${ENABLE_ZBS} ENABLE_C=${ENABLE_C} ENABLE_A=${ENABLE_A} ENABLE_MISALIGNED_DATA=${ENABLE_MISALIGNED_DATA} ENABLE_LSU_HOT_CACHE=${ENABLE_LSU_HOT_CACHE} LSU_HOT_CACHE_DEPTH=${LSU_HOT_CACHE_DEPTH} LSU_HOT_CACHE_WAYS=${LSU_HOT_CACHE_WAYS} ${MEM_INIT_RTL_DEFINES} ${BPU_RTL_DEFINES} ${PERIP_RTL_DEFINES} ${EXT_RTL_DEFINE_RV64} ${EXT_RTL_DEFINE_ZBA} ${EXT_RTL_DEFINE_ZBB} ${EXT_RTL_DEFINE_ZBS} ${EXT_RTL_DEFINE_C} ${EXT_RTL_DEFINE_A} ${EXT_RTL_DEFINE_MISALIGNED_DATA}
ALIOTH_SOC_DIR ?= /home/etc/FPGA/jichuangsai/alioth_soc
ALIOTH_SOC_XPR ?= ${ALIOTH_SOC_DIR}/rv_test.xpr
ALIOTH_IP_REPO_DIR ?= /home/etc/FPGA/jichuangsai/ip_soc
ALIOTH_IP_SRC_DIR ?= ${ALIOTH_IP_REPO_DIR}/src
ALIOTH_RTL_SRC_DIR ?= ${HARDWARE_SRC_DIR}/${CORE}/rtl
ALIOTH_SOC_SYNTH_RUN_DIR ?= ${ALIOTH_SOC_DIR}/rv_test.runs/synth_1
ALIOTH_SOC_IMPL_RUN_DIR ?= ${ALIOTH_SOC_DIR}/rv_test.runs/impl_1
ALIOTH_SOC_IP_SYNTH_RUN_DIR ?= ${ALIOTH_SOC_DIR}/rv_test.runs/alioth_soc_t1_alioth_soc_0_0_synth_1
ALIOTH_SOC_SYNTH_DCP ?= ${ALIOTH_SOC_SYNTH_RUN_DIR}/alioth_soc_t1_wrapper.dcp
ALIOTH_SOC_IP_SYNTH_DCP ?= ${ALIOTH_SOC_IP_SYNTH_RUN_DIR}/alioth_soc_t1_alioth_soc_0_0.dcp
ALIOTH_SOC_SYNTH_UTIL_RPT ?= ${ALIOTH_SOC_SYNTH_RUN_DIR}/alioth_soc_t1_wrapper_utilization_synth.rpt
ALIOTH_SOC_IMPL_TIMING_RPT ?= ${ALIOTH_SOC_IMPL_RUN_DIR}/alioth_soc_t1_wrapper_timing_summary_postroute_physopted.rpt
ALIOTH_SOC_IMPL_ROUTED_DCP ?= ${ALIOTH_SOC_IMPL_RUN_DIR}/alioth_soc_t1_wrapper_postroute_physopt.dcp
ALIOTH_SOC_OOC_REPORT_DIR ?= ${BUILD_DIR}/alioth_ooc_reports/current_constrained
ALIOTH_SOC_IMPL_REPORT_DIR ?= ${BUILD_DIR}/alioth_impl_reports/current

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
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} USE_OPEN_GNU_GCC=${USE_OPEN_GNU_GCC} RV32_ENABLE_ZBA=${RV32_ENABLE_ZBA} RV32_ENABLE_ZBB=${RV32_ENABLE_ZBB} RV32_ENABLE_ZBS=${RV32_ENABLE_ZBS} RV32_ENABLE_C=${RV32_ENABLE_C} RV32_ENABLE_A=${RV32_ENABLE_A} RV64_ENABLE_ZBA=${RV64_ENABLE_ZBA} RV64_ENABLE_ZBB=${RV64_ENABLE_ZBB} RV64_ENABLE_ZBS=${RV64_ENABLE_ZBS} RV64_ENABLE_C=${RV64_ENABLE_C} RV64_ENABLE_A=${RV64_ENABLE_A} ENABLE_ZBA=${ENABLE_ZBA} ENABLE_ZBB=${ENABLE_ZBB} ENABLE_ZBS=${ENABLE_ZBS} ENABLE_C=${ENABLE_C} ENABLE_A=${ENABLE_A} ENABLE_MISALIGNED_DATA=${ENABLE_MISALIGNED_DATA} -j$(nproc) -C ${ISA_TEST_DIR}/test_src/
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
		UZ_TESTS="$$ZBA_TESTS $$ZBB_TESTS $$ZBS_TESTS" ; \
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

vivado_alioth_soc_sync_rtl:
	@test -d ${ALIOTH_RTL_SRC_DIR}
	@test -d ${ALIOTH_IP_SRC_DIR}
	@echo "Syncing repo RTL from ${ALIOTH_RTL_SRC_DIR} to ${ALIOTH_IP_SRC_DIR}"
	@find ${ALIOTH_RTL_SRC_DIR} -type f \( -name '*.sv' -o -name '*.svh' -o -name '*.v' \) -exec cp -f {} ${ALIOTH_IP_SRC_DIR}/ \;
	@cd ${ALIOTH_RTL_SRC_DIR}/perips && find . -type f \( -name '*.sv' -o -name '*.svh' -o -name '*.v' \) -exec cp -f --parents {} ${ALIOTH_IP_SRC_DIR}/ \;

vivado_alioth_soc_sync_ip: vivado_alioth_soc_sync_rtl
	@test -f ${ALIOTH_SOC_XPR}
	@echo "Refreshing alioth_soc IP metadata and generated ipshared RTL"
	@HOME=/tmp VIVADO_VERILOG_DEFINE="${VIVADO_VERILOG_DEFINE}" ${VIVADO_MEM_INIT_ENV} VIVADO_SYN_DIRECTIVE=${VIVADO_SYN_DIRECTIVE} ${VIVADO_CMD} -mode batch -source ${SIM_ROOT_DIR}/deps/tools/vivado_alioth_soc_sync_ip.tcl -tclargs ${ALIOTH_SOC_XPR} ${ALIOTH_IP_SRC_DIR} -nojournal -nolog

vivado_alioth_soc_ip_synth: vivado_alioth_soc_sync_ip
	@echo "Launching real alioth_soc core OOC IP synthesis run"
	@HOME=/tmp VIVADO_VERILOG_DEFINE="${VIVADO_VERILOG_DEFINE}" ${VIVADO_MEM_INIT_ENV} VIVADO_SYN_DIRECTIVE=${VIVADO_SYN_DIRECTIVE} VIVADO_SYN_RESOURCE_SHARING=${VIVADO_SYN_RESOURCE_SHARING} VIVADO_SYN_NO_LC=${VIVADO_SYN_NO_LC} ${VIVADO_CMD} -mode batch -source ${SIM_ROOT_DIR}/deps/tools/vivado_alioth_soc_launch_run.tcl -tclargs ${ALIOTH_SOC_XPR} alioth_soc_t1_alioth_soc_0_0_synth_1 "" ${VIVADO_MAX_THREADS} -nojournal -nolog
	@if [ -f ${ALIOTH_SOC_IP_SYNTH_DCP} ]; then \
		echo "OOC IP synthesis DCP: ${ALIOTH_SOC_IP_SYNTH_DCP}"; \
	elif [ -f ${ALIOTH_SOC_SYNTH_DCP} ]; then \
		echo "OOC IP run unavailable; wrapper synthesis materialized: ${ALIOTH_SOC_SYNTH_DCP}"; \
	else \
		echo "ERROR: neither OOC IP nor wrapper synthesis DCP was generated"; \
		exit 1; \
	fi

vivado_alioth_soc_synth: vivado_alioth_soc_ip_synth
	@echo "Launching alioth_soc wrapper synthesis run"
	@HOME=/tmp VIVADO_VERILOG_DEFINE="${VIVADO_VERILOG_DEFINE}" ${VIVADO_MEM_INIT_ENV} VIVADO_SYN_DIRECTIVE=${VIVADO_SYN_DIRECTIVE} VIVADO_SYN_RESOURCE_SHARING=${VIVADO_SYN_RESOURCE_SHARING} VIVADO_SYN_NO_LC=${VIVADO_SYN_NO_LC} ${VIVADO_CMD} -mode batch -source ${SIM_ROOT_DIR}/deps/tools/vivado_alioth_soc_launch_run.tcl -tclargs ${ALIOTH_SOC_XPR} synth_1 "" ${VIVADO_MAX_THREADS} -nojournal -nolog
	@test -f ${ALIOTH_SOC_SYNTH_DCP}
	@echo "Synthesis DCP: ${ALIOTH_SOC_SYNTH_DCP}"
	@echo "Synthesis utilization report: ${ALIOTH_SOC_SYNTH_UTIL_RPT}"
	@if [ -f ${ALIOTH_SOC_IP_SYNTH_DCP} ]; then \
		mkdir -p ${ALIOTH_SOC_OOC_REPORT_DIR}; \
		HOME=/tmp ${VIVADO_CMD} -mode batch -nojournal -nolog -source ${SIM_ROOT_DIR}/deps/tools/vivado_alioth_soc_ooc_report_constrained.tcl -tclargs ${ALIOTH_SOC_IP_SYNTH_DCP} ${ALIOTH_SOC_OOC_REPORT_DIR} 10.000; \
		echo "OOC timing paths: ${ALIOTH_SOC_OOC_REPORT_DIR}/timing_paths_max_2000_ooc_synth_10ns.rpt"; \
		echo "OOC dedup timing paths: ${ALIOTH_SOC_OOC_REPORT_DIR}/timing_paths_max_2000_ooc_synth_10ns_dedup.rpt"; \
	else \
		echo "Skipping OOC timing path report; OOC IP DCP not found: ${ALIOTH_SOC_IP_SYNTH_DCP}"; \
	fi

vivado_alioth_soc_impl: vivado_alioth_soc_synth
	@test -f ${ALIOTH_SOC_SYNTH_DCP}
	@echo "Running real alioth_soc Vivado implementation run"
	@HOME=/tmp VIVADO_VERILOG_DEFINE="${VIVADO_VERILOG_DEFINE}" ${VIVADO_MEM_INIT_ENV} VIVADO_OPT_DIRECTIVE=${VIVADO_OPT_DIRECTIVE} VIVADO_PLACE_DIRECTIVE=${VIVADO_PLACE_DIRECTIVE} VIVADO_PHYS_OPT_DIRECTIVE=${VIVADO_PHYS_OPT_DIRECTIVE} VIVADO_ROUTE_DIRECTIVE=${VIVADO_ROUTE_DIRECTIVE} VIVADO_POST_ROUTE_PHYS_OPT_DIRECTIVE=${VIVADO_POST_ROUTE_PHYS_OPT_DIRECTIVE} ${VIVADO_CMD} -mode batch -source ${SIM_ROOT_DIR}/deps/tools/vivado_alioth_soc_launch_run.tcl -tclargs ${ALIOTH_SOC_XPR} impl_1 "" ${VIVADO_MAX_THREADS} -nojournal -nolog
	@test -f ${ALIOTH_SOC_IMPL_ROUTED_DCP}
	@test -f ${ALIOTH_SOC_IMPL_TIMING_RPT}
	@echo "Post-route physopt DCP: ${ALIOTH_SOC_IMPL_ROUTED_DCP}"
	@echo "Post-route physopt timing report: ${ALIOTH_SOC_IMPL_TIMING_RPT}"
	@mkdir -p ${ALIOTH_SOC_IMPL_REPORT_DIR}
	@HOME=/tmp ${VIVADO_CMD} -mode batch -nojournal -nolog -source ${SIM_ROOT_DIR}/deps/tools/vivado_report_dcp_timing_util.tcl -tclargs ${ALIOTH_SOC_IMPL_ROUTED_DCP} ${ALIOTH_SOC_IMPL_REPORT_DIR} 10.000
	@echo "Post-route full timing paths: ${ALIOTH_SOC_IMPL_REPORT_DIR}/timing_paths_max_2000.rpt"
	@echo "Post-route dedup timing paths: ${ALIOTH_SOC_IMPL_REPORT_DIR}/timing_paths_max_2000_dedup.rpt"

vivado_alioth_soc: vivado_alioth_soc_impl
	@echo "Real alioth_soc synth+impl flow completed."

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
	fi; \
	make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/coremark_tmp/main" SIM_TOOL=${SIM_TOOL} TEST_PLUSARGS="$$COREMARK_PLUSARGS" -C ${BUILD_DIR}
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
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/rt_thread_nano_tmp/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}

.PHONY: compile install clean all alkaid test test_all compile_test_src debug_gdb debug_openocd debug_sim asm run c_src run_csrc sim_csrc coremark dhrystone alkaid_no_timeout rt_thread build_rt_thread sim_rt_thread menuconfig pkgs_update vivado_alioth_soc_sync_rtl vivado_alioth_soc_sync_ip vivado_alioth_soc_ip_synth vivado_alioth_soc_synth vivado_alioth_soc_impl vivado_alioth_soc
