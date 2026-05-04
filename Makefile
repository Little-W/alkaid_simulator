SIM_ROOT_DIR     := ${PWD}
include $(SIM_ROOT_DIR)/make.conf

DUMMY_TEST_PROGRAM     := ${BUILD_DIR}/dummy_test/dummy_test
CORE_NAME = $(shell echo $(CORE) | tr a-z A-Z)
core_name = $(shell echo $(CORE) | tr A-Z a-z)

# 定义各类测试集合
UM_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}um-p*.dump))
UA_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}ua-p*.dump))
UI_TESTS := $(filter-out %/rv${XLEN}ui-p-ma_data,$(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}ui-p*.dump)))
MI_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}mi-p*.dump))

# SELF_TESTS := $(patsubst %.dump,%,$(wildcard ${BUILD_DIR}/test_compiled/rv${XLEN}uc-p*.dump))
SELF_TESTS += $(UM_TESTS)
SELF_TESTS += $(UA_TESTS)
SELF_TESTS += $(UI_TESTS)
SELF_TESTS += $(MI_TESTS)

# 添加ASM编译目录设置
ASM_BUILD_DIR := ${BUILD_DIR}/asm_compiled
ASM_SRC_DIR := ${SIM_ROOT_DIR}/c_src
C_SRC_DIR := ${SIM_ROOT_DIR}/c_src
RT_THREAD_ROOT := ${SIM_ROOT_DIR}/deps/software-level/rt-thread

alkaid:
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ] ; \
	then \
	rm -f ${BUILD_DIR}/Makefile; \
	ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	make compile SIM_ROOT_DIR=${SIM_ROOT_DIR} SIM_TOOL=${SIM_TOOL} SIM_OPTIONS_COMMON="${SIM_OPTIONS_COMMON}" PC_WRITE_TOHOST=0 -C ${BUILD_DIR}

alkaid_no_timeout:
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ] ; \
	then \
	rm -f ${BUILD_DIR}/Makefile; \
	ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	make compile SIM_ROOT_DIR=${SIM_ROOT_DIR} SIM_TOOL=${SIM_TOOL} SIM_OPTIONS_COMMON="${SIM_OPTIONS_COMMON} +define+DISABLE_TIMEOUT" PC_WRITE_TOHOST=0 ENABLE_UART_SIM=1 -C ${BUILD_DIR}

alkaid_test:
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ] ; \
	then \
	rm -f ${BUILD_DIR}/Makefile; \
	ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	make compile SIM_ROOT_DIR=${SIM_ROOT_DIR} SIM_TOOL=${SIM_TOOL} SIM_OPTIONS_COMMON="${SIM_OPTIONS_COMMON}" PC_WRITE_TOHOST=1 -C ${BUILD_DIR}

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
		if [ "${SIM_DEBUG}" = "1" ]; then \
			if [ -e "${BUILD_DIR}/dump.vcd" ] ; then \
				if command -v gtkwave > /dev/null 2>&1; then \
					gtkwave ${BUILD_DIR}/dump.vcd & \
				else \
					echo "gtkwave not found, skipping waveform display"; \
				fi; \
			fi; \
			if [ -e "${BUILD_DIR}/run.log" ] ; then \
				if command -v gvim > /dev/null 2>&1; then \
					gvim ${BUILD_DIR}/run.log & \
				elif command -v vim > /dev/null 2>&1; then \
					vim ${BUILD_DIR}/run.log & \
				else \
					echo "vim/gvim not found, skipping log view"; \
				fi; \
			fi; \
		fi \
	fi

