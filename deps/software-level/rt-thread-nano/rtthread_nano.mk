ifndef SIM_ROOT_DIR
$(error SIM_ROOT_DIR is not set. Please pass SIM_ROOT_DIR from the main Makefile, e.g. 'make SIM_ROOT_DIR=/path/to/sim_root')
endif

include $(SIM_ROOT_DIR)/make.conf

ifdef RT_THREAD_NANO_ROOT
RT_THREAD_ROOT := $(RT_THREAD_NANO_ROOT)
else
RT_THREAD_ROOT := $(SIM_ROOT_DIR)/deps/software-level/rt-thread-nano
endif

BSP_DIR := $(SIM_ROOT_DIR)/deps/software-level/bsp
BUILD_DIR ?= .
BIN_TO_MEM := $(BSP_DIR)/../../tools/BinToMem.py
COREMARK_ITERATIONS ?= 10
COREMARK_EXTRA_CCFLAGS ?=
COREMARK_TIMING_DEFINES := -DCOREMARK_USE_RV64_FAST_CYCLE_READ=$(COREMARK_USE_RV64_FAST_CYCLE_READ)

ifeq ($(COREMARK_TIMING_MODE),instret)
COREMARK_TIMING_DEFINES += -DCOREMARK_USE_INSTRET_TIMING=1
else ifneq ($(COREMARK_TIMING_MODE),cycle)
$(error Unsupported COREMARK_TIMING_MODE=$(COREMARK_TIMING_MODE). Use cycle or instret)
endif

ifeq ($(COREMARK_TIMING_DISABLE_INTERRUPTS),1)
COREMARK_TIMING_DEFINES += -DCOREMARK_TIMING_DISABLE_INTERRUPTS=1
endif

RTTHREAD_RV64_COMMON_FLAGS := -O3 -funroll-loops -finline-functions
RTTHREAD_RV64_COMMON_FLAGS += -falign-functions=4 -falign-jumps=4 -falign-loops=4
RTTHREAD_RV64_COMMON_FLAGS += -fno-tree-loop-distribute-patterns
RTTHREAD_RV64_COMMON_FLAGS += -fno-tree-loop-vectorize -fno-tree-slp-vectorize
RTTHREAD_RV64_COMMON_FLAGS += -fno-strict-aliasing

COREMARK_COMMON_FLAGS := -fno-common -falign-functions=4 -falign-jumps=4 -falign-loops=4
COREMARK_SAFE_FLAGS := -O2 -funroll-loops -finline-functions
COREMARK_SAFE_FLAGS += --param max-inline-insns-auto=20
COREMARK_SAFE_FLAGS += -fno-strict-aliasing
COREMARK_TUNED_FLAGS := -O3 -funroll-loops -funroll-all-loops
COREMARK_TUNED_FLAGS += -finline-functions -finline-small-functions
COREMARK_TUNED_FLAGS += -findirect-inlining -finline-functions-called-once
COREMARK_TUNED_FLAGS += --param max-inline-insns-auto=4000 --param large-function-insns=4000
COREMARK_TUNED_FLAGS += --param large-function-growth=4000 --param inline-unit-growth=4000
COREMARK_TUNED_FLAGS += -finline-limit=4000
COREMARK_TUNED_FLAGS += -frename-registers -fweb -fomit-frame-pointer
COREMARK_TUNED_FLAGS += -fno-tree-loop-distribute-patterns
COREMARK_TUNED_FLAGS += -fno-tree-loop-vectorize -fno-tree-slp-vectorize
COREMARK_TUNED_FLAGS += -fno-strict-aliasing
COREMARK_AGGRESSIVE_FLAGS := $(COREMARK_TUNED_FLAGS)
COREMARK_AGGRESSIVE_FLAGS += -fno-caller-saves -fno-branch-count-reg -fno-crossjumping
COREMARK_AGGRESSIVE_FLAGS += -fno-if-conversion -fno-if-conversion2
COREMARK_AGGRESSIVE_FLAGS += -fno-peel-loops -fno-split-loops -fno-code-hoisting
COREMARK_AGGRESSIVE_FLAGS += -fno-tree-dse -fno-section-anchors
COREMARK_AGGRESSIVE_FLAGS += -fno-tree-forwprop -fno-tree-partial-pre

