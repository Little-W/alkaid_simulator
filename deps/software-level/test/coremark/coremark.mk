COREMARK_ITERATIONS ?= 10000
COREMARK_TIMING_DEFINES := -DCOREMARK_USE_RV64_FAST_CYCLE_READ=$(COREMARK_USE_RV64_FAST_CYCLE_READ)

ifeq ($(COREMARK_TIMING_MODE),instret)
COREMARK_TIMING_DEFINES += -DCOREMARK_USE_INSTRET_TIMING=1
else ifneq ($(COREMARK_TIMING_MODE),cycle)
$(error Unsupported COREMARK_TIMING_MODE=$(COREMARK_TIMING_MODE). Use cycle or instret)
endif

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

C_SRCS := \
	core_list_join.c \
	core_main.c \
	core_matrix.c \
	core_state.c \
	core_util.c \
	core_portme.c \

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
COREMARK_PROFILE_FLAGS := -mtune=size $(COREMARK_TUNED_FLAGS) -fno-crossjumping -fno-code-hoisting -fno-caller-saves -fno-tree-forwprop
COREMARK_REPORT_FLAGS := rv64-tuned -O3 -mtune=size -fno-crossjumping -fno-code-hoisting -fno-caller-saves -fno-tree-forwprop -funroll-all-loops -finline-functions -frename-registers
else
$(error Unsupported COREMARK_RV64_PROFILE=$(COREMARK_RV64_PROFILE). Use safe, tuned, or aggressive)
endif
else
COREMARK_PROFILE_FLAGS := -mtune=size $(COREMARK_AGGRESSIVE_FLAGS)
COREMARK_REPORT_FLAGS := rv32-peak -O3 -mtune=size -funroll-all-loops -finline-functions -frename-registers
endif

COREMARK_FLAG_STRING := $(strip $(COREMARK_REPORT_FLAGS))
COREMARK_FLAGS_STR := "\"$(COREMARK_FLAG_STRING)\""

CFLAGS += $(COREMARK_PROFILE_FLAGS) $(COREMARK_COMMON_FLAGS) $(COREMARK_EXTRA_CCFLAGS)
CFLAGS += $(COREMARK_TIMING_DEFINES)
CFLAGS += -DFLAGS_STR=$(COREMARK_FLAGS_STR)
CFLAGS += -DITERATIONS=$(COREMARK_ITERATIONS) -DPERFORMANCE_RUN=1