compile_test_src:
	@if [ ! -e ${TEST_PROGRAM} ] ; \
	then	\
		make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} USE_OPEN_GNU_GCC=${USE_OPEN_GNU_GCC} -j$(nproc) -C ${ISA_TEST_DIR}/test_src/;	\
		echo "Processing .verilog files for dual memory layout..."; \
		find ${BUILD_DIR}/test_compiled/ -name "*.verilog" -exec ${SIM_ROOT_DIR}/deps/tools/split_memory.sh --force {} \; ; \
		echo "Memory splitting completed"; \
	fi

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
	@make run SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${ASM_BUILD_DIR}/$(PROGRAM_NAME)" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
	
	@if [ "${SIM_DEBUG}" = "1" ]; then \
		if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi; \
		fi; \
		if [ -e "${ASM_BUILD_DIR}/$(PROGRAM_NAME).dump" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${ASM_BUILD_DIR}/$(PROGRAM_NAME).dump & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${ASM_BUILD_DIR}/$(PROGRAM_NAME).dump & \
			else \
				echo "vim/gvim not found, skipping asm view"; \
			fi; \
		fi; \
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
		UA_TESTS=$$(ls ${BUILD_DIR}/test_compiled/rv${XLEN}ua-p*.dump 2>/dev/null | sed 's/\.dump$$//') ; \
		UI_TESTS=$$(ls ${BUILD_DIR}/test_compiled/rv${XLEN}ui-p*.dump 2>/dev/null | sed 's/\.dump$$//' | grep -v '/rv${XLEN}ui-p-ma_data$$') ; \
		MI_TESTS=$$(ls ${BUILD_DIR}/test_compiled/rv${XLEN}mi-p*.dump 2>/dev/null | sed 's/\.dump$$//') ; \
		SELF_TESTS="$$UM_TESTS $$UA_TESTS $$UI_TESTS $$MI_TESTS" ; \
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
			if echo ",$$TESTCASE_VALUE," | grep -E "ui" > /dev/null; then \
				echo "包含ui测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$UI_TESTS" ; \
			fi ; \
			if echo ",$$TESTCASE_VALUE," | grep -E "mi" > /dev/null; then \
				echo "包含mi测试" ; \
				TESTS_TO_RUN="$$TESTS_TO_RUN $$MI_TESTS" ; \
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

define ensure_subbuild_makefile
	@mkdir -p $(1)
	@if [ ! -e "$(1)/Makefile" ] || [ "$(2)" -nt "$(1)/Makefile" ]; then \
		cp -f "$(2)" "$(1)/Makefile"; \
	fi
endef

c_src:
	$(call ensure_subbuild_makefile,${BUILD_DIR}/bsp_tmp,${SIM_ROOT_DIR}/deps/software-level/bsp/bsp.mk)
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp C_SRC_DIR=${C_SRC_DIR} BUILD_DIR=${BUILD_DIR}/bsp_tmp -C ${BUILD_DIR}/bsp_tmp

run_csrc: c_src sim_csrc

build_rtl_gap_probe: alkaid_no_timeout
	$(call ensure_subbuild_makefile,${BUILD_DIR}/rtl_gap_probe_tmp,${SIM_ROOT_DIR}/deps/software-level/bsp/bsp.mk)
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp C_SRC_DIR=${SIM_ROOT_DIR}/c_src/rtl_gap_probe BUILD_DIR=${BUILD_DIR}/rtl_gap_probe_tmp -C ${BUILD_DIR}/rtl_gap_probe_tmp

sim_rtl_gap_probe: build_rtl_gap_probe
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/rtl_gap_probe_tmp/main_itcm.verilog ] ; then \
		echo "Error: ITCM file not found, please check rtl_gap_probe build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/rtl_gap_probe_tmp/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/rtl_gap_probe_tmp/main_dtcm.verilog"
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/rtl_gap_probe_tmp/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}

rtl_gap_probe: sim_rtl_gap_probe

build_coremark: alkaid_no_timeout
	$(call ensure_subbuild_makefile,${BUILD_DIR}/coremark_tmp,${SIM_ROOT_DIR}/deps/software-level/bsp/bsp.mk)
	@ln -sf ${SIM_ROOT_DIR}/deps/software-level/test/coremark/coremark.mk ${BUILD_DIR}/coremark_tmp/coremark.mk
	@if ! rg -qxF 'include coremark.mk' ${BUILD_DIR}/coremark_tmp/Makefile; then \
		printf '\ninclude coremark.mk\n' >> ${BUILD_DIR}/coremark_tmp/Makefile; \
	fi
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp C_SRC_DIR=${SIM_ROOT_DIR}/deps/software-level/test/coremark BUILD_DIR=${BUILD_DIR}/coremark_tmp -C ${BUILD_DIR}/coremark_tmp

