# Alkaid 处理器片上系统设计文档与验证报告目录

`docs/design` 目录存放 Alkaid 处理器片上系统的模块化硬件与软件设计文档、插图源文件、专题架构说明、可复核的验证报告、综合与性能实测报告以及出版级报告素材，不保存单次试验过程中的临时记录。

## 模块化软硬件设计文档总索引（第 00 章至第 09 章）

本套模块化设计文档共 10 章，其中第 00 章至第 07 章覆盖片上系统硬件架构、处理器流水线各级子模块、存储互联以及片上调试与引导子系统，第 08 章至第 09 章覆盖裸机板级支持包、实时操作系统移植、性能基准测试与软硬件协同验证体系：

| 章节编号 | 所属范畴 | 文档链接 | 覆盖模块与主要内容 |
| :---: | :---: | --- | --- |
| 00 | 硬件架构 | [Alkaid 处理器片上系统总体设计与文档索引](00_soc_system_overview.md) | 片上系统总体架构、参数化配置、三级/四级/五级流水线划分、地址空间规划、总线与中断连接及顶层端口规范 |
| 01 | 硬件架构 | [Alkaid 处理器取指单元与分支预测单元详细设计](01_ifu_bpu.md) | 取指单元、程序计数器生成与更新机制、ITCM 直连路由、压缩指令拼接、基础分支预测器与增强分支预测器设计 |
| 02 | 硬件架构 | [译码、通用寄存器堆与数据冒险检查单元设计文档](02_idu_hdu.md) | 指令保留栈、译码器、译码级间寄存器、通用寄存器堆读写结构、数据冒险检查记分牌与原子指令锁机制 |
| 03 | 硬件架构 | [第 3 章 派遣与地址生成单元（DISPATCH 与 AGU）设计](03_dispatch.md) | 派遣级控制、`commit id` 分配与回收、旁路数据选择、地址生成单元与访存地址预计算 |
| 04 | 硬件架构 | [Alkaid 处理器执行与写回单元设计文档](04_exu_wbu.md) | 算术逻辑单元、分支判定单元、乘法与除法单元、执行旁路缓存、控制状态寄存器通路及多源写回仲裁 |
| 05 | 硬件架构 | [第 5 章 加载存储单元（LSU）设计](05_lsu.md) | 访存请求组织、DTCM 直连路由与早期读解耦、字节选通与数据移位、跨边界访存处理、原子存储操作与 LSU L0 Cache |
| 06 | 硬件架构 | [6. 高速缓存、存储与互联子系统](06_cache_memory_subsys.md) | 原生 AXI4 总线互联、处理器核外部 ICache 与 DCache、五通道乒乓缓冲、片上存储器封装、NPU AXI 主机边界及 AXI 至 APB 桥接 |
| 07 | 硬件架构 | [JTAG 调试子系统与 BootROM 引导机制详细设计文档](07_debug_jtag_bootrom.md) | JTAG DTM/DM v0.13.2、抽象指令与程序缓存、系统总线访问（SBA）仲裁、片上只读 BootROM 及 QSPI Flash 冷启动流程 |
| 08 | 软件架构 | [第 08 章 软件板级支持包（BSP）与底层驱动架构设计](08_software_bsp_architecture.md) | 裸机启动汇编与链接脚本、ITCM/DTCM/SRAM 内存区域布局、CLINT/PLIC 中断分发、APB 外设驱动抽象层及下载邮箱协议 |
| 09 | 软件与验证 | [RT-Thread Nano 实时操作系统移植、基准测试与软硬件协同验证](09_rtos_benchmarks_verif.md) | RT-Thread Nano 裁剪与板级适配、RISC-V 上下文切换汇编机理、CoreMark 与 Dhrystone 基准移植、Verilator/ISA/覆盖率回归与 OpenOCD+GDB 联合调试 |

### 插图资源目录说明（`figures/`）

`docs/design/figures/` 目录统一归档上述 10 章模块化设计文档引用的矢量与位图资源，每张图均同步保存可编辑源文件与渲染产物（`.svg` 与 `.png`）：

- **硬件与系统架构图（`.drawio`）**：包含系统总体与微架构框图（`soc_arch`、`core_arch`、`ifu_bpu_arch`、`idu_hdu_arch`、`dispatch_arch`、`exu_wbu_arch`、`lsu_arch`、`cache_subsys_arch`、`jtag_dm_arch`、`bootrom_boot_flow`）。
- **软件栈与验证流程图（`.drawio`）**：包含软件分层、内存映射、中断流转、实时操作系统移植架构与协同验证流程（`sw_bsp_stack`、`sw_boot_memory_map`、`sw_trap_flow`、`rtthread_nano_arch`、`sw_verif_flow`）。
- **硬件接口与流水线时序图（WaveDrom `.json`）**：包含总线、中断、取指、译码、派遣、执行写回、访存、缓存及 JTAG DMI 18 组周期级时序波形图。

## 专题设计说明

- [架构改进与设计文档同步说明](architecture_update_report.md)：列出受影响模块、接口、配置参数和各设计文档的同步内容
- [单表增强 BPU 设计](single_table_bpu_refactor.md)：当前单表查询时序、恢复路径与旧多表结构的对比
- [Cache 设计说明](axi_ingress_cache.md)：AXI4-Lite Cache、乒乓缓存、ICache、DCache 与 LSU L0 Cache 的结构和边界
- [P3/P4 参数化流水线设计报告](p3_p4_pipeline_design_report.md)：三级、四级和五级流水线的寄存器边界与模块结构差异
- [可配置流水线配置档](pipeline_profiles.md)：流水线配置、验收指标和性能参考数据
- [NPU AXI 接口说明](npu_axi_attachment.md)：异构 NPU 64 位 AXI4-Full 主从接口配置与边界约定

## 验证报告

- [Alkaid CPU 验证报告](verification_report.md)：配置档、功能列表、测试用例、覆盖率结果与证据路径
- [源码行覆盖率审计](line_coverage_audit.md)：未命中源码行的分类、补充用例和审计结果

## 综合、时序与面积报告

- [Vivado A200T P3/P4/P5 综合、实现与 CoreMark 报告](vivado_a200t_matrix_report.md)：矩阵综合、实现时序和性能结果
- [RTL 结构检查器设计](rtl_structure_checker_design.md)：结构分析结果与 Vivado 时序结果的对照方法

## 出版报告素材

- [Alkaid CPU 设计报告 Markdown 稿](report.md)：出版级报告正文素材
- `Alkaid_CPU_design_report.docx.docx` 与 `report_direct.docx`：Word 格式设计报告
- `report_direct.pdf`：PDF 格式设计报告
- `media/`：报告插图资源

## 目录边界

已经不再使用的设计版本统一放在 [`../history/`](../history/)，实验计划、候选方案比较、被拒绝方案与过程性阶段检查点记录统一放在 [`../log/`](../log/)。验证脚本、测试平台、第三方源码与机器生成的 VDB、覆盖率报告、仿真日志仍保留在 `verif/` 与 `build/` 目录的原位置。
