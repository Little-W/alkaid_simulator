ifndef SIM_ROOT_DIR
$(error SIM_ROOT_DIR is not set. Please pass SIM_ROOT_DIR from the main Makefile, e.g. 'make SIM_ROOT_DIR=/path/to/sim_root')
endif

include $(SIM_ROOT_DIR)/make.conf

RT_THREAD_ROOT := $(SIM_ROOT_DIR)/deps/software-level/rt-thread-nano

BSP_DIR := $(SIM_ROOT_DIR)/deps/software-level/bsp
BUILD_DIR ?= .
BIN_TO_MEM := $(BSP_DIR)/../../tools/BinToMem.py

RT_NANO_AUTORUN_COREMARK ?= 0
RT_NANO_AUTORUN_DHRYSTONE ?= 0
RT_NANO_DHRY_ITERS ?= 2000
# The FPGA clock wizard drives the BSP timer and UART clock.  The FPGA flow exports
# pass PIPELINE_TARGET_CLK_MHZ here explicitly so the generated Nano image
# stays synchronized with the generated core clock.  Keep 100 MHz as the
# standalone build default.
RT_NANO_SYSTEM_CLOCK_MHZ ?= 100
RT_NANO_SYSTEM_CLOCK_MHZ_DIGITS := $(shell expr "$(RT_NANO_SYSTEM_CLOCK_MHZ)" : '[1-9][0-9]*$$')
ifeq ($(RT_NANO_SYSTEM_CLOCK_MHZ_DIGITS),0)
$(error RT_NANO_SYSTEM_CLOCK_MHZ must be a positive integer, got '$(RT_NANO_SYSTEM_CLOCK_MHZ)')
endif
RT_NANO_SYSTEM_CLOCK_HZ := $(shell expr $(RT_NANO_SYSTEM_CLOCK_MHZ) \* 1000000)