sim_coremark: build_coremark
	@echo "Splitting main.verilog for ITCM/DTCM..."
	@if [ ! -e ${BUILD_DIR}/coremark_tmp/main_itcm.verilog ] && [ -e ${BUILD_DIR}/coremark_tmp/main.verilog ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh --force ${BUILD_DIR}/coremark_tmp/main.verilog; \
		echo "Memory splitting completed"; \
	elif [ -e ${BUILD_DIR}/coremark_tmp/main_itcm.verilog ]; then \
		echo "Memory split outputs already available"; \
	else \
		echo "main.verilog not found, skip memory split"; \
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
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/coremark_tmp/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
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

coremark: sim_coremark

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
	@if [ "${SIM_DEBUG}" = "1" ]; then \
		if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi; \
		fi; \
		if [ -e "${BUILD_DIR}/bsp_tmp/main.dump" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${BUILD_DIR}/bsp_tmp/main.dump & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${BUILD_DIR}/bsp_tmp/main.dump & \
			else \
				echo "vim/gvim not found, skipping dump view"; \
			fi; \
		fi; \
	fi

RT_THREAD_TMP_DIR ?= rt_thread_tmp
RTT_PROFILE ?= default

build_rt_thread: alkaid_no_timeout
	@mkdir -p ${BUILD_DIR}/${RT_THREAD_TMP_DIR}
	$(call ensure_subbuild_makefile,${BUILD_DIR}/${RT_THREAD_TMP_DIR},${SIM_ROOT_DIR}/deps/software-level/rt-thread/rt_thread.mk)
		@make SIM_ROOT_DIR=${SIM_ROOT_DIR} \
			XLEN=${XLEN} \
			BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp \
			RT_THREAD_ROOT=${SIM_ROOT_DIR}/deps/software-level/rt-thread \
			BUILD_DIR=${BUILD_DIR}/${RT_THREAD_TMP_DIR} \
			RTT_PROFILE=${RTT_PROFILE} \
			COREMARK_ITERATIONS=${COREMARK_ITERATIONS} \
			COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE} \
			COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE} \
			COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS} \
			COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ} \
			COREMARK_AUTORUN=${COREMARK_AUTORUN} \
			COREMARK_AUTORUN_EXIT=${COREMARK_AUTORUN_EXIT} \
			COREMARK_EXTRA_CCFLAGS='${COREMARK_EXTRA_CCFLAGS}' \
			$(if $(strip $(RTT_VARIANT_DIR)),RTT_VARIANT_DIR="${RTT_VARIANT_DIR}",) \
			-C ${BUILD_DIR}/${RT_THREAD_TMP_DIR}

sim_rt_thread: build_rt_thread
	@echo "Splitting rt_thread.verilog for ITCM/DTCM..."
	@if [ -e ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main.verilog ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh --force ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main.verilog; \
		echo "Memory splitting completed"; \
	else \
		echo "main.verilog not found, skip memory split"; \
	fi
	@echo "------ Running rt_thread simulation ------"
	@mkdir -p ${BUILD_DIR}
	@if [ ! -h ${BUILD_DIR}/Makefile ]; then \
		ln -s ${HARDWARE_DEPS_ROOT}/Makefile ${BUILD_DIR}/Makefile; \
	fi
	@if [ ! -e ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main_itcm.verilog ] ; then \
		echo "Error: ITCM file not found, please check rt_thread build."; \
		exit 1; \
	fi
	@echo "Simulating with ITCM: ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main_itcm.verilog"
	@echo "Simulating with DTCM: ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main_dtcm.verilog"
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} DUMPWAVE=${DUMPWAVE} PROGRAM="${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main" SIM_TOOL=${SIM_TOOL} -C ${BUILD_DIR}
	@if [ "${SIM_DEBUG}" = "1" ]; then \
		if [ -e "${BUILD_DIR}/sim_out/tb_top.vcd" ] ; then \
			if command -v gtkwave > /dev/null 2>&1; then \
				gtkwave ${BUILD_DIR}/sim_out/tb_top.vcd & \
			else \
				echo "gtkwave not found, skipping waveform display"; \
			fi \
		fi; \
		if [ -e "${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main.dump" ] ; then \
			if command -v gvim > /dev/null 2>&1; then \
				gvim ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main.dump & \
			elif command -v vim > /dev/null 2>&1; then \
				vim ${BUILD_DIR}/${RT_THREAD_TMP_DIR}/main.dump & \
			else \
				echo "vim/gvim not found, skipping dump view"; \
			fi \
		fi; \
	fi

