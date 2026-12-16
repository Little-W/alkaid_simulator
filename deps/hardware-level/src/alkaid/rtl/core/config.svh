// ============================================================================
// 一键开启完整 Linux 支持总控开关
// 0: 按下方各独立开关（默认保持仅 M 模式裸机基线）
// 1: 自动联动开启 RV64 (XLEN=64) + A + C + M/S/U特权 + Sv39 MMU + Linux SoC
// 亦可取消下一行注释，或通过 -DENABLE_LINUX=1 / -DALKAID_ENABLE_LINUX 启用：
// `define ALKAID_ENABLE_LINUX
// ============================================================================
`ifndef ENABLE_LINUX
`define ENABLE_LINUX 0
`endif
`ifdef ALKAID_ENABLE_LINUX
`define HAS_LINUX 1'b1
`else
`define HAS_LINUX (`ENABLE_LINUX != 0)
`endif

// CPU XLEN配置，可通过仿真参数 +define+XLEN=32/64 覆盖（开启 ENABLE_LINUX 时自动强制 64 位）
`ifdef ALKAID_ENABLE_LINUX
`undef XLEN
`define XLEN 64
`endif
`ifndef XLEN
`define XLEN 32
`endif

`define IS_RV64 ((`HAS_LINUX) || (`XLEN == 64))
`define IS_RV32 (!(`IS_RV64))

// 处理器流水配置默认保持既有五级实现，支持三级、四级、五级和八级（A520 轻量三发射超标量）
`ifndef PIPELINE_STAGES
`define PIPELINE_STAGES 5
`endif

// ============================================================================
// 8 级三发射轻量超标量核配置（A520/A510 架构，仅 PIPELINE_STAGES == 8 生效）
// 3/4/5 级及裸机 RV32/RV64 配置完全不受以下宏影响，总线保持 BUS_DATA_WIDTH=XLEN 与 BUS_ID_WIDTH=2
// ============================================================================
`ifndef P8_NUM_ALU
`define P8_NUM_ALU 2
`endif
`ifndef P8_NUM_AGU
`define P8_NUM_AGU 2
`endif
`ifndef P8_ICQ_DEPTH
`define P8_ICQ_DEPTH 12
`endif
`ifndef P8_ROB_DEPTH
`define P8_ROB_DEPTH 12
`endif
`ifndef P8_L1I_SETS
`define P8_L1I_SETS 64
`endif
`ifndef P8_L1I_WAYS
`define P8_L1I_WAYS 4
`endif
`ifndef P8_L1D_SETS
`define P8_L1D_SETS 64
`endif
`ifndef P8_L1D_WAYS
`define P8_L1D_WAYS 4
`endif
`ifndef P8_L1D_BANKS
`define P8_L1D_BANKS 4
`endif
`ifndef P8_SBUF_DEPTH
`define P8_SBUF_DEPTH 6
`endif
`ifndef P8_MSHR_DEPTH
`define P8_MSHR_DEPTH 4
`endif

`ifndef ENABLE_ZBA
`define ENABLE_ZBA 0
`endif
`ifdef ALKAID_ENABLE_ZBA
`define HAS_ZBA 1
`else
`define HAS_ZBA (`ENABLE_ZBA)
`endif
`define HAS_ZBA_RV64 (`IS_RV64 && `HAS_ZBA)

`ifndef ENABLE_ZBB
`define ENABLE_ZBB 0
`endif
`ifdef ALKAID_ENABLE_ZBB
`define HAS_ZBB 1
`else
`define HAS_ZBB (`ENABLE_ZBB)
`endif
`define HAS_ZBB_RV64 (`IS_RV64 && `HAS_ZBB)

`ifndef ENABLE_ZBS
`define ENABLE_ZBS 0
`endif
`ifdef ALKAID_ENABLE_ZBS
`define HAS_ZBS 1
`else
`define HAS_ZBS (`ENABLE_ZBS)
`endif

`ifndef ENABLE_ZBC
`define ENABLE_ZBC 0
`endif
`ifdef ALKAID_ENABLE_ZBC
`define HAS_ZBC 1
`else
`define HAS_ZBC (`ENABLE_ZBC)
`endif

`ifndef ENABLE_ZICOND
`define ENABLE_ZICOND 0
`endif
`ifdef ALKAID_ENABLE_ZICOND
`define HAS_ZICOND 1
`else
`define HAS_ZICOND (`ENABLE_ZICOND)
`endif

`ifndef ENABLE_C
`define ENABLE_C 0
`endif
`ifdef ALKAID_ENABLE_C
`define HAS_C 1
`else
`define HAS_C ((`HAS_LINUX) || (`ENABLE_C != 0))
`endif

`ifndef ENABLE_A
`define ENABLE_A 0
`endif
`ifdef ALKAID_ENABLE_A
`define HAS_A 1
`else
`define HAS_A ((`HAS_LINUX) || (`ENABLE_A != 0))
`endif
`define HAS_A_RV64 (`IS_RV64 && `HAS_A)

// ============================================================================
// 操作系统支持：M/S/U 特权级、Sv39 MMU、核内 L1 I/D-Cache 与 Linux SoC 平台配置
// 全部支持在此文件中直接修改，亦可通过仿真/综合命令行 -DENABLE_*=... 或 -DALKAID_ENABLE_* 覆盖
// ============================================================================

// S/U 特权级架构与特权指令使能（0: 仅 M 模式裸机基线；1: 完整 M/S/U 特权级、异常委托、sret/sfence.vma、CSR 权限检查）
`ifndef ENABLE_SUPERVISOR
`define ENABLE_SUPERVISOR 0
`endif
`ifdef ALKAID_ENABLE_SUPERVISOR
`define HAS_SUPERVISOR 1'b1
`else
`define HAS_SUPERVISOR ((`HAS_LINUX) || (`ENABLE_SUPERVISOR != 0))
`endif

// Sv39 虚拟内存 MMU 使能（0: 关闭，裸机直通；1: 启用 L1/L2 多页并行合并 TLB + 硬件 PTW，需配合 XLEN=64）
`ifndef ENABLE_MMU_SV39
`define ENABLE_MMU_SV39 0
`endif
`ifdef ALKAID_ENABLE_MMU_SV39
`define HAS_MMU_SV39 1'b1
`else
`define HAS_MMU_SV39 ((`HAS_LINUX) || (`ENABLE_MMU_SV39 != 0))
`endif

// 4 页并行合并 TLB 开关（1: 启用 4 页合并 + L0 4-beat 突发填充；0: 传统单页模式用于 A/B 对比）
`ifndef ENABLE_TLB_COALESCING
`define ENABLE_TLB_COALESCING 1
`endif

// Sv39 MMU 内部 TLB 容量与 DTLB 打拍配置（默认 8/8/64x4/4 为 150 MHz 面积与时序收敛推荐值）
`ifndef MMU_L1_ITLB_ENTRIES
`define MMU_L1_ITLB_ENTRIES 8
`endif
`ifndef MMU_L1_DTLB_ENTRIES
`define MMU_L1_DTLB_ENTRIES 8
`endif
`ifndef MMU_L2_STLB_SETS
`define MMU_L2_STLB_SETS 64
`endif
`ifndef MMU_L2_STLB_WAYS
`define MMU_L2_STLB_WAYS 4
`endif
`ifndef MMU_L2_SUPER_ENTRIES
`define MMU_L2_SUPER_ENTRIES 4
`endif
`ifndef MMU_REGISTER_DTLB_RESP
`define MMU_REGISTER_DTLB_RESP 1
`endif

// 核内 L1 I/D-Cache 使能与容量配置（仅在启用 RV64 + Sv39 MMU 时例化，用于加速外部 DDR 主存访问）
`ifndef ENABLE_CORE_L1_CACHE
`define ENABLE_CORE_L1_CACHE 1
`endif
`ifdef ALKAID_ENABLE_CORE_L1_CACHE
`define HAS_CORE_L1_CACHE 1'b1
`else
`define HAS_CORE_L1_CACHE (`ENABLE_CORE_L1_CACHE != 0)
`endif
`ifndef CORE_ICACHE_NUM_SETS
`define CORE_ICACHE_NUM_SETS 256
`endif
`ifndef CORE_ICACHE_LINE_WORDS
`define CORE_ICACHE_LINE_WORDS 4
`endif
`ifndef CORE_DCACHE_NUM_SETS
`define CORE_DCACHE_NUM_SETS 256
`endif
`ifndef CORE_DCACHE_LINE_WORDS
`define CORE_DCACHE_LINE_WORDS 4
`endif
`ifndef CORE_DCACHE_WBUF_DEPTH
`define CORE_DCACHE_WBUF_DEPTH 4
`endif

// RV64 MULW 单周期快速 32x32 通道使能（默认 1，裸机与 Linux 模式统一启用以保持性能；纯 LUT6 极限时序目标可显式置 0）
`ifndef ENABLE_MULW_FAST_PATH
`define ENABLE_MULW_FAST_PATH 1
`endif
`define HAS_MULW_FAST_PATH (`ENABLE_MULW_FAST_PATH != 0)

// Linux 最小 SoC 平台开关（0: 原裸机 ITCM/DTCM 地址映射；1: BootROM 0x10000 + CLINT + 4MB SiFive PLIC + NS16550A 0x10000000 + 128MB DRAM 0x80000000）
// 如需在 config.svh 中直接启用完整 Linux SoC（含顶层仿真串口与性能计数端口），取消下一行注释即可：
// `define ALKAID_ENABLE_LINUX_SOC
`ifndef ENABLE_LINUX_SOC
`define ENABLE_LINUX_SOC 0
`endif
`ifdef ALKAID_ENABLE_LINUX_SOC
`define HAS_LINUX_SOC 1'b1
`else
`define HAS_LINUX_SOC ((`HAS_LINUX) || (`ENABLE_LINUX_SOC != 0))
`endif

`ifndef ENABLE_MISALIGNED_DATA
`define ENABLE_MISALIGNED_DATA 0
`endif
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
`define HAS_MISALIGNED_DATA 1
`else
`define HAS_MISALIGNED_DATA (`ENABLE_MISALIGNED_DATA)
`endif

`ifndef ENABLE_LSU_HOT_CACHE
`define ENABLE_LSU_HOT_CACHE 0
`endif
`ifndef LSU_HOT_CACHE_DEPTH
`define LSU_HOT_CACHE_DEPTH 2
`endif
`ifndef LSU_HOT_CACHE_WAYS
`define LSU_HOT_CACHE_WAYS 1
`endif

// ENABLE_CSR_READ_PREDECODE 控制 CSR 读地址的预译码
// 该功能与分支预测、缓存和流水级配置独立，启用前需确认额外逻辑满足目标时序和面积限制
`ifndef ENABLE_CSR_READ_PREDECODE
`define ENABLE_CSR_READ_PREDECODE 0
`endif

// 以下参数控制 crossbar 两侧的 AXI4-Full 乒乓 FIFO，与 LSU 热缓存独立。
// 每个值都是准确 FIFO 深度：0 为直通，1/2 为一项/两项注册 FIFO。每个
// 启用的边界同时包含 AW、W、B、AR 和 R 五个通道。
`ifndef AXI_PINGPONG_MASTER_STAGES
`define AXI_PINGPONG_MASTER_STAGES 1
`endif
`ifndef AXI_PINGPONG_SLAVE_STAGES
`define AXI_PINGPONG_SLAVE_STAGES 0
`endif
// External NPU ports are optional and require the RV64 physical-address fabric.
`ifndef ENABLE_NPU_AXI
`define ENABLE_NPU_AXI 0
`endif

`ifndef ENABLE_ICACHE
`define ENABLE_ICACHE 0
`endif
`ifndef ICACHE_ENTRIES
`define ICACHE_ENTRIES 64
`endif
`ifndef ICACHE_WAYS
`define ICACHE_WAYS 1
`endif
`ifndef ICACHE_OUTSTANDING_DEPTH
`define ICACHE_OUTSTANDING_DEPTH 2
`endif
`ifndef ICACHE_PREFETCH
`define ICACHE_PREFETCH 1
`endif
`ifndef ENABLE_DCACHE
`define ENABLE_DCACHE 0
`endif
`ifndef DCACHE_ENTRIES
`define DCACHE_ENTRIES 64
`endif
`ifndef DCACHE_WAYS
`define DCACHE_WAYS 2
`endif
`ifndef DCACHE_OUTSTANDING_DEPTH
`define DCACHE_OUTSTANDING_DEPTH 2
`endif
`ifndef DCACHE_PREFETCH
`define DCACHE_PREFETCH 0
`endif

`ifndef BPU_BHT_ENTRIES
`define BPU_BHT_ENTRIES 32
`endif
`ifndef ENABLE_BPU_LOOP_PRED
`define ENABLE_BPU_LOOP_PRED 1
`endif
`ifndef BPU_LOOP_ENTRIES
`define BPU_LOOP_ENTRIES 8
`endif
`ifndef BPU_LOOP_TAG_WIDTH
`define BPU_LOOP_TAG_WIDTH 10
`endif
`ifndef BPU_LOOP_COUNT_WIDTH
`define BPU_LOOP_COUNT_WIDTH 5
`endif
`ifndef ENABLE_BPU_CORR_PRED
`define ENABLE_BPU_CORR_PRED 1
`endif
`ifndef BPU_CORR_HISTORY_ENTRIES
`define BPU_CORR_HISTORY_ENTRIES 32
`endif
`ifndef BPU_CORR_HISTORY_BITS
`define BPU_CORR_HISTORY_BITS 2
`endif
`ifndef BPU_CORR_PHT_ENTRIES
`define BPU_CORR_PHT_ENTRIES 128
`endif
`ifndef BPU_JALR_ENTRIES
`define BPU_JALR_ENTRIES 8
`endif
`ifndef BPU_RAS_DEPTH
`define BPU_RAS_DEPTH 2
`endif
`ifndef ENABLE_BPU_ENHANCED
`define ENABLE_BPU_ENHANCED 0
`endif
`ifndef ENABLE_BPU_TAGE
`define ENABLE_BPU_TAGE 0
`endif
`ifndef BPU_BTB_SETS
`define BPU_BTB_SETS 128
`endif
`ifndef BPU_GSHARE_ENTRIES
`define BPU_GSHARE_ENTRIES 256
`endif
`ifndef BPU_GHR_BITS
`define BPU_GHR_BITS 2
`endif
`ifndef BPU_ENH_RAS_DEPTH
`define BPU_ENH_RAS_DEPTH 2
`endif
`ifndef BPU_TAGE_TABLES
`define BPU_TAGE_TABLES 4
`endif
`ifndef BPU_TAGE_ENTRIES
`define BPU_TAGE_ENTRIES 128
`endif
`ifndef BPU_TAGE_TAG_WIDTH
`define BPU_TAGE_TAG_WIDTH 7
`endif
`ifndef BPU_TAGE_HIST0
`define BPU_TAGE_HIST0 4
`endif
`ifndef BPU_TAGE_HIST1
`define BPU_TAGE_HIST1 8
`endif
`ifndef BPU_TAGE_HIST2
`define BPU_TAGE_HIST2 12
`endif
`ifndef BPU_TAGE_HIST3
`define BPU_TAGE_HIST3 16
`endif

`ifndef ENABLE_PERIP_TIMER
`define ENABLE_PERIP_TIMER 0
`endif
`ifndef ENABLE_PERIP_SPI
`define ENABLE_PERIP_SPI 0
`endif
`ifndef ENABLE_PERIP_I2C0
`define ENABLE_PERIP_I2C0 0
`endif
`ifndef ENABLE_PERIP_I2C1
`define ENABLE_PERIP_I2C1 0
`endif
`ifndef ENABLE_PERIP_UART0
`define ENABLE_PERIP_UART0 1
`endif
`ifndef ENABLE_PERIP_UART1
`define ENABLE_PERIP_UART1 0
`endif
`ifndef ENABLE_PERIP_GPIO0
`define ENABLE_PERIP_GPIO0 1
`endif
`ifndef ENABLE_PERIP_GPIO1
`define ENABLE_PERIP_GPIO1 0
`endif

// 内存和地址配置
`ifndef BOOTROM_ADDR_WIDTH
`define BOOTROM_ADDR_WIDTH 12  // BootROM地址宽度，12位对应4KB
`endif
`ifndef ITCM_ADDR_WIDTH
`define ITCM_ADDR_WIDTH 17  // ITCM地址宽度，17位对应128KiB
`endif
`ifndef DTCM_ADDR_WIDTH
`ifdef JYD_PLATFORM
`define DTCM_ADDR_WIDTH 18  // JYD DRAM 地址范围为0x8010_0000--0x8013_FFFF
`else
`define DTCM_ADDR_WIDTH 16  // DTCM地址宽度，16位对应64KB
`endif
`endif
`ifndef SRAM_ADDR_WIDTH
`define SRAM_ADDR_WIDTH 18  // 统一总线SRAM地址宽度，18位对应256KB
`endif

`ifndef ALKAID_ADDR_WIDTH
// The physical AXI address must be as wide as the architectural integer
// address in the default configurations.  Keeping RV64 on a 32-bit fabric
// silently discarded the high half of load/store and DMA addresses before
// address decode.  Integrations that intentionally implement a narrower
// physical-address space may still override ALKAID_ADDR_WIDTH explicitly.
`define ALKAID_ADDR_WIDTH `XLEN
`endif

// 内存地址规划
`define BOOTROM_BASE_ADDR `ALKAID_ADDR_WIDTH'h0001_0000 // BootROM基地址
`define BOOTROM_SIZE (32'h1 << `BOOTROM_ADDR_WIDTH)     // BootROM大小
`define ITCM_BASE_ADDR `ALKAID_ADDR_WIDTH'h0800_0000    // ITCM基地址
`define ITCM_SIZE (32'h1 << `ITCM_ADDR_WIDTH)           // ITCM大小
`define DTCM_BASE_ADDR `ALKAID_ADDR_WIDTH'h0900_0000    // DTCM基地址
`define DTCM_SIZE (32'h1 << `DTCM_ADDR_WIDTH)           // DTCM大小
`define SRAM_BASE_ADDR `ALKAID_ADDR_WIDTH'h8000_0000    // 统一总线SRAM基地址
`define SRAM_SIZE (32'h1 << `SRAM_ADDR_WIDTH)           // 统一总线SRAM大小
`ifndef DDR_LINUX_ADDR_WIDTH
`define DDR_LINUX_ADDR_WIDTH 27                         // Linux 主存 DRAM 地址宽度：默认 27 位对应 128MB (0x8000_0000..0x87FF_FFFF)
`endif
`define DDR_LINUX_BASE_ADDR `ALKAID_ADDR_WIDTH'h8000_0000 // Linux 主存 DRAM 基地址
`define DDR_LINUX_SIZE (32'h1 << `DDR_LINUX_ADDR_WIDTH)

// 复位向量配置
`define PC_RESET_BOOTROM `BOOTROM_BASE_ADDR // 从BootROM启动时的复位PC
`define PC_RESET_ITCM    `ITCM_BASE_ADDR    // 从ITCM启动时的复位PC
`ifndef PC_RESET_ADDR
`define PC_RESET_ADDR    ((`HAS_LINUX_SOC) ? `PC_RESET_BOOTROM : `PC_RESET_ITCM)
`endif

// APB地址配置
`define APB_ADDR_WIDTH 20  // APB地址宽度，20位
`ifndef APB_BASE_ADDR
`ifdef JYD_PLATFORM
`define APB_BASE_ADDR ((`HAS_LINUX_SOC) ? 32'h1000_0000 : 32'h8020_0000)
`else
`define APB_BASE_ADDR ((`HAS_LINUX_SOC) ? 32'h1000_0000 : 32'h8400_0000)
`endif
`endif
`define APB_SIZE (1 << `APB_ADDR_WIDTH)      // APB大小
`define APB_SLAVE_ADDR_WIDTH 20 // APB从设备地址宽度

// CLINT地址配置
`define CLINT_ADDR_WIDTH 16  // CLINT地址宽度，16位
`define CLINT_BASE_ADDR 32'h0200_0000        // CLINT基地址
`define CLINT_SIZE (1 << `CLINT_ADDR_WIDTH)  // CLINT大小：64KB

// PLIC地址配置（Linux SoC 4MB 含 Context 0/1 0x200000/0x201000；裸机默认 64KB）
`ifndef PLIC_ADDR_WIDTH
`define PLIC_ADDR_WIDTH ((`HAS_LINUX_SOC) ? 22 : 16)
`endif
`define PLIC_BASE_ADDR 32'h0C00_0000         // PLIC基地址
`define PLIC_SIZE (1 << `PLIC_ADDR_WIDTH)    // PLIC大小：64KB

// DEBUG模块地址配置
`define DM_ADDR_WIDTH 12     // DM地址宽度，12位
`define DM_BASE_ADDR 32'h0000_0000           // DM基地址
`define DM_SIZE (1 << `DM_ADDR_WIDTH)        // DM大小：4KB (0x0000_0000 -- 0x0000_0FFF)
`define DM_HALT_ADDR `DM_BASE_ADDR + 32'h0000_0800 // DM HALT寄存器地址

// 内存初始化控制
`ifndef INIT_ITCM
`define INIT_ITCM 0       // 控制ITCM是否初始化，1表示初始化，0表示不初始化
`endif
`ifndef ITCM_INIT_FILE
`define ITCM_INIT_FILE "main_itcm.mem" // ITCM初始化文件路径
`endif

`ifndef INIT_DTCM
`define INIT_DTCM 0       // 控制DTCM是否初始化，1表示初始化，0表示不初始化
`endif
`ifndef DTCM_INIT_FILE
`define DTCM_INIT_FILE "main_dtcm.mem" // DTCM初始化文件路径
`endif
`ifndef DTCM_REGISTER_RDATA
`define DTCM_REGISTER_RDATA 0 // 控制DTCM读数据是否增加一级寄存器
`endif

// 总线宽度定义
`ifndef BUS_DATA_WIDTH
  `ifdef AXI_DATA_WIDTH
    `define BUS_DATA_WIDTH `AXI_DATA_WIDTH
  `else
    `define BUS_DATA_WIDTH `XLEN
  `endif
`endif
`define BUS_ADDR_WIDTH `ALKAID_ADDR_WIDTH
`define BUS_ID_WIDTH 2

`define INST_DATA_WIDTH 32
`define INST_ADDR_WIDTH `ALKAID_ADDR_WIDTH

// 寄存器配置
`define REG_ADDR_WIDTH 5
`define REG_DATA_WIDTH `XLEN
`define DOUBLE_REG_WIDTH 64
`define REG_NUM 32
`define COMMIT_ID_WIDTH 2

// APB 外设地址空间定义（顺序：定时器、SPI、I2C0、I2C1、UART0、UART1、GPIO0、GPIO1）
`define APB_DEV7_ADDR_LOW  20'h00000 // 定时器地址空间起始地址
`define APB_DEV7_ADDR_HIGH 20'h00FFF // 定时器地址空间结束地址，大小为 4KB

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

`ifndef ENABLE_JTAG_DM
`define ENABLE_JTAG_DM 1 // 使能 JTAG 调试模块（抽象指令 + Program Buffer + SBA）
`endif

`define FPGA_SOURCE 1 // FPGA源代码标志
