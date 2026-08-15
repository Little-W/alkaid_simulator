# Alkaid RISC-V CPU 仿真与 FPGA 工程环境

## 项目简介

Alkaid 是一个面向 FPGA 实现的可配置 RISC-V 处理器项目。本仓库提供 RTL、裸机软件、RT-Thread/RT-Thread Nano 软件环境、RISC-V ISA 测试、CoreMark/Dhrystone 性能测试，以及 Vivado IP 同步、综合和实现脚本。

处理器 RTL 位于 `deps/hardware-level/src/alkaid/`。Vivado IP 工程同步脚本会将 RTL 和参数配置同步到外部 IP 仓库，用于 block design 集成。

## 主要功能

- Verilator 仿真模型编译与运行。
- RV32/RV64 可配置数据宽度。
- 支持 RV32IM/RV64IM 基础配置。
- 可选指令集扩展：A、C、Zba、Zbb、Zbs。
- 可选非对齐数据访问、LSU hot cache、基础分支预测、增强分支预测、TAGE 预测器。
- 裸机 C 程序、汇编程序、CoreMark、Dhrystone、RT-Thread、RT-Thread Nano 仿真。
- RISC-V ISA 测试批量编译和回归运行。
- Vivado SoC IP 同步、OOC 综合、顶层综合、实现和时序/资源报告生成。
- 可参数化外设开关、存储初始化文件和 Vivado IP GUI 设置。

## 目录结构

```text
.
├── Makefile
├── make.conf
├── README.md
├── build/
├── c_src/
├── deps/
│   ├── hardware-level/
│   │   └── src/alkaid/
│   ├── software-level/
│   │   ├── bsp/
│   │   ├── test/
│   │   │   ├── coremark/
│   │   │   ├── dhrystone/
│   │   │   └── isa_test/
│   │   ├── rt-thread/
│   │   └── rt-thread-nano/
│   └── tools/
└── docs/
```

## 环境要求

本项目只面向 Linux 环境。建议使用 Ubuntu 22.04 或 openSUSE Tumbleweed。

基础依赖包括：

- GNU make
- GCC/G++
- Verilator
- libelf 开发库，例如 Ubuntu 下安装 `libelf-dev`
- gtkwave，可选，用于查看波形
- Vivado 2024.2，可选，用于 FPGA IP、综合和实现

RISC-V GCC 工具链默认从 `deps/software-level/bin/` 下使用。首次运行相关构建目标时，项目脚本会按本地配置准备依赖工具。

## 常用命令

### 仿真模型

| 命令 | 说明 |
| --- | --- |
| `make alkaid` | 编译默认仿真模型 |
| `make alkaid_no_timeout` | 编译关闭测试超时的仿真模型，常用于性能测试或 RTOS 仿真 |
| `make clean` | 删除构建产物 |

### ISA 测试

运行当前配置支持的全部 ISA 测试：

```bash
make test_all
```

运行 RV32 全扩展 ISA 测试：

```bash
make test_all XLEN=32 ENABLE_C=1 ENABLE_A=1 ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1 ENABLE_MISALIGNED_DATA=1
```

运行 RV64 全扩展 ISA 测试：

```bash
make test_all XLEN=64 ENABLE_C=1 ENABLE_A=1 ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1 ENABLE_MISALIGNED_DATA=1
```

按类别运行：

```bash
make test_all TESTCASE=ui
make test_all TESTCASE=um
make test_all TESTCASE=mi
make test_all TESTCASE=uc ENABLE_C=1
make test_all TESTCASE=ua ENABLE_A=1
make test_all TESTCASE=uz ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1
```

运行单个测试：

```bash
make test TESTCASE=rv32ui-p-add
make test TESTCASE=rv32um-p-div
```

测试类别说明：

| 类别 | 说明 |
| --- | --- |
| `ui` | 基本整数指令测试 |
| `um` | M 扩展乘除法指令测试 |
| `mi` | 机器模式和 CSR 相关测试 |
| `uc` | C 压缩指令测试，需要 `ENABLE_C=1` |
| `ua` | A 原子指令测试，需要 `ENABLE_A=1` |
| `uz` | Zba/Zbb/Zbs 位操作扩展测试 |

测试日志输出到 `build/test_out/`。

### 裸机程序与性能测试

| 命令 | 说明 |
| --- | --- |
| `make asm` | 编译 `c_src/` 下的汇编测试程序 |
| `make run PROGRAM_NAME=test` | 运行已编译的汇编程序 |
| `make c_src` | 编译裸机 C 程序 |
| `make run_csrc` | 编译并仿真裸机 C 程序 |
| `make coremark` | 编译并仿真 CoreMark |
| `make dhrystone` | 编译并仿真 Dhrystone |