rt_thread: sim_rt_thread

build_rt_thread_coremark: RT_THREAD_TMP_DIR=rt_thread_coremark_tmp
build_rt_thread_coremark: RTT_PROFILE=coremark
build_rt_thread_coremark: COREMARK_AUTORUN=1
build_rt_thread_coremark: COREMARK_AUTORUN_EXIT=1
build_rt_thread_coremark: build_rt_thread

sim_rt_thread_coremark: RT_THREAD_TMP_DIR=rt_thread_coremark_tmp
sim_rt_thread_coremark: RTT_PROFILE=coremark
sim_rt_thread_coremark: COREMARK_AUTORUN=1
sim_rt_thread_coremark: COREMARK_AUTORUN_EXIT=1
sim_rt_thread_coremark: sim_rt_thread

rt_thread_coremark: RT_THREAD_TMP_DIR=rt_thread_coremark_tmp
rt_thread_coremark: RTT_PROFILE=coremark
rt_thread_coremark: COREMARK_AUTORUN=1
rt_thread_coremark: COREMARK_AUTORUN_EXIT=1
rt_thread_coremark: sim_rt_thread_coremark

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

build_rt_thread_nano: alkaid_no_timeout
	$(call ensure_subbuild_makefile,${BUILD_DIR}/rt_thread_nano_tmp,${SIM_ROOT_DIR}/deps/software-level/rt-thread-nano/rtthread_nano.mk)
	@make SIM_ROOT_DIR=${SIM_ROOT_DIR} XLEN=${XLEN} BSP_DIR=${SIM_ROOT_DIR}/deps/software-level/bsp RT_THREAD_NANO_ROOT=${SIM_ROOT_DIR}/deps/software-level/rt-thread-nano BUILD_DIR=${BUILD_DIR}/rt_thread_nano_tmp RT_THREAD_NANO_ROOT=${SIM_ROOT_DIR}/deps/software-level/rt-thread-nano -C ${BUILD_DIR}/rt_thread_nano_tmp

sim_rt_thread_nano: build_rt_thread_nano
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

rt_thread_nano: sim_rt_thread_nano

coremark_compare:
	@SIM_ROOT_DIR=${SIM_ROOT_DIR} \
	 COREMARK_ITERATIONS=${COREMARK_ITERATIONS} \
	 COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE} \
	 COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE} \
	 COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ} \
	 COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS} \
	 COREMARK_EXTRA_CCFLAGS='${COREMARK_EXTRA_CCFLAGS}' \
	 DUMPWAVE=${DUMPWAVE} \
	 REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS} \
	 CACHE_ROOT='${CACHE_ROOT}' \
	 PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS} \
	 PURGE_CACHE=${PURGE_CACHE} \
	 bash ${SIM_ROOT_DIR}/deps/tools/coremark_compare.sh

