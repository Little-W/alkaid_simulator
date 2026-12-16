# ============================================================================
# Alkaid Linux 最小 SoC Verilator 仿真器 Makefile
# ============================================================================

ROOT_DIR       := $(abspath ../..)
RTL_DIR        := $(ROOT_DIR)/deps/hardware-level/src/alkaid/rtl
SW_LINUX_DIR   := $(ROOT_DIR)/sw_linux

# 功能宏开关
PIPELINE_STAGES       ?= 5
ENABLE_MMU_SV39       ?= 1
ENABLE_TLB_COALESCING ?= 1

ifeq ($(PIPELINE_STAGES),8)
BUILD_DIR      := $(CURDIR)/build_p8
else
BUILD_DIR      := $(CURDIR)/build
endif
OBJ_DIR        := $(BUILD_DIR)/obj_dir
SIM_BIN        := $(OBJ_DIR)/Vtb_linux_soc

VERILATOR      ?= verilator
VERILATOR_JOBS ?= $(shell nproc 2>/dev/null || echo 4)
CXX_OPT           ?= -O3 -march=native
VERILATOR_THREADS ?= 1
ENABLE_SAVABLE    ?= 1

ENABLE_MULW_FAST_PATH     ?= 1
ENABLE_RV64_BASELINE_FEAT ?= 1
# 交互启动与快照参数
RESTORE_CKPT ?=
SAVE_CKPT    ?=
SAVE_ON_STR  ?= Run /init
LINUX_MAX_CYCLES ?= 450000000
INTERACTIVE_MAX_CYCLES ?= 0

DEFINES := -DXLEN=64 \
           -DPIPELINE_STAGES=$(PIPELINE_STAGES) \
           -DALKAID_ENABLE_A \
           -DALKAID_ENABLE_C \
           -DALKAID_ENABLE_LINUX_SOC \
           -DALKAID_ENABLE_SUPERVISOR

ifeq ($(ENABLE_MMU_SV39),1)
DEFINES += -DALKAID_ENABLE_MMU_SV39
endif

ifeq ($(ENABLE_TLB_COALESCING),0)
DEFINES += -DENABLE_TLB_COALESCING=0
endif

DEFINES += -DENABLE_MULW_FAST_PATH=$(ENABLE_MULW_FAST_PATH)

ifeq ($(ENABLE_RV64_BASELINE_FEAT),1)
DEFINES += -DALKAID_ENABLE_ZBA            -DALKAID_ENABLE_ZBB            -DALKAID_ENABLE_ZBC            -DALKAID_ENABLE_ZBS            -DALKAID_ENABLE_MISALIGNED_DATA            -DENABLE_CSR_READ_PREDECODE=1            -DENABLE_LSU_HOT_CACHE=1            -DLSU_HOT_CACHE_DEPTH=64            -DLSU_HOT_CACHE_WAYS=1            -DENABLE_BPU_ENHANCED=1            -DENABLE_BPU_TAGE=1            -DENABLE_BPU_LOOP_PRED=1            -DENABLE_BPU_CORR_PRED=1            -DBPU_BHT_ENTRIES=32            -DBPU_LOOP_ENTRIES=8            -DBPU_CORR_HISTORY_ENTRIES=32            -DBPU_CORR_PHT_ENTRIES=128            -DBPU_JALR_ENTRIES=8            -DBPU_RAS_DEPTH=2            -DBPU_BTB_SETS=128            -DBPU_GSHARE_ENTRIES=256            -DBPU_GHR_BITS=2            -DBPU_ENH_RAS_DEPTH=2            -DBPU_TAGE_TABLES=4            -DBPU_TAGE_ENTRIES=128            -DBPU_TAGE_TAG_WIDTH=7            -DBPU_TAGE_HIST0=4            -DBPU_TAGE_HIST1=8            -DBPU_TAGE_HIST2=12            -DBPU_TAGE_HIST3=16
endif

INCDIRS := -I$(RTL_DIR)/core \
           -I$(RTL_DIR)/mmu \
           -I$(RTL_DIR)/perips \
           -I$(RTL_DIR)/perips/apb_i2c \
           -I$(RTL_DIR)/subsys \
           -I$(RTL_DIR)/subsys/cache \
           -I$(RTL_DIR)/utils

RTL_BASE_FILES := $(filter-out $(RTL_DIR)/core/p8/%,$(wildcard \
    $(RTL_DIR)/*/*.v \
    $(RTL_DIR)/*/*/*.v \
    $(RTL_DIR)/*/*.sv \
    $(RTL_DIR)/*/*/*.sv))