常用性能配置可以直接通过命令行参数传入：

```bash
make coremark ENABLE_LSU_HOT_CACHE=1 ENABLE_BPU_ENHANCED=1 ENABLE_BPU_TAGE=1 ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1
```

### RT-Thread

| 命令 | 说明 |
| --- | --- |
| `make build_rt_thread` | 编译 RT-Thread |
| `make sim_rt_thread` | 编译并仿真 RT-Thread |
| `make rt_thread_nano` | 编译并仿真 RT-Thread Nano |
| `make menuconfig` | 进入 RT-Thread 配置界面 |
| `make pkgs_update` | 更新 RT-Thread 软件包 |

RT-Thread Nano 温湿度气压/OLED MSH 应用：

- 应用位于 `deps/software-level/rt-thread-nano/applications/thp/`。
- 默认使用 GPIO0[18] 作为 I2C SCL，GPIO0[19] 作为 I2C SDA。
- OLED 默认地址为 `0x3c`，按 SSD1306 128x64 页面模式刷新，整页连续写入以减少 I2C 开销。
- 传感器驱动按旧工程当前使用的 4 款移植：AHT30(`0x38`)、HDC3020(`0x44`)、BME280(`0x76/0x77`，旧工程默认 `0x77`)、BME680(`0x76/0x77`，旧工程默认 `0x76`)。
- `thp` 会读取所有已探测到的上述传感器，终端逐行打印，OLED 以紧凑格式刷新一次。

进入 MSH 后可使用：

```text
thp                 # 读取一次温湿度气压数据，打印到终端，并刷新一次 OLED
thp read            # 同上
thp <seconds>       # 按指定秒数间隔后台刷新 OLED
thp auto <seconds>  # 同上
thp off             # 关闭后台 OLED 刷新
thp status          # 查看后台刷新状态和最近一次读数
thp reset           # 清除传感器在线状态，下次读取时重新初始化
```

若只调试 MSH 外设应用、不想先跑 CoreMark，可在原有 `make rt_thread_nano ...` 参数后追加 `RT_NANO_AUTORUN_COREMARK=0`。

RT-Thread Nano CoreMark 分支预测实时统计：

```bash
stdbuf -oL -eL make rt_thread_nano DUMPWAVE=0 XLEN=32 \
  ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1 \
  ENABLE_MISALIGNED_DATA=1 \
  ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64 \
  ENABLE_BPU_ENHANCED=1 ENABLE_BPU_TAGE=1 \
  BRANCH_STATS=1 2>&1 | tee build/rtt_branch_stats.log
```

`BRANCH_STATS=1` 会自动从 `build/rt_thread_nano_tmp/main.dump` 提取 CoreMark 计时区的 `start_time`/`stop_time` PC，并向仿真传入 `+coremark_start_pc`、`+coremark_stop_pc` 和 `+branch_stats_live`。当 log 出现 `TIMED_BRANCH_SNAPSHOT` 后，分支预测统计已经按 CoreMark timed region 固化并 flush 到输出，此时即使手动结束仿真，log 中的结果也是有效的。

示例输出：

```text
TIMED_BRANCH_SNAPSHOT: total=50868726 cond=47422740 pred=19236558 rollback=1504453 false_pos=1504453 false_neg=2714368 miss=4218821 correct=43203919 accuracy=91.1038%
Iterations/Sec   : 359.358226
[0]crcfinal      : 0xd340
```

字段含义：

| 字段 | 说明 |
| --- | --- |
| `cond` | CoreMark 计时区内条件分支数 |
| `pred` | 预测为跳转的分支数 |
| `false_pos` | 预测跳转但实际不跳转 |
| `false_neg` | 未预测跳转但实际跳转 |
| `miss` | `false_pos + false_neg` |
| `correct` | `cond - miss` |
| `accuracy` | `correct / cond` |

若需要逐条打印分支误判调试信息，可额外加入 `BRANCH_DBG=1`，但输出会明显增多。

### Vivado FPGA 工程

Vivado 相关路径默认在 `make.conf` 和 `Makefile` 中配置。常用目标如下：

| 命令 | 说明 |
| --- | --- |
| `make vivado_alkaid_soc_sync_rtl` | 将 RTL 同步到 Vivado IP 源码目录 |
| `make vivado_alkaid_soc_sync_ip` | 刷新 IP 参数、XGUI 和 block design 生成文件 |
| `make vivado_alkaid_soc_ip_synth` | 运行 Alkaid SoC IP OOC 综合 |
| `make vivado_alkaid_soc_synth` | 运行 SoC wrapper 综合 |
| `make vivado_alkaid_soc_impl` | 运行实现并生成时序/资源报告 |
| `make vivado_alkaid_soc` | 顺序执行 IP 同步、综合和实现 |