# 自动搜索汇编和C源文件
ASM_SRCS := $(wildcard $(BSP_DIR)/*.S)
C_SRCS := $(wildcard $(BSP_DIR)/lib/*.c)

# 自动递归查找所有C和S文件（包含小写.s）
C_SRCS += $(shell find $(RT_THREAD_ROOT) -type f -name "*.c")
ASM_SRCS += $(shell find $(RT_THREAD_ROOT) -type f \( -name "*.S" -o -name "*.s" \))

COREMARK_C_SRCS := $(wildcard $(RT_THREAD_ROOT)/components/CoreMark/*.c)
C_SRCS := $(filter-out $(COREMARK_C_SRCS),$(C_SRCS))

ifeq ($(XLEN),64)
CFLAGS += -DARCH_CPU_64BIT
endif

INCLUDES += -I$(BSP_DIR)/include

# 自动递归查找所有包含头文件的目录
INCLUDE_DIRS := $(shell find $(RT_THREAD_ROOT) -type d -exec bash -c 'ls "$$0"/*.h &>/dev/null && echo "$$0"' {} \;)
INCLUDES += $(addprefix -I, $(INCLUDE_DIRS))

LINKER_SCRIPT := $(BSP_DIR)/link.lds


# 目标文件和产物输出到BUILD_DIR（保持目录结构）
C_OBJS := $(patsubst $(RT_THREAD_ROOT)/%.c,${BUILD_DIR}/%.o,$(C_SRCS))
COREMARK_C_OBJS := $(patsubst $(RT_THREAD_ROOT)/%.c,${BUILD_DIR}/%.o,$(COREMARK_C_SRCS))
ASM_OBJS := $(patsubst $(RT_THREAD_ROOT)/%.S,${BUILD_DIR}/%.o,$(filter %.S,$(ASM_SRCS)))
ASM_OBJS += $(patsubst $(RT_THREAD_ROOT)/%.s,${BUILD_DIR}/%.o,$(filter %.s,$(ASM_SRCS)))

LINK_OBJS := $(ASM_OBJS) $(C_OBJS) $(COREMARK_C_OBJS)
LINK_DEPS := $(LINKER_SCRIPT)

TARGET ?= ${BUILD_DIR}/main.elf

CLEAN_OBJS += $(TARGET) $(LINK_OBJS) ${BUILD_DIR}/main.dump ${BUILD_DIR}/main.bin ${BUILD_DIR}/main.hex ${BUILD_DIR}/main.mem

# CFLAGS 和 LDFLAGS
CFLAGS += --sysroot=$(RISCV_GCC_ROOT)/riscv64-unknown-elf
CFLAGS += -march=$(DEFAULT_RISCV_ARCH)
CFLAGS += -mabi=$(DEFAULT_RISCV_ABI)
CFLAGS += -mcmodel=$(DEFAULT_RISCV_MCMODEL)
CFLAGS += -ffunction-sections -fdata-sections
CFLAGS += -fno-builtin-printf -fno-builtin-malloc
CFLAGS += -fno-builtin-memset -fno-builtin-memcpy -fno-builtin-memmove
CFLAGS += -fno-builtin-memcmp -fno-builtin-strlen
CFLAGS += -fno-common
ifeq ($(XLEN),64)
CFLAGS += $(RTTHREAD_RV64_COMMON_FLAGS)
else
CFLAGS += -funroll-loops -funroll-all-loops
CFLAGS += -finline-functions -finline-small-functions
CFLAGS += -findirect-inlining -finline-functions-called-once
CFLAGS += --param max-inline-insns-auto=4000 --param large-function-insns=4000
CFLAGS += --param large-function-growth=4000 --param inline-unit-growth=4000
CFLAGS += -finline-limit=4000
CFLAGS += -frename-registers
CFLAGS += -fweb
CFLAGS += -fomit-frame-pointer
CFLAGS += -falign-functions=4 -falign-jumps=4 -falign-loops=4
CFLAGS += -fno-tree-loop-distribute-patterns -fno-tree-loop-vectorize -fno-tree-slp-vectorize
CFLAGS += -fno-caller-saves
CFLAGS += -fno-branch-count-reg
CFLAGS += -fno-crossjumping
CFLAGS += -fno-if-conversion
CFLAGS += -fno-if-conversion2
CFLAGS += -fno-peel-loops
CFLAGS += -fno-split-loops
CFLAGS += -fno-code-hoisting
CFLAGS += -fno-tree-dse
CFLAGS += -fno-section-anchors
CFLAGS += -fno-tree-forwprop
CFLAGS += -fno-tree-partial-pre
CFLAGS += -O3 -mtune=alioth
endif

# 移除以下针对coremark的激进优化参数
# CFLAGS += -fno-tree-pre -fno-tree-forwprop -fno-tree-partial-pre -fno-tree-dominator-opts

# CFLAGS += -flto

ifeq ($(XLEN),64)
ifneq ($(filter $(COREMARK_RV64_PROFILE),balanced safe),)
COREMARK_PROFILE_FLAGS := $(COREMARK_SAFE_FLAGS)
COREMARK_REPORT_FLAGS := rv64-safe -O2 -funroll-loops -finline-functions
else ifeq ($(COREMARK_RV64_PROFILE),aggressive)
COREMARK_PROFILE_FLAGS := -mtune=size $(COREMARK_AGGRESSIVE_FLAGS)
COREMARK_REPORT_FLAGS := rv64-aggressive -O3 -mtune=size -funroll-all-loops -finline-functions -frename-registers
else ifeq ($(COREMARK_RV64_PROFILE),peak)
COREMARK_PROFILE_FLAGS := -mtune=size $(COREMARK_AGGRESSIVE_FLAGS)
COREMARK_REPORT_FLAGS := rv64-aggressive -O3 -mtune=size -funroll-all-loops -finline-functions -frename-registers
else ifeq ($(COREMARK_RV64_PROFILE),tuned)
COREMARK_PROFILE_FLAGS := -mtune=size $(COREMARK_TUNED_FLAGS) -fno-crossjumping -fno-tree-dse -fno-code-hoisting -fno-caller-saves -fno-tree-forwprop
COREMARK_REPORT_FLAGS := rv64-tuned -O3 -mtune=size -fno-crossjumping -fno-tree-dse -fno-code-hoisting -fno-caller-saves -fno-tree-forwprop -funroll-all-loops -finline-functions -frename-registers
else
$(error Unsupported COREMARK_RV64_PROFILE=$(COREMARK_RV64_PROFILE). Use safe, tuned, or aggressive)
endif
else
COREMARK_PROFILE_FLAGS := -mtune=size $(COREMARK_AGGRESSIVE_FLAGS)
COREMARK_REPORT_FLAGS := rv32-peak -O3 -mtune=size -funroll-all-loops -finline-functions -frename-registers
endif
COREMARK_SOURCE_CFLAGS := $(COREMARK_PROFILE_FLAGS) $(COREMARK_COMMON_FLAGS) $(COREMARK_EXTRA_CCFLAGS)
COREMARK_CFLAGS := "\"$(strip $(COREMARK_REPORT_FLAGS))\""
COREMARK_SOURCE_CFLAGS += -DPERFORMANCE_RUN=1 -DITERATIONS=$(COREMARK_ITERATIONS)

CFLAGS += -DRTOS_RTTHREAD=1
CFLAGS += -DFLAGS_STR=$(COREMARK_CFLAGS)
CFLAGS += -DCOREMARK_AUTORUN=$(COREMARK_AUTORUN)
CFLAGS += -DCOREMARK_AUTORUN_EXIT=$(COREMARK_AUTORUN_EXIT)


# CFLAGS += -DSIMULATION_XLSPIKE


LDFLAGS += -nostartfiles -nostdlib -T $(LINKER_SCRIPT)
LDFLAGS += -Wl,--gc-sections
LDFLAGS += -march=$(DEFAULT_RISCV_ARCH)
LDFLAGS += -mabi=$(DEFAULT_RISCV_ABI)

LIBS := -lc -lgcc

.PHONY: all
all: $(TARGET)

$(TARGET): $(LINK_OBJS) $(LINK_DEPS) Makefile
	$(CC) $(CFLAGS) $(INCLUDES) $(LINK_OBJS) -o $@ $(LDFLAGS) $(LIBS)
	$(OBJCOPY) -O binary $@ ${BUILD_DIR}/main.bin
	$(OBJDUMP) -d $@ > ${BUILD_DIR}/main.dump
	$(OBJCOPY) -O verilog $@ ${BUILD_DIR}/main.verilog
	@if [ -n "$${SIM_ROOT_DIR}" ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh --force ${BUILD_DIR}/main.verilog; \
	fi

# 编译规则，自动创建目录
${BUILD_DIR}/%.o: $(RT_THREAD_ROOT)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/components/CoreMark/%.o: $(RT_THREAD_ROOT)/components/CoreMark/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(COREMARK_TIMING_DEFINES) $(COREMARK_SOURCE_CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/%.o: $(RT_THREAD_ROOT)/%.S
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/%.o: $(RT_THREAD_ROOT)/%.s
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<
