DHRYSTONE_RUNS ?= 10000
SYSTEM_CLOCK ?= 100000000UL
SYSTEM_CLOCK_MHZ ?= 100UL

include $(SIM_ROOT_DIR)/deps/software-level/test/dhrystone/dhrystone_flags.mk

CFLAGS += -DDHRYSTONE_RUNS=$(DHRYSTONE_RUNS)
CFLAGS += -DSYSTEM_CLOCK=$(SYSTEM_CLOCK) -DSYSTEM_CLOCK_MHZ=$(SYSTEM_CLOCK_MHZ)
CFLAGS += -DHZ=$(SYSTEM_CLOCK)
CFLAGS += -Wno-implicit-int -Wno-implicit-function-declaration
CFLAGS += -Wno-int-conversion -Wno-builtin-declaration-mismatch

$(BUILD_DIR)/dhry_1.o: CFLAGS += -Dmain=dhry_original_main
$(BUILD_DIR)/dhrystone_port.o: CFLAGS += -fno-lto
