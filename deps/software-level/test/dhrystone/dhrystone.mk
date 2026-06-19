DHRY_ITERS ?= 2000

DHRYSTONE_CFLAGS := -O3 -std=gnu99 -DALKAID_DHRY -DNOENUM
DHRYSTONE_CFLAGS += -DDHRY_ITERS=$(DHRY_ITERS)
DHRYSTONE_CFLAGS += -Wno-implicit-int -Wno-implicit-function-declaration -Wno-return-type
DHRYSTONE_CFLAGS += -Wno-builtin-declaration-mismatch
DHRYSTONE_CFLAGS += -DBYTE_ORDER=1234 -DLITTLE_ENDIAN=1234
DHRYSTONE_CFLAGS += -fno-builtin-printf -fno-common -falign-functions=4

CFLAGS += $(DHRYSTONE_CFLAGS)