coremark_compare_fresh:
	@SIM_ROOT_DIR=${SIM_ROOT_DIR} \
	 COREMARK_ITERATIONS=${COREMARK_ITERATIONS} \
	 COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE} \
	 COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE} \
	 COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ} \
	 COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS} \
	 COREMARK_EXTRA_CCFLAGS='${COREMARK_EXTRA_CCFLAGS}' \
	 DUMPWAVE=${DUMPWAVE} \
	 REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS} \
	 CACHE_ROOT='${CACHE_ROOT}' \
	 PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS} \
	 PURGE_CACHE=1 \
	 bash ${SIM_ROOT_DIR}/deps/tools/coremark_compare.sh

coremark_check:
	@SIM_ROOT_DIR=${SIM_ROOT_DIR} \
	 COREMARK_ITERATIONS=${COREMARK_ITERATIONS} \
	 COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE} \
	 COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE} \
	 COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ} \
	 COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS} \
	 COREMARK_EXTRA_CCFLAGS='${COREMARK_EXTRA_CCFLAGS}' \
	 DUMPWAVE=${DUMPWAVE} \
	 REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS} \
	 CACHE_ROOT='${CACHE_ROOT}' \
	 PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS} \
	 PURGE_CACHE=${PURGE_CACHE} \
	 COREMARK_ENFORCE_RV64_NOT_WORSE=1 \
	 bash ${SIM_ROOT_DIR}/deps/tools/coremark_compare.sh

smoke_regress:
	@SIM_ROOT_DIR=${SIM_ROOT_DIR} \
	 SMOKE_TESTCASE="${SMOKE_TESTCASE}" \
	 COREMARK_ITERATIONS=${COREMARK_ITERATIONS} \
	 COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE} \
	 COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE} \
	 COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ} \
	 COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS} \
	 COREMARK_EXTRA_CCFLAGS='${COREMARK_EXTRA_CCFLAGS}' \
	 DUMPWAVE=${DUMPWAVE} \
	 REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS} \
	 CACHE_ROOT='${CACHE_ROOT}' \
	 PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS} \
	 PURGE_CACHE=${PURGE_CACHE} \
	 bash ${SIM_ROOT_DIR}/deps/tools/smoke_regress.sh

smoke_regress_fresh:
	@SIM_ROOT_DIR=${SIM_ROOT_DIR} \
	 SMOKE_TESTCASE="${SMOKE_TESTCASE}" \
	 COREMARK_ITERATIONS=${COREMARK_ITERATIONS} \
	 COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE} \
	 COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE} \
	 COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ} \
	 COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS} \
	 COREMARK_EXTRA_CCFLAGS='${COREMARK_EXTRA_CCFLAGS}' \
	 DUMPWAVE=${DUMPWAVE} \
	 REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS} \
	 CACHE_ROOT='${CACHE_ROOT}' \
	 PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS} \
	 PURGE_CACHE=1 \
	 bash ${SIM_ROOT_DIR}/deps/tools/smoke_regress.sh

precheck: smoke_regress

RTT_CM_BUILD_ROOT ?= ${BUILD_DIR}/rtt_cm_variants

rtt_cm32_static:
	@$(MAKE) BUILD_DIR="${RTT_CM_BUILD_ROOT}/rv32_static" XLEN=32 AXI_DATA_W=32 BP_MODE=static DUMPWAVE=0 rt_thread_coremark

rtt_cm32_dynamic:
	@$(MAKE) BUILD_DIR="${RTT_CM_BUILD_ROOT}/rv32_dynamic" XLEN=32 AXI_DATA_W=32 BP_MODE=dynamic DUMPWAVE=0 rt_thread_coremark

rtt_cm64_static:
	@$(MAKE) BUILD_DIR="${RTT_CM_BUILD_ROOT}/rv64_static" XLEN=64 AXI_DATA_W=64 BP_MODE=static DUMPWAVE=0 rt_thread_coremark

rtt_cm64_dynamic:
	@$(MAKE) BUILD_DIR="${RTT_CM_BUILD_ROOT}/rv64_dynamic" XLEN=64 AXI_DATA_W=64 BP_MODE=dynamic DUMPWAVE=0 rt_thread_coremark