示例：

```bash
make vivado_alkaid_soc VIVADO_MAX_THREADS=2
```

## 配置参数

主要参数可在 `make.conf` 中修改，也可以在命令行覆盖。

| 参数 | 说明 | 默认值 |
| --- | --- | --- |
| `XLEN` | 数据宽度，支持 `32` 或 `64` | `32` |
| `ENABLE_C` | 启用 C 压缩指令扩展 | `0` |
| `ENABLE_A` | 启用 A 原子指令扩展 | `0` |
| `ENABLE_ZBA` | 启用 Zba 位操作扩展 | `0` |
| `ENABLE_ZBB` | 启用 Zbb 位操作扩展 | `0` |
| `ENABLE_ZBS` | 启用 Zbs 位操作扩展 | `0` |
| `ENABLE_ZBC` | 启用 Zbc 无进位乘法扩展 | `0` |
| `ENABLE_MISALIGNED_DATA` | 启用非对齐数据访问 | `0` |
| `ENABLE_LSU_HOT_CACHE` | 启用 LSU hot cache | `0` |
| `LSU_HOT_CACHE_DEPTH` | LSU hot cache 表项数 | `2` |
| `ENABLE_ICACHE` | 启用 AXI M0 只读指令缓存 | `0` |
| `ICACHE_ENTRIES` | AXI M0 指令缓存所有路合计的缓存行数，2 到 2048 的二次幂 | `64` |
| `ICACHE_WAYS` | AXI M0 指令缓存相联路数，支持 `1` 或 `2` | `1` |
| `ICACHE_OUTSTANDING_DEPTH` | ICache 未命中读 FIFO 深度，支持 `1` 到 `4` | `2` |
| `ICACHE_PREFETCH` | ICache 相邻字预取开关 | `1` |
| `ENABLE_DCACHE` | 启用 AXI M1 写直达数据缓存 | `0` |
| `DCACHE_ENTRIES` | AXI M1 数据缓存所有路合计的缓存行数，2 到 2048 的二次幂 | `64` |
| `DCACHE_WAYS` | AXI M1 数据缓存相联路数，支持 `1` 或 `2` | `2` |
| `DCACHE_OUTSTANDING_DEPTH` | DCache 未命中读 FIFO 深度，支持 `1` 到 `4` | `2` |
| `ENABLE_BPU_LOOP_PRED` | 启用循环计数预测器 | `1` |
| `ENABLE_BPU_CORR_PRED` | 启用二级历史预测器 | `1` |
| `ENABLE_BPU_ENHANCED` | 启用增强分支预测器 | `0` |
| `ENABLE_BPU_TAGE` | 在增强分支预测器中启用 TAGE | `0` |
| `BRANCH_STATS` | 为 CoreMark/RT-Thread Nano CoreMark 打开 timed region 分支预测快照 | `0` |
| `BRANCH_DBG` | 打印逐条分支误判调试信息，并隐式启用 timed region PC 提取 | `0` |
| `INIT_ITCM` | 启用指令存储初始化文件 | `0` |
| `INIT_DTCM` | 启用数据存储初始化文件 | `0` |

示例：

```bash
make test_all XLEN=32 ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1
make coremark ENABLE_LSU_HOT_CACHE=1 ENABLE_BPU_ENHANCED=1 ENABLE_ZBC=1
```

## 输出文件

常见输出目录：

| 路径 | 内容 |
| --- | --- |
| `build/test_compiled/` | ISA 测试 ELF、dump、bin、mem 和 verilog 文件 |
| `build/test_out/` | ISA 测试运行日志 |
| `build/sim_out/` | 仿真输出、波形和运行日志 |
| `build/coremark_tmp/` | CoreMark 编译产物 |
| `build/dhrystone_tmp/` | Dhrystone 编译产物 |
| `build/alkaid_ooc_reports/` | Vivado OOC 综合报告 |
| `build/alkaid_impl_reports/` | Vivado 实现报告 |

## 注意事项

- 指令集扩展测试只会在对应开关启用后编译和运行。
- `ENABLE_MISALIGNED_DATA=0` 时，非对齐数据访问相关测试会被过滤。
- `ENABLE_BPU_TAGE=1` 需要同时设置 `ENABLE_BPU_ENHANCED=1` 才会生效。
- `make test_all` 会重新编译仿真模型和 ISA 测试，运行时间较长。
- Vivado GUI 已打开时，IP XGUI Tcl 可能被缓存；更新 IP GUI 后需要刷新 IP Catalog 或重新打开 Customize IP 窗口。
