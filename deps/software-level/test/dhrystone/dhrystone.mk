DHRYSTONE_OPT_PROFILE ?= rtt_nano
DHRYSTONE_LTO ?= 1

DHRYSTONE_RTT_NANO_CFLAGS := -ffunction-sections -fdata-sections
DHRYSTONE_RTT_NANO_CFLAGS += -fno-builtin-printf -fno-builtin-malloc
DHRYSTONE_RTT_NANO_CFLAGS += -fno-common
DHRYSTONE_RTT_NANO_CFLAGS += -funroll-loops -funroll-all-loops
DHRYSTONE_RTT_NANO_CFLAGS += -finline-functions -finline-small-functions
DHRYSTONE_RTT_NANO_CFLAGS += -findirect-inlining -finline-functions-called-once
DHRYSTONE_RTT_NANO_CFLAGS += --param max-inline-insns-auto=4000 --param large-function-insns=4000
DHRYSTONE_RTT_NANO_CFLAGS += --param large-function-growth=4000 --param inline-unit-growth=4000
DHRYSTONE_RTT_NANO_CFLAGS += -finline-limit=4000
DHRYSTONE_RTT_NANO_CFLAGS += -frename-registers
DHRYSTONE_RTT_NANO_CFLAGS += -fweb
DHRYSTONE_RTT_NANO_CFLAGS += -fomit-frame-pointer
DHRYSTONE_RTT_NANO_CFLAGS += -falign-functions=4 -falign-jumps=4 -falign-loops=4
DHRYSTONE_RTT_NANO_CFLAGS += -fno-tree-loop-distribute-patterns -fno-tree-loop-vectorize -fno-tree-slp-vectorize
DHRYSTONE_RTT_NANO_CFLAGS += -fno-caller-saves
DHRYSTONE_RTT_NANO_CFLAGS += -fno-branch-count-reg
DHRYSTONE_RTT_NANO_CFLAGS += -fno-crossjumping
DHRYSTONE_RTT_NANO_CFLAGS += -fno-if-conversion
DHRYSTONE_RTT_NANO_CFLAGS += -fno-if-conversion2
DHRYSTONE_RTT_NANO_CFLAGS += -fno-peel-loops
DHRYSTONE_RTT_NANO_CFLAGS += -fno-split-loops
DHRYSTONE_RTT_NANO_CFLAGS += -fno-code-hoisting
DHRYSTONE_RTT_NANO_CFLAGS += -fno-tree-dse
DHRYSTONE_RTT_NANO_CFLAGS += -fno-section-anchors
DHRYSTONE_RTT_NANO_CFLAGS += -fno-tree-forwprop
DHRYSTONE_RTT_NANO_CFLAGS += -fno-tree-partial-pre
DHRYSTONE_RTT_NANO_CFLAGS += -O3
ifneq ($(DHRYSTONE_RTT_NANO_TUNE),)
DHRYSTONE_RTT_NANO_CFLAGS += -mtune=$(DHRYSTONE_RTT_NANO_TUNE)
endif

ifeq ($(DHRYSTONE_OPT_PROFILE),rtt_nano)
CFLAGS += $(DHRYSTONE_RTT_NANO_CFLAGS)
else ifeq ($(DHRYSTONE_OPT_PROFILE),classic)
CFLAGS += -O2 -fno-common -fno-inline
else
$(error Unsupported DHRYSTONE_OPT_PROFILE '$(DHRYSTONE_OPT_PROFILE)')
endif

ifeq ($(DHRYSTONE_LTO),1)
CFLAGS += -flto
CFLAGS += -ftree-sra -ftree-vrp -ftree-pre -ftree-dominator-opts
CFLAGS += -ftree-dse -ftree-forwprop -ftree-partial-pre
endif

CFLAGS += $(DHRYSTONE_EXTRA_CFLAGS)
CFLAGS += -DDHRYSTONE_RUNS=$(DHRYSTONE_RUNS)
CFLAGS += -DSYSTEM_CLOCK=$(SYSTEM_CLOCK) -DSYSTEM_CLOCK_MHZ=$(SYSTEM_CLOCK_MHZ)

DHRYSTONE_RUNS ?= 100000
SYSTEM_CLOCK ?= 100000000UL
SYSTEM_CLOCK_MHZ ?= 100UL