rtt_cm4: rtt_cm32_static rtt_cm32_dynamic rtt_cm64_static rtt_cm64_dynamic

FPGA_VARIANT_NAME ?= rv$(XLEN)_$(BP_MODE)
FPGA_VARIANT_DIR := ${BUILD_DIR}/fpga_variants/${FPGA_VARIANT_NAME}
FPGA_TOP_REL := deps/hardware-level/src/alkaid/fpga/fpga_top.sv

fpga_pkg_variant:
	@rm -rf "${FPGA_VARIANT_DIR}"
	@mkdir -p "${FPGA_VARIANT_DIR}"
	@find deps/hardware-level/src/alkaid/rtl -type f \( -name '*.v' -o -name '*.sv' \) | sort > "${FPGA_VARIANT_DIR}/rtl_files.f"
	@printf '%s\n' "${FPGA_TOP_REL}" >> "${FPGA_VARIANT_DIR}/rtl_files.f"
	@{ \
		printf '%s\n' 'XLEN := ${XLEN}'; \
		printf '%s\n' 'AXI_DATA_W := ${AXI_DATA_W}'; \
		printf '%s\n' 'PADDR_W := ${PADDR_W}'; \
		printf '%s\n' 'BP_MODE := ${BP_MODE}'; \
		if [ "${BP_MODE}" = "dynamic" ]; then \
			printf '%s\n' 'BP_BTB_WAYS := ${BP_BTB_WAYS}'; \
			printf '%s\n' 'BP_BTB_SETS := ${BP_BTB_SETS}'; \
			printf '%s\n' 'BP_BHT_ENTRIES := ${BP_BHT_ENTRIES}'; \
			printf '%s\n' 'BP_GHR_WIDTH := ${BP_GHR_WIDTH}'; \
			printf '%s\n' 'BP_RAS_DEPTH := ${BP_RAS_DEPTH}'; \
			printf '%s\n' 'BP_RAS_ENABLE := ${BP_RAS_ENABLE}'; \
		fi; \
	} > "${FPGA_VARIANT_DIR}/variant.mk"
	@{ \
		printf '%s\n' 'ALKAID_XLEN=${XLEN}'; \
		printf '%s\n' 'ALKAID_PADDR_WIDTH=${PADDR_W}'; \
		printf '%s\n' 'ALKAID_AXI_DATA_WIDTH=${AXI_DATA_W}'; \
		if [ "${XLEN}" = "64" ]; then printf '%s\n' 'ALKAID_RV64'; fi; \
		if [ "${BP_MODE}" = "dynamic" ]; then \
			printf '%s\n' 'ALKAID_DYNAMIC_BP'; \
			printf '%s\n' 'ALKAID_BP_BTB_WAYS=${BP_BTB_WAYS}'; \
			printf '%s\n' 'ALKAID_BP_BTB_SETS=${BP_BTB_SETS}'; \
			printf '%s\n' 'ALKAID_BP_BHT_ENTRIES=${BP_BHT_ENTRIES}'; \
			printf '%s\n' 'ALKAID_BP_GHR_WIDTH=${BP_GHR_WIDTH}'; \
			printf '%s\n' 'ALKAID_BP_RAS_DEPTH=${BP_RAS_DEPTH}'; \
			printf '%s\n' 'ALKAID_BP_RAS_ENABLE=${BP_RAS_ENABLE}'; \
		fi; \
	} > "${FPGA_VARIANT_DIR}/defines.txt"
	@{ \
		printf '%s\n' 'set script_dir [file dirname [file normalize [info script]]]'; \
		printf '%s\n' 'set repo_root [file normalize [file join $$script_dir ../../..]]'; \
		printf '%s\n' 'set filelist_path [file join $$script_dir rtl_files.f]'; \
		printf '%s\n' 'set defines_path [file join $$script_dir defines.txt]'; \
		printf '%s\n' 'set define_args [list]'; \
		printf '%s\n' 'set def_fh [open $$defines_path r]'; \
		printf '%s\n' 'while {[gets $$def_fh line] >= 0} {'; \
		printf '%s\n' '    set line [string trim $$line]'; \
		printf '%s\n' '    if {$$line ne "" && ![string match "#*" $$line]} {'; \
		printf '%s\n' '        lappend define_args -define $$line'; \
		printf '%s\n' '    }'; \
		printf '%s\n' '}'; \
		printf '%s\n' 'close $$def_fh'; \
		printf '%s\n' 'set fh [open $$filelist_path r]'; \
		printf '%s\n' 'while {[gets $$fh relpath] >= 0} {'; \
		printf '%s\n' '    set relpath [string trim $$relpath]'; \
		printf '%s\n' '    if {$$relpath ne "" && ![string match "#*" $$relpath]} {'; \
		printf '%s\n' '        read_verilog -sv {*}$${define_args} [file normalize [file join $$repo_root $$relpath]]'; \
		printf '%s\n' '    }'; \
		printf '%s\n' '}'; \
		printf '%s\n' 'close $$fh'; \
		printf '%s\n' 'set_property top fpga_top [current_fileset]'; \
	} > "${FPGA_VARIANT_DIR}/vivado_read.tcl"
	@{ \
		printf '%s\n' '# ${FPGA_VARIANT_NAME}'; \
		printf '%s\n' ''; \
		printf '%s\n' 'Top: `deps/hardware-level/src/alkaid/fpga/fpga_top.sv`'; \
		printf '%s\n' ''; \
		printf '%s\n' 'Use in Vivado after creating/selecting your board project:'; \
		printf '%s\n' ''; \
		printf '%s\n' '```tcl'; \
		printf '%s\n' 'source build/fpga_variants/${FPGA_VARIANT_NAME}/vivado_read.tcl'; \
		printf '%s\n' '```'; \
		printf '%s\n' ''; \
		printf '%s\n' 'This package intentionally does not include XDC constraints, FPGA part selection, clocks, or bitstream settings.'; \
	} > "${FPGA_VARIANT_DIR}/README.md"
	@echo "Generated ${FPGA_VARIANT_DIR}"

