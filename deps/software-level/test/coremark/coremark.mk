C_SRCS := \
	core_list_join.c \
	core_main.c \
	core_matrix.c \
	core_state.c \
	core_util.c \
	core_portme.c \

LINKER_SCRIPT := $(BSP_DIR)/link.lds
DEFAULT_RISCV_TUNE ?= $(if $(filter 64,$(XLEN)),,alkaid)
RISCV_SYSROOT ?= $(shell $(CC) -print-sysroot)
RISCV_TUNE_CFLAG := $(if $(strip $(DEFAULT_RISCV_TUNE)),-mtune=$(DEFAULT_RISCV_TUNE),)

COREMARK_CFLAGS := -O3 $(RISCV_TUNE_CFLAG) -ffunction-sections -fdata-sections -fno-common -funroll-loops -finline-functions --param max-inline-insns-auto=20 -falign-functions=4 -falign-jumps=4 -falign-loops=4 -fno-strict-aliasing -frename-registers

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


CFLAGS += '-DFLAGS_STR="$(COREMARK_CFLAGS)"'
CFLAGS += -DITERATIONS=1 -DPERFORMANCE_RUN=1