# 自动搜索汇编和C源文件
ASM_SRCS := $(wildcard $(BSP_DIR)/*.S)
C_SRCS := $(wildcard $(BSP_DIR)/lib/*.c)

# 自动递归查找所有C和S文件（包含小写.s）
C_SRCS += $(shell find $(RT_THREAD_ROOT) -type f -name "*.c")
C_SRCS := $(filter-out $(RT_THREAD_ROOT)/components/CoreMark/rv64i_softint.c,$(C_SRCS))
ASM_SRCS += $(shell find $(RT_THREAD_ROOT) -type f \( -name "*.S" -o -name "*.s" \))

INCLUDES += -I$(BSP_DIR)/include

# 自动递归查找所有包含头文件的目录
INCLUDE_DIRS := $(shell find $(RT_THREAD_ROOT) -type d -exec bash -c 'ls "$$0"/*.h &>/dev/null && echo "$$0"' {} \;)
INCLUDES += $(addprefix -I, $(INCLUDE_DIRS))

LINKER_SCRIPT := $(BSP_DIR)/link.lds
DEFAULT_RISCV_TUNE ?= $(if $(filter 64,$(XLEN)),,alkaid)
RISCV_SYSROOT ?= $(shell $(CC) -print-sysroot)
RISCV_TUNE_CFLAG := $(if $(strip $(DEFAULT_RISCV_TUNE)),-mtune=$(DEFAULT_RISCV_TUNE),)


# 目标文件和产物输出到BUILD_DIR（保持目录结构）
C_OBJS := $(patsubst $(RT_THREAD_ROOT)/%.c,${BUILD_DIR}/%.o,$(C_SRCS))
ASM_OBJS := $(patsubst $(RT_THREAD_ROOT)/%.S,${BUILD_DIR}/%.o,$(filter %.S,$(ASM_SRCS)))
ASM_OBJS += $(patsubst $(RT_THREAD_ROOT)/%.s,${BUILD_DIR}/%.o,$(filter %.s,$(ASM_SRCS)))

LINK_OBJS := $(ASM_OBJS) $(C_OBJS)
LINK_DEPS := $(LINKER_SCRIPT)

TARGET ?= ${BUILD_DIR}/main.elf

CLEAN_OBJS += $(TARGET) $(LINK_OBJS) ${BUILD_DIR}/main.dump ${BUILD_DIR}/main.bin ${BUILD_DIR}/main.hex ${BUILD_DIR}/main.mem

# CFLAGS 和 LDFLAGS
CFLAGS += --sysroot=$(RISCV_SYSROOT)
CFLAGS += -march=$(DEFAULT_RISCV_ARCH)
CFLAGS += -mabi=$(DEFAULT_RISCV_ABI)
CFLAGS += -mcmodel=$(DEFAULT_RISCV_MCMODEL)
ifeq ($(XLEN),64)
CFLAGS += -DARCH_CPU_64BIT
endif
CFLAGS += -ffunction-sections -fdata-sections
CFLAGS += -fno-builtin-printf -fno-builtin-malloc
ifeq ($(XLEN),64)
CFLAGS += -fno-builtin
endif
CFLAGS += -fno-common
CFLAGS += -funroll-loops -funroll-all-loops  #显著提升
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
CFLAGS += -fno-crossjumping   # 显著提升
CFLAGS += -fno-if-conversion
CFLAGS += -fno-if-conversion2
CFLAGS += -fno-peel-loops
CFLAGS += -fno-split-loops
CFLAGS += -fno-code-hoisting
CFLAGS += -fno-tree-dse
CFLAGS += -fno-section-anchors
CFLAGS += -fno-tree-forwprop
CFLAGS += -fno-tree-partial-pre
CFLAGS += -O3 $(RISCV_TUNE_CFLAG)
ifeq ($(XLEN),64)
CFLAGS += -fno-web -ftree-dse
endif

# 移除以下针对coremark的激进优化参数
# CFLAGS += -fno-tree-pre -fno-tree-forwprop -fno-tree-partial-pre -fno-tree-dominator-opts

# CFLAGS += -flto

RTT_COREMARK_DEFAULT_FLAGS := -O3 $(RISCV_TUNE_CFLAG) -ffunction-sections -fdata-sections -fno-common -funroll-loops -finline-functions --param max-inline-insns-auto=20 -falign-functions=4 -falign-jumps=4 -falign-loops=4 -fno-strict-aliasing -frename-registers
RTT_COREMARK_CFLAGS ?=
RTT_COREMARK_LDFLAGS ?=
RTT_COREMARK_FLAGS_TEXT ?= $(if $(strip $(RTT_COREMARK_CFLAGS)),$(RTT_COREMARK_CFLAGS),$(RTT_COREMARK_DEFAULT_FLAGS))
COREMARK_CFLAGS := "\"$(RTT_COREMARK_FLAGS_TEXT)\""

RTT_DHRYSTONE_DEFAULT_FLAGS := -O3 $(RISCV_TUNE_CFLAG) -std=gnu99 -DALKAID_DHRY -DNOENUM -DDHRY_ITERS=$(RT_NANO_DHRY_ITERS) -Wno-implicit-int -Wno-implicit-function-declaration -Wno-return-type -Wno-builtin-declaration-mismatch -Wno-pointer-to-int-cast
RTT_DHRYSTONE_CFLAGS ?= $(RTT_DHRYSTONE_DEFAULT_FLAGS)

CFLAGS += -DRTOS_RTTHREAD=1
CFLAGS += -DFLAGS_STR=$(COREMARK_CFLAGS)
CFLAGS += $(EXTRA_CFLAGS)
# Append these after EXTRA_CFLAGS so every Nano translation unit uses the
# clock selected for this image.  SYSTEM_CLOCK drives UART, CLINT ticks,
# delays, and benchmark timing; SYSTEM_CLOCK_MHZ keeps BSP reports coherent.
CFLAGS += -DSYSTEM_CLOCK=$(RT_NANO_SYSTEM_CLOCK_HZ)UL
CFLAGS += -DSYSTEM_CLOCK_MHZ=$(RT_NANO_SYSTEM_CLOCK_MHZ)UL

ifeq ($(RT_NANO_AUTORUN_COREMARK),1)
CFLAGS += -DRT_NANO_AUTORUN_COREMARK
endif

ifeq ($(RT_NANO_AUTORUN_DHRYSTONE),1)
CFLAGS += -DRT_NANO_AUTORUN_DHRYSTONE
endif

LDFLAGS += -nostartfiles -nostdlib -T $(LINKER_SCRIPT)
LDFLAGS += -Wl,--gc-sections
LDFLAGS += -Wl,--build-id=none
LDFLAGS += -march=$(DEFAULT_RISCV_ARCH)
LDFLAGS += -mabi=$(DEFAULT_RISCV_ABI)
LDFLAGS += $(RTT_COREMARK_LDFLAGS)

ifeq ($(XLEN),64)
LIBS += -lgcc
else
LIBS += -lc -lgcc
endif

.PHONY: all
all: $(TARGET)

$(TARGET): $(LINK_OBJS) $(LINK_DEPS) Makefile
	$(CC) $(CFLAGS) $(INCLUDES) $(LINK_OBJS) -o $@ $(LDFLAGS) $(LIBS)
	$(OBJCOPY) -O binary $@ ${BUILD_DIR}/main.bin
	$(OBJDUMP) -d $@ > ${BUILD_DIR}/main.dump
	$(OBJCOPY) -O verilog $@ ${BUILD_DIR}/main.verilog
	@if [ -n "$${SIM_ROOT_DIR}" ]; then \
		${SIM_ROOT_DIR}/deps/tools/split_memory.sh ${BUILD_DIR}/main.verilog --force; \
	fi

# 编译规则，自动创建目录
${BUILD_DIR}/components/CoreMark/%.o: $(RT_THREAD_ROOT)/components/CoreMark/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(RTT_COREMARK_CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/components/Dhrystone/%.o: $(RT_THREAD_ROOT)/components/Dhrystone/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(RTT_DHRYSTONE_CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/%.o: $(RT_THREAD_ROOT)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/%.o: $(RT_THREAD_ROOT)/%.S
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<

${BUILD_DIR}/%.o: $(RT_THREAD_ROOT)/%.s
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<
	$(CC) $(CFLAGS) $(INCLUDES) -c -o $@ $<