fpga_pkg_rv32_static:
	@$(MAKE) XLEN=32 AXI_DATA_W=32 BP_MODE=static FPGA_VARIANT_NAME=rv32_static fpga_pkg_variant

fpga_pkg_rv32_dynamic:
	@$(MAKE) XLEN=32 AXI_DATA_W=32 BP_MODE=dynamic FPGA_VARIANT_NAME=rv32_dynamic fpga_pkg_variant

fpga_pkg_rv64_static:
	@$(MAKE) XLEN=64 AXI_DATA_W=64 BP_MODE=static FPGA_VARIANT_NAME=rv64_static fpga_pkg_variant

fpga_pkg_rv64_dynamic:
	@$(MAKE) XLEN=64 AXI_DATA_W=64 BP_MODE=dynamic FPGA_VARIANT_NAME=rv64_dynamic fpga_pkg_variant

fpga_pkg4: fpga_pkg_rv32_static fpga_pkg_rv32_dynamic fpga_pkg_rv64_static fpga_pkg_rv64_dynamic

.PHONY: compile install clean all alkaid test test_all compile_test_src debug_gdb debug_openocd debug_sim asm run c_src run_csrc sim_csrc build_rtl_gap_probe sim_rtl_gap_probe rtl_gap_probe alkaid_no_timeout rt_thread rt_thread_coremark build_rt_thread build_rt_thread_coremark sim_rt_thread sim_rt_thread_coremark build_rt_thread_nano sim_rt_thread_nano rt_thread_nano menuconfig pkgs_update coremark_compare coremark_compare_fresh coremark_check smoke_regress smoke_regress_fresh precheck rtt_cm32_static rtt_cm32_dynamic rtt_cm64_static rtt_cm64_dynamic rtt_cm4 fpga_pkg_variant fpga_pkg_rv32_static fpga_pkg_rv32_dynamic fpga_pkg_rv64_static fpga_pkg_rv64_dynamic fpga_pkg4
