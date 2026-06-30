// CPU XLEN配置，可通过仿真参数 +define+XLEN=32/64 覆盖
`ifndef XLEN
`define XLEN 32
`endif

`define IS_RV64 (`XLEN == 64)
`define IS_RV32 (`XLEN == 32)

`ifndef ENABLE_ZBA
`define ENABLE_ZBA 0
`endif
`define HAS_ZBA (`ENABLE_ZBA)
`define HAS_ZBA_RV64 (`IS_RV64 && `ENABLE_ZBA)

`ifndef ENABLE_ZBB
`define ENABLE_ZBB 0
`endif
`define HAS_ZBB (`ENABLE_ZBB)
`define HAS_ZBB_RV64 (`IS_RV64 && `ENABLE_ZBB)

`ifndef ENABLE_ZBS
`define ENABLE_ZBS 0
`endif
`define HAS_ZBS (`ENABLE_ZBS)

`ifndef ENABLE_C
`define ENABLE_C 0
`endif
`ifdef ALKAID_ENABLE_C
`define HAS_C 1
`else
`define HAS_C 0
`endif

`ifndef ENABLE_A
`define ENABLE_A 0
`endif
`ifdef ALKAID_ENABLE_A
`define HAS_A 1
`else
`define HAS_A 0
`endif
`define HAS_A_RV64 (`IS_RV64 && `HAS_A)

`ifndef ENABLE_MISALIGNED_DATA
`define ENABLE_MISALIGNED_DATA 0
`endif
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
`define HAS_MISALIGNED_DATA 1
`else
`define HAS_MISALIGNED_DATA 0
`endif

// 内存和地址配置
`define ITCM_ADDR_WIDTH 17  // ITCM地址宽度，16位对应64KB
`define DTCM_ADDR_WIDTH 16  // DTCM地址宽度，16位对应64KB

`ifndef ALKAID_ADDR_WIDTH
`define ALKAID_ADDR_WIDTH 32
`endif

`define PC_RESET_ADDR `ALKAID_ADDR_WIDTH'h8000_0000

// 内存映射地址
`define ITCM_BASE_ADDR 32'h8000_0000         // ITCM基地址
`define ITCM_SIZE (1 << `ITCM_ADDR_WIDTH)     // ITCM大小：64KB
`define DTCM_BASE_ADDR 32'h8010_0000 // DTCM基地址
`define DTCM_SIZE (1 << `DTCM_ADDR_WIDTH)     // DTCM大小：64KB

// APB地址配置
`define APB_ADDR_WIDTH 20  // APB地址宽度，20位
`define APB_BASE_ADDR 32'h8400_0000          // APB基地址
`define APB_SIZE (1 << `APB_ADDR_WIDTH)      // APB大小
`define APB_SLAVE_ADDR_WIDTH 20 // APB从设备地址宽度

// CLINT地址配置
`define CLINT_ADDR_WIDTH 16  // CLINT地址宽度，16位
`define CLINT_BASE_ADDR 32'h0200_0000        // CLINT基地址
`define CLINT_SIZE (1 << `CLINT_ADDR_WIDTH)  // CLINT大小：64KB

// PLIC地址配置
`define PLIC_ADDR_WIDTH 16   // PLIC地址宽度，16位
`define PLIC_BASE_ADDR 32'h0C00_0000         // PLIC基地址
`define PLIC_SIZE (1 << `PLIC_ADDR_WIDTH)    // PLIC大小：64KB

// DEBUG模块地址配置
`define DM_ADDR_WIDTH 12     // DM地址宽度，12位
`define DM_BASE_ADDR 32'h0000_0000           // DM基地址
`define DM_SIZE (1 << `DM_ADDR_WIDTH)        // DM大小：4KB (0x0000_0000 -- 0x0000_0FFF)
`define DM_HALT_ADDR `DM_BASE_ADDR + 32'h0000_0800 // DM HALT寄存器地址

// 内存初始化控制
`define INIT_ITCM 0       // 控制ITCM是否初始化，1表示初始化，0表示不初始化
`define ITCM_INIT_FILE "main_itcm.mem" // ITCM初始化文件路径