ifeq ($(PIPELINE_STAGES),8)
DEFINES += -DALKAID_ENABLE_P8
INCDIRS += -I$(RTL_DIR)/core/p8
RTL_P8_PKG   := $(RTL_DIR)/core/p8/p8_pkg.sv
RTL_P8_FILES := $(RTL_P8_PKG) $(filter-out $(RTL_P8_PKG),$(sort $(wildcard $(RTL_DIR)/core/p8/*.sv)))
RTL_FILES    := $(RTL_P8_FILES) $(RTL_BASE_FILES)
else
RTL_FILES    := $(RTL_BASE_FILES)
endif

VERILATOR_COMMON_FLAGS := \
    --sv \
    --no-timing \
    -Wno-fatal \
    $(DEFINES) \
    $(INCDIRS) \
    --top-module tb_linux_soc

VERILATOR_EXTRA_FLAGS := --threads $(VERILATOR_THREADS)
ifeq ($(ENABLE_SAVABLE),1)
VERILATOR_EXTRA_FLAGS += --savable -CFLAGS "-DALKAID_ENABLE_SAVABLE"
endif

VERILATOR_BUILD_FLAGS := \
    --cc --exe --build \
    -j $(VERILATOR_JOBS) \
    --Mdir $(OBJ_DIR) \
    --x-assign fast --x-initial fast \
    $(VERILATOR_EXTRA_FLAGS) \
    -CFLAGS "$(CXX_OPT) -std=c++17 -Wall" \
    $(VERILATOR_COMMON_FLAGS)

.PHONY: all build lint run-sbi-test run-linux run-linux-coremark run-linux-interactive linux-shell clean

all: build

build: $(SIM_BIN)

$(SIM_BIN): $(CURDIR)/tb_linux_soc.sv $(CURDIR)/tb_linux_soc.cc $(RTL_FILES)
	@mkdir -p $(BUILD_DIR)
	$(VERILATOR) $(filter-out --build,$(VERILATOR_BUILD_FLAGS)) $(RTL_FILES) $(CURDIR)/tb_linux_soc.sv $(CURDIR)/tb_linux_soc.cc
	$(MAKE) -C $(OBJ_DIR) -f Vtb_linux_soc.mk OPT_FAST="$(CXX_OPT)" -j $(VERILATOR_JOBS)

lint:
	$(VERILATOR) --lint-only -Wall $(VERILATOR_COMMON_FLAGS) $(RTL_FILES) tb_linux_soc.sv

run-sbi-test: $(SIM_BIN)
	$(SIM_BIN) \
		--opensbi $(SW_LINUX_DIR)/opensbi/fw_jump.bin \
		--kernel $(SW_LINUX_DIR)/tests/build/test_sbi_smode.bin \
		--dtb $(SW_LINUX_DIR)/dts/alkaid_linux.dtb \
		--exit-on-str "ALKAID S-MODE SBI PASS" \
		--max-cycles 30000000

run-linux: $(SIM_BIN)
	$(SIM_BIN) \
		--opensbi $(SW_LINUX_DIR)/opensbi/fw_jump.bin \
		--kernel $(SW_LINUX_DIR)/linux/Image \
		--dtb $(SW_LINUX_DIR)/dts/alkaid_linux.dtb \
		--rx-trigger "~ #" \
		--rx-script "uname -a\ncat /proc/cpuinfo\nls /\necho __ALKAID_DONE__\n" \
		--exit-on-str "__ALKAID_DONE__" \
		--max-cycles $(LINUX_MAX_CYCLES)

COREMARK_ITERATIONS ?= 1
COREMARK_MAX_CYCLES ?= 1200000000
run-linux-coremark: $(SIM_BIN)
	$(MAKE) -C $(SW_LINUX_DIR)/coremark BUILD_DIR=$(BUILD_DIR) ITERATIONS=$(COREMARK_ITERATIONS) CROSS="$(LINUX_COREMARK_CROSS)"
	@rx_script="$$(python3 -c 'import pathlib; b=pathlib.Path("$(BUILD_DIR)/coremark_linux.gz.b64").read_text().replace("\n","\\n"); print("stty -echo\nbase64 -d << \x27EOF\x27 | gunzip > /tmp/coremark\n"+b+"\nEOF\nchmod +x /tmp/coremark && /tmp/coremark\nstty echo\necho __ALKAID_COREMARK_DONE__\n")')" ; \
	$(SIM_BIN) \
		--opensbi $(SW_LINUX_DIR)/opensbi/fw_jump.bin \
		--kernel $(SW_LINUX_DIR)/linux/Image \
		--dtb $(SW_LINUX_DIR)/dts/alkaid_linux.dtb \
		--rx-trigger "~ #" \
		--rx-script "$$rx_script" \
		--exit-on-str "__ALKAID_COREMARK_DONE__" \
		--max-cycles $(COREMARK_MAX_CYCLES)

# 在当前系统终端中交互式启动仿真 Linux 控制台
# 支持可选 RESTORE_CKPT=<ckpt> 直接从快照恢复，或 SAVE_CKPT=<ckpt> 在启动到 /init 时自动保存快照
run-linux-interactive: $(SIM_BIN)
	@if [ -n "$(RESTORE_CKPT)" ]; then \
		$(SIM_BIN) \
			--restore-file "$(RESTORE_CKPT)" \
			--interactive \
			--max-cycles $(INTERACTIVE_MAX_CYCLES); \
	elif [ -n "$(SAVE_CKPT)" ]; then \
		$(SIM_BIN) \
			--opensbi $(SW_LINUX_DIR)/opensbi/fw_jump.bin \
			--kernel $(SW_LINUX_DIR)/linux/Image \
			--dtb $(SW_LINUX_DIR)/dts/alkaid_linux.dtb \
			--save-on-str "$(SAVE_ON_STR)" \
			--save-file "$(SAVE_CKPT)" \
			--interactive \
			--max-cycles $(INTERACTIVE_MAX_CYCLES); \
	else \
		$(SIM_BIN) \
			--opensbi $(SW_LINUX_DIR)/opensbi/fw_jump.bin \
			--kernel $(SW_LINUX_DIR)/linux/Image \
			--dtb $(SW_LINUX_DIR)/dts/alkaid_linux.dtb \
			--interactive \
			--max-cycles $(INTERACTIVE_MAX_CYCLES); \
	fi

linux-shell: run-linux-interactive

clean:
	rm -rf $(BUILD_DIR)
