ifndef RT_THREAD_ROOT
$(error RT_THREAD_ROOT is not defined, using default value)
RT_THREAD_ROOT := $(abspath ../..)
endif

RTTHREAD_BSP_DIR      := $(RT_THREAD_ROOT)/bsp

ifndef SIM_ROOT_DIR
$(error SIM_ROOT_DIR is not set. Please pass SIM_ROOT_DIR from the main Makefile, e.g. 'make SIM_ROOT_DIR=/path/to/sim_root')
endif

include $(SIM_ROOT_DIR)/make.conf

BUILD_DIR ?= .
TARGET ?= ${BUILD_DIR}/rtthread.elf
RTT_PROFILE ?= default
RTT_VARIANT_DIR ?= build-$(if $(filter 64,$(XLEN)),rv64,rv32)-$(RTT_PROFILE)
RTT_BSP_WORK_DIR ?= $(BUILD_DIR)/bsp_work
PREPARE_BSP_SCRIPT := $(SIM_ROOT_DIR)/deps/tools/prepare_rtthread_bsp.py
RTT_CONFIG_OVERLAY :=

ifeq ($(RTT_PROFILE),coremark)
RTT_CONFIG_OVERLAY := $(RTTHREAD_BSP_DIR)/configs/coremark_minimal.config
endif

.PHONY: all
all: $(TARGET)

$(TARGET):
	@echo "==> Preparing RT-Thread BSP workspace ($(RTT_PROFILE))"
	@python3 $(PREPARE_BSP_SCRIPT) \
		--source-bsp "$(RTTHREAD_BSP_DIR)" \
		--work-dir "$(RTT_BSP_WORK_DIR)" \
		--rt-thread-root "$(RT_THREAD_ROOT)" \
		$(if $(RTT_CONFIG_OVERLAY),--overlay-config "$(RTT_CONFIG_OVERLAY)",)
	@echo "==> Building RT-Thread BSP with scons"
	@cd $(RTT_BSP_WORK_DIR) && \
		SOFTWARE_TOOLS_DIR=$(SOFTWARE_TOOLS_DIR) \
		BSP_DIR=$(BSP_DIR) \
		RTT_ROOT=$(RT_THREAD_ROOT) \
		RTT_COREMARK_DIR=../coremark \
		RTT_PROFILE=$(RTT_PROFILE) \
		RTT_VARIANT_DIR=$(RTT_VARIANT_DIR) \
		XLEN=$(XLEN) \
		DEFAULT_RISCV_ARCH=$(DEFAULT_RISCV_ARCH) \
		DEFAULT_RISCV_ABI=$(DEFAULT_RISCV_ABI) \
		COREMARK_ITERATIONS=$(COREMARK_ITERATIONS) \
		COREMARK_RV64_PROFILE=$(COREMARK_RV64_PROFILE) \
		COREMARK_TIMING_MODE=$(COREMARK_TIMING_MODE) \
		COREMARK_TIMING_DISABLE_INTERRUPTS=$(COREMARK_TIMING_DISABLE_INTERRUPTS) \
		COREMARK_USE_RV64_FAST_CYCLE_READ=$(COREMARK_USE_RV64_FAST_CYCLE_READ) \
		COREMARK_AUTORUN=$(COREMARK_AUTORUN) \
		COREMARK_AUTORUN_EXIT=$(COREMARK_AUTORUN_EXIT) \
		COREMARK_EXTRA_CCFLAGS='$(COREMARK_EXTRA_CCFLAGS)' \
		scons
	@mkdir -p $(BUILD_DIR)
	@cp $(RTT_BSP_WORK_DIR)/rtthread.elf $(TARGET)
	$(OBJCOPY) -O binary $(TARGET) ${BUILD_DIR}/main.bin
	$(OBJDUMP) -d $(TARGET) > ${BUILD_DIR}/main.dump
	$(OBJCOPY) -O verilog $(TARGET) ${BUILD_DIR}/main.verilog
	@if [ -n "$${SIM_ROOT_DIR}" ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh --force ${BUILD_DIR}/main.verilog; \
	fi