`define INIT_DTCM 0       // 控制DTCM是否初始化，1表示初始化，0表示不初始化
`define DTCM_INIT_FILE "main_dtcm.mem" // ITCM初始化文件路径

// 总线宽度定义
// Keep the datapath XLEN independent from the local SRAM/AXI beat width. The
// OoO-lite dual-issue path needs one 64-bit instruction beat for two RV32
// instructions while the integer register datapath remains RV32/RV64.
`ifndef BUS_DATA_WIDTH
`define BUS_DATA_WIDTH 64
`endif
`define BUS_ADDR_WIDTH `ALKAID_ADDR_WIDTH
`define BUS_ID_WIDTH 2

`define INST_DATA_WIDTH 32
`define INST_ADDR_WIDTH `ALKAID_ADDR_WIDTH
`ifndef FETCH_WIDTH
`define FETCH_WIDTH 2
`endif

// 寄存器配置
`define REG_ADDR_WIDTH 5
`define REG_DATA_WIDTH `XLEN
`define DOUBLE_REG_WIDTH 64
`define REG_NUM 32
`ifndef COMMIT_ID_WIDTH
`define COMMIT_ID_WIDTH 7
`endif
`ifndef OOO_RS_DEPTH
`define OOO_RS_DEPTH 16
`endif
`ifndef OOO_IQ_DEPTH
`define OOO_IQ_DEPTH 64
`endif
`ifndef OOO_CQ_DEPTH
`define OOO_CQ_DEPTH 64
`endif
`ifndef OOO_ROB_DEPTH
`define OOO_ROB_DEPTH 128
`endif
`ifndef OOO_PHYS_REGS
`define OOO_PHYS_REGS 128
`endif
`ifndef OOO_LQ_DEPTH
`define OOO_LQ_DEPTH 64
`endif
`ifndef OOO_SQ_DEPTH
`define OOO_SQ_DEPTH 64
`endif
`ifndef OOO_BRANCH_CKPT_DEPTH
`define OOO_BRANCH_CKPT_DEPTH 32
`endif
`ifndef ENABLE_DISPATCH_WAIT3
`define ENABLE_DISPATCH_WAIT3 1
`endif
`ifndef ENABLE_DISPATCH_WAIT4
`define ENABLE_DISPATCH_WAIT4 1
`endif

// APB外设地址空间定义（顺序：Timer, SPI, I2C0, I2C1, UART0, UART1, GPIO0, GPIO1）
`define APB_DEV7_ADDR_LOW  20'h00000 // Timer
`define APB_DEV7_ADDR_HIGH 20'h00FFF // Timer，4KB地址空间

`define APB_DEV2_ADDR_LOW  20'h01000 // SPI
`define APB_DEV2_ADDR_HIGH 20'h01FFF // SPI，4KB地址空间

`define APB_DEV3_ADDR_LOW  20'h02000 // I2C0
`define APB_DEV3_ADDR_HIGH 20'h02FFF // I2C0，4KB地址空间

`define APB_DEV4_ADDR_LOW  20'h03000 // I2C1
`define APB_DEV4_ADDR_HIGH 20'h03FFF // I2C1，4KB地址空间

`define APB_DEV0_ADDR_LOW  20'h04000 // UART0
`define APB_DEV0_ADDR_HIGH 20'h04FFF // UART0，4KB地址空间

`define APB_DEV1_ADDR_LOW  20'h05000 // UART1
`define APB_DEV1_ADDR_HIGH 20'h05FFF // UART1，4KB地址空间

`define APB_DEV5_ADDR_LOW  20'h06000 // GPIO0
`define APB_DEV5_ADDR_HIGH 20'h06FFF // GPIO0，4KB地址空间

`define APB_DEV6_ADDR_LOW  20'h07000 // GPIO1
`define APB_DEV6_ADDR_HIGH 20'h07FFF // GPIO1，4KB地址空间

`define APB_DEV_COUNT 8    // 外设数量

`define FPGA_SOURCE 1 // FPGA源代码标志
