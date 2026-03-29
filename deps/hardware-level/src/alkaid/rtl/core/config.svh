// 内存和地址配置
`define ITCM_ADDR_WIDTH 17  // ITCM地址宽度，16位对应64KB
`define DTCM_ADDR_WIDTH 16  // DTCM地址宽度，16位对应64KB

`define PC_RESET_ADDR 32'h8000_0000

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
`define BUS_DATA_WIDTH 32
`define BUS_ADDR_WIDTH 32
`define BUS_ID_WIDTH 2

`define INST_DATA_WIDTH 32
`define INST_ADDR_WIDTH 32

// 寄存器配置
`define REG_ADDR_WIDTH 5
`define REG_DATA_WIDTH 32
`define DOUBLE_REG_WIDTH 64
`define REG_NUM 32
`define COMMIT_ID_WIDTH 3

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

// 分支预测配置
`define BTB_WAYS 2          // BTB组相联路数
`define BTB_SETS 128        // BTB组数，必须为2的幂
`define BTB_ENTRIES (`BTB_WAYS*`BTB_SETS)  // BTB总表项数
`define BTB_IDX_WIDTH $clog2(`BTB_SETS)  // BTB组索引位宽
`define BTB_TAG_WIDTH (`INST_ADDR_WIDTH-`BTB_IDX_WIDTH-2)  // BTB标记位宽
`define BHT_ENTRIES 1024     // BHT表项数，必须为2的幂
`define BHT_CNT_WIDTH 2      // 饱和计数器位宽
`define BHT_IDX_WIDTH $clog2(`BHT_ENTRIES)  // BHT索引位宽
`define GHR_WIDTH 16         // 全局历史寄存器位宽
`define RAS_DEPTH 32         // 返回地址栈深度
`define RAS_PTR_WIDTH $clog2(`RAS_DEPTH)  // RAS指针位宽
`define BP_KIND_WIDTH 3      // 预测/更新类型编码位宽
`define LOOP_ENTRIES 16      // loop predictor条目数
`define LOOP_IDX_WIDTH $clog2(`LOOP_ENTRIES)  // loop predictor索引位宽
`define LOOP_CNT_WIDTH 10    // loop predictor迭代计数位宽

// TAGE配置：采用多级历史表做条件分支方向预测
`define TAGE_TABLES 4            // TAGE历史表数量
`define TAGE_TABLE_ENTRIES 256   // 每张TAGE表的表项数，必须为2的幂
`define TAGE_IDX_WIDTH $clog2(`TAGE_TABLE_ENTRIES)  // TAGE组索引位宽
`define TAGE_TAG_WIDTH 8         // TAGE标记位宽
`define TAGE_CTR_WIDTH 2         // TAGE方向计数器位宽
`define TAGE_USEFUL_WIDTH 2      // TAGE useful计数器位宽
`define TAGE_HIST0 4             // 第0张表使用的历史长度
`define TAGE_HIST1 8             // 第1张表使用的历史长度
`define TAGE_HIST2 12            // 第2张表使用的历史长度
`define TAGE_HIST3 16            // 第3张表使用的历史长度
