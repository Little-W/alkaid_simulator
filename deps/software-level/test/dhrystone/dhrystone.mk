DHRY_ITERS ?= 2000

DEFAULT_RISCV_TUNE ?= $(if $(filter 64,$(XLEN)),,alkaid)
RISCV_TUNE_CFLAG := $(if $(strip $(DEFAULT_RISCV_TUNE)),-mtune=$(DEFAULT_RISCV_TUNE),)

DHRYSTONE_OPT_CFLAGS := -O3 $(RISCV_TUNE_CFLAG)
DHRYSTONE_OPT_CFLAGS += -ffunction-sections -fdata-sections -fno-common
DHRYSTONE_OPT_CFLAGS += -funroll-loops -funroll-all-loops
DHRYSTONE_OPT_CFLAGS += -finline-functions -finline-small-functions
DHRYSTONE_OPT_CFLAGS += -findirect-inlining -finline-functions-called-once
DHRYSTONE_OPT_CFLAGS += --param max-inline-insns-auto=4000 --param large-function-insns=4000
DHRYSTONE_OPT_CFLAGS += --param large-function-growth=4000 --param inline-unit-growth=4000
DHRYSTONE_OPT_CFLAGS += -finline-limit=4000
DHRYSTONE_OPT_CFLAGS += -frename-registers -fweb -fomit-frame-pointer
DHRYSTONE_OPT_CFLAGS += -falign-functions=4 -falign-jumps=4 -falign-loops=4
DHRYSTONE_OPT_CFLAGS += -fno-strict-aliasing
DHRYSTONE_OPT_CFLAGS += -fno-tree-loop-distribute-patterns -fno-tree-loop-vectorize -fno-tree-slp-vectorize
DHRYSTONE_OPT_CFLAGS += -fno-caller-saves -fno-branch-count-reg -fno-crossjumping
DHRYSTONE_OPT_CFLAGS += -fno-if-conversion -fno-if-conversion2
DHRYSTONE_OPT_CFLAGS += -fno-peel-loops -fno-split-loops
DHRYSTONE_OPT_CFLAGS += -fno-code-hoisting -fno-tree-dse
DHRYSTONE_OPT_CFLAGS += -fno-section-anchors -fno-tree-forwprop -fno-tree-partial-pre
ifeq ($(XLEN),64)
DHRYSTONE_OPT_CFLAGS += -fno-web -ftree-dse
endif

DHRYSTONE_CFLAGS := $(DHRYSTONE_OPT_CFLAGS) -std=gnu99 -DALKAID_DHRY -DNOENUM
DHRYSTONE_CFLAGS += -DDHRY_ITERS=$(DHRY_ITERS)
DHRYSTONE_CFLAGS += -Wno-implicit-int -Wno-implicit-function-declaration -Wno-return-type
DHRYSTONE_CFLAGS += -Wno-builtin-declaration-mismatch
DHRYSTONE_CFLAGS += -DBYTE_ORDER=1234 -DLITTLE_ENDIAN=1234
DHRYSTONE_CFLAGS += -fno-builtin-printf

CFLAGS += $(DHRYSTONE_CFLAGS)
