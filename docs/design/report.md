<img src="media/image1.png" style="width:2.81944in;height:1.82778in" />

第十届

全国大学生集成电路创新创业大赛

报告类型： <u>CPU设计文档</u>

参赛杯赛： <u>七星微杯</u>

作品名称： <u>基于RISC-V的高性能CPU设计及FPGA验证</u>

队伍编号： <u>CICC1002212</u>

团队名称： <u>组一辈子乐队</u>

## 目录

- [快速预览](#快速预览)
  - [一、 作品概览与设计定位](#一-作品概览与设计定位)
  - [二、 核心微架构创新点](#二-核心微架构创新点)
  - [三、 性能实现结果](#三-性能实现结果)
  - [四、 THP 外设应用与硬件实现预览](#四-thp-外设应用与硬件实现预览)
  - [五、 系统级完备性与软硬协同验证](#五-系统级完备性与软硬协同验证)
- [RISC-V CPU 设计介绍](#risc-v-cpu-设计介绍)
  - [1 项目概述](#1-项目概述)
    - [1.1 项目目录结构与配置组织](#11-项目目录结构与配置组织)
    - [1.2 硬件环境与 FPGA 目标平台](#12-硬件环境与-fpga-目标平台)
  - [2 CPU 顶层接口](#2-cpu-顶层接口)
    - [2.1 时钟及复位](#21-时钟及复位)
    - [2.2 中断向量输入接口](#22-中断向量输入接口)
    - [2.3 AXI 接口](#23-axi-接口)
  - [3 数据流](#3-数据流)
  - [4 时钟、复位和初始化](#4-时钟复位和初始化)
  - [5 子模块描述](#5-子模块描述)
    - [5.1 IFU](#51-ifu)
    - [5.2 IDU](#52-idu)
    - [5.3 Dispatch](#53-dispatch)
    - [5.4 EXU](#54-exu)
    - [5.5 WBU](#55-wbu)
    - [5.6 GPR](#56-gpr)
    - [5.7 CSR](#57-csr)
    - [5.8 中断与异常处理系统](#58-中断与异常处理系统)
    - [5.9 AXI 互连模块](#59-axi-互连模块)
    - [5.10 外设模块](#510-外设模块)
  - [6 分支预测参数化设计与对比](#6-分支预测参数化设计与对比)
    - [6.1 参数化范围与配置传递](#61-参数化范围与配置传递)
    - [6.2 基础轻量 BPU](#62-基础轻量-bpu)
    - [6.3 增强 BPU 与可选 TAGE 设计](#63-增强-bpu-与可选-tage-设计)
    - [6.4 流水线信号传递与回写通路](#64-流水线信号传递与回写通路)
    - [6.5 参数化配置对比与设计结论](#65-参数化配置对比与设计结论)
  - [7 时序收敛优化设计](#7-时序收敛优化设计)
    - [7.1 关键路径来源分析](#71-关键路径来源分析)
    - [7.2 级间寄存器与组合逻辑路径拆分](#72-级间寄存器与组合逻辑路径拆分)
    - [7.3 面积优化与参数默认值策略](#73-面积优化与参数默认值策略)
    - [7.4 PPA 指标读取与评估方法](#74-ppa-指标读取与评估方法)
  - [8 流水线冒险与控制设计](#8-流水线冒险与控制设计)
    - [8.1 RAW/WAW/结构冒险分类](#81-rawwaw结构冒险分类)
    - [8.2 单项等待槽状态机](#82-单项等待槽状态机)
    - [8.3 加载后分支瓶颈与轻量缓存策略](#83-加载后分支瓶颈与轻量缓存策略)
    - [8.4 冲刷、异常、中断与接口兼容](#84-冲刷异常中断与接口兼容)
- [RISC-V CPU 软件设计介绍](#risc-v-cpu-软件设计介绍)
  - [1 裸机 BSP 设计](#1-裸机-bsp-设计)
    - [1.1 概述](#11-概述)
    - [1.2 系统启动流程设计](#12-系统启动流程设计)
    - [1.3 CLINT 驱动设计与实现](#13-clint-驱动设计与实现)
    - [1.4 软件中断机制](#14-软件中断机制)
    - [1.5 定时器中断实现](#15-定时器中断实现)
    - [1.6 PLIC 驱动设计与实现](#16-plic-驱动设计与实现)
    - [1.7 中断优先级管理](#17-中断优先级管理)
    - [1.8 APB 外设驱动与引脚复用](#18-apb-外设驱动与引脚复用)
    - [1.9 中断异常处理机制](#19-中断异常处理机制)
    - [1.10 内存管理设计](#110-内存管理设计)
    - [1.11 系统集成与测试](#111-系统集成与测试)
    - [1.12 BSP 覆盖范围](#112-bsp-覆盖范围)
  - [2 编译器优化](#2-编译器优化)
    - [2.1 -mcpu=alkaid 与 ISA 选择](#21--mcpualkaid-与-isa-选择)
    - [2.2 微架构注册与调度参数](#22-微架构注册与调度参数)
    - [2.3 指令调度参数与融合策略](#23-指令调度参数与融合策略)
    - [2.4 流水线资源与冒险建模](#24-流水线资源与冒险建模)
    - [2.5 分支预测与控制转移建模](#25-分支预测与控制转移建模)
    - [2.6 软硬协同收益评估](#26-软硬协同收益评估)
  - [3 RT-Thread Nano 操作系统移植](#3-rt-thread-nano-操作系统移植)
    - [3.1 概述](#31-概述)
    - [3.2 libcpu 移植适配](#32-libcpu-移植适配)
    - [3.3 BSP 初始化与中断接入](#33-bsp-初始化与中断接入)
    - [3.4 UART 控制台与串口设备](#34-uart-控制台与串口设备)
    - [3.5 堆区、组件初始化与 finsh/MSH 命令行](#35-堆区组件初始化与-finshmsh-命令行)
    - [3.6 温湿度气压/OLED MSH 应用](#36-温湿度气压oled-msh-应用)
    - [3.7 移植结果](#37-移植结果)
- [RISC-V CPU 性能与验证报告](#risc-v-cpu-性能与验证报告)
  - [1. 验证平台介绍](#1-验证平台介绍)
    - [1.1 仿真工具介绍](#11-仿真工具介绍)
    - [1.2 Testbench 说明](#12-testbench-说明)
    - [1.3 验证平台说明](#13-验证平台说明)
    - [1.4 被测处理器与验证关注点](#14-被测处理器与验证关注点)
  - [2. 模块级仿真与验证](#2-模块级仿真与验证)
    - [2.1 模块级验证概述](#21-模块级验证概述)
    - [2.2 模块清单与关键模块说明](#22-模块清单与关键模块说明)
      - [2.2.1 Feature list](#221-feature-list)
      - [2.2.2 Test case list](#222-test-case-list)
    - [2.3 验证环境搭建](#23-验证环境搭建)
    - [2.4 各模块验证报告](#24-各模块验证报告)
    - [2.5 各模块仿真部分波形](#25-各模块仿真部分波形)
    - [2.6 TB自动比对结果](#26-tb自动比对结果)
    - [2.7 自动回归、差分与覆盖率签核](#27-自动回归差分与覆盖率签核)
  - [3. 系统级仿真与验证](#3-系统级仿真与验证)
    - [3.1 官方指令集测试](#31-官方指令集测试)
    - [3.2 裸机 CoreMark 测试](#32-裸机-coremark-测试)
    - [3.3 RT-Thread UTest测试](#33-rt-thread-utest测试)
  - [4. 测试用例说明](#4-测试用例说明)
    - [4.1 指令程序测试介绍](#41-指令程序测试介绍)
    - [4.2 指令程序](#42-指令程序)
    - [4.3 上板运行流程说明](#43-上板运行流程说明)
  - [5. 测试结果](#5-测试结果)
    - [5.1 RISC-V 官方指令集测试结果](#51-risc-v-官方指令集测试结果)
    - [5.2 裸机 CoreMark 测试结果](#52-裸机-coremark-测试结果)
    - [5.3 RT-Thread UTest测试结果](#53-rt-thread-utest测试结果)
    - [5.4 上板性能验证报告](#54-上板性能验证报告)
    - [5.5 验证结果总结说明](#55-验证结果总结说明)

# 快速预览

## 一、 作品概览与设计定位

Alkaid 是一款面向 FPGA 实现和 IP 复用场景所设计的高度可配置 RISC-V 处理器与 SoC。设计将指令集扩展、分支预测结构、访存特性、外设端口、存储初始化等统一纳入参数化配置，使同一套 RTL 代码能够根据目标应用裁剪为不同面积、性能和外设组合。处理器基础配置为 RV32IM + Zicsr，可通过参数配置扩展到 RV64IM、C/A、Zba/Zbb/Zbs、启用非对齐访存、LSU 热点缓存、增强版分支预测、TAGE 以及实现外设模块的裁剪。

## 二、 核心微架构创新点

- 轻度乱序单发射、有限乱序完成的五级流水线：

处理器主干由 IFU、IDU、Dispatch、EXU、WBU 组成。Dispatch 除转换译码结果到uop外，还负责完成发射指令的选择、RAW/WAW/结构/顺序冒险判断、提交 ID 分配、单项发射等待槽排队、地址预计算和旁路控制信号的生成。EXU 内部包含 ALU、BRU、LSU、MUL、DIV、CSR 等执行单元，长延迟操作可以在不破坏顺序语义的前提下晚于年轻短指令写回，WBU 负责写回仲裁和架构状态更新。

HDU 内部实现 4 个提交 ID 槽位，记录未完成写回的 rd、执行类型、最新写者标志以及 ALU/LSU/MUL 旁路暂存区就绪状态。Dispatch 的一项单项等待槽保存暂时不能发射的旧指令、依赖提交 ID 和已捕获操作数；当 EXU 或 WBU 输出真实完成信号时，等待槽可以被唤醒。相较完整 ROB，该结构的状态规模较小，同时覆盖 CoreMark 中高频的短距离 RAW、WAW 重叠和长指令旁路需求。

- 参数化设计：

处理器通过统一配置参数控制指令集、访存能力、分支预测结构和 SoC 外设。基础配置为 RV32IM + Zicsr，XLEN 可扩展到 RV64，C/A、Zba/Zbb/Zbs、非对齐访存、LSU 热点缓存、存储初始化和外设实例均由参数配置。分支预测也采用条件生成实现：基础 BPU 面向面积约束，包含静态偏置、可选循环预测器、可选相关方向预测、JALR 目标缓存和 RAS；增强版 BPU 由 `ENABLE_BPU_ENHANCED` 生成，包含 BTB、GShare、增强 RAS 和预测元数据；TAGE 作为增强 BPU 下的独立可选项，由 `ENABLE_BPU_TAGE` 与表项参数控制。相关功能关闭时，对应表项、流水载荷字段、选择器和外设端口不生成。

- 短距离依赖与热点访存优化：

性能优化微架构围绕短距离 RAW 依赖、加载指令结果被后继条件分支读取、以及分支预测错误后的取指重定向和错误路径指令清除展开。ALU/LSU/MUL 结果通过 EXU 局部旁路暂存区被后继 ALU、BRU、MUL 和访存指令直接使用，Dispatch 侧只携带提交 ID、就绪状态和旁路选择编码；MEM/JALR 地址依赖由 AGU 前递保持在 Dispatch 内解决，避免等待 GPR 写回。LSU 热点缓存采用 Dispatch 影子标签加 EXU 数据体的实现方式，并按直接映射结构组织表项；命中数据与普通 LSU 读返回数据一样写入 EXU 局部旁路和 WBU，用较小硬件开销减少条件分支等待前序加载结果的次数。

## 三、 性能实现结果

Alkaid 当前给出默认配置和性能优先配置两组结果。CoreMark 采用 CoreMark/MHz 归一化指标；Dhrystone 采用 DMIPS/MHz 归一化指标。

|  测试项   |        默认配置         |      性能优先配置       |
|:---------:|:-----------------------:|:-----------------------:|
| CoreMark  | `3.316002 CoreMark/MHz` | `3.590303 CoreMark/MHz` |
| Dhrystone |    `1.817 DMIPS/MHz`    |    `1.778 DMIPS/MHz`    |

性能优先配置打开 C/A 扩展、Zba 地址生成扩展、Zbb 基础位操作扩展、Zbs 单比特操作扩展、非对齐访存、LSU 热点缓存、增强版 BPU 和 TAGE。该配置下 CoreMark 取得当前最高结果。Dhrystone 在默认配置下更高，说明该测试对上述可选功能的动态收益有限，额外预测与访存控制结构没有形成稳定加速。

FPGA 完整实现以 Artix-7 xc7a200tfbg484-3、100 MHz CPU 时钟为目标。默认配置完成布线后 u_core 为 4021 个 Slice LUT，WNS 为 0.460 ns；性能优先配置完成布线后 u_core 为 7675 个 Slice LUT，WNS 为 0.499 ns。SoC 总资源、CPU 核资源和时序结果见 7.4。

## 四、 THP 外设应用与硬件实现预览

为验证 Alkaid SoC 在真实嵌入式外设场景下的系统承载能力，本项目在 RT-Thread Nano 移植基础上实现了温湿度气压传感器与 OLED 显示应用，记为 THP 应用。该应用不是单一外设读写示例，而是将环境传感器采集、I2C 总线访问、GPIO 引脚复用、UART 控制台输出、OLED 页面刷新、RTOS 线程调度和 MSH 命令交互组合为一条完整的应用链路，用于展示处理器从底层硬件接口到上层应用软件的协同工作能力。THP 应用的硬件连接以 GPIO0\[18\] 作为 I2C SCL、GPIO0\[19\] 作为 I2C SDA，外接 AHT30、HDC3020、BME280、BME680 等环境传感器以及 SSD1306 OLED 显示模块。传感器侧覆盖温度、湿度、气压及气体电阻等环境量读取，OLED 侧用于显示最新采样结果。应用支持两种 I2C 后端：在软件 I2C 模式下，GPIO0\[18:19\] 作为普通 GPIO 通过输入/输出方向切换模拟开漏总线行为；在硬件 I2C 模式下，软件通过 GPIO0.IOFCFG 将 GPIO0\[18:19\] 复用为 I2C0 SCL/SDA，由挂接在 AXI2APB 后端的 APB I2C0 控制器产生 START、WRITE、READ、STOP 等总线时序。

软件层面，THP 应用由 MSH 命令层、I2C 抽象层、传感器适配层和 OLED 显示层组成。用户在 RT-Thread MSH 中输入 thp、thp read、thp auto、thp status 等命令后，系统会自动完成I2C 设备探测、在线传感器识别、原始数据读取、物理量换算、UART 终端打印和 OLED 刷新。该设计使 THP 应用既能作为板级外设调试入口，也能作为 Alkaid SoC 运行 RTOS 应用的综合展示用例。

## 五、 系统级完备性与软硬协同验证

处理器采用 AXI4-Lite 协议主接口访问指令和数据空间。IFU 通过 M0 只读主接口访问 IMEM/u_imem 指令存储器从设备，LSU 通过 M1 读写主接口访问 DMEM/u_dmem 数据存储器从设备、CLINT、PLIC 和 APB 外设。SoC 层面集成 CLINT、PLIC、AXI 互连、AXI2APB 桥、UART/GPIO/Timer/SPI/I2C 外设，以及 u_imem/u_dmem 初始化参数。Vivado IP GUI 中的指令集、BPU、LSU、外设和存储初始化参数需要与 make.conf、config.svh、alkaid_soc_top 参数保持一致。

软件侧包含裸机 BSP、CLINT/PLIC/UART/GPIO/SPI/I2C/Timer 驱动、GPIO0.IOFCFG 引脚复用驱动、CoreMark 移植、Dhrystone移植、RT-Thread Nano BSP 和 Alkaid GCC -mtune 模型。BSP 通过 startup.S、链接脚本和 MMIO 驱动完成从复位到 main 或 RT-Thread 内核入口的启动流程；RT-Thread Nano 通过 CLINT 定时器节拍、软件中断、PLIC 外部中断和 UART 控制台完成基本实时系统运行。

# RISC-V CPU 设计介绍

## 1 项目概述

本项目设计并实现了一个基础配置为 RV32IM + Zicsr、可参数化扩展到 RV64/C/A/Zba/Zbb/Zbs 的 Alkaid RISC-V CPU 与 SoC。设计的核心目的不是单纯堆叠单点功能，而是形成可作为 FPGA IP 交付的统一配置模型：ISA 扩展、分支预测结构、LSU 特性、外设实例、SoC 顶层端口、存储初始化和 Vivado GUI 设置均通过参数传递和条件生成结构保持一致。CPU 在功能正确的基础上重点解决三类工程问题：经 AXI4-Lite 访问的同步存储器带来的取指/访存延迟、有限硬件开销下的流水线冒险解除、以及 FPGA 实现时的面积与时序收敛。指令集扩展、分支预测、LSU 热点缓存、非对齐访存、外设和存储初始化均由统一配置通路控制。

作品设计特色如下：

1. 指令集支持：基础配置覆盖 RV32I 基础整数、RV32M 乘除扩展和 Zicsr；通过参数支持 RV64、C、A、Zba、Zbb、Zbs 等扩展。扩展关闭时，相应译码、流水载荷、执行单元控制和 GUI 参数不生成。
2. 流水线结构：采用取指、译码、分发、执行/写回五级组织；Dispatch 独立承担操作数选择、执行单元分发、冒险检测和部分地址预计算。
3. 乱序写回与状态追踪：长延迟乘除、访存和普通 ALU 指令可按完成时机写回，HDU/ITB 通过目的寄存器和提交 ID 跟踪 RAW/WAW 相关。
4. 数据旁路优化：ALU、LSU、MUL 结果通过 EXU 局部旁路暂存区、Dispatch AGU 前递保持和 WBU 提交前递分层传递。地址类 RAW 在 Dispatch 侧解决，执行级操作数尽量在 EXU 内部局部选择，减少跨模块组合长路径。
5. 总线与外设：取指和数据访存通过 AXI 互连连接 IMEM/u_imem、DMEM/u_dmem、APB、CLINT、PLIC 及 UART/GPIO/Timer/SPI/I2C 等可选外设，并使用未完成事务跟踪与 FIFO 缓冲提升吞吐。
6. 分支预测：基础 BPU 使用小型 BHT、静态偏置、循环预测器、相关方向预测、JALR 目标缓存和 RAS；增强 BPU 使用 BTB + GShare + 增强 RAS，可选 TAGE。增强结构通过条件生成实现，关闭时不实例化相关表项和控制逻辑。
7. 验证流程：使用 Verilator、RISC-V GNU Toolchain、GNU Make 和 GTKWave 建立自动化平台，结合官方测试、CoreMark、RT-Thread UTest 与 FPGA 结果检查功能和性能。

本设计的 SoC 架构如表1 所示。

<figure>
<img src="media/image2.png" style="width:4.74028in;height:3.26528in" />
<figcaption><p>图1 SoC 架构示意图</p></figcaption>
</figure>

本 CPU 设计实现了参数化分支预测单元（BPU），执行单元集成分支运算单元（BRU）、ALU 数据通路、乘法器、试商法除法器、CSR 单元、加载存储单元（LSU）等模块。运行中产生的 RAW、WAW、结构、控制和访存冒险由 Dispatch、HDU、单项等待槽、EXU 局部旁路、WBU 最新写者过滤和 Ctrl 协同处理。BRU 负责普通控制流校验和预测回退，CLINT 负责异常和中断入口跳转，两类控制流在 EXU/Ctrl 路径合并。

CPU 通过 AXI4-Lite 协议接口访问 SoC 内的 IMEM/u_imem 指令存储器从设备和 DMEM/u_dmem 数据存储器从设备。从接口类别看，二者属于 SoC 地址空间中的内存映射存储类外设，与 CLINT、PLIC、AXI2APB 后端外设一样挂接在 AXI 互连目标端口上，由互连完成 M0/M1 主机仲裁、地址解码、未完成事务跟踪以及 CPU 与各目标设备之间的连接。

### 1.1 项目目录结构与配置组织

本项目目录结构按照硬件 RTL、软件测试、工具脚本和顶层构建入口组织。功能差异通过参数化配置实现。同一套 alkaid_soc_top 和 core_top 接收来自 make.conf、Vivado IP GUI 或 Verilog define 的参数，再把参数透传到 IFU、Dispatch、EXU、LSU、BPU 和外设子系统。

| 层级 | 目录/文件 | 内容说明 |
|:--:|:--:|:--:|
| 顶层入口 | Makefile / make.conf / README.md | 提供统一构建入口、编译配置和项目说明，是仿真、软件镜像生成与硬件构建流程的起点。 |
| 应用入口 | c_src/ / main.c / test.s / Makefile | 保存裸机 C 程序、汇编测试入口和应用侧构建脚本，用于生成指令存储器与数据存储器初始化内容。 |
| 依赖总目录 | deps/ | 集中放置硬件 RTL、软件运行环境、验证用例和辅助工具，使项目顶层保持轻量。 |
| 硬件工程 | deps/hardware-level/ | 硬件实现与仿真主目录，包含 CPU/SoC RTL、FPGA 顶层、测试平台以及硬件侧 Makefile。 |
| 核心 RTL | deps/hardware-level/src/alkaid/rtl/core/ | CPU 核心流水线模块所在目录，包括 IFU、IDU、Dispatch、EXU、WBU、GPR、CSR、中断控制和 BPU 等核心逻辑。 |
| SoC 与互连 | deps/hardware-level/src/alkaid/rtl/soc/ / deps/hardware-level/src/alkaid/rtl/subsys/ | 包含 SoC 顶层、AXI 互连、AXI/APB 协议转换和总线事务统计等系统级连接逻辑。 |
| 外设与工具单元 | deps/hardware-level/src/alkaid/rtl/perips/ / deps/hardware-level/src/alkaid/rtl/utils/ | 包含 UART、GPIO、SPI、I2C、Timer 等 APB 外设，以及通用 RAM、FIFO、时钟门控等可复用硬件单元。 |
| 仿真与 FPGA | deps/hardware-level/src/alkaid/tb/ / deps/hardware-level/src/alkaid/tb_verilator/ / deps/hardware-level/src/alkaid/fpga/ | 保存 SystemVerilog/Verilator 测试平台和 FPGA 顶层封装，用于仿真验证和上板集成。 |
| 软件与测试 | deps/software-level/ | 包含 BSP、CoreMark、ISA 测试、RT-Thread 与 RT-Thread Nano 相关软件，用于验证处理器指令执行、外设访问和系统运行能力。 |
| 工具脚本 | deps/tools/ | 包含 BinToMem、mem2bin、split_memory、反汇编、日志比较和环境初始化脚本，用于连接软件编译结果与硬件仿真输入。 |

表1 项目目录结构表

配置组织方面，关键配置依次传递到以下层级：

- `make.conf` / Vivado IP GUI
- `config.svh` / Verilog parameters
- `alkaid_soc_top`
- `core_top`
- `ifu` / `sbpu` / `enhanced_bpu` / `dispatch` / `exu` / `exu_lsu` / `perip_top`

其中 ENABLE_BPU_ENHANCED 决定 IFU 内条件生成基础 sbpu 还是 enhanced_bpu，ENABLE_BPU_TAGE 只在增强 BPU 内进一步打开 TAGE 表项。ENABLE_LSU_HOT_CACHE、ENABLE_MISALIGNED_DATA、ENABLE_C、ENABLE_A、ENABLE_ZBA/ZBB/ZBS 等开关也遵循同一原则：关闭时不仅输出常量，还应让相关寄存器、表项、流水载荷位和宽选择器在 elaboration 阶段不存在。

### 1.2 硬件环境与 FPGA 目标平台

本设计面向 Xilinx Artix-7 xc7a200tfbg484-3 器件，FPGA 实现以 100 MHz 为时序目标。Vivado 工程通过 Block Design 直接例化 Alkaid IP，顶层端口由 BD 顶层封装和 IP 参数共同决定。IP GUI配置界面如下图所示。

<img src="media/image3.png" style="width:5.80486in;height:2.12292in" />

图2 ISA Features配置图

<img src="media/image4.png" style="width:5.79028in;height:2.15556in" />

图3 Memory和LSU热点缓存配置图

<img src="media/image5.png" style="width:5.81944in;height:2.18125in" />

图4外设配置图

<img src="media/image6.png" style="width:5.76667in;height:2.51875in" />

图5分支预测配置图

软件构建生成指令/数据存储初始化文件，Vivado 工程纳入 RTL、头文件目录、BD 顶层封装、约束文件和存储初始化文件。下表列出会影响 RTL 结构、SoC 端口或 Vivado IP GUI 的主要配置项；默认值对应当前工程默认配置。

| 配置项 | 默认值 | 说明 |
|:--:|:--:|:--:|
| `XLEN` | 32 | 选择 RV32 或 RV64 数据通路与软件 ABI。 |
| `ENABLE_C` | 0 | 控制 RVC 压缩指令取指、解压和指令长度元数据。 |
| `ENABLE_A` | 0 | 控制 LR/SC/AMO 原子访存控制和 LSU 原子序列。 |
| `ENABLE_ZBA` | 0 | 控制地址生成类位操作扩展译码与 ALU 数据通路。 |
| `ENABLE_ZBB` | 0 | 控制基础位操作扩展译码与 ALU 数据通路。 |
| `ENABLE_ZBS` | 0 | 控制单比特置位、清零、取反等位操作扩展。 |
| `ENABLE_MISALIGNED_DATA` | 0 | 控制 LSU 非对齐拆分访问路径。 |
| `ENABLE_LSU_HOT_CACHE` | 0 | 控制可选 LSU 热点缓存结构。 |
| `LSU_HOT_CACHE_DEPTH` | 2 | 控制热点缓存每路深度。 |
| `LSU_HOT_CACHE_WAYS` | 1 | 控制热点缓存路数。 |
| `BPU_BHT_ENTRIES` | 32 | 控制基础 BPU 方向计数器表项数。 |
| `ENABLE_BPU_LOOP_PRED` | 1 | 控制基础/增强 BPU 循环预测器是否生成。 |
| `BPU_LOOP_ENTRIES` | 8（C 关闭）/4（C 打开） | 控制循环预测器表项数。 |
| `BPU_LOOP_TAG_WIDTH` | 10 | 控制循环预测器 PC 标签位宽。 |
| `BPU_LOOP_COUNT_WIDTH` | 5 | 控制循环迭代计数字段位宽。 |
| `ENABLE_BPU_CORR_PRED` | 1 | 控制基础 BPU 相关方向预测器是否生成。 |
| `BPU_CORR_HISTORY_ENTRIES` | 32 | 控制相关方向预测器局部历史表项数。 |
| `BPU_CORR_HISTORY_BITS` | 2 | 控制相关方向预测器局部历史长度。 |
| `BPU_CORR_PHT_ENTRIES` | 128 | 控制相关方向预测器模式历史表项数。 |
| `BPU_JALR_ENTRIES` | 8（C 关闭）/4（C 打开） | 控制基础 BPU JALR 目标缓存表项数。 |
| `BPU_RAS_DEPTH` | 2 | 控制基础 BPU 返回地址栈深度。 |
| `ENABLE_BPU_ENHANCED` | 0 | 控制增强 BPU；关闭时使用基础轻量 BPU。 |
| `ENABLE_BPU_TAGE` | 0 | 控制增强 BPU 内的 TAGE 表项，只有增强 BPU 打开时有意义。 |
| `BPU_BTB_SETS` | 128 | 控制增强 BPU BTB 组数。 |
| `BPU_GSHARE_ENTRIES` | 256 | 控制增强 BPU GShare PHT 表项数。 |
| `BPU_GHR_BITS` | 2 | 控制增强 BPU 全局历史长度和流水携带的 GHR 快照位宽。 |
| `BPU_ENH_RAS_DEPTH` | 2 | 控制增强 BPU 返回地址栈深度。 |
| `BPU_TAGE_TABLES` | 4 | 控制 TAGE 表数量，RTL 限制为 2 到 4。 |
| `BPU_TAGE_ENTRIES` | 128 | 控制每张 TAGE 表项数。 |
| `BPU_TAGE_TAG_WIDTH` | 7 | 控制 TAGE 标签位宽。 |
| `BPU_TAGE_HIST0` | 4 | 控制第 0 张 TAGE 表历史长度。 |
| `BPU_TAGE_HIST1` | 8 | 控制第 1 张 TAGE 表历史长度。 |
| `BPU_TAGE_HIST2` | 12 | 控制第 2 张 TAGE 表历史长度。 |
| `BPU_TAGE_HIST3` | 16 | 控制第 3 张 TAGE 表历史长度。 |
| `INIT_ITCM` | 0 | 控制 u_imem 是否在综合/仿真初始化。 |
| `ITCM_INIT_FILE` | `main_itcm.mem` | 指定 u_imem 初始化文件。 |
| `INIT_DTCM` | 0 | 控制 u_dmem 是否在综合/仿真初始化。 |
| `DTCM_INIT_FILE` | `main_dtcm.mem` | 指定 u_dmem 初始化文件。 |
| `ENABLE_PERIP_TIMER` | 0 | 控制 Timer/PWM APB 外设和相关端口。 |
| `ENABLE_PERIP_SPI` | 0 | 控制 SPI0 APB 外设和相关端口。 |
| `ENABLE_PERIP_I2C0` | 0 | 控制 I2C0 APB 外设和相关端口。 |
| `ENABLE_PERIP_I2C1` | 0 | 控制 I2C1 APB 外设和相关端口。 |
| `ENABLE_PERIP_UART0` | 1 | 控制 UART0 调试串口外设和独立顶层端口。 |
| `ENABLE_PERIP_UART1` | 0 | 控制 UART1 外设；顶层引脚复用依赖 GPIO0.IOFCFG。 |
| `ENABLE_PERIP_GPIO0` | 1 | 控制 GPIO0 外设和 IOF 引脚复用寄存器。 |
| `ENABLE_PERIP_GPIO1` | 0 | 控制 GPIO1 外设和独立 GPIO1 端口。 |

表2 参数配置表

## 2 CPU 顶层接口

### 2.1 时钟及复位

用于为 CPU 与其所有外设/总线接口提供统一的时序基准、复位条件。

| 信号名 | 位宽 |          信号描述           |
|:------:|:----:|:---------------------------:|
|  clk   |  1   | 系统主时钟，驱动 CPU 核心。 |
| rst_n  |  1   |    同步低有效复位信号。     |

表3 时钟及复位信号接口

### 2.2 中断向量输入接口

中断接口用于向 CPU 核心传递来自外设或系统控制器的外部中断事件。

| 信号名 | 位宽 | 信号描述 |
|:--:|:--:|:--:|
| irq_sources | \[7:0\] | 外部中断向量输入，高电平有效；bit0~bit7 分别对应系统内定义的 8 路中断源。脉宽≥1 个 clk 周期。 |

表4 中断向量输入接口

### 2.3 AXI 接口

AXI 接口用于 cpu_top 与系统互连/存储模块之间传输指令与数据。顶层对外暴露两个 AXI4-Lite 协议主接口：M0_AXI 为 IFU 只读取指接口，只包含AR/R通道；M1_AXI 为 LSU 读写访存与外设访问接口，含AW/W/B/AR/R 五个通道。设计不支持 Burst、ID、USER、LAST 等 AXI4 Full 扩展信号，访存性能主要通过未完成请求跟踪和 FIFO 缓冲提升。

|     参数名     |      默认值      |             参数描述              |
|:--------------:|:----------------:|:---------------------------------:|
| BUS_ADDR_WIDTH |        32        |     AXI4-Lite 地址通道位宽。      |
| BUS_DATA_WIDTH |        32        |     AXI4-Lite 数据通道位宽。      |
| BUS_STRB_WIDTH | BUS_DATA_WIDTH/8 | 写数据字节使能位宽，当前为 4 位。 |

表5 AXI 接口参数

#### 2.3.1 接口 M0_AXI

M0_AXI 是 CPU 的取指主接口（IFU -\> AXI 互连 -\> IMEM），实现 AXI4-Lite 只读协议子集，仅包含读地址 AR 通道和读数据 R 通道。

| 信号名 | 位宽 | 信号描述 |
|:--:|:--:|:--:|
| M0_AXI_ARADDR | \[BUS_ADDR_WIDTH-1:0\] | 读地址，直接由 IFU 当前 PC 生成，经 AXI 互连访问 IMEM。 |
| M0_AXI_ARPROT | \[2:0\] | 读保护属性，当前置为 `3'b000`。 |
| M0_AXI_ARVALID | 1 | 读地址有效，与 M0_AXI_ARREADY 握手后发出取指请求。 |
| M0_AXI_ARREADY | 1 | 互连/IMEM 侧就绪信号。 |
| M0_AXI_RDATA | \[BUS_DATA_WIDTH-1:0\] | 返回的 32 位指令数据。 |
| M0_AXI_RRESP | \[1:0\] | 读响应状态，错误响应会被 IFU 记录。 |
| M0_AXI_RVALID | 1 | 读数据有效。 |
| M0_AXI_RREADY | 1 | IFU 准备接收读数据，指令 FIFO 未满时有效。 |

表6 接口 M0_AXI 定义

#### 2.3.2 接口 M1_AXI

M1_AXI 是 CPU 的数据访存与系统访问主接口（LSU/EXU -\> AXI 互连），实现 AXI4-Lite 读写协议，包含 AW、W、B、AR、R 五个通道，可访问 IMEM、DMEM、APB 外设、CLINT 和 PLIC 等目标。

| 信号名 | 位宽 | 信号描述 |
|:--:|:--:|:--:|
| M1_AXI_AWADDR | \[BUS_ADDR_WIDTH-1:0\] | 写地址，由 LSU 访存地址产生，经 AXI 互连解码到目标设备。 |
| M1_AXI_AWPROT | \[2:0\] | 写保护属性，当前置为 `3'b000`。 |
| M1_AXI_AWVALID | 1 | 写地址有效。 |
| M1_AXI_AWREADY | 1 | 目标端口写地址就绪。 |
| M1_AXI_WDATA | \[BUS_DATA_WIDTH-1:0\] | 写数据。 |
| M1_AXI_WSTRB | \[BUS_DATA_WIDTH/8-1:0\] | 写字节使能，用于支持字节/半字/字写入。 |
| M1_AXI_WVALID | 1 | 写数据有效。 |
| M1_AXI_WREADY | 1 | 目标端口写数据就绪。 |
| M1_AXI_BRESP | \[1:0\] | 写响应状态。 |
| M1_AXI_BVALID | 1 | 写响应有效。 |
| M1_AXI_BREADY | 1 | LSU 准备接收写响应。 |
| M1_AXI_ARADDR | \[BUS_ADDR_WIDTH-1:0\] | 读地址，由 LSU 访存地址产生。 |
| M1_AXI_ARPROT | \[2:0\] | 读保护属性，当前置为 `3'b000`。 |
| M1_AXI_ARVALID | 1 | 读地址有效。 |
| M1_AXI_ARREADY | 1 | 目标端口读地址就绪。 |
| M1_AXI_RDATA | \[BUS_DATA_WIDTH-1:0\] | 读返回数据。 |
| M1_AXI_RRESP | \[1:0\] | 读响应状态。 |
| M1_AXI_RVALID | 1 | 读数据有效。 |
| M1_AXI_RREADY | 1 | LSU 准备接收读数据。 |

表7 接口 M1_AXI 定义

#### 2.3.3 互连内部 CLINT 目标端口

CLINT 不是 core_top 对外暴露的第三个主机接口，而是 alkaid_soc_top 内部 AXI 互连的一个目标端口。LSU 通过 M1_AXI 发起对地址 0x0200_0000 - 0x0200_FFFF 的访问，互连在地址阶段命中 CLINT 区域后，将 AW/W/B/AR/R 五个 AXI4-Lite 通道转发给 clint_swi 寄存器接口。软件通过该访问路径读写 msip、mtimecmp 和 mtime，硬件陷入逻辑则在核心内部直接读取 CSR 状态并输出中断跳转控制。

| 目标端口 | 地址范围 | 访问来源 | 主要寄存器 | 说明 |
|:--:|:--:|:--:|:--:|:--:|
| CLINT AXI4-Lite slave | `0x0200_0000 - 0x0200_FFFF` | M1_AXI/LSU | `msip`、`mtimecmp`、`mtime` | 提供机器模式软件中断和定时器中断 MMIO 访问 |

表8 CLINT 内部目标端口定义

#### 2.3.4 互连内部 PLIC 目标端口

PLIC 同样位于 SoC 内部，作为 AXI 互连的目标端口连接到 M1_AXI。LSU 对 0x0C00_0000 - 0x0C00_FFFF 区域的读写会被路由到 plic_top，软件通过寄存器配置中断使能、优先级、向量表和参数表；PLIC 仲裁出的外部中断请求通过核心内部 ext_int_req_i 送入 CLINT 陷入逻辑。

| 目标端口 | 地址范围 | 访问来源 | 主要寄存器 | 说明 |
|:--:|:--:|:--:|:--:|:--:|
| PLIC AXI4-Lite slave | `0x0C00_0000 - 0x0C00_FFFF` | M1_AXI/LSU | `INT_EN`、`INT_PRI`、`INT_VECTABLE`、`INT_OBJS`、`INT_MVEC`、`INT_MARG` | 管理外部中断源、优先级和向量化分发 |

表9 PLIC内部目标端口定义

## 3 数据流

<img src="media/image7.png" style="width:6.45556in;height:4.36319in" alt="IMG_256" />

图6 CPU信号流示意图

CPU 的架构和信号流如图6 所示，本设计可按“前端取指预测、译码保留、分发与冒险解除、执行与访存、写回与状态更新、异常中断控制”六类功能理解。

1. 前端取指预测：IFU 通过 M0_AXI 只读接口，经 AXI 互连访问 IMEM/u_imem 指令存储器从设备。`ifu.sv` 根据 `ENABLE_BPU_ENHANCED` 选择基础 `sbpu` 或 `enhanced_bpu`。基础 BPU 在取回指令后结合静态偏置、小型表项和可选预测器生成方向/目标；增强 BPU 在 PC 有效时查询 BTB/GShare/RAS/TAGE，并输出 `pred_taken`、`pred_target` 和 `pred_ghr` 等预测元数据。IFU 的 PC 更新优先级为异常/真实跳转修正、预测跳转、顺序取指和暂停保持。
2. 译码与保留：IDU 通过指令保留栈吸收后级暂停。当 Dispatch 或 EXU 暂停时，IFU 仍可在 FIFO 未满时继续送入指令，IDU 在 FIFO 输出和直通输入之间选择一条语义有效指令进行译码。`idu_decode` 将操作码、功能码和寄存器字段转换成 `dec_info_bus`、立即数、源寄存器读使能、目标写回信息和异常标志；`idu_id_pipe` 在暂停时保持，在冲刷时清除有效位和控制语义。
3. 分发与冒险解除：Dispatch 读取 GPR 输出和译码信息，HDU 对 rs1/rs2/rd 与 4 个提交 ID 槽进行比较，判断 RAW、WAW、结构和顺序冒险。若当前指令暂时不能发射但可等待，Dispatch 将其保存到单项等待槽，并记录依赖提交 ID、已就绪操作数和预测元数据。若依赖已通过 ALU/LSU/MUL 旁路暂存区或 WBU 提交变为可用，Dispatch 生成旁路来源/暂存区控制并允许指令发射。
4. 执行与访存：`dispatch_logic` 生成各功能单元请求，并提前计算 MEM/JALR/分支目标地址。基础配置下 MEM 与 BJP 目标可共享地址加法器；增强 BPU 配置下生成拆分加法器，隔离访存地址和控制流目标。EXU 内部的 ALU、BRU、LSU、MUL、DIV、CSR 独立产生结果；EXU 局部旁路暂存区只在执行级局部选择 ALU/LSU/MUL 数据，避免把宽数据组合拉回 Dispatch。
5. 写回与状态更新：WBU 接收 ALU、LSU、MUL、DIV、CSR 的完成请求，按优先级和小 FIFO 缓冲仲裁单写端口。每个结果携带提交 ID，WBU 通过最新写者过滤防止旧写者覆盖同 rd 的新写者。`commit_valid_o/commit_id_o` 反馈给 HDU 和 Dispatch，用于释放记分牌、唤醒单项等待槽，并向 GPR/CSR 写回架构可见状态。
6. 控制与中断：普通分支、JAL、JALR 和预测回退由 BRU 计算真实方向与目标；异常、中断、mret 返回由 CLINT 根据 CSR 状态机产生 `int_assert_o/int_jump_o/int_addr_o`。EXU 顶层合并 BRU 和 CLINT 跳转请求后交给 Ctrl，Ctrl 输出 `jump_flag_o`、`jump_addr_o` 和 4 位 `stall_flag_o`，控制 IFU、IDU、Dispatch 和 dispatch_pipe 的保持或冲刷。

stall_flag_o 信号各位定义来自 defines.svh：

| 位  |       宏定义        |                 含义                  |
|:---:|:-------------------:|:-------------------------------------:|
|  0  |     `CU_FLUSH`      | 冲刷错误路径或异常路径上的语义有效位  |
|  1  |    `CU_STALL_IF`    |         暂停 IFU PC/取指前进          |
|  2  |    `CU_STALL_ID`    |      暂停 IDU 到 Dispatch 的更新      |
|  3  | `CU_STALL_DISPATCH` | 暂停 Dispatch 到 EXU 的发射流水寄存器 |

表10 控制总线位定义

控制信号来源及触发条件如表11所示。

| 信号来源 | 触发条件 | 对应输出信号 |
|:--:|:--:|:--:|
| BRU/CLINT | 分支失配、JAL/JALR 真实跳转、异常入口、mret 返回 | `jump_flag_o/jump_addr_o` 与 `stall_flag_o[CU_FLUSH]` |
| EXU | 乘除法未完成、LSU 未完成事务/FIFO 阻塞、CSR 或写回握手延迟 | `stall_flag_o[CU_STALL_ID]`、`stall_flag_o[CU_STALL_DISPATCH]` |
| HDU/Dispatch | RAW 未就绪、WAW 冲突、提交 ID 用尽、顺序约束未满足、等待槽满 | `stall_flag_o[CU_STALL_ID]` 或 `hazard_stall_o` |
| IDU IRS | 指令保留栈 FIFO 满，不能继续吸收 IFU 指令 | `stall_flag_o[CU_STALL_IF]` |
| 原子/长事务保护 | A 扩展原子操作、未完成长事务或 CLINT 需要等待原子序列安全点 | 延迟异常/中断进入，必要时保持 ID/Dispatch |

表11 控制信号来源及触发条件

跳转优先级处理遵循“正确性优先于前进”。当 EXU 或 HDU 正在阻塞可能影响控制流操作数的路径时，Ctrl 会抑制尚不能安全生效的跳转请求，避免在数据冒险解除前错误改变 PC。已经确认的异常/中断请求会通过冲刷清除错误路径，同时 CLINT 在原子操作或未完成长事务存在时延迟进入陷阱，保证 CSR、访存和原子序列的可见顺序。

CLINT 模块处理 ecall、ebreak、非法指令、取指/访存非对齐、外部中断、定时器中断、软件中断和 mret。进入异常或中断时，CLINT 状态机依次保存 mepc、更新 mstatus、写入 mtval/mcause，再通过 int_assert_o 和 int_jump_o 触发 Ctrl/IFU 跳转到 mtvec。执行 mret 时，状态机恢复 mstatus.MIE 并把 mepc 作为返回 PC。

表12 列出了中断处理相关的关键信号及其连接关系。

| 信号名称 | 来源 | 去向 | 描述 |
|:--:|:--:|:--:|:--:|
| sys_op_ecall_i | EXU | CLINT | `ecall` 指令标志 |
| sys_op_ebreak_i | EXU | CLINT | `ebreak` 指令标志 |
| illegal_inst_i | IDU/EXU | CLINT | 非法指令标志 |
| misaligned_load_i | AGU/LSU | CLINT | 加载地址非对齐标志 |
| misaligned_store_i | AGU/LSU | CLINT | 存储地址非对齐标志 |
| ext_int_req_i | PLIC | CLINT | 外部中断请求 |
| timer_irq | CLINT(SWI) | CLINT | 定时器中断请求 |
| soft_irq | CLINT(SWI) | CLINT | 软件中断请求 |
| sys_op_mret_i | EXU | CLINT | `mret` 指令标志 |
| atom_opt_busy_i | HDU/Ctrl | CLINT | 原子操作忙标志 |
| int_assert_o | CLINT | Ctrl | 中断断言信号，触发流水线冲刷 |
| int_jump_o | CLINT | Ctrl | 中断跳转请求 |
| int_addr_o | CLINT | IFU | 中断处理程序地址或返回地址 |
| flush_flag_clint_i | core_top | Ctrl | `core_top` 将 `int_assert_o` 接入 Ctrl 的 CLINT 冲刷输入 |

表12 中断处理信号表

## 4 时钟、复位和初始化

本设计全局使用一个时钟，无跨时钟路径。全局使用一个低有效的同步复位信号，复位时将各模块的寄存器赋初始值，主要包括：复位 PC 到初始地址，清零所有流水线寄存器，复位各个模块中的状态机，复位模块中 FIFO 的指针，复位总线上的数据等。

同步复位的实现原则是“清控制状态、允许数据体不关心”。IFU 的 PC、AXI 请求计数、批次标识和指令 FIFO 计数必须复位到确定值；IDU 保留栈、Dispatch 等待槽、HDU 提交 ID 槽位、EXU 长延迟单元忙状态、WBU FIFO 计数以及 AXI/APB 状态机也必须清零。GPR、分布式 RAM 表项、预测表和部分缓存数据体不要求逐项清空，前提是对应有效位或计数器在复位后为无效状态。这样可以降低复位扇出，避免把大表项清零逻辑拉入 FPGA 全局控制路径。

初始化分为硬件复位和软件启动两层。硬件复位只保证流水线、总线和控制寄存器处于可启动状态；.bss 清零、gp/sp 设置、陷入入口写入、UART/CLINT/PLIC/GPIO 初始化由 startup.S 和 BSP 完成。存储器初始化由 INIT_ITCM/INIT_DTCM、ITCM_INIT_FILE/DTCM_INIT_FILE 等参数决定，属于 SoC 存储器从设备的初始化内容，不等同于 CPU 内部复位逻辑。

## 5 子模块描述

CPU 包含的主要模块有 IFU、IDU、Dispatch、EXU、WBU、GPR、CSR，接下来将对这些模块的设计进行介绍。

### 5.1 IFU

IFU 负责维护 PC、发起取指请求、处理返回指令、执行分支预测，并把指令及预测元数据送入 IDU。IFU 由 PC 控制、AXI 主接口、可选 C 指令流对齐、基础/增强 BPU 条件生成、预测元数据 FIFO 和流水寄存器构成。其设计目标是在真实同步 RAM/AXI 延迟下，使指令数据、PC、预测结果和异常状态保持一一对应。

其输入输出端口如下表所示。

|      端口名       | 方向 |      位宽       |           功能描述           |
|:-----------------:|:----:|:---------------:|:----------------------------:|
|        clk        | 输入 |        1        |           时钟信号           |
|       rst_n       | 输入 |        1        |    复位信号（低电平有效）    |
|    jump_flag_i    | 输入 |        1        |           跳转标志           |
|    jump_addr_i    | 输入 | INST_ADDR_WIDTH |           跳转地址           |
|   stall_flag_i    | 输入 |  CU_BUS_WIDTH   |        流水线暂停标志        |
|      inst_o       | 输出 | INST_DATA_WIDTH |           指令内容           |
|    inst_addr_o    | 输出 | INST_ADDR_WIDTH |           指令地址           |
| read_resp_error_o | 输出 |        1        |      AXI 读响应错误信号      |
| is_pred_branch_o  | 输出 |        1        |       预测分支指令标志       |
|   inst_valid_o    | 输出 |        1        |         指令有效信号         |
|   pred_taken_o    | 输出 |        1        |  增强 BPU 下预测方向元数据   |
|   pred_target_o   | 输出 | INST_ADDR_WIDTH |   增强 BPU 下预测目标地址    |
|    pred_ghr_o     | 输出 |  BPU_GHR_BITS   |     增强 BPU 下 GHR 快照     |
|   M_AXI_ARADDR    | 输出 | BUS_ADDR_WIDTH  |    AXI4-Lite AR 通道地址     |
|   M_AXI_ARVALID   | 输出 |        1        |    AXI4-Lite AR 通道有效     |
|    M_AXI_RDATA    | 输入 | BUS_DATA_WIDTH  | AXI4-Lite R 通道返回指令数据 |
|   M_AXI_RVALID    | 输入 |        1        |   AXI4-Lite R 通道数据有效   |
|   M_AXI_RREADY    | 输出 |        1        |      IFU 准备接收读返回      |

表13 IFU 输入输出端口

IFU 模块包含 ifu_ifetch、ifu_axi_master、ifu_c_stream、sbpu/enhanced_bpu 和 ifu_pipe 等关键结构。这些结构之间有明确的时序分工：PC 选择与请求发射在前端完成，AXI 返回与预测元数据在 ifu_axi_master 中对齐，C 指令半字拼接在 C 指令流对齐模块中完成，并统一由流水寄存器输出给 IDU。

#### 5.1.1 ifu_ifetch

ifu_ifetch 维护取指请求 PC，并根据重定向、预测和暂停决定下一拍取指地址。复位后 PC 指向 IMEM 基地址 0x8000_0000。未开启 C 扩展时 PC 按 4 字节前进；开启 C 扩展时，取指请求仍按 32 位字对齐地址前进，16 位/32 位指令长度由 ifu_c_stream 在返回数据侧处理。这样可以让 AXI 取指地址保持字对齐，避免把半字流状态反向接入 AR 地址选择路径。若 EXU/BRU 或 CLINT 送来 jump_flag_i/jump_addr_i，真实重定向优先于顺序取指；fast_redirect_fire_i 则提供更高优先级的前端快速重定向入口。若 IFU 自身因为 AXI 未完成事务、取指 FIFO 满、C 指令流对齐等待等原因产生暂停，则 PC 保持不变。

PC 非对齐检测也在取指地址生成阶段完成。未开启 C 扩展时，取指地址必须 4 字节对齐；开启 C 扩展后允许半字对齐，但仍禁止非法对齐。非对齐信号不会直接修改架构状态，而是作为异常条件进入 CLINT 陷入处理路径，避免 IFU 自行处理异常导致控制流多源化。

PC 更新的组合优先级可概括如下：快速重定向优先，其次是 EXU/CLINT 已确认跳转，再其次是暂停保持，最后才是顺序取指地址。暂停条件不仅包括显式 stall_pc_i，还包括 axi_arready_i=0，因为当前 PC 只有在 AR 通道能够接收新请求时才允许前进。这个约束保证“PC 前进”和“请求被 AXI 接收”不会分离，否则预测元数据 FIFO 和返回指令可能出现错位。

#### 5.1.2 ifu_axi_master

ifu_axi_master 是 IFU 的 AXI4-Lite 只读主接口模块。它在 AR 通道握手成功时记录请求 PC、请求批次和可选预测元数据，在 R 通道返回时按请求顺序取出对应上下文，从而解决“预测在发请求时产生，指令在若干拍后返回”的对齐问题。该接口不依赖同周期读响应，即使底层 RAM 是真实同步读，也不会假设地址发出当拍即可得到指令。

模块内部使用多类 FIFO/计数状态：

| 结构 | 进入条件 | 退出条件 | 保存内容 | 重定向处理 |
|:--:|:--:|:--:|:--:|:--:|
| 地址 FIFO | `ARVALID && ARREADY` | 匹配批次的 `RVALID && RREADY` | 请求 PC，增强 BPU 打开时附带预测方向、目标、GHR 和分支类型 | 普通重定向清空计数；快速重定向把新请求保留在第一个槽位 |
| 请求批次 FIFO | `ARVALID && ARREADY` | 任意 R 通道响应被接收 | 本地批次标识 `arid_reg` 的入队值 | 重定向递增 `arid_reg`，旧批次响应会被接收但不会成为有效指令 |
| 指令 FIFO | 有效 R 响应无法直通，或前面已有缓存指令 | 下游未暂停且 FIFO 非空 | 指令数据、PC，增强 BPU 打开时附带预测元数据 | 下游暂停时保持顺序；重定向清空缓存指令 |

表14 内部FIFO详情表

响应有效需要同时满足三个条件：R 通道握手完成、RRESP 无错误、请求批次 FIFO 头项等于当前 arid_reg。因此，重定向前已经发出的旧请求即使随后返回，也只会弹出批次跟踪项，不会置位 inst_valid_o。读响应错误也只在批次匹配时记录，避免错误路径响应污染当前取指状态。

pc_stall_o 的生成遵循“请求不可丢、返回不可错配”的原则。当 AR 通道有效但目标端尚未就绪、地址 FIFO 满、请求批次 FIFO 满，或指令 FIFO 无法在接收 R 响应时腾出空间，IFU 暂停 PC 前进。M_AXI_RREADY 只由指令 FIFO 空间决定，不把下游暂停和冲刷组合接入 R 通道就绪路径；若下游暂停而 R 响应已经到达，模块把指令和上下文写入指令 FIFO。该写法把 AXI RREADY 从全局控制中分离出来，是 IFU 时序优化的重要实现方法。

快速重定向 fast_redirect_valid_i 是前端预留的高优先级入口。该请求被 AXI 接收时，模块递增批次号、清空旧缓存，同时把快速重定向地址作为新批次的第一个地址保留；普通 EXU/CLINT 重定向则递增批次号并清空地址/指令 FIFO 计数。请求批次 FIFO 不被普通重定向直接清空，因为旧请求仍可能在 AXI R 通道返回，需要有批次项完成弹出以维持通道状态一致。

#### 5.1.3 基础 BPU 与增强 BPU 条件生成

ifu.sv 中使用条件生成块根据 ENABLE_BPU_ENHANCED 选择预测器。

基础 sbpu 面向面积和时序约束，输入为取回后的指令、PC、有效位和暂停信息。它结合静态偏置、小型 BHT、循环预测器、相关方向预测、JALR 目标缓存和 RAS。条件分支方向并非简单 BTFN：静态部分对后向分支以及性能计数显示收益较高的部分前向分支给出偏置，BHT/相关预测学习是否同意偏置，循环预测器修正稳定循环最后一次退出，JALR 目标缓存和 RAS 处理间接跳转与函数返回目标。基础 BPU 的目标是用很小的表项覆盖常见控制流，而不是追求最高理论准确率。

增强 enhanced_bpu 面向研究和性能配置，输入为 PC 和 pc_valid，输出 branch_taken、branch_addr、pred_taken、pred_target 和 pred_ghr。它包含 BTB、GShare、循环预测器、增强 RAS，并可通过 ENABLE_BPU_TAGE 生成 2 到 4 张类 TAGE 表。增强 BPU 的训练信息来自 EXU/BRU：BRU 在真实方向和目标确定后输出更新 PC、目标地址、下一 PC、分支类型、真实方向和 GHR 快照，BPU 使用这些信息更新 BTB/BHT/GHR/RAS/TAGE。TAGE 表项资源较大，因此默认关闭，只有在性能收益足以抵消 LUT/WNS 代价时才打开。

#### 5.1.4 C 指令流对齐与 ifu_pipe

开启 ENABLE_C 后，IFU 不能简单地按字输出 32 位指令。ifu_c_stream 负责在取回的 32 位数据中选择低/高半字，保存待处理的高半字，必要时跨字拼接32 位非压缩指令，并输出inst_len_2。它内部用 upper_valid/upper_half/upper_pc 保存尚未输出的高半字：若高半字本身是压缩指令，则先输出该 16 位指令并对取指侧施加 fetch_stall_o；若高半字是 32 位指令的低半部分，则允许下一拍取指字到达后用下一字低半拼接完整 32 位指令。冲刷会清除 upper_valid，防止错误路径残留半字在重定向后继续输出。

ifu_pipe 在 C 扩展打开时还负责调用 rvc_decompressor。当 inst_len_2_r=1 时，流水寄存器保存的低 16 位指令会在 IFU/IDU 级间寄存后解压成统一 32 位指令；当 inst_len_2_r=0 时，原 32 位指令直接下传。为了避免把 C 解压的大规模选择译码、PC 选择和 AXI 返回路径串成一条长组合路径，设计把半字流对齐、流水寄存和后级统一译码拆开，后级仍采用统一的 32 位指令表示。

ifu_pipe 是 IFU 与 IDU 之间的级间寄存器，用于保存指令、PC、有效位、预测标志、预测目标地址以及 GHR 快照等信息。流水线暂停时，寄存器保持当前内容不变；发生冲刷时，通过清除有效位或插入 NOP，阻止错误路径上的指令继续进入 IDU/Dispatch。需要注意的是，当有效位为 0 时，寄存器中的其余字段无需保持有效数据，其具体取值不会影响处理器功能；后级模块主要依据有效位及相关控制信号决定是否处理该流水线项。这种设计能够减少冲刷过程中对宽位数数据的控制开销，简化控制逻辑。

总的来说，IFU 的关键不变量是：任何送到 IDU 的指令，都必须携带同一次取指请求对应的 PC、预测信息和错误响应；任何冲刷后返回的旧请求，都不能重新变成有效指令；任何增强 BPU 预测元数据都必须跟随同一条指令通过保留栈和流水寄存器。

### 5.2 IDU

指令解码单元（IDU, Instruction Decode Unit）位于处理器流水线的取指 IFU 与分发 Dispatch 阶段之间，负责把取回指令转换为后级可使用的结构化控制信息。IDU 将 IFU 送来的 32 位指令解析为操作类型、源/目标寄存器地址、立即数和扩展控制字段，并向 Dispatch 和 EXU 提供执行依据。

IDU 的输入输出端口如下表所示。

|      端口名      | 方向 |       位宽        |        功能描述        |
|:----------------:|:----:|:-----------------:|:----------------------:|
|       clk        | 输入 |         1         |        时钟信号        |
|      rst_n       | 输入 |         1         | 复位信号（低电平有效） |
|      inst_i      | 输入 |  INST_DATA_WIDTH  |        指令内容        |
|   inst_addr_i    | 输入 |  INST_ADDR_WIDTH  |        指令地址        |
| is_pred_branch_i | 输入 |         1         |  预测分支指令标志输入  |
|   inst_valid_i   | 输入 |         1         |    指令有效信号输入    |
|   stall_flag_i   | 输入 |   CU_BUS_WIDTH    |     流水线暂停标志     |
|   csr_raddr_o    | 输出 |  BUS_ADDR_WIDTH   |   读 CSR 寄存器地址    |
|   inst_addr_o    | 输出 |  INST_ADDR_WIDTH  |        指令地址        |
|     reg_we_o     | 输出 |         1         |    写通用寄存器标志    |
|   reg_waddr_o    | 输出 |  REG_ADDR_WIDTH   |    写通用寄存器地址    |
|   reg1_raddr_o   | 输出 |  REG_ADDR_WIDTH   |   读通用寄存器1地址    |
|   reg2_raddr_o   | 输出 |  REG_ADDR_WIDTH   |   读通用寄存器2地址    |
|     csr_we_o     | 输出 |         1         |   写 CSR 寄存器标志    |
|   csr_waddr_o    | 输出 |  BUS_ADDR_WIDTH   |   写 CSR 寄存器地址    |
|    dec_imm_o     | 输出 |        32         |         立即数         |
|  dec_info_bus_o  | 输出 |   DECINFO_WIDTH   |      译码信息总线      |
| is_pred_branch_o | 输出 |         1         |  预测分支指令标志输出  |
|   inst_valid_o   | 输出 |         1         |    指令有效信号输出    |
|  illegal_inst_o  | 输出 |         1         |    非法指令标志输出    |
|      inst_o      | 输出 |  INST_DATA_WIDTH  |      指令内容输出      |
|     rs1_re_o     | 输出 |         1         |  rs1 寄存器读使能信号  |
|     rs2_re_o     | 输出 |         1         |  rs2 寄存器读使能信号  |
|  ex_info_bus_o   | 输出 | EX_INFO_BUS_WIDTH |  执行单元类型信息总线  |
| irs_stall_flag_o | 输出 |         1         | 指令保留栈暂停标志输出 |

表15 IDU 输入输出端口

#### 5.2.1 指令保留栈

IDU 模块引入指令保留栈（Instruction Reserve Stack, IRS）机制，用于同时保证前端吞吐和控制正确性。当 Dispatch 或 EXU 暂停时，IDU 不立即阻塞 IFU，而是把 IFU 当前返回的指令、PC、有效位、inst_len_2、预测标志、预测目标和 GHR 快照同步压入 FIFO。FIFO 未满时，IFU 可以继续保持未完成取指；FIFO 满时，irs_stall_flag_o 反馈给 Ctrl/IFU，暂停 PC 前进。

IRS 的状态可以抽象为三类：

| 状态 | 进入条件 | 退出条件 | 关键输出 | 异常/冲刷处理 |
|:--:|:--:|:--:|:--:|:--:|
| 直通 | 下游未暂停，FIFO 空 | 下游暂停或 FIFO 非空 | IFU 当前指令直接进入译码 | 冲刷时当前有效位清零 |
| 缓冲 | 下游暂停且 IFU 有有效指令 | FIFO 非空且下游恢复 | FIFO 头项进入译码 | 冲刷清空 FIFO，避免错误路径残留 |
| 反压 | FIFO 满 | FIFO 弹出后释放空间 | `irs_stall_flag_o=1` | 重定向后清空旧批次指令 |

表16 IRS的三种状态

这个 FIFO 保存的不只是指令码。如果开启增强 BPU 或 C 扩展，预测元数据和 inst_len_2 必须与指令同时入队/出队；否则 BRU 回写训练或 JAL/JALR 链接 PC 可能使用错误上下文。IRS 因此是 IFU 未完成取指与后级顺序执行之间的对齐缓冲。

RTL 对 FIFO 深度 2 做了专门生成，使用分布式 RAM 保存指令、PC、预测目标和压缩指令长度；增强 BPU 的 pred_taken/pred_ghr 采用独立小数组条件生成。通用深度路径使用同样的数据打包和指针递增函数，支持非 2 的幂深度。无论哪种生成路径，输出规则都是“FIFO 为空时直通 IFU 输入，否则输出 FIFO 头项”，这样可以在无暂停时避免额外延迟，在暂停恢复时保持原始取指顺序。

冲刷时 IRS 清零计数和读写指针，而不是逐项清除存储体。后级是否使用由 inst_valid_o 决定，清零计数已经足以让旧指令失效。该实现减少了冲刷扇出，也保证增强 BPU 元数据、C 指令长度和指令本体不会在重定向后错误组合。

#### 5.2.2 idu_decode

idu_decode 模块是 IDU 的核心译码逻辑，采用纯组合逻辑实现。该模块接收 32 位指令码，通过并行解析操作码、funct3 和 funct7 等字段，识别 RISC-V 指令集中的所有基础指令和扩展指令。译码过程首先提取指令，然后根据不同的指令格式（R 型、I 型、S 型、B 型、U 型、J 型）进行立即数的拼接和符号扩展，生成统一的 32 位立即数输出。模块会判断指令是否需要访问源寄存器（rs1、rs2），生成相应的读使能信号和寄存器地址。对于目的寄存器，模块会检查 rd 是否为 x0 寄存器，因为 RISC-V 架构规定对 x0 的写入无效，这种情况下不会产生写使能信号。

本设计的核心特点是统一的译码信息总线 dec_info_bus_o。该总线采用分组编码方式，将不同类型的指令信息打包在同一条总线上。总线的低位 DECINFO_GRP_BUS 用于指示指令所属功能组（ALU、BJP、MULDIV、CSR、MEM、SYS），高位则根据功能组携带该组特定控制信号。例如 ALU 组指示具体运算和操作数来源；BJP 组指示 JAL/JALR/条件分支以及比较类型；MEM 组指示加载/存储、宽度、符号扩展、A 扩展 AMO/LR/SC 控制；SYS 组指示 ecall、ebreak、mret、fence 等顺序语义。

译码阶段只产生结构化控制，不直接解决 RAW。rs1_re_o/rs2_re_o 明确告诉 HDU 源寄存器是否被真实使用；reg_we_o/reg_waddr_o 告诉 HDU 是否需要分配提交 ID；ex_info_bus_o 告诉 HDU 该写者属于 ALU、LSU、MUL、DIV、CSR、BJP 还是顺序屏障。非法指令检测也在译码阶段完成，若操作码、功能码或扩展开关不匹配，会置位 illegal_inst_o，由 CLINT 陷入逻辑统一保存异常 PC 和原因。

针对不同指令类型，为 EXU 中不同执行单元预设的译码信息总线的每一位的含义如表17至表22所示。

| 总线中对应的位 |     宏定义名称     |          含义          |
|:--------------:|:------------------:|:----------------------:|
|    \[2:0\]     |  DECINFO_GRP_BUS   | 指令组标识，固定为 ALU |
|       3        |  DECINFO_ALU_LUI   |        LUI 指令        |
|       4        | DECINFO_ALU_AUIPC  |       AUIPC 指令       |
|       5        |  DECINFO_ALU_ADD   |     ADD/ADDI 指令      |
|       6        |  DECINFO_ALU_SUB   |        SUB 指令        |
|       7        |  DECINFO_ALU_SLL   |     SLL/SLLI 指令      |
|       8        |  DECINFO_ALU_SLT   |     SLT/SLTI 指令      |
|       9        |  DECINFO_ALU_SLTU  |    SLTU/SLTIU 指令     |
|       10       |  DECINFO_ALU_XOR   |     XOR/XORI 指令      |
|       11       |  DECINFO_ALU_SRL   |     SRL/SRLI 指令      |
|       12       |  DECINFO_ALU_SRA   |     SRA/SRAI 指令      |
|       13       |   DECINFO_ALU_OR   |      OR/ORI 指令       |
|       14       |  DECINFO_ALU_AND   |     AND/ANDI 指令      |
|       15       | DECINFO_ALU_OP2IMM |   第二操作数为立即数   |
|       16       | DECINFO_ALU_OP1PC  |    第一操作数为 PC     |

表17 基础运算类指令组译码信息总线 - ALU

| 总线中对应的位 |     宏定义名称     |          含义          |
|:--------------:|:------------------:|:----------------------:|
|    \[2:0\]     |  DECINFO_GRP_BUS   | 指令组标识，固定为 BJP |
|       3        |  DECINFO_BJP_JUMP  |     JAL/JALR 指令      |
|       4        |  DECINFO_BJP_BEQ   |        BEQ 指令        |
|       5        |  DECINFO_BJP_BNE   |        BNE 指令        |
|       6        |  DECINFO_BJP_BLT   |        BLT 指令        |
|       7        |  DECINFO_BJP_BGE   |        BGE 指令        |
|       8        |  DECINFO_BJP_BLTU  |       BLTU 指令        |
|       9        |  DECINFO_BJP_BGEU  |       BGEU 指令        |
|       10       | DECINFO_BJP_OP1RS1 |    第一操作数为 RS1    |

表18 分支跳转类指令组译码信息总线 - BJP

| 总线中对应的位 |      宏定义名称       |           含义            |
|:--------------:|:---------------------:|:-------------------------:|
|    \[2:0\]     |    DECINFO_GRP_BUS    | 指令组标识，固定为 MULDIV |
|       3        |  DECINFO_MULDIV_MUL   |         MUL 指令          |
|       4        |  DECINFO_MULDIV_MULH  |         MULH 指令         |
|       5        | DECINFO_MULDIV_MULHSU |        MULHSU 指令        |
|       6        | DECINFO_MULDIV_MULHU  |        MULHU 指令         |
|       7        |  DECINFO_MULDIV_DIV   |         DIV 指令          |
|       8        |  DECINFO_MULDIV_DIVU  |         DIVU 指令         |
|       9        |  DECINFO_MULDIV_REM   |         REM 指令          |
|       10       |  DECINFO_MULDIV_REMU  |         REMU 指令         |
|       11       | DECINFO_MULDIV_OP_MUL |         乘法操作          |
|       12       | DECINFO_MULDIV_OP_DIV |         除法操作          |

表19 乘除法类指令组译码信息总线 - MULDIV

| 总线中对应的位 |     宏定义名称      |          含义          |
|:--------------:|:-------------------:|:----------------------:|
|    \[2:0\]     |   DECINFO_GRP_BUS   | 指令组标识，固定为 CSR |
|       3        |  DECINFO_CSR_CSRRW  |   CSRRW/CSRRWI 指令    |
|       4        |  DECINFO_CSR_CSRRS  |   CSRRS/CSRRSI 指令    |
|       5        |  DECINFO_CSR_CSRRC  |   CSRRC/CSRRCI 指令    |
|       6        | DECINFO_CSR_RS1IMM  |      RS1 为立即数      |
|    \[18:7\]    | DECINFO_CSR_CSRADDR |   CSR 地址（12 位）    |

表20 CSR 操作类指令组译码信息总线 - CSR

| 总线中对应的位 |      宏定义名称      |          含义          |
|:--------------:|:--------------------:|:----------------------:|
|    \[2:0\]     |   DECINFO_GRP_BUS    | 指令组标识，固定为 MEM |
|       3        |    DECINFO_MEM_LB    |        LB 指令         |
|       4        |    DECINFO_MEM_LH    |        LH 指令         |
|       5        |    DECINFO_MEM_LW    |        LW 指令         |
|       6        |   DECINFO_MEM_LBU    |        LBU 指令        |
|       7        |   DECINFO_MEM_LHU    |        LHU 指令        |
|       8        |    DECINFO_MEM_SB    |        SB 指令         |
|       9        |    DECINFO_MEM_SH    |        SH 指令         |
|       10       |    DECINFO_MEM_SW    |        SW 指令         |
|       11       | DECINFO_MEM_OP_LOAD  |        加载操作        |
|       12       | DECINFO_MEM_OP_STORE |        存储操作        |

表21 访存类指令组译码信息总线 - MEM

| 总线中对应的位 |     宏定义名称     |          含义          |
|:--------------:|:------------------:|:----------------------:|
|    \[2:0\]     |  DECINFO_GRP_BUS   | 指令组标识，固定为 SYS |
|       3        | DECINFO_SYS_ECALL  |       ECALL 指令       |
|       4        | DECINFO_SYS_EBREAK |      EBREAK 指令       |
|       5        |  DECINFO_SYS_NOP   |        NOP 指令        |
|       6        |  DECINFO_SYS_MRET  |       MRET 指令        |
|       7        | DECINFO_SYS_FENCE  |   FENCE/FENCE.I 指令   |
|       8        |  DECINFO_SYS_DRET  |       DRET 指令        |

表22 系统调用类指令组译码信息总线 - SYS

idu_decode 模块除了负责生成上述 ex_info_bus_o 信号，还会输出 rs1_re_o 和 rs2_re_o 信号，明确指示当前指令是否需要读取对应的源寄存器，这些信号也是 HDU 进行 RAW（Read After Write）冒险检测的重要输入。译码模块还包含非法指令检测逻辑。当指令的操作码、funct3 和 funct7 组合不符合 RISC-V 指令集规范时，或者当某些特定指令的操作数存在非法情况（如 SLLI 指令的移位量超出范围）时，模块会置位 illegal_inst_o 信号。这个信号会触发异常处理流程，确保处理器不会执行无效指令。而在指令有效性检查方面，模块会检查 inst_valid_i 输入信号，当该信号为低时（表示 IFU 未能成功取到指令），译码结果不会产生有效的控制信号。

#### 5.2.3 idu_id_pipe

idu_id_pipe 是 IDU 与 Dispatch 之间的级间寄存器，用于锁存译码阶段产生的控制信息，包括译码信息总线、立即数、源/目的寄存器地址、执行单元类型、非法指令标志、压缩指令标志以及分支预测相关信息。RTL 实现中，根据字段功能采用不同的更新策略：暂停时，PC、立即数、寄存器地址及译码信息等数据字段保持不变；有效位、寄存器写使能、非法指令标志及源寄存器读使能等控制字段在冲刷时能够单独更新，以保证即使流水线暂停，也能及时清除会修改处理器状态的控制信号，避免错误路径上的指令产生会修改处理器状态的控制信号。

冲刷处理不是简单清空所有寄存器。PC、原始指令和立即数等宽字段可以保持原值，因为后级由 inst_valid_o、reg_we_o、csr_we_o、illegal_inst_o、rs1_re_o/rs2_re_o 等控制语义决定是否消费。C 扩展关闭时，inst_len_2 通过条件生成输出常量而不实例化无用寄存器；增强 BPU 关闭时，pred_taken 和 pred_ghr 输出常量，预测快照寄存器不进入基础配置流水载荷。该实现保证 Dispatch 在分配提交 ID 前看到的是“有效位已经裁决过”的译码结果。

总的来说，整个 IDU 的工作流程是：来自 IFU 的指令先经过 IRS 的直通/缓冲选择，再进入 idu_decode 组合译码；译码结果、PC、原始指令和预测信息通过 idu_id_pipe 打拍后送到 Dispatch。IDU 发出的寄存器读地址直接连接 GPR，GPR 读出的数据在 Dispatch 与译码信息汇合，由 HDU 决定是否可发射、等待或旁路。

### 5.3 Dispatch

Dispatch 位于 IDU 和 EXU 之间，是 Alkaid 微架构中的主要控制级。它根据译码结果选择执行单元，并在进入 EXU 前完成发射可行性判断。Dispatch 顶层连接 hdu、dispatch_logic、dispatch_pipe、一项单项等待槽、AGU 前递保持和可选 LSU 热点缓存影子标签。

Dispatch 的输入来自三类来源：第一类是 IDU 输出的指令、PC、立即数、译码总线、源/目的寄存器信息和预测元数据；第二类是 GPR 读出的 rs1/rs2 数据；第三类是 EXU/WBU 返回的旁路、完成和提交信息。Dispatch 的输出也分成三类：发往 EXU 的已选择流水载荷，发往 WBU/HDU 的提交 ID 分配信息，以及发往 Ctrl 的冒险暂停请求。

#### 5.3.1 发射选择与单项等待槽

Dispatch 只有一个主发射口，但允许一个因为 RAW 冒险、结构冒险或顺序约束暂时不能发射的旧指令保存在单项等待槽。这个等待槽不是普通 NOP 缓冲，而是保存完整依赖上下文的小队列。它记录：译码信息、立即数、PC、原始指令、rd/we、执行单元类型、rs1/rs2 就绪状态、rs1/rs2 依赖提交 ID、已存储的寄存器值，以及 C/BPU 相关元数据。

从微架构角度来看，该机制允许等待队列中不依赖队首阻塞指令的后续指令优先进入执行单元，因此具备一定的乱序发射能力。但其实现仅限于单项等待队列，不包含重排序缓冲区（ROB）和多项发射队列，也不改变顺序取指和顺序译码流程。处理器的体系结构状态仍由提交 ID 记分牌、WBU 最新写者过滤以及流水线冲刷机制共同保证。因此，Alkaid 并非传统意义上的乱序执行处理器，而属于顺序前端、有限乱序发射、顺序提交的微架构。发射选择遵守较早指令优先原则：

- 若等待槽有效、操作数就绪且不存在结构冒险，则发射等待槽指令。
- 否则，若当前指令有效且允许发射，则发射当前指令。
- 否则，若当前指令允许排队且等待槽为空，则捕获当前指令到等待槽。
- 其余情况暂停 Dispatch/ID。

等待槽是否就绪并不只看寄存器值是否已经写回。它还会检查本拍 EXU ALU/LSU/MUL 旁路是否命中等待槽依赖，或 AGU 前递保持是否已经保存了 MEM 地址所需基值。若操作数可在 EXU 局部旁路中使用，等待槽不把宽数据强行写回 Dispatch，而是生成 bypass_src_op 和 bypass_bank_op 信号来控制。若操作数用于 MEM 地址，等待槽必须等到 AGU 前递数据可用，因为 MEM 地址要在 Dispatch 阶段形成并随流水寄存器一同锁存。

当前指令在等待槽未就绪时是否可以越过，取决于顺序语义。普通非屏障类指令在不依赖等待槽 rd、也不与等待槽 rd 发生 WAW 时，可以先发射；CSR、SYS、存储、非法指令、分支等具有全局状态或控制语义的指令按更保守的屏障类指令处理。对于部分前向条件分支，代码允许在不依赖等待槽的情况下先发射，以减少前端控制流等待，但一旦存在寄存器依赖或 WAW 冲突，仍必须等待旧指令。

#### 5.3.2 HDU 提交 ID 记分牌

hdu.sv 内部使用 4 个提交 ID 槽位。每个槽位保存以下字段：

- `fifo_valid[id]`
- `fifo_latest[id]`
- `fifo_rd_addr[id]`
- `fifo_exu_type[id]`
- `fifo_alu_bank_valid[id]`
- `fifo_alu_bank_id[id]`
- `fifo_lsu_bank_valid[id]`
- `fifo_mul_bank_valid[id]`

fifo_latest 是 WAW 正确性的关键。若较新的写者写同一个 rd，HDU 会清除较旧写者的 latest 标志，让后续 RAW 使用者只依赖最新写者。较旧写者晚完成时仍会释放提交 ID，但 WBU 不允许它覆盖 GPR。这样，长延迟 MUL/DIV/LSU 不会因为同 rd WAW 过度阻塞后续短指令。

RAW 检测流程如下：

1. 对当前 rs1/rs2，HDU 扫描所有有效且 latest 的槽位，比较 rd 地址并过滤 x0。
2. 若命中，得到 `rs_latest_id`。
3. 判断该生产指令是否已经通过 ALU/LSU/MUL 旁路暂存区或本拍旁路变为可用。
4. 对 MEM 地址 rs1，额外检查 `agu_forward_valid_i[latest_id]`，因为地址必须在 Dispatch 侧形成。
5. 若没有任何就绪路径，则输出 `rs_dep_blocked_o`，最终形成 `raw_hazard_o`。

HDU 对不同使用者的就绪判断并不相同。ALU/MUL/条件 BRU 比较可以使用 ALU/LSU/MUL 的 EXU 局部旁路；存储数据的 rs2 也可以使用执行级旁路；JALR/MEM 地址不能依赖 EXU 迟到修正，因此只允许 AGU 前递。这个区分是时序收敛的关键，避免把加载数据或 ALU 进位链反向接到 IFU PC 更新路径。

#### 5.3.3 dispatch_logic 与地址生成

dispatch_logic.sv 是组合分发逻辑，输入已选择的当前指令或等待槽流水载荷。它根据 dec_info_bus 生成 ALU、BJP、MUL、DIV、CSR、MEM、SYS 请求，并完成部分地址与掩码预计算。

基础配置下，MEM 地址和 BJP 目标共享一条地址加法器：

- MEM/JALR 地址：`rs1 + imm`
- JAL/分支目标：`pc + imm`

当 ENABLE_BPU_ENHANCED=1 时，代码生成拆分加法器，把 MEM 地址和 BJP 目标的组合逻辑路径拆开，避免增强 BPU/BRU 预测元数据与 LSU 地址路径互相拖累。无论采用共享还是拆分，加法器输出都在 Dispatch 阶段确定；进入 EXU 后，MEM/JALR 地址不再由 EXU 局部旁路修正。

AGU 在 Dispatch 阶段根据访存宽度和地址低位生成 mem_wmask、加载/存储类型、非对齐异常标志和AMO 控制。若 ENABLE_MISALIGNED_DATA=0，未对齐加载/存储直接形成异常；若打开该参数，LSU 后续拆分访问通路会处理可支持的 RV32 非对齐访问。A 扩展关闭时，AMO/LR/SC 控制通过条件生成输出常量，不进入普通 RV32IM 流水载荷。

#### 5.3.4 AGU 前递保持

地址类 RAW 是 Dispatch 中最特殊的一类。例如：

    lw x5, 0(x1)
    lw x6, 8(x5)

第二条加载指令的地址必须由 x5 + 8 形成。由于地址会随 dispatch_pipe.mem_addr 进入 EXU，EXU 局部旁路无法事后修正地址。因此 Dispatch 维护 agu_forward_valid\[id\] 和 agu_forward_data\[id\]，当 ALU 或 LSU 结果真实可用但尚未写回 GPR 时，保存其低地址位数据。HDU 若发现 MEM rs1 依赖某个已就绪的 AGU 前递保持项，就输出 agu_forward_op1_o，Dispatch 用保存的数据参与 shared_addr_sum。

这个结构把“地址前递”和“执行级数据旁路”明确分开：地址前递保存窄而稳定的基址数据，只服务 MEM/JALR 地址；执行级旁路只在 EXU 内部选择 ALU/BRU/MUL/存储数据操作数。

#### 5.3.5 LSU 热点缓存标签管理机制

当 ENABLE_LSU_HOT_CACHE=1 时，Dispatch 生成轻量标签/有效位影子表，用于判断 DMEM 热点加载/存储是否命中 EXU LSU 内部的数据体。Dispatch 只保存标签和有效位，不保存宽数据。命中判定需要满足：访问地址落在 DMEM 地址区域、加载/存储非 AMO、非不支持的非对齐访问、基址已经就绪，且 EXU LSU 返回 lsu_hot_cache_ready_i 表示内部没有未完成事务、拆分访问、原子操作或写后读风险。

命中后，Dispatch 输出 lsu_hot_cache_hit_o 和 lsu_hot_cache_way_o 给 EXU。EXU LSU 本地使用字节数据 RAM 产生 lsu_hot_cache_rdata，并让该加载指令像普通读返回一样进入加载扩展、写回和旁路通路。EXU LSU 在填充、整字存储分配、部分存储清除、原子操作清除时通过 lsu_hot_cache_meta_valid/addr/way/clear 更新或清空 Dispatch 影子表。该实现规定：标签命中判断可以前移到 Dispatch，数据体留在 EXU；不能把缓存数据送回 Dispatch 参与分支比较。

#### 5.3.6 dispatch_pipe 发射流水寄存器

dispatch_pipe.sv 是 Dispatch 和 EXU 之间的级间寄存器。它锁存已经选择好的执行流水载荷，包括指令有效位、PC、原始指令、inst_len_2、提交 ID、rd/we、CSR 地址、rs1/rs2 数据、ALU 操作数、BJP 控制、MEM 访问包、MUL/DIV/CSR/SYS 控制，以及旁路来源/暂存区附加控制。

控制语义如下：

| 条件 | 有效位处理 | 流水载荷处理 | 目的 |
|:--:|:--:|:--:|:--:|
| 复位 | 有效位清零 | 流水载荷可清零 | 初始化流水线 |
| 冲刷或 ID 暂停 | 有效位清零 | 流水载荷保持或写入无效语义 | 清掉错误路径或未确认发射 |
| Dispatch 暂停 | 保持 | 保持 | EXU 忙时不丢请求 |
| 接收新指令 | 写入新有效位 | 写入新流水载荷 | 发射一条确定指令 |

表23 dispatch_pipe控制语义表

这种设计将发射选择、等待队列管理以及 HDU 冒险检测集中在 Dispatch 阶段完成，使 EXU 接收到的均为已经完成发射决策的流水线信息，旁路控制也已编码为操作数来源和旁路编号，避免执行阶段再次进行复杂判断。

根据时序分析，关键路径为 **Dispatch 级旁路控制 → EXU 操作数选择器 → BRU/ALU → IFU PC 使能**。因此，需要合理控制流水线寄存器中传递的信息量，并尽量减少旁路控制信号的复杂度，以缩短关键路径并改善处理器的时序性能。

### 5.4 EXU

EXU 是执行级封装模块，内部例化 ALU、BRU、LSU、MUL、DIV、CSR 单元以及 EXU 局部旁路暂存区。Dispatch 已经完成发射选择、地址预计算和旁路控制编码，EXU 的职责是接收流水线寄存器传递的指令及控制信息，完成具体计算、访存、控制流校验、异常输出和写回请求。

EXU 的一个重要设计原则是：执行级操作数可以本地旁路，发射级地址和控制不能被迟到数据事后修正。也就是说，ALU/BRU/MUL/存储数据可以从旁路暂存区选择数据，MEM/JALR 地址必须使用 Dispatch 已经寄存的 mem_addr_i 或 bjp_adder_result_i。

#### 5.4.1 EXU 局部旁路暂存区

exu_bypass_bank 接收 ALU、LSU、MUL 的结果写入信号和 Dispatch 传来的 bypass_src_op1/op2、bypass_bank_op1/op2。ALU 结果使用两个暂存区交替保存，以覆盖相邻 ALU RAW 和 WBU 提交前短窗口；LSU 和 MUL 按单暂存区/有效位语义处理，HDU 中的 fifo_lsu_bank_valid、fifo_mul_bank_valid 只表示对应提交 ID 的最近可用结果。

旁路数据路径如下：

- HDU 判断 RAW 依赖已就绪。
- `dispatch_pipe` 携带旁路来源和暂存区编号。
- `exu_bypass_bank` 选择 ALU/LSU/MUL 暂存区数据。
- ALU/BRU/MUL/存储数据本地操作数选择器使用对应旁路数据。

这条路径的正确性依赖一个接口不变量：释放有效信号必须等价于对应结果暂存区写入有效。不能用 LSU AR 握手、预测返回或尚未稳定的 RAM 数据提前释放。若 WBU 反压导致执行级暂不能前进，EXU 暂停会保持暂存区和流水载荷，使已经宣布可旁路的数据继续稳定。

#### 5.4.2 exu_alu

ALU 执行整数算术、逻辑、移位、比较、LUI/AUIPC/JAL 链接地址以及 Zba/Zbb/Zbs 中被打开的标量位操作。输入操作数来自 dispatch_pipe 的 alu_op1/alu_op2，若 alu_pass_op 生效，则在 EXU 内部替换为旁路暂存区数据。ALU 输出包含写回数据、rd/we、提交 ID 和 alu_bypass_bank_o。

ALU 的时序实现不复用 BRU 的条件比较。若把 BRU 相等/小于比较直接挂到 ALU SUB/SLT 结果，会把旁路选择器、加法进位链、分支训练更新和 IFU PC 使能串成关键路径。

#### 5.4.3 exu_bru

BRU 处理条件分支、JAL、JALR、FENCE 相关控制流以及 BPU 训练信息。条件分支的 rs1/rs2 操作数可以通过 EXU 局部旁路获取真实数据；JAL/JALR 目标使用 Dispatch 传入的 bjp_adder_result_i，其中 JALR 目标按 RISC-V 规范清零 bit0。BRU 比较完成后得到 actual_taken 和 actual_target，再与 IFU 传下来的预测元数据比较。

BRU 的失配判断可以概括为：

    actual_taken = condition_true || jal || jalr
    actual_target = jalr ? ((rs1_plus_imm) & ~1) : bjp_adder_result
    taken_miss = predicted_taken != actual_taken
    target_miss = predicted_taken && actual_taken && (pred_target !=
    actual_target)

若当预测方向或目标地址与实际执行结果不一致，BRU输出jump_flag_o/jump_addr_o触发 Ctrl 模块进行流水线冲刷，并把训练更新信息送回 BPU。在启用增强型 BPU 配置时，BRU 还携带分支类型、GHR 快照、下一 PC 等训练字段；增强 BPU 关闭时，这些字段通过配置逻辑屏蔽，不进入基础配置控制链。

BRU 不负责异常入口和中断返回。CLINT 产生的 int_jump_i/int_addr_i 在 EXU 顶层与 BRU 普通跳转合并，优先级由异常/中断语义决定。这样可以把控制流修正和异常处理逻辑分开，避免 BRU 既比较分支又写 CSR 状态。

#### 5.4.4 exu_lsu

LSU 是 AXI4-Lite 数据主接口模块，负责加载/存储、可选非对齐拆分访问、可选 A 扩展原子操作和可选热点缓存数据体。Dispatch 已经提供 mem_addr_i、mem_wmask_i、存储数据、加载/存储类型、提交 ID 和异常标志，LSU 不再重新计算普通地址。

LSU 内部维护输入 FIFO、读跟踪 FIFO、写数据 FIFO 和写响应状态。读请求在 ARVALID && ARREADY 后被记录，真实数据只能在后续 RVALID && RREADY 时使用；写请求需要同时管理 AW/W/B 三个通道，若 AW 已握手但 W 暂未握手，则写数据进入 FIFO，直到 W 通道成功发送。这样的状态机保证 AXI4-Lite 通道解耦时事务不会丢失，也保证读返回能和 rd、提交 ID、加载类型对齐。

可抽象为以下状态流：

| 事务 | 进入条件 | 等待条件 | 完成条件 | 输出 |
|:--:|:--:|:--:|:--:|:--:|
| 加载 | 有效加载且输入 FIFO 可接收 | AR 未握手或读返回未到 | R 通道握手或热点缓存命中 | 加载扩展后写回 rd/提交 ID |
| 存储 | 有效存储且写 FIFO/响应 FIFO 可接收 | AW/W/B 任一通道未完成 | B 通道握手 | 释放存储事务占用，不写 GPR |
| 非对齐拆分 | 打开非对齐且访问跨总线拍 | 第一拍完成后保存部分数据/地址 | 第二拍完成并合并 | 对加载合并结果，对存储分两次写 |
| Atomic | A 扩展打开且 AMO/LR/SC 有效 | read-modify-write 序列未完成 | 写回/状态更新完成 | 保持原子操作占用，延迟异常/中断 |
| 热点缓存命中 | Dispatch 影子表命中且 LSU 就绪 | 无 AXI 读等待 | 当前拍使用热点缓存数据体 | 走普通加载写回与旁路通路 |

表24 LSU内部状态流表

LSU 热点缓存打开时，EXU 侧只保存字节数据 RAM 和替换路信息；Dispatch 侧保存标签/有效位影子表。命中时 axi_read_data 从热点缓存数据体选择，reg_write_valid_set 像普通读返回一样置位。填充、整字存储分配、部分存储清除和原子操作清除通过元数据更新 Dispatch 影子表。这个路径避免了 LSU 数据反向进入 Dispatch/BRU 组合控制。

#### 5.4.5 exu_mul

乘法单元面向面积和时序做了压缩实现。RV32 基本乘法保持较短延迟；RV64 或宽乘法配置下使用分段/迭代方式生成部分积，避免默认实例化巨大的全宽组合乘法器。乘法请求若操作数需要旁路，exu_mul 可以通过 EXU 局部旁路获取操作数；若内部缓冲已有请求，则输出 mul_stall_flag_o 保持上游流水载荷。

MUL 完成时输出 mul_reg_wdata_o、mul_reg_we_o、mul_reg_waddr_o、mul_commit_id,同时向HDU 暴露 mul_bypass_valid_o/mul_bypass_commit_id_o。HDU 用这个提交 ID 标记 fifo_mul_bank_valid，后续 ALU/MUL/BRU/存储数据使用模块可在 EXU 内部使用 MUL 旁路暂存区，而不必等 GPR 写回。

#### 5.4.6 exu_div

除法单元采用试商/迭代状态机。状态机保存被除数、除数、符号、剩余值、商、计数器、rd 和提交 ID。进入条件是 req_div_i 且当前未处于忙状态；每拍执行移位、比较和试减；计数结束后根据 DIV/DIVU/REM/REMU 和符号信息选择商或余数。除数为 0、溢出等 RISC-V 规定特殊情况在结果选择阶段处理。

DIV 是低频长延迟路径，本设计不把它接入宽 Dispatch 前递网络。DIV 单元处于忙状态时通过 div_stall_flag_o 保持相关流水载荷；完成后走 WBU 提交低频路径释放 HDU。这样可以用较小面积支持完整 M 扩展，同时避免为低频路径牺牲 Dispatch/EXU 关键路径。

#### 5.4.7 exu_csr_unit

CSR 单元处理 CSRRW/CSRRS/CSRRC 及其立即数形式。它从 CSR 模块读取旧值，根据操作类型生成写回 CSR 的新值，同时把旧 CSR 值作为 rd 写回数据。CSR 具有全局状态副作用，因此 Dispatch/HDU 把 CSR 相关指令按屏障或顺序指令处理，避免年轻指令越过 CSR 访问导致异常、中断使能或计数器状态不可预测。

CSR 单元输出包括 CSR 写地址/写数据/写使能、GPR 写回数据、rd/we 和提交 ID。若 WBU 未就绪，CSR 单元通过暂停保持请求，保证同一条 CSR 指令不会重复写或丢失写回。

### 5.5 WBU

WBU（Write Back Unit）是架构状态可见点，也是 WAW 正确性的实现点。EXU 的多个子单元可能在同一拍完成，WBU 需要在单写端口 GPR/CSR 约束下完成仲裁、暂存、最新写者过滤和提交 ID 释放。

WBU 的输入来自 ALU、LSU、MUL、DIV、CSR。每个写回源都携带写回数据、rd、reg_we 和提交 ID。Dispatch 在分配提交 ID 时同时把 rd 写入 WBU 的槽位表，WBU 内部保存 wb_slot_valid、wb_slot_latest 和 wb_slot_waddr，用于判断某个完成结果是否仍是该 rd 的最新写者。

写回按以下优先级仲裁：

1. LSU 直通
2. MUL FIFO
3. ALU FIFO
4. MUL 直通
5. DIV 直通
6. ALU 直通
7. CSR 直通

这个顺序对应实现结构：ALU 和 MUL 有小 FIFO 缓冲，主要用于吸收与高优先级写回源同拍完成的冲突；DIV 和 CSR 作为低频路径直接参与仲裁，必要时通过就绪/暂停控制保持执行级请求。LSU 优先级最高，因为加载返回通常直接解除后续 RAW，尽快写回和释放提交 ID 能减少等待槽与 HDU 压力。

WBU 的核心状态转移有三类：

| 事件 | 进入条件 | 状态更新 | 输出语义 |
|:--:|:--:|:--:|:--:|
| 槽位分配 | Dispatch 发射写 rd 指令，`alloc_valid` 有效 | 对应提交 ID 的槽位有效位置位，同 rd 较早写者的最新写者标志清零 | 记录该写者的 rd 和最新写者语义 |
| 执行单元完成 | 某执行单元完成并被仲裁选中 | 若槽位最新写者标志为 1，则输出 GPR 写；若为 0，则只释放提交 ID | 保证较早写者不覆盖较新写者 |
| FIFO 缓冲 | ALU/MUL 完成但本拍未被选中 | 推入对应小 FIFO，后续按优先级弹出 | 避免同拍冲突导致执行结果丢失 |

表25 WBU核心状态表

最新写者过滤可以用下面的 WAW 例子说明：

- 较早写者：`mul x5, x1, x2`，提交 ID A。
- 较新写者：`add x5, x3, x4`，提交 ID B。

当 add x5 分配提交 ID B 时，WBU 和 HDU 都把 A 的最新写者标志清掉，B 成为 x5 的最新写者。如果 A 晚于 B 完成，WBU 看到 wb_slot_latest\[A\]=0，不会写 GPR，只输出提交释放；如果 B 完成，WBU 才真正写 x5。这样可以允许长延迟较早写者和短延迟较新写者重叠执行，同时保证架构寄存器最终值正确。

WBU 输出经过一级寄存器，包括 reg_wdata_o、reg_waddr_o、reg_we_o、commit_valid_o 和 commit_id_o。寄存输出有两个作用：一是减少多源仲裁选择器到 GPR/HDU 的组合路径，二是让 HDU/Dispatch 看到稳定的提交信号。CSR 写回也通过 WBU 输出到 CSR 模块，CSR 的全局状态更新与 GPR 写回在同一提交时刻对齐。

WBU 与 HDU 的接口不变量是：无论结果是否写 GPR，只要该提交 ID 对应的指令完成并被 WBU 接受，就必须释放 HDU 槽位；否则记分牌会泄漏，后续无关指令也会被错误阻塞。反过来，若 WBU 未就绪，执行单元必须保持结果和提交 ID，不允许提前释放 HDU。

### 5.6 GPR

GPR 是整数通用寄存器组，提供两个读端口和一个写端口。当前 RTL 使用两份 (ram_style = "distributed" ) 寄存器阵列 regs_rp1/regs_rp2 实现双读口：写回时同一份 wdata_i 同时写入两份阵列，rs1 读端口只读 regs_rp1，rs2 读端口只读 regs_rp2。这种实现方法避免在 FPGA 上为两个异步读端口构造更大的多路选择网络，也使 GPR 读路径与 WBU 写路径分离明确。

其输入输出端口如下表所示：

|  端口名  | 方向 |      位宽      |        功能描述        |
|:--------:|:----:|:--------------:|:----------------------:|
|   clk    | 输入 |       1        |        时钟信号        |
|  rst_n   | 输入 |       1        | 复位信号（低电平有效） |
|   we_i   | 输入 |       1        |      写寄存器标志      |
| waddr_i  | 输入 | REG_ADDR_WIDTH |      写寄存器地址      |
| wdata_i  | 输入 | REG_DATA_WIDTH |      写寄存器数据      |
| raddr1_i | 输入 | REG_ADDR_WIDTH |     读寄存器1地址      |
| rdata1_o | 输出 | REG_DATA_WIDTH |     读寄存器1数据      |
| raddr2_i | 输入 | REG_ADDR_WIDTH |     读寄存器2地址      |
| rdata2_o | 输出 | REG_DATA_WIDTH |     读寄存器2数据      |

表26 GPR 模块输入输出端口

写端口只在 rst_n=1、we_i=WriteEnable 且 waddr_i != x0 时生效。GPR 不在复位时清空所有通用寄存器，而是依靠软件启动代码建立栈、全局指针和 BSS 初值；硬件只保证 x0 的架构语义。读端口为组合读，若 raddr1_i/raddr2_i 为 x0，则直接返回全零；若读地址与本拍写地址相同且写使能有效，则读数据优先返回 wdata_i，形成 WBU 到 IDU/Dispatch 的同拍写读前递。否则返回对应 distributed RAM 副本中的寄存器值。

该同拍前递只覆盖“写回阶段已经选中并输出到 GPR”的数据，不替代 HDU/EXU 局部旁路。对于尚未进入 WBU 的 ALU、LSU 或 MUL 结果，RAW 仍由 HDU 的提交 ID 槽位、EXU 局部旁路暂存区和等待槽共同处理。这个分工避免把所有执行结果直接接入 GPR 读端口，也避免把 GPR 读选择器扩展成全局旁路网络。

GPR 的接口不包含有效/就绪握手。它默认每拍对读地址给出组合结果，由上游 IDU/Dispatch 的有效位和暂停控制这些读值是否被采样。WBU 写回输出已经寄存，因此 GPR 写地址、写数据和写使能在时钟边沿稳定；若 WBU 因仲裁未选择某个执行结果，该结果不会进入 GPR，相关提交 ID 也不会被释放。

### 5.7 CSR

CSR 模块实现了 RISC-V 架构规范中定义的控制状态寄存器集合，其内部包含几个关键 CSR 寄存器，这里列出典型的几个，如下表所示。

| 寄存器名称 | 地址 | 功能描述 | 作用 |
|:--:|:--:|:--:|:--:|
| mstatus | 0x300 | 机器状态寄存器 | 包含全局中断使能位(MIE，第3位) / 和其他处理器状态标志 |
| misa | 0x301 | 指令集架构寄存器 | 记录支持的扩展（如 I, M, A, F, D 等） |
| medeleg | 0x302 | 异常委托寄存器 | 决定哪些异常可委托给 S 模式 |
| mideleg | 0x303 | 中断委托寄存器 | 决定哪些中断可委托给 S 模式 |
| mie | 0x304 | 中断使能寄存器 | 控制各类中断的单独使能状态 |
| mtvec | 0x305 | 中断向量基址寄存器 | 存储中断处理程序的入口地址，异常发生时跳转至此 |
| mscratch | 0x340 | 暂存寄存器 | 为中断处理提供临时存储空间，可用于保存上下文 |
| mepc | 0x341 | 异常程序计数器 | 存储中断发生时的程序计数器值，用于中断返回 |
| mcause | 0x342 | 中断原因寄存器 | 记录触发中断或异常的具体原因，如 ecall(11) 或 ebreak(3) |
| mtval | 0x343 | 异常附加信息寄存器 | 保存出错地址或指令 |
| mip | 0x344 | 中断挂起寄存器 | 反映中断源的状态 |

表27 部分关键 CSR 寄存器

CSR 模块有两个写入来源：EXU CSR 指令路径和 CLINT 陷入路径。两者共用同一组机器模式 CSR 寄存器，写使能按 CSR 地址译码生成，例如 mtvec_we、mepc_we、mcause_we、mstatus_we 等。当 EXU 和 CLINT 在同一拍写同一个 CSR 时，\_next 选择 EXU 的 data_i，否则使用 CLINT 的 clint_data_i。这种优先级保证显式 CSR 指令不会被同拍陷入辅助写覆盖，但陷入进入和 mret 仍可通过 clint_we_i/clint_waddr_i/clint_data_i 修改 mepc/mcause/mtval/mstatus 等状态。

CSR 读路径同样分为 EXU 读口和 CLINT 读口。EXU 读口用于 CSR 指令取得旧值；CLINT 读口用于陷入状态机读取当前 mstatus/mie/mtvec/mepc 等控制状态。两个读口都带有同地址写读旁路：若本拍写地址与读地址相同并且写使能有效，则读口直接返回写数据，避免状态机在同一拍读到旧值。clint_csr_mtvec、clint_csr_mepc、clint_csr_mstatus 和 clint_csr_mie 作为独立端口输出给陷入逻辑，用于判断中断使能、产生异常入口地址和执行 mret 返回。

misa 是只读组合值，由 MISA_MXL 和各扩展宏组合得到，反映当前 RTL 参数打开的 ISA 能力。委托寄存器 medeleg/mideleg 仅在 MISA_S_SUPPORT 生成，否则输出全零；mcounteren 也只在支持 S/U 相关配置时生成，否则输出全零。这样关闭未实现特权级时不会留下无意义状态寄存器。

计数器采用 RV32/RV64 分支生成。mcycle 每拍自增，minstret 在 inst_valid_i 表示有效指令退休时自增，time 在 RV32 下使用独立高低字计数；mcountinhibit 只实现 CY、TM、IR 相关低位，其中 CY 可禁止 mcycle，IR 可禁止 minstret，TM 在当前实现中固定不禁止。RV32 下 mcycleh/minstreth/timeh 保存高 32 位；RV64 配置下高字读口返回零，time_val 复用 mcycle 低字。软件读取 64 位计数时应按 RV32 常规高低字方法避免跨越进位。

从流水线控制角度看，CSR 指令具有全局状态副作用，Dispatch/HDU 按顺序约束处理 CSR 和 SYS 类指令。EXU CSR 单元计算写回 GPR 的旧 CSR 值和写 CSR 的新值，WBU 接受后才形成架构可见写回。陷入逻辑通过 CLINT 写口修改异常相关 CSR，并通过 Ctrl 触发冲刷；因此 CSR 模块本身不发出冲刷，而是提供可读写状态和陷入入口所需的寄存器值。

### 5.8 中断与异常处理系统

本处理器的中断与异常处理由核心内部陷入控制、CLINT、PLIC 和 Ctrl 共同完成。该实现覆盖机器模式软件中断、定时器中断、外部中断以及非法指令、ecall、ebreak、取指/访存非对齐等同步异常，并通过 CSR 写入、流水线冲刷和 PC 跳转完成异常入口与返回控制。

#### 5.8.1 CLINT

CLINT（Core Local Interruptor）在本设计中包含两个实现部分：clint.sv 内的核心陷入控制状态机，以及 clint_swi.sv 内的 AXI4-Lite MMIO 定时器/软件中断寄存器。前者位于核心控制路径，接收 EXU/IDU 送来的同步异常、PLIC 外部中断、定时器/软件中断和 mret；后者位于 SoC 地址空间，供软件读写 msip、mtimecmp 和 mtime。

这两个实现部分使用信号连接，不共享总线状态机。clint_swi 只产生 timer_irq 和 soft_irq；是否真正进入陷入处理由 clint.sv 根据 mstatus.MIE、mie.MEIE/MTIE/MSIE、当前指令有效性、EXU 暂停和 atom_opt_busy_i 决定。这样可以把 MMIO 访问时序与流水线冲刷/CSR 写入时序分离，避免软件读写 CLINT 寄存器时影响陷入入口状态机。

模块端口定义如下表所示：

| 端口名 | 方向 | 位宽 | 功能描述 |
|:--:|:--:|:--:|:--:|
| clk | 输入 | 1 | 系统时钟信号 |
| rst_n | 输入 | 1 | 同步复位信号，低电平有效 |
| inst_addr_i | 输入 | INST_ADDR_WIDTH | 来自 ID 阶段的指令地址 |
| inst_data_i | 输入 | REG_DATA_WIDTH | 来自 ID 阶段的指令数据，用于保存非法指令内容 |
| inst_valid_i | 输入 | 1 | 指令有效标志 |
| jump_flag_i | 输入 | 1 | 来自 EX 阶段的跳转标志 |
| jump_addr_i | 输入 | INST_ADDR_WIDTH | 来自 EX 阶段的跳转地址 |
| atom_opt_busy_i | 输入 | 1 | 原子操作忙标志，高电平表示原子操作正在进行 |
| sys_op_ecall_i | 输入 | 1 | 系统调用异常信号 |
| sys_op_ebreak_i | 输入 | 1 | 断点异常信号 |
| sys_op_mret_i | 输入 | 1 | 机器模式返回指令信号 |
| illegal_inst_i | 输入 | 1 | 非法指令异常信号 |
| misaligned_load_i | 输入 | 1 | 加载地址非对齐异常信号 |
| misaligned_store_i | 输入 | 1 | 存储地址非对齐异常信号 |
| misaligned_fetch_i | 输入 | 1 | 取指地址非对齐异常信号 |
| ext_int_req_i | 输入 | 1 | 外部中断请求信号 |
| stall_flag_i | 输入 | CU_BUS_WIDTH | 来自 Ctrl 的流水线暂停标志 |
| data_i | 输入 | REG_DATA_WIDTH | 来自 CSR 寄存器的读数据 |
| csr_mtvec | 输入 | REG_DATA_WIDTH | 陷阱向量基地址寄存器 |
| csr_mepc | 输入 | REG_DATA_WIDTH | 机器模式异常 PC 寄存器 |
| csr_mstatus | 输入 | REG_DATA_WIDTH | 机器模式状态寄存器 |
| csr_mie | 输入 | REG_DATA_WIDTH | 机器模式中断使能寄存器 |
| exu_stall_i | 输入 | 1 | EXU 执行单元暂停信号 |
| we_o | 输出 | 1 | CSR 寄存器写使能信号 |
| waddr_o | 输出 | BUS_ADDR_WIDTH | CSR 寄存器写地址 |
| raddr_o | 输出 | BUS_ADDR_WIDTH | CSR 寄存器读地址 |
| data_o | 输出 | REG_DATA_WIDTH | CSR 寄存器写数据 |
| int_addr_o | 输出 | INST_ADDR_WIDTH | 中断/异常处理程序地址 |
| int_jump_o | 输出 | 1 | 中断/异常跳转使能信号 |
| int_assert_o | 输出 | 1 | 中断断言信号，用于触发流水线冲刷 |
| S_AXI\_ | 输入/输出 |  | AXI4-Lite 从接口信号组，用于软件中断和定时器配置，由 SoC 内部 AXI 互连的 CLINT 目标端口连接 |

表28 CLINT 模块输入输出端口

（1）陷入状态机与 CSR 写入顺序

clint.sv 使用 S_INT_IDLE、 S_INT_PENDING、 S_INT_MEPC、S_INT\_ MSTATUS、 S_INT_MTVAL、 S_INT_MCAUSE和 S_INT_MSTATUS\_ MRET 七个状态。状态机不是单拍组合跳转：进入陷入处理后先用 int_assert_o 触发冲刷，再分拍写入 CSR，最后回到空闲。各状态的进入条件、关键输出和退出条件如下。

| 状态 | 进入条件 | 关键输出与寄存内容 | 退出条件 |
|:--:|:--:|:--:|:--:|
| `S_INT_IDLE` | 复位结束后的默认状态；等待同步异常、已使能异步中断或 `mret` | 同步异常有效时保存 `inst_addr_i` 为 `saved_pc`；异步中断有效时保存 `jump_addr_i` 或 `inst_addr_i + 4`；同时锁存 `cause` 与 `mtval_valid_r` | 有异常/中断或 `mret` 时进入 `S_INT_PENDING`，否则保持 |
| `S_INT_PENDING` | 已发现陷入或 `mret` 请求，等待事务安全点 | `int_assert_o=1`，Ctrl 由此产生冲刷；若 `atom_opt_busy_i=1`，继续保持，不写 CSR、不发跳转 | `atom_opt_busy_i=0` 后，陷入请求进入 `S_INT_MEPC`，`mret` 进入 `S_INT_MSTATUS_MRET` |
| `S_INT_MEPC` | 陷入请求通过原子序列检查 | `we_o=1`，`waddr_o=CSR_MEPC`，`data_o=saved_pc` | 下一拍进入 `S_INT_MSTATUS` |
| `S_INT_MSTATUS` | 已保存 `mepc` | 写 `mstatus`，把当前 `MIE` 移入 `MPIE`，并清零 `MIE` | 若需要写 `mtval`，进入 `S_INT_MTVAL`，否则进入 `S_INT_MCAUSE` |
| `S_INT_MTVAL` | 非法指令、取指非对齐、加载/存储非对齐触发 `mtval_valid_r` | 写 `mtval`。当前 RTL 对非法指令写入 `inst_data_i`；其它地址类异常写入 0 | 下一拍进入 `S_INT_MCAUSE` |
| `S_INT_MCAUSE` | 已完成 `mepc/mstatus/mtval` 写入 | 写 `mcause`；同步异常写普通 cause，异步中断置最高位并按外部/定时器/软件中断选择 11/7/3 | 下一拍回到 `S_INT_IDLE` |
| `S_INT_MSTATUS_MRET` | `mret` 请求通过原子序列检查 | 写 `mstatus`，把 `MPIE` 恢复到 `MIE`，并把 `MPIE` 置 1；`int_jump_o=1`，`int_addr_o=csr_mepc` | 下一拍回到 `S_INT_IDLE` |

表29 CLINT状态机表

异常和中断仲裁在 S_INT_IDLE 完成。同步异常包括 ecall、ebreak、非法指令、取指/加载/存储非对齐；异步中断只有在 mstatus.MIE=1 且对应 mie 位打开时有效。若同步异常和异步中断同拍有效，当前 RTL 优先处理同步异常；异步中断内部优先级为外部中断高于定时器中断，高于软件中断。

跳转地址在 S_INT_PENDING 且 atom_opt_busy_i=0 时输出。普通陷入跳转到 mtvec；当异步中断有效且 csr_mtvec\[0\]=1 时，使用向量模式地址 {csr_mtvec\[INST_ADDR_WIDTH-1:2\], 2'b00} + (cause\[3:0\] \<\< 2)；mret 跳转到 mepc。int_assert_o 与 int_jump_o 分离：前者在等待状态触发清流水，后者在事务安全点通过后给出实际 PC。

（2）定时器与软件中断生成器

clint_swi.sv 作为 AXI4-Lite 从设备挂在 0x0200_0000 区域。写状态机包含 Idle -\> Waddr -\> Wdata：复位后进入 Idle，随后拉高 AWREADY/WREADY 等待写事务；若 AW 与 W 同拍到达，直接产生 BVALID；若只有 AW 先到，锁存 axi_awaddr 并在 Wdata 等待写数据。读状态机包含 Idle -\> Raddr -\> Rdata：AR 握手时锁存地址并准备返回寄存器值，R 通道握手后重新开放 AR。

MMIO 寄存器包括 msip、mtimecmp_lo/hi 和 mtime_lo/hi。mtime 是 64 位自由运行计数器，每拍自增；timer_irq 由 {mtime_hi, mtime_lo} \>= {mtimecmp_hi, mtimecmp_lo} 组合产生；soft_irq 直接来自 msip\[0\]。AXI 数据位宽大于等于 64 时，RTL 通过 word_hi_lane 支持同一 64 位总线拍内的高低 32 位字；32 位接口下，高低字使用 \_ADDR 与 \_ADDR_H 两个地址分别访问。软件清除软件中断必须写 0 到 msip，重装节拍必须写入新的 mtimecmp。

CLINT 的寄存器地址映射如下表所示：

| 地址偏移 | 寄存器名称 | 位宽 | 访问属性 | 功能描述 |
|:--:|:--:|:--:|:--:|:--:|
| 0x0000 | msip | 32 位（仅第 0 位有效） | 读写 | 机器模式软件中断挂起寄存器，写 1 触发软件中断，写 0 清除 |
| 0x4000 | mtimecmp_lo | 32 位 | 读写 | 定时器比较寄存器低 32 位，与 `mtime` 比较产生定时中断 |
| 0x4004 | mtimecmp_hi | 32 位 | 读写 | 定时器比较寄存器高 32 位 |
| 0xBFF8 | mtime_lo | 32 位 | 读写 | 机器模式时间寄存器低 32 位，每时钟周期自增 |
| 0xBFFC | mtime_hi | 32 位 | 读写 | 机器模式时间寄存器高 32 位 |

表30 CLINT 寄存器地址映射

地址映射遵循 RISC-V CLINT 规范，msip 位于基地址，mtimecmp 和 mtime 分别位于固定偏移位置，软件可通过写入 mtime 寄存器重置计数器。

#### 5.8.2 PLIC

平台级中断控制器（PLIC, Platform-Level Interrupt Controller）管理 SoC 外设中断源。当前 RTL 支持 PLIC_NUM_SOURCES=11 个中断源，外设请求首先进入 plic_top，再由 plic 核心根据 int_en 和 int_pri 仲裁。仲裁结果以 irq_valid 形式送入 CLINT 的 ext_int_req_i，软件则通过 mvec/marg 读取当前最高优先级中断对应的处理函数指针和参数。

PLIC 由三层逻辑组成。plic_top.sv 是 AXI4-Lite 从设备包装，负责 AW/W/B/AR/R 握手、写端口打一拍和读数据寄存；plic.sv 保存中断使能、优先级、向量表和参数表，并把外设挂起信号与使能位合成 valid_mask；plic_priority_arbiter.sv 使用多级寄存树比较 8 位优先级，并输出获胜中断号。把 AXI 包装、寄存器组和仲裁树分离后，APB/AXI 访问延迟不会直接拉长外设挂起到 CPU 陷入的组合路径。

模块端口定义如下：

| 端口名 | 方向 | 位宽 | 功能描述 |
|:--:|:--:|:--:|:--:|
| clk | 输入 | 1 | 系统时钟信号 |
| rst_n | 输入 | 1 | 同步复位信号，低电平有效 |
| waddr | 输入 | PLIC_AXI_ADDR_WIDTH | 写地址 |
| wdata | 输入 | PLIC_AXI_DATA_WIDTH | 写数据 |
| wstrb | 输入 | 4 | 写字节使能信号 |
| wen | 输入 | 1 | 写使能信号 |
| raddr | 输入 | PLIC_AXI_ADDR_WIDTH | 读地址 |
| rdata | 输出 | PLIC_AXI_DATA_WIDTH | 读数据 |
| irq_sources | 输入 | PLIC_NUM_SOURCES | 外部中断源输入信号组 |
| irq_valid | 输出 | 1 | 有效中断输出信号，高电平表示存在待处理的中断 |

表31 PLIC 模块端口

plic_top 的写状态机与 CLINT MMIO 包装一致，包含 Idle/Waddr/Wdata 三个状态。AW 握手后，包装层把写地址、写数据、字节使能和 wen 寄存一拍送入 plic 核心；这样可以把 AXI 地址/数据握手和寄存器阵列写端口隔离。读状态机为 Idle/Raddr/Rdata，AR 握手后使用锁存的 axi_araddr 访问 plic 核心，并在 Rdata 状态把 plic_rdata 打入 plic_rdata_reg 后返回给 AXI R 通道。

plic.sv 先把 irq_sources 打一拍得到 irq_sources_r，再与 int_en 按位与生成 valid_mask。因此一个外设中断能进入仲裁必须同时满足两个条件：外设挂起信号为 1，且对应 int_en 位为 1。int_pri 只决定多个已使能挂起源之间的相对顺序；优先级 0 在当前 RTL 中是最低权重，不等价于自动屏蔽。软件若要禁止某个源，必须清除 int_en。

优先级仲裁器把中断源数量向上补齐到 2 的幂，并建立 NUM_STAGES=\$clog2(MAX_SOURCES_POW2) 级比较流水。第 0 级在时钟边沿采样 valid_in 和 pri_in：无效源的优先级写为 0，有效源携带原始优先级和中断号。后续每一级两两比较优先级，较大者前进；优先级相等时保留较小中断号。最终输出 find_max_id_out 与延迟对齐的 find_max_valid_out。plic.sv 再用该中断号索引 vectable/objtable，先写入 mvec_next/marg_next，下一拍更新 mvec/marg，以降低“仲裁结果 -\> 表项读 -\> CPU 外部中断输出”的时序压力。

PLIC 寄存器包括以下内容：int_en 控制每个中断源是否参与仲裁；int_pri 保存每源 8 位优先级；vectable 保存处理函数入口地址；objtable 保存处理函数参数；mvec/marg 是硬件更新的当前仲裁结果。软件在 plic_dispatch() 中读取 mvec/marg，把 mvec 转成函数指针，把 marg 转成参数指针后调用设备处理函数。寄存器地址映射如下。

| 寄存器名称 | 地址偏移量 | 大小 | 访问类型 | 描述 |
|:--:|:--:|:--:|:--:|:--:|
| INT_EN | 0x0000 | PLIC_NUM_SOURCES 位（按字节对齐） | 读/写 | 每位对应一个中断源的使能 |
| INT_MVEC | 0x0100 | 4 字节 | 只读 | 当前最高优先级中断的向量地址（由硬件更新） |
| INT_MARG | 0x0104 | 4 字节 | 只读 | 当前最高优先级中断的参数（由硬件更新） |
| INT_PRI | 0x1000 | PLIC_NUM_SOURCES × 1 字节 | 读/写 | 每源 8 位优先级 |
| INT_VECTABLE | 0x2000 | PLIC_NUM_SOURCES × 4 字节 | 读/写 | 每源 32 位向量地址 |
| INT_OBJS | 0x3000 | PLIC_NUM_SOURCES × 4 字节 | 读/写 | 每源 32 位参数表项 |

表32 PLIC 寄存器地址映射表

表中 PLIC_NUM_SOURCES 来自 defines.svh，当前值为 11。INT_PRI 按字节寻址，RTL 写入时使用 wstrb 更新一个 32 位总线拍内最多 4 个优先级；INT_VECTABLE 与 INT_OBJS 按 32 位表项访问，索引来自地址位 \[10:2\]。INT_VECTABLE_ADDR 这一地址在读路径中同时用于读取当前获胜中断号，因此软件通常通过 INT_MVEC/INT_MARG 获取分发信息，而不依赖该调试读口。

#### 5.8.3 中断处理原子性保障

中断系统对原子操作和不可中断访存采用延迟响应机制。CLINT 陷入逻辑监控来自 HDU/Ctrl 的 atom_opt_busy_i，若流水线中存在尚未完成的原子序列、拆分访存或 LSU 关键事务，新的异步中断不会立即进入 CSR 写入状态。此时 S_INT_PENDING 保持，int_assert_o 可以让前端停止错误路径推进，但 mepc/mstatus/mcause 还不会被写入，PC 跳转也不会真正发出。

这个机制的核心是把“发现中断”和“提交陷入”分开。发现阶段只记录 cause 和候选返回 PC；提交阶段必须等原子序列或访存事务完成后才能进行。若在 LR/SC、AMO 或非对齐拆分访问中间插入陷入，软件返回后可能观察到半完成状态，破坏原子操作语义或让两拍访问只完成其中一拍。延迟响应牺牲少量中断响应时间，换取访存和原子序列的架构一致性。

同步异常不使用同样的延迟语义。非法指令、ecall、ebreak、取指非对齐等异常与当前指令绑定，应在当前指令处理点进入陷入处理；若异常和异步中断同拍出现，当前 RTL 优先保存同步异常 cause。这样可以保证异常报告对应触发指令，而不是被外部中断抢先覆盖。

### 5.9 AXI 互连模块

AXI 互连模块（axi_interconnect）连接两个主机端口与最多六个目标端口，采用 AXI4-Lite 协议握手，完成主机仲裁、地址解码、通道路由与未完成事务跟踪。M0 为 IFU 只读取指端口，仅访问 IMEM；M1 为 LSU 读写端口，可访问 IMEM、DMEM、DM、APB 外设、CLINT 和 PLIC。当前实现为单一模块内部组织的仲裁与路由逻辑，而不是独立例化额外的多路复用/解复用子模块。

模块的参数定义如下表所示：

|     参数名称     | 默认值 |                       描述                        |
|:----------------:|:------:|:-------------------------------------------------:|
|  C_AXI_ID_WIDTH  |   2    | 兼容保留参数，当前 AXI4-Lite 接口不输出 ID 信号。 |
| C_AXI_DATA_WIDTH |   32   |             AXI4-Lite 数据通道位宽。              |
| C_AXI_ADDR_WIDTH |   32   |             AXI4-Lite 地址通道位宽。              |

表33 AXI 互连模块参数定义表

除时钟和复位信号外，模块具有 2 个 AXI4-Lite 主接口输入，以及面向 APB 桥、CLINT、PLIC、IMEM、DMEM 和 DM 的 AXI4-Lite 目标侧输出接口；在当前 SoC 顶层中 DM 接口预留未连接。

M0 主接口专门用于指令取指，仅包含 AXI4-Lite 读地址和读数据通道；M1 主接口用于数据访问和外设控制，包含 AW/W/B/AR/R 五个通道。二者的定义分别与章节“CPU 顶层接口”中的 M0_AXI 和 M1_AXI 一致。OM0、OM1、OM2 分别连接 AXI2APB 桥、CLINT 和 PLIC。

此外，IMEM_AXI、DMEM_AXI 和 DM_AXI 分别连接指令存储器 u_imem、数据存储器 u_dmem 和调试模块预留端口，接口同样采用 AXI4-Lite 读写通道。

系统在单个 axi_interconnect 模块内完成两类逻辑：一类是 M0/M1 主机间对 IMEM 读通道的仲裁，另一类是 M1 到各目标设备的地址解码与通道路由。IMEM、DMEM、CLINT、PLIC、APB 和 DM 均作为互连目标参与事务计数与响应路由；u_imem/u_dmem 在 SoC 顶层作为独立 AXI4-Lite 存储器从设备实例连接。

主机仲裁：M0（仅读）和 M1（读写）共享 IMEM 读通道，M1 访问 IMEM 时优先级高于 M0；当 M1 无 IMEM 读请求且无活跃 IMEM 读事务时，M0 取指才能获得授权。互连为 M0 和 M1 维护独立未完成事务计数，用于决定读响应应返回给哪个主机，并避免取指与数据访问响应错配。

目标路由：M1 根据访问地址被并行解码到 IMEM、DMEM、DM、APB、CLINT 或 PLIC。读、写数据和写响应通道分别由 m1_slave_sel_r、m1_slave_sel_w 和 m1_slave_sel_b 记录当前服务目标，并配合每目标未完成事务计数器保证响应返回到正确通道。

#### 5.9.1 地址映射与解码

地址空间采用32位架构，按功能区域划分为六个主要段，如下表所示：

| 地址范围 | 目标设备 | 大小 | 描述 |
|:--:|:--:|:--:|:--:|
| 0x0000_0000 - 0x0000_0FFF | DM | 4 KB | 调试模块预留空间 |
| 0x0200_0000 - 0x0200_FFFF | CLINT | 64 KB | 核心本地中断控制器 |
| 0x0C00_0000 - 0x0C00_FFFF | PLIC | 64 KB | 平台级中断控制器 |
| 0x8000_0000 - 0x8001_FFFF | IMEM/u_imem | 128 KB | 指令存储器从设备，地址宽度由 `ITCM_ADDR_WIDTH` 参数给出 |
| 0x8010_0000 - 0x8010_FFFF | DMEM/u_dmem | 64 KB | 数据存储器从设备，地址宽度由 `DTCM_ADDR_WIDTH` 参数给出 |
| 0x8400_0000 - 0x840F_FFFF | APB 外设 | 1 MB | AXI2APB 桥后端外设空间 |

表34 AXI 总线地址空间映射表

地址解码不是软件式区间遍历，而是在 RTL 中对地址高位进行并行比较。以 IMEM 为例，is_m_imem_r 比较 ARADDR\[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L\] 与 IMEM_BASE_ADDR_L 的同一高位切片；DMEM、APB、CLINT、PLIC 和 DM 使用各自地址宽度做同类比较。ITCM_ADDR_WIDTH/DTCM_ADDR_WIDTH 是当前 RTL 保留的参数名，用于给出 u_imem/u_dmem 的地址宽度，并不表示 CPU 顶层还有独立紧耦合存储器端口。解码结果直接参与 ARREADY/AWREADY 授权和目标通道 VALID 生成，使地址阶段已经确定后续响应来源。

#### 5.9.2 主机多路复用器仲裁

读地址通道仲裁：M1 访问 IMEM 时享有优先权。M1 发起 IMEM 读请求时，m1_imem_ar_grant 置起；只有在 M1 无 IMEM 读请求且无活跃 IMEM 读事务时，M0 才能通过 m0_imem_ar_grant 访问 IMEM。该策略保证数据侧对指令存储区域的访问不会被取指流长期占用，同时允许取指在空闲时持续发起 AR。

读数据通道路由：互连基于未完成事务计数和选择寄存器决定响应去向。M0 侧带有深度 4 的取指响应 FIFO，保存 IMEM_AXI_RDATA/RRESP。当 M0 已经有未返回取指响应，而 M1 又需要读取 IMEM 时，互连先把 M0 响应缓存起来；只有 m0_rdata_all_cached 成立时，M1 才允许选择 IMEM R 通道。这样可以避免 M0 未消费的指令响应与 M1 数据响应在同一从设备 R 通道上发生归属混淆。

写通道处理：只有 M1 支持写操作。互连根据 M1_AXI_AWADDR 解码目标，并把 AW、W 和 B 分别路由到 IMEM、DMEM、DM、APB、CLINT 或 PLIC。当前写数据目标选择使用 AW 握手结果建立 m1_select\_\_w/b，避免 AW 尚未握手而 W 先被误计数导致计数器下溢。每个目标分别维护 W/B 未完成事务计数，AW 握手递增，W 或 B 握手递减。

#### 5.9.3 目标端口路由

地址通道路由：读地址和写地址分别根据 M1_AXI_ARADDR/M1_AXI_AWADDR 并行判断目标区域，匹配后只向对应目标端口转发 VALID/ADDR/PROT。READY 由目标端口返回并参与 M1 侧 ARREADY/AWREADY 生成。若地址没有命中任何目标，M1 侧就绪信号不会被拉高，访问会停在主机侧等待。

数据通道选择：读、写数据和写响应三类通道分别维护 6 位独热选择寄存器，第 0 位到第 5 位对应 IMEM、DMEM、DM、APB、CLINT 和 PLIC。如果某个目标已有活跃事务，选择寄存器保持该目标；如果所有目标均无活跃事务，则根据新的地址授权分配通道。

选择寄存器更新在时序逻辑中使用下一拍活跃向量。若活跃向量为单热编码，则选择对应目标；若活跃向量为 0，则清空选择；若出现多个目标同时活跃，RTL 保持上一次选择，不主动切换。该实现牺牲了多目标并发读写的调度复杂度，换取较小选择逻辑和确定的响应归属。

#### 5.9.4 未完成事务管理

事务计数器逻辑：当前 axi_interconnect 为各主机和目标通道维护 4 位未完成事务计数。cnt_nxt() 根据递增/递减同拍情况返回 cnt+1、cnt-1 或保持原值；地址握手成功时计数递增，响应或数据握手完成时计数递减，计数是否非零直接驱动活跃向量和选择寄存器更新。

主机端事务跟踪：M0 配备 IMEM 读事务计数器；M1 为 IMEM、DMEM、DM、APB、CLINT 和 PLIC 分别维护读、写数据和写响应计数器。这些计数器的活跃状态直接控制 M0/M1 仲裁、M1 目标选择以及响应返回路径。

目标端事务跟踪：对 M1 可访问的六个目标分别跟踪 R/W/B 三类事务，读通道从 AR 握手到 R 握手，写数据通道从 AW 握手到 W 握手，写响应通道从 AW 握手到 B 握手。计数结果组成 active 向量，驱动 m1_slave_sel_r/w/b 状态更新。

事务信号定义：地址通道的事务启动必须同时满足 VALID、READY 和地址匹配三个条件；数据或响应通道完成必须满足 VALID、READY 和当前通道选择条件。由于当前接口不支持 Burst，事务跟踪不检查 LAST 信号。

#### 5.9.5 协议转换与外设访问

系统提供三个 AXI4-Lite 输出接口，分别用于连接 AXI2APB 桥、CLINT 和 PLIC 控制器。由于 M1 本身采用单拍 AXI4-Lite 访问，互连主要负责地址命中后的信号转发和响应回传，不需要进行突发传输拆分。

AXI2APB 桥把 AXI4-Lite 的读写通道转换为 APB 的两阶段访问。写路径先在 AXI AW/W 通道接收地址和写数据，锁存低 20 位 APB 地址、写数据和字节位置；若 APB 状态机空闲，则进入 APB SETUP，随后在 ACCESS 阶段拉高 PENABLE，等待目标外设 PREADY。读路径在 AR 握手后锁存地址，同样经过 SETUP/ACCESS，在 PREADY 有效时采样 PRDATA 并通过 AXI R 通道返回。读写不能同时占用 APB 状态机，若一侧正在访问，另一侧进入等待状态。

APB 设备选择由地址位 \[14:12\] 解码，8 个设备槽分别对应 Timer、SPI、I2C0、I2C1、UART0、UART1、GPIO0 和 GPIO1。桥内部用 PSEL\[APB_DEV_COUNT-1:0\] 选择设备，用被选设备的 PREADY/PSLVERR/PRDATA 生成 AXI 响应。若关闭某个外设，perip_top 需要对该槽位给出稳定的默认 PREADY/PRDATA/PSLVERR，避免 LSU 访问无实例设备时出现悬空返回。

外设访问不能参与 LSU 热点缓存和 DMEM 快速旁路。APB 外设寄存器通常具有读副作用、写清除位或等待状态，不能被当作普通可缓存内存；因此互连地址命中 APB、CLINT、PLIC 或 DM 区域时，LSU 必须走普通 AXI4-Lite 事务完成路径。软件侧则通过 volatile 寄存器封装保证编译器不合并或重排外设访问。

### 5.10 外设模块

SoC 通过参数化外设子系统提供板级输入输出能力。该子系统由 perip_top 统一管理，集成 PWM、SPI、I2C、UART 和 GPIO 等 APB 外设 IP，并在 Alkaid 顶层完成端口、复用和中断连接。

外设模块采用 SoC 参数控制。alkaid_soc_top 将 ENABLE_PERIP_TIMER、ENABLE_PERIP_SPI、ENABLE_PERIP_I2C0、ENABLE_PERIP_I2C1、ENABLE_PERIP_UART0、ENABLE_PERIP_UART1、ENABLE_PERIP_GPIO0 和 ENABLE_PERIP_GPIO1 传入 perip_top。perip_top 内部使用条件生成块实例化或裁剪具体外设；外设关闭时，对应 APB 选择、输出端口和中断源给出稳定默认值，避免未例化模块留下悬空信号。Vivado IP GUI 中的外设开关同步控制顶层端口可见性，使 BD 里关闭的 UART/SPI/I2C/GPIO 引脚不再要求用户连接，重新打开后端口恢复显示。

外设访问依次经过 LSU M1_AXI、axi_interconnect、AXI2APB 桥和 perip_top。AXI2APB 将 APB 地址译码为 PSEL 位，perip_top 根据选择信号把 PADDR/PWRITE/PWDATA/PENABLE 转发给目标外设，再把 PRDATA/PREADY/PSLVERR 组合返回。由于 APB 外设访问延迟和 DMEM 存储访问不同，LSU 不能把 APB 加载当作普通可旁路 DMEM 加载；热点缓存、DMEM 标签和非对齐拆分访问也不会覆盖 APB 地址空间。

| APB 目标 | 典型用途 | 参数开关 | 与 GPIO0 的关系 |
|:--:|:--:|:--:|:--:|
| Timer/PWM | 四组 PWM 定时输出、系统外设定时 | `ENABLE_PERIP_TIMER` | PWM 输出复用 GPIO0\[0:15\]，若 GPIO0 关闭，PWM 顶层引脚路径不可用 |
| SPI0 | SPI 主机接口，含 SCK、CSN、DQ | `ENABLE_PERIP_SPI` | 复用 GPIO0\[22:30\] |
| I2C0 | I2C0 SCL/SDA 双向开漏线 | `ENABLE_PERIP_I2C0` | 复用 GPIO0\[18:19\] |
| I2C1 | I2C1 SCL/SDA 双向开漏线 | `ENABLE_PERIP_I2C1` | 复用 GPIO0\[20:21\] |
| UART0 | 默认调试串口 | `ENABLE_PERIP_UART0` | 使用独立 UART0 顶层引脚，不依赖 GPIO0 IOF |
| UART1 | 第二路串口 | `ENABLE_PERIP_UART1` | 复用 GPIO0\[16:17\] |
| GPIO0 | 32 位通用 IO 与 IOF 复用控制 | `ENABLE_PERIP_GPIO0` | 其它复用外设依赖 GPIO0.IOFCFG 选择顶层引脚功能 |
| GPIO1 | 32 位独立通用 IO | `ENABLE_PERIP_GPIO1` | 不参与 GPIO0 IOF 复用 |

表35 系统外设配置与引脚复用表

GPIO0 的 IOF 复用是软硬件协同接口。硬件中 GPIO0.IOFCFG 每一位决定对应顶层引脚是普通 GPIO 还是外设功能；软件 BSP 的 pinmux.h/pinmux.c 用清晰宏定义封装这些位，提供 pinmux_select_pwm()、pinmux_select_uart1()、pinmux_select_i2c0()、pinmux_select_i2c1()、pinmux_select_spi0() 和 pinmux_select_all_gpio0()。例如打开 UART1 时，软件设置 GPIO0\[16\] 和 GPIO0\[17\] 的 IOF 位；若用户希望恢复普通 GPIO，则清除同一掩码。

温湿度气压/OLED 应用使用 GPIO0\[18\] 作为 I2C SCL，GPIO0\[19\] 作为 I2C SDA，与外部环境传感器和 SSD1306 OLED 模块连接。该应用的软件 I2C 后端通过 GPIO 开漏方式模拟 I2C 时序，也保留了切换到 APB I2C0 控制器的硬件 I2C后端。硬件 I2C 模式下，I2C0 挂接在 AXI2APB 后端，软件通过 GPIO0.IOFCFG 将 GPIO0\[18:19\] 复用为 I2C0 SCL/SDA；软件 I2C 模式下，GPIO0\[18:19\] 作为普通 GPIO 输入/输出方向动态切换，以实现开漏总线行为。OLED 默认使用 0x3c 地址，按照 SSD1306 128x64 页面模式刷新。传感器驱动支持 AHT30、HDC3020、BME280 和 BME680，其中 AHT30 默认地址为 0x38，HDC3020 默认地址为 0x44，BME280 支持 0x76/0x77，BME680 支持 0x76/0x77。由于这些设备均挂接在同一条 I2C 总线上，应用启动后会通过地址探测确认在线设备，并只读取已成功探测到的传感器。

该设计验证了外设子系统的两个关键能力：一是 AXI/APB 地址空间下 I2C、GPIO 等低速外设能够被 CPU 正确访问；二是 GPIO0.IOFCFG 引脚复用机制能够支撑真实板级外设连接，使 SoC 顶层端口、BSP 驱动和 RTOS 应用形成闭环。

## 6 分支预测参数化设计与对比

分支预测模块在同一套 RTL 中通过 ENABLE_BPU_ENHANCED 和 ENABLE_BPU_TAGE 条件生成。基础配置使用轻量 BPU，以满足 RV32IM 面积和时序约束；增强 BPU 用于控制流密集目标程序的性能配置。TAGE 作为增强 BPU 内的可选子功能，默认关闭，因为它的 LUT、寄存器和 IFU PC 路径代价高于普通 GShare。

### 6.1 参数化范围与配置传递

分支预测相关参数从 make.conf、config.svh 或 Vivado IP GUI 进入 SoC 顶层，再由 alkaid_soc_top 传到 core_top 和 ifu。ifu.sv 内部使用条件生成块选择 sbpu 或 enhanced_bpu。这种包裹方式有两个硬约束：第一，增强功能关闭时不能留下无用表项、预测元数据寄存器和宽选择器；第二，TAGE 关闭时只保留 GShare、BTB、循环预测器和 RAS 所需结构，不能让 TAGE 的多表比较器进入 PC 选择路径。

| 参数 | 所在层次 | 当前设计含义 |
|:--:|:--:|:--:|
| `ENABLE_BPU_ENHANCED` | SoC/Core/IFU | 打开增强版分支预测。为 0 时生成基础 `sbpu`，增强 BPU 模块、BTB/GShare 预测元数据和增强训练接口不生成。 |
| `ENABLE_BPU_TAGE` | IFU/enhanced_bpu | 在增强 BPU 内生成 TAGE-like 多历史表。该开关只有增强 BPU 打开时有效。 |
| `BPU_BHT_ENTRIES` | sbpu | 基础 BPU 的 2 位方向计数器表项数，RTL 按 2 的幂规整。 |
| `ENABLE_BPU_LOOP_PRED` | sbpu/enhanced_bpu | 循环预测器开关。关闭时循环次数、标签和置信状态表项不应进入生成结构。 |
| `BPU_LOOP_ENTRIES`、`BPU_LOOP_TAG_WIDTH`、`BPU_LOOP_COUNT_WIDTH` | sbpu/enhanced_bpu | 循环预测器表项数、标签位宽和迭代计数位宽。 |
| `ENABLE_BPU_CORR_PRED` | sbpu | 基础 BPU 的相关方向预测开关。GUI 使用“相关方向预测”，避免和 RAW 冒险中的相关性混淆。 |
| `BPU_CORR_HISTORY_ENTRIES`、`BPU_CORR_HISTORY_BITS`、`BPU_CORR_PHT_ENTRIES` | sbpu | 基础相关方向预测的局部历史表、历史长度和 PHT 表项数。 |
| `BPU_JALR_ENTRIES` | sbpu | 基础 BPU 的 JALR 目标缓存表项数。 |
| `BPU_RAS_DEPTH` | sbpu | 基础 BPU 返回地址栈深度。 |
| `BPU_BTB_SETS` | enhanced_bpu | 增强 BPU 的 BTB 组数，保存标签、控制流类型和目标地址。 |
| `BPU_GSHARE_ENTRIES`、`BPU_GHR_BITS` | enhanced_bpu/dispatch/exu_bru | GShare PHT 表项数和全局历史长度；`BPU_GHR_BITS` 同时决定预测快照元数据位宽。 |
| `BPU_ENH_RAS_DEPTH` | enhanced_bpu | 增强 BPU 返回地址栈深度。该参数与基础 BPU 的 `BPU_RAS_DEPTH` 分开传递，但 GUI 应在当前预测模式下只显示有效的一组设置。 |
| `BPU_TAGE_TABLES` | enhanced_bpu | TAGE 表数量，RTL 内限制为 2 到 4 张表。 |
| `BPU_TAGE_ENTRIES` | enhanced_bpu | 每张 TAGE 表项数，综合时按 2 的幂规整。 |
| `BPU_TAGE_TAG_WIDTH` | enhanced_bpu | TAGE 标签位宽，影响误命中率和比较器面积。 |
| `BPU_TAGE_HIST0..3` | enhanced_bpu | 各 TAGE 表使用的历史长度，未生成的表不使用对应参数。 |

表36 BPU相关参数含义表

### 6.2 基础轻量 BPU

基础 sbpu 面向面积优先配置，覆盖范围限定在低成本预测结构：后向条件分支倾向跳转，前向条件分支倾向不跳转；直接 JAL 目标由 PC 和 J 型立即数计算；JALR 返回优先使用 RAS 栈顶，非返回类 JALR 可命中小型目标缓存；小型循环预测器用少量状态改善固定次数循环；相关方向预测在静态偏置与局部历史之间选择，用于修正部分前向/后向分支的稳定偏差。

基础 BPU 的训练策略较保守。前端只输出预测方向、预测目标和少量标记，BRU 在 EXU 阶段计算真实方向和真实目标后决定是否冲刷。若预测跳转但真实不跳，BRU 把 PC 修正到顺序地址；若预测不跳但真实跳转，BRU 把 PC 修正到真实目标；若方向正确但目标错误，BRU 仍触发重定向并训练目标缓存。该路径面积较小，适合作为 RV32IM/RV64IM 的基础分支预测实现。

### 6.3 增强 BPU 与可选 TAGE 设计

增强 enhanced_bpu 以 PC 为入口查询预测表，不等待指令取回后再解析操作码。IFU 给出 pc_i 和 pc_valid_i 后，增强 BPU 并行查询 BTB、GShare PHT、循环预测器、RAS，并在 TAGE 打开时额外查询多张带标签历史表。预测输出包括 branch_taken、branch_addr、pred_taken、pred_target 和 pred_ghr。这些预测元数据必须随同一条指令穿过 IFU 未完成事务 FIFO、IDU 保留栈、Dispatch 和 EXU，否则 BRU 训练会把错误 PC 或错误历史写回预测表。

增强 BPU 的主要结构如下表37：

| 结构 | 设计实现 | 性能作用 | 面积/时序代价 |
|:--:|:--:|:--:|:--:|
| BTB | 按 PC 索引，保存有效位、标签、类型和目标。类型用于区分条件分支、JAL、CALL、RET、间接跳转。 | 让取指阶段提前获得目标地址，减少 JAL/JALR/RET 反复等到 EXU 才重定向。 | 标签比较和目标选择器进入 IFU PC 路径，表项过大会直接压低 WNS。 |
| GShare | PC 索引与 GHR 异或得到 PHT 索引，计数器按真实跳转/不跳转饱和更新。 | 对同一 PC 在不同历史上下文下的方向差异建模，提升普通条件分支预测。 | GHR 快照需要随流水传递，PHT 读和 BTB 结果要在前端同拍合并。 |
| 循环预测器 | 保存循环 PC、迭代计数和置信状态。 | 小循环退出前后方向稳定，可用很小表项换到较高收益。 | 表项不能过深，否则收益被 IFU 表项选择器和 GUI 默认面积抵消。 |
| RAS | CALL 写入返回地址，RET 预测时优先使用栈顶。 | 函数返回目标通常由调用点决定，RAS 能避免 RET 被 BTB 冲突污染。 | 深度增大会增加指针、栈存储和冲刷恢复状态。 |
| TAGE | 生成 2 到 4 张不同历史长度的带标签表，每项包含标签、方向计数器和有用位。 | 对长历史相关条件分支更强，局部程序可提高方向准确率。 | 多表标签比较、提供者选择和分配更新面积大，默认关闭。 |

表37 增强BPU结构表

TAGE 的实现被放在 if (ENABLE_BPU_TAGE) begin : gen_tage 生成块内。RTL 对 BPU_TAGE_TABLES 做 2 到 4 的取值限制，防止 GUI 或脚本传入过大表数导致面积失控。关闭 TAGE 时，提供者命中、TAGE 方向选择、有用位更新和分配逻辑都不生成，增强 BPU 退化为 BTB + GShare + 循环预测器 + RAS。

### 6.4 流水线信号传递与回写通路

增强 BPU 的正确性要求预测 PC、返回指令和后端真实结果保持对齐。取指端存在 AXI 未完成事务，请求发出和指令返回可能相隔多个周期；IDU 还有指令保留栈；Dispatch 可能因为 RAW/WAW 或执行单元忙状态保持等待槽。因此预测元数据必须与指令本身采用相同的握手、暂停和冲刷规则。

| 阶段 | 预测相关流水信息 | 进入条件 | 保持/清除条件 |
|:--:|:--:|:--:|:--:|
| IFU PC 选择 | `branch_taken`、`branch_addr`、EXU `jump_flag`、异常跳转 | PC 可更新且无前端暂停 | EXU/CLINT 重定向优先级高于预测跳转；暂停时 PC 保持 |
| IFU AXI 主接口 | 取指地址、预测目标、GHR 快照、预测跳转标记 | AR 握手或同周期响应 | 冲刷后返回的旧请求不得重新置有效 |
| IDU/IRS | 指令、PC、预测元数据、C 指令长度 | IFU 返回有效指令且 IDU 可接收 | 保留栈满时反压；冲刷清除错误路径 |
| Dispatch | 控制流类型、默认下一 PC、预测元数据 | IDU 有效且 HDU 允许发射 | 等待槽捕获时一并保存预测元数据；提交/冲刷时释放 |
| EXU/BRU | 比较操作数、真实目标、预测目标/GHR | Dispatch 发射 BJP 请求 | BRU 对方向/目标失配产生重定向，并输出训练包 |
| BPU 更新 | 更新 PC、目标、类型、真实方向、GHR | BRU 更新有效且无中断屏蔽 | 异常或中断路径不训练错误控制流 |

表38 分支预测流水线信息与控制状态表

BRU 的失配判定以真实语义为准：条件分支由比较结果决定，JAL/JALR 是控制流请求时实际跳转；JALR 目标使用 (rs1 + imm) & ~1；普通条件分支/JAL 使用 Dispatch 已计算好的 PC+imm。方向失配和目标失配都会触发冲刷，但统计定义不同：方向命中率只关心跳转/不跳转，完整预测正确率要求方向和目标同时正确。

### 6.5 参数化配置对比与设计结论

分支预测评估结果显示，增强 BPU 不带 TAGE 时可以降低分支回滚；TAGE 在 RV32IM+Zba/Zbb/Zbs、LSU 热点缓存、增强 BPU 同时打开的配置下取得最高 CoreMark 分数。TAGE 的代价集中在多表标签比较、提供者选择、有用位更新和预测元数据选择器，因此本设计将基础 BPU 作为默认实现，增强 BPU 作为可选性能配置，TAGE 作为增强 BPU 下的独立可选参数。

CoreMark 测试数据如下，所有列出的运行均以 crcfinal=0xe714 作为正确性检查。表中的“分支回滚次数”是 CoreMark 定时区内因分支方向或目标预测错误而触发流水线冲刷的次数；“加载后分支等待次数”是 CoreMark 定时区内分支依赖前序加载数据而进入等待队列的次数，用于评估加载后分支冒险的影响。

| **配置** | **主要开关** | **CoreMark** | **分支回滚次数** | **加载后分支等待次数** | **程序指令数** |
|:---|:---|---:|:--:|:--:|:--:|
| 基础配置 | RV32IM，热点缓存关闭，增强 BPU 关闭 | `331.600169` | `2037` | `8785` | `293352` |
| 增强 BPU，无 TAGE | RV32IM，增强 BPU 打开，TAGE 关闭 | `338.790112` | `1407` | `8785` | `293540` |
| 热点缓存 + 增强 BPU，无 TAGE | RV32IM，热点缓存深度 64，增强 BPU 打开，TAGE 关闭 | `354.791099` | `1403` | `3528` | `293559` |
| 热点缓存 + 增强 BPU + TAGE | RV32IM，热点缓存深度 64，增强 BPU 打开，TAGE 打开 | `356.735159` | `1601` | `3528` | `293549` |
| 热点缓存 + 增强 BPU，无 TAGE + Zba/Zbb/Zbs | RV32IM+Zba/Zbb/Zbs，热点缓存深度 64，增强 BPU 打开，TAGE 关闭 | `353.506787` | `1806` | `3528` | `291028` |
| 热点缓存 + 增强 BPU + TAGE + Zba/Zbb/Zbs | RV32IM+Zba/Zbb/Zbs，热点缓存深度 64，增强 BPU 打开，TAGE 打开 | `359.030330` | `1543` | `3528` | `290880` |

表39 CoreMark分数与配置关系表

单独打开增强 BPU 时，分支回滚次数从 2037 降到 1407，但加载后分支等待仍由同步 DMEM 加载延迟决定；加入热点缓存后，加载后分支等待次数从 8785 降到 3528。Zba/Zbb/Zbs 进一步减少动态指令数，TAGE 在该配置下把无 TAGE 的 353.506787 提高到 359.030330。因此最高性能组合为热点缓存 + 增强 BPU + TAGE + Zba/Zbb/Zbs；若实现约束更紧，无 TAGE 配置可作为低成本性能选项。

## 7 时序收敛优化设计

Alkaid 的时序难点集中在“宽数据旁路、分支重定向、同步总线存储器、可选预测表、外设/中断控制”几类路径交汇的位置。本项目的时序优化原则是：以完整实现 WNS/WHS 为准，以 u_core LUT 为面积统计对象，以功能回归和 CoreMark CRC 确认没有用错误路径换性能。

### 7.1 关键路径来源分析

最典型的长路径有四类。

第一类是执行结果旁路到分支比较。若把 LSU 同步 RAM 返回数据、ALU 结果、MUL 结果都拉回 Dispatch，再由 Dispatch 组合决定分支操作数，会形成“执行数据 -\> HDU/Dispatch 选择 -\> BRU 比较 -\> 重定向 -\> IFU PC 使能/IDU 保留栈写使能”的长组合逻辑路径。该路径性能收益很大，因为加载后的分支可以少等一拍；

第二类是 IFU PC 更新路径。基础 BPU、增强 BPU、EXU 重定向、CLINT 陷入、暂停/冲刷和 C 指令半字对齐都会影响下一 PC。PC 使能和 PC 数据端扇出高，任何把分支比较、保留栈写使能或 AXI 未完成事务状态直接接入 PC 更新的改写，都可能把最长路径转移到前端。

第三类是 Dispatch 地址生成路径。MEM 地址、JALR 目标和分支目标都需要加法器。若共享加法器，面积较小，但 MEM 与 BJP 控制可能互相拖累；若拆分加法器，路径更清晰，但 LUT 和进位链增加。因此 ENABLE_BPU_ENHANCED 打开时生成拆分加法器，基础配置保持共享加法器，避免基础面积上涨。

第四类是可选表项和参数化流水载荷。增强 BPU、TAGE、热点缓存、非对齐访存、C/A/Zb 扩展都会增加流水载荷位宽和选择器。如果开关关闭后只是输出常量但仍保留表项或宽寄存器，面积和时序都会受到影响。因此本项目要求使用条件生成块隔离结构，而不是仅在运行时屏蔽使能。

### 7.2 级间寄存器与组合逻辑路径拆分

流水线把关键级间寄存器放在三个位置。IFU/IDU 寄存器锁存指令、PC 和预测元数据；IDU/Dispatch 寄存器锁存译码流水信息；Dispatch/EXU 寄存器由 dispatch_pipe 锁存功能单元请求、操作数、提交 ID、MEM 地址、BJP 目标和可选预测元数据。该寄存级使 EXU 看到稳定控制信息，并使 HDU 释放和 WBU 提交在时钟边沿对齐。

宽数据旁路被限制在 EXU 局部暂存区内。ALU、LSU 和 MUL 完成后把结果写入本地暂存区，下一条可旁路消费的指令在 EXU 内通过小范围选择器选择操作数。Dispatch/HDU 只根据提交 ID、暂存区有效位和执行类型判断是否可发射，不把完整 32/64 位数据拉回前一级。这种“控制在 Dispatch、数据在 EXU”的拆分是时序收敛的核心。

MEM 地址是例外，因为 LSU 发起 AXI4-Lite DMEM 请求前必须知道地址。为处理“加载 -\> 存储/加载地址”依赖，Dispatch 内有 AGU 前递保持：当前序 ALU/LSU 结果可用于地址 rs1 时，先把该值捕获到 agu_forward_data，之后 MEM 指令使用这个稳定值计算 mem_addr_sum。该机制只服务 MEM rs1 地址，不扩展到分支比较和普通操作数，从而把收益限制在必要路径。

LSU 热点缓存的时序处理也遵循同一原则。Dispatch 侧只保存标签/有效位影子表并判断命中，EXU LSU 侧保存数据体。命中信息作为一位命中标志加路号/索引元数据随发射进入 EXU；EXU 只在 LSU 内部选择缓存数据或 AXI 读返回数据。这样可以减少依赖加载的分支等待，但不会把缓存数据组合送到 Dispatch 分支比较路径。

### 7.3 面积优化与参数默认值策略

面积优化要求每个可选功能满足“收益有性能计数和 PPA 证据、关闭后不生成相关结构”的原则。RV32IM + Zicsr 基础配置关闭 ENABLE_MISALIGNED_DATA、ENABLE_LSU_HOT_CACHE、ENABLE_BPU_ENHANCED、ENABLE_BPU_TAGE 和可选指令扩展，只保留必要执行路径。RV64、C、A、Zba/Zbb/Zbs、热点缓存、增强 BPU 和外设模块都作为参数化可选项。

对面积敏感的结构优先使用小状态机和局部寄存器。例如 DIV 顺序除法采用紧凑状态编码和试减法复用比较；MUL 避免默认恢复大组合快路径；WBU 对 ALU/MUL 使用小 FIFO 缓解同拍冲突，而不是给每个执行单元建立完整重排序缓冲；HDU 使用 4 个提交 ID 槽位表示有限乱序窗口，而不是扩大成通用发射队列。

外设模块也通过参数生成。perip_top 中 Timer、SPI、I2C0、I2C1、UART0、UART1、GPIO0、GPIO1 都有 ENABLE_PERIP\_ 开关。SoC 顶层端口和 Vivado IP GUI 需要跟随这些开关启用或灰化。对于依赖 GPIO0 IOF 的 UART1/I2C/SPI/PWM，引脚复用要求 GPIO0 打开；若 GPIO0 关闭，相关外设选项应在 GUI 中灰化，防止用户生成没有顶层引脚路径的配置。

### 7.4 PPA 指标读取与评估方法

性能指标以仿真输出的 CoreMark 和硬件计数器为主。CoreMark 必须同时检查分数、周期数或节拍数、IPC 和 CRC。CRC 0xe714 是当前 CoreMark 配置的正确性参考；单次迭代下出现运行时间不足 10 秒的提示，不等价于功能错误。报告中使用的两个定时区计数器定义如下：一是“加载后分支等待次数”，统计分支指令因读取前序加载结果而进入等待队列的次数；二是“分支回滚次数”，统计分支预测错误导致流水线冲刷的次数。PERF_METRIC 中的 CYCLES/INSTS/IPC 用于区分“减少周期”和“减少动态指令数”两类收益。

本次 FPGA 完整实现采用 AreaOptimized_high 综合指令；后端实现依次使用 ExploreArea、ExtraTimingOpt、AggressiveExplore、Explore 和布线后 AggressiveExplore。时序目标为 100 MHz，对应 CPU 时钟周期 10.000 ns。资源表中的 SoC 数据来自 alkaid_soc_t1_wrapper 顶层，CPU 核数据来自 u_core 单元；面积约束目标是减少 u_core 的 Slice LUT 数量。

<table>
<caption><p>表40 不同配置下资源占用及时序</p></caption>
<colgroup>
<col style="width: 3%" />
<col style="width: 18%" />
<col style="width: 7%" />
<col style="width: 7%" />
<col style="width: 10%" />
<col style="width: 7%" />
<col style="width: 9%" />
<col style="width: 8%" />
<col style="width: 9%" />
<col style="width: 8%" />
<col style="width: 8%" />
</colgroup>
<tbody>
<tr>
<td style="text-align: center;">配置</td>
<td style="text-align: center;">主要设置</td>
<td style="text-align: center;">SoC Slice LUT</td>
<td style="text-align: center;">SoC FF</td>
<td style="text-align: center;">SoC RAMB36</td>
<td style="text-align: center;">SoC DSP</td>
<td style="text-align: center;"><code>u_core</code> Slice LUT</td>
<td style="text-align: center;"><code>u_core</code> FF</td>
<td style="text-align: center;"><code>u_core</code> DSP</td>
<td style="text-align: center;">WNS
(ns)</td>
<td style="text-align: center;">WHS
(ns)</td>
</tr>
<tr>
<td style="text-align: center;">默认配置</td>
<td style="text-align: center;">RV32IM+Zicsr，C/A/Zba/Zbb/Zbs/非对齐访存/LSU 热点缓存/增强 BPU/TAGE 关闭，外设采用 UART0+GPIO0 默认设置</td>
<td style="text-align: center;">6294</td>
<td style="text-align: center;"><code>5379</code></td>
<td style="text-align: center;"><code>48</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;">4144</td>
<td style="text-align: center;"><code>2535</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;"><code>0.181</code></td>
<td style="text-align: center;"><code>0.029</code></td>
</tr>
<tr>
<td style="text-align: center;">性能优先配置</td>
<td style="text-align: center;">RV32IMAC+Zba/Zbb/Zbs，非对齐访存打开，LSU 热点缓存深度 64，增强 BPU 与 TAGE 打开，外设采用 UART0+GPIO0 默认设置</td>
<td style="text-align: center;"><code>9972</code></td>
<td style="text-align: center;"><code>6555</code></td>
<td style="text-align: center;"><code>48</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;"><code>7853</code></td>
<td style="text-align: center;"><code>3723</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;"><code>1.179</code></td>
<td style="text-align: center;"><code>0.035</code></td>
</tr>
</tbody>
</table>

默认配置的 u_core Slice LUT 为 4144，满足 5000 LUT 约束；性能优先配置用于评估主要处理器可选功能打开时的资源压力，u_core Slice LUT 为 7853，超过 5000 LUT 约束，不能作为面积受限配置。

CoreMark 测试使用 make coremark DUMPWAVE=0，ITERATIONS=1，所有有效结果的 crcfinal 均为 0xe714。软件编译采用高优化配置：-O3 -mtune=alkaid -ffunction-sections -fdata-sections -fno-common -funroll-loops -finline-functions -falign-functions=4 -falign-jumps=4 -falign-loops=4 -frename-registers，其中 -mtune=alkaid 为本项目专用调度模型，描述单发射、加载使用延迟、分支代价、乘除延迟和有限旁路能力。下表数据因此同时包含硬件微架构、ISA 扩展选择和编译器调度的贡献。

|  |  |  |  |  |  |  |  |  |
|:--:|:--:|:--:|:--:|:--:|:--:|:--:|:--:|:--:|
| 配置 | 主要 RTL/ISA 开关 | CoreMark | 总节拍数 | 程序周期数 | 指令数 | IPC | 加载后分支等待次数 | 分支回滚次数 |
| 基础配置 | RV32IM，C/A/Zba/Zbb/Zbs/非对齐访存/热点缓存/增强 BPU/TAGE 全关闭 | `331.600169` | `301760` | `366107` | `293352` | `0.8013` | `8785` | `2037` |
| 热点缓存 | RV32IM，`ENABLE_LSU_HOT_CACHE=1`，深度 64 | `344.162995` | `290765` | `354339` | `293502` | `0.8283` | `3528` | `2037` |
| 增强 BPU，无 TAGE | RV32IM，`ENABLE_BPU_ENHANCED=1`，TAGE 关闭 | `338.790112` | `295236` | `361119` | `293540` | `0.8129` | `8785` | `1407` |
| 热点缓存 + 增强 BPU，无 TAGE | RV32IM，热点缓存深度 64，增强 BPU 打开，TAGE 关闭 | `354.791099` | `282042` | `345362` | `293559` | `0.8500` | `3528` | `1403` |
| 热点缓存 + 增强 BPU + TAGE | RV32IM，热点缓存深度 64，增强 BPU 打开，TAGE 打开 | `356.735159` | `280479` | `340753` | `293549` | `0.8615` | `3528` | `1601` |
| 热点缓存 + 增强 BPU，无 TAGE + Zba/Zbb/Zbs | RV32IM+Zba/Zbb/Zbs，热点缓存深度 64，增强 BPU 打开，TAGE 关闭 | `353.506787` | `282968` | `346907` | `291028` | `0.8389` | `3528` | `1806` |
| 热点缓存 + 增强 BPU + TAGE + Zba/Zbb/Zbs | RV32IM+Zba/Zbb/Zbs，热点缓存深度 64，增强 BPU 打开，TAGE 打开 | `359.030330` | `278560` | `338169` | `290880` | `0.8602` | `3528` | `1543` |

表41 不同配置下的性能指标表

由基础配置到最高性能配置，CoreMark 从 331.600169 提升到 359.030330，提升 27.430161，总节拍数从 301760 降到 278560，下降约 7.69%；程序周期数从 366107 降到 338169，下降约 7.63%。热点缓存将加载后分支等待次数从 8785 降到 3528，减少 5257 次，约 59.84%。Zba/Zbb/Zbs 的收益主要体现在动态指令数减少，最高配置的指令数为 290880，相对基础配置减少 2472 条。TAGE 在该配置下把无 TAGE 分数从 353.506787 提高到 359.030330；性能优先配置已经完成完整实现，资源和时序结果见上表。

## 8 流水线冒险与控制设计

Alkaid 采用顺序发射、非阻塞乱序执行的架构设计。其取指与译码阶段严格保持顺序；ALU、LSU、MUL、DIV 及 CSR 等执行单元则支持根据各自的流水线延迟异步完成。为了在不引入大型重排序缓冲（ROB）的前提下，最大程度减少由 RAW数据旁路及 WBU结构冲突带来的流水线停顿，设计中引入了基于提交 ID 的记分牌、发射等待槽、EXU局部旁路以及回写阶段最新写入者过滤机制，从而确保了架构状态的精确性。

### 8.1 RAW/WAW/结构冒险分类

RAW 冒险由 HDU 扫描当前 4 个提交 ID 槽位得到。每个槽位记录目的寄存器、执行类型、有效位和最新写者标志。若当前指令读取的 rs1/rs2 命中某个未完成写者，HDU 根据执行类型判断是否可通过 ALU/LSU/MUL 旁路暂存区前递、是否可通过 AGU 前递保持提前形成 MEM 地址，或者必须进入等待槽等待提交。

WAW 冒险通过最新写者标志处理。新指令写同一目的寄存器时，HDU 把旧槽位的最新写者标志清掉，新槽位成为最新写者。旧指令晚完成时仍释放提交 ID，但 WBU 不写 GPR；新指令完成时才真正更新架构寄存器。这保证了长延迟 MUL/DIV 不会覆盖年轻 ALU 的结果。

结构冒险来自执行单元忙状态、LSU 未完成事务、WBU 仲裁和 IDU/Dispatch 保留队列。执行单元不可接收请求时，Dispatch 停止发射或把当前指令捕获到等待槽；WBU 未就绪时执行单元保持结果，不提前释放 HDU；IDU 指令保留栈满时 IFU 取指被反压，避免预测元数据和指令错位。

| 冒险类型 | 触发条件 | 处理机制 | 正确性约束 |
|:--:|:--:|:--:|:--:|
| ALU -\> ALU/BRU RAW | 后继操作数依赖上一条 ALU 结果 | EXU 局部 ALU 旁路暂存区前递，HDU 看到暂存区有效后放行 | 数据不回拉 Dispatch，只在 EXU 操作数选择器使用 |
| LSU -\> ALU/BRU RAW | 后继依赖加载结果 | 未命中时等待槽等待 LSU 完成；热点缓存命中配置可提前服务 | 同步 RAM 返回前不能让分支使用未知加载数据 |
| ALU/LSU -\> MEM 地址 | 存储/加载地址 rs1 依赖前序结果 | Dispatch AGU 前递保持捕获稳定地址基值 | 只修正 MEM 地址，不扩展为通用操作数前递 |
| JALR 地址依赖 | JALR 目标依赖寄存器 | 由 HDU 阻塞至操作数可用，再由 Dispatch/BRU 确认目标 | JALR 目标进入取指重定向，不能接不稳定旁路 |
| WAW | 多条未完成指令写同一 rd | 最新写者过滤 | 旧写者完成只释放槽位，不写 GPR |
| WBU 端口冲突 | 多执行单元同拍完成 | 固定优先级 + ALU/MUL 小 FIFO | 被缓存结果保留提交 ID 和最新写者信息 |

表42 流水线冒险分类与处理机制表

### 8.2 单项等待槽状态机

Dispatch 的等待槽是一个单项保持队列，用来存放“已经译码但当前不能发射”的指令。它保存流水线上的各种信息：译码控制、立即数、PC、原始指令、源寄存器数据、目的寄存器、写使能、源寄存器读使能、执行单元类型、依赖提交 ID、预测元数据和 C 指令长度标记。指令进入等待槽后不需要回到 IDU 重新译码，也不会丢失 BPU 训练上下文。

等待槽使 Dispatch 具备受限越过发射能力。旧指令停在等待槽等待操作数或执行单元时，当前 IDU 指令若与该旧指令没有 RAW/WAW/顺序副作用冲突，可以先进入 dispatch_pipe。这属于轻量级乱序发射：发射顺序在一个很小窗口内可以改变，完成顺序也可能由执行单元延迟决定；但窗口只有一个等待槽，提交 ID 只有 4 项，WBU 仍按最新写者过滤保护架构寄存器。该机制与完整 ROB 型乱序执行不同，不提供任意深度重排序，也不支持错误路径上的推测提交。

等待槽的状态可以概括为四种。

| 状态 | 进入条件 | 输出行为 | 退出条件 |
|:--:|:--:|:--:|:--:|
| 空闲 | `wait_valid=0` | Dispatch 优先尝试发射当前 IDU 指令 | 当前指令被 RAW、WAW、结构冒险阻塞且可排队 |
| 等待操作数 | RAW 依赖尚未就绪 | HDU 继续监控提交释放和旁路暂存区有效信号 | 依赖生产指令完成或暂存区可前递 |
| 可发射 | 操作数就绪且执行单元可接收 | 等待槽指令优先于新指令进入 `dispatch_pipe` | 发射成功后清除 `wait_valid` |
| 冲刷/回滚 | EXU 重定向、CLINT 陷入、异常冲刷 | 错误路径等待槽指令清除；必要时恢复 `prev_fifo_push` | 冲刷完成后回到空闲 |

表43 等待槽状态表

等待槽还包含一个性能优化：某些当前分支可以在等待槽存在时旁路通过，条件是分支不依赖等待指令、不产生 WAW 冲突，并满足前向/后向预测策略的限制。这样可以避免单个慢加载把完全无关的轻量控制流全部挡住。但该优化必须保守，因为错误放行分支会改变取指路径，造成后续冲刷和提交 ID 回滚复杂化。

等待槽与 HDU 的配合可以分成三步。第一，当前指令被捕获时，HDU 同时给出 rs1/rs2 是否就绪、依赖的提交 ID 和可用的旁路暂存区类型，Dispatch 把这些信息在流水线上分别保存。第二，每拍 WBU 提交释放、ALU/LSU/MUL 旁路有效和 AGU 前递有效都会重新唤醒等待槽；若依赖数据已经稳定，则更新操作数就绪状态或旁路附加控制。第三，发射时等待槽流水载荷与当前流水载荷走同一套 dispatch_logic 和 dispatch_pipe，不会绕过 MEM 地址生成、异常检测或 BPU 预测元数据传递。

该越过发射的禁止条件比普通 ALU RAW 更保守。若当前指令读取等待槽的 rd、写同一个 rd、访问 CSR/SYS、可能产生异常、需要按顺序执行存储，或会在预测状态不确定时改变 PC，则必须等待等待槽先发射或被冲刷清除。也就是说，等待槽的性能收益来自“无关短指令先走”，不是通过猜测执行破坏程序顺序。

### 8.3 加载后分支瓶颈与轻量缓存策略

数据存储器通过 AXI4-Lite 同步返回后，加载数据无法在同一周期供下一条分支比较使用，CoreMark 中大量“加载后条件分支”会进入等待槽。这里使用“加载后分支等待次数”作为观测指标：它统计 CoreMark 定时区内，分支指令因读取前序加载指令的目的寄存器而无法立即发射的次数。基础配置下该计数为 8785；开启深度 64 的 LSU 热点缓存后降到 3528，减少 5257 次，约 59.84%。常见来源包括栈帧字段、链表/结构体状态、小数组循环变量和 CoreMark 状态机字段。很多访问落在很小工作集内，因此不需要完整数据缓存，也能通过轻量热点缓存减少等待。

热点缓存的设计不是通用一致性缓存。Dispatch 侧保存标签/有效位影子表，用于判断当前加载地址是否命中；EXU LSU 侧保存数据体，用于命中时返回数据。只有可缓存的 DMEM 地址进入表项，存储、AMO、拆分/非对齐访问、外设、CLINT、PLIC 和 APB 访问都按保守规则失效或绕过。命中时，LSU 可在内部把加载命中数据作为返回结果送往 EXU 局部旁路/WBU，后继分支不必等待普通 AXI 读返回。

该结构的目标范围较窄：减少加载后分支等待，而不是提高所有加载带宽。若把它做成大容量、多路组相联、复杂替换策略，就会把标签比较、路选择和数据选择器放大到超过收益的程度。当前设计把热点缓存作为参数化功能，默认关闭；是否打开取决于目标程序性能计数、ISA 回归结果和同配置完整实现 PPA 报告。

### 8.4 冲刷、异常、中断与接口兼容

流水线控制遵循统一的有效/暂停/冲刷语义。stall_flag_o\[0\] 表示冲刷，stall_flag_o\[1\] 表示 IF 暂停，stall_flag_o\[2\] 表示 ID 暂停，stall_flag_o\[3\] 表示 Dispatch 暂停。冲刷优先级高于普通暂停，用于清除错误路径指令、等待槽、预测元数据和部分记分牌状态；暂停只保持当前级寄存器，不改变流水载荷。

异常和中断由 CLINT 陷入逻辑统一进入控制路径。同步异常包括非法指令、ecall、ebreak、取指/访存非对齐等；异步中断包括外部中断、定时器中断和软件中断。陷入进入时写 CSR 的 mepc/mcause/mtval/mstatus，输出 int_assert_o 和 int_addr_o，Ctrl 触发冲刷并把 IFU PC 改到 mtvec；mret 则恢复 mstatus 并跳回 mepc。

接口兼容性要求每个模块对有效、就绪、暂停、冲刷和提交释放的解释一致。IFU 返回指令必须携带同一请求的 PC 和预测元数据；IDU 保留栈不能只保存指令而丢失 C 长度或 GHR；Dispatch 分配提交 ID 后若被冲刷，HDU 必须回滚；EXU 若结果未被 WBU 接收，不能释放槽位；WBU 无论是否真正写 GPR，都必须对完成指令输出提交释放。正是这些接口不变量，让参数化功能可以组合：打开 RV64、C、A、Zb、热点缓存或增强 BPU 时，只增加对应流水载荷和功能路径，不改变其他模块对级间协议的基本假设。

# RISC-V CPU 软件设计介绍

软件设计分为三部分：裸机 BSP 负责复位入口、链接脚本、CLINT/PLIC、UART/GPIO/SPI/I2C/Timer 驱动和 CoreMark 运行环境；RT-Thread Nano 移植负责将 CLINT 定时器节拍、软件中断、PLIC 外部中断、UART 控制台和堆区初始化接入 RTOS；编译器调优通过 Alkaid GCC -mtune/-mcpu 模型向指令调度器描述硬件延迟、前递和分支代价。

当前软件侧 MMIO 地址由 BSP 的 sys_defs.h 统一给出，硬件侧由 axi_interconnect 与 perip_top 解码。软件访问 CLINT/PLIC/APB 外设时使用普通加载/存储指令，经 LSU 的 M1 AXI4-Lite 通道完成事务；因此驱动代码不需要特殊 IO 指令，但必须遵守 volatile 访问和寄存器位定义。

| 地址区域 | 软件宏/对象 | 硬件目标 | 软件用途 |
|:--:|:--:|:--:|:--:|
| `0x0200_0000` | `ALKAID_CLINT_BASE`、`CLINT` | CLINT | `mtime/mtimecmp/msip`，提供定时器节拍和软件中断 |
| `0x0C00_0000` | `ALKAID_PLIC_BASE`、`PLIC` | PLIC | 外设中断使能、优先级、向量和参数分发 |
| `0x8000_0000` | 链接脚本 itcm region | IMEM/u_imem | 程序代码、只读数据和异常向量 |
| `0x8010_0000` | 链接脚本 dtcm region | DMEM/u_dmem | 数据段、BSS、堆、栈 |
| `0x8400_0000` | `ALKAID_PERIPH_BASE` | APB 外设空间 | Timer/SPI/I2C/UART/GPIO 等外设寄存器 |

表44 系统内存映射表

引脚复用是当前 BSP 中最需要和硬件一致的部分。Alkaid 没有独立引脚复用模块，GPIO0 的 IOFCFG 位就是顶层引脚复用选择。BSP 在 pinmux.h 中把 GPIO0\[0:15\] 定义为 PWM，GPIO0\[16:17\] 定义为 UART1，GPIO0\[18:21\] 定义为 I2C0/I2C1，GPIO0\[22:30\] 定义为 SPI0，GPIO0\[31\] 保持普通 GPIO。通过 pinmux_select_uart1()、pinmux_select_spi0() 这类函数表达意图，而不直接写裸位掩码。

## 1 裸机 BSP 设计

### 1.1 概述

本节说明 Alkaid RISC-V 处理器裸机板级支持包（BSP）的组成、接口定义和启动顺序。BSP 位于硬件寄存器接口和应用程序之间，提供启动代码、链接脚本、陷入入口、CLINT/PLIC 中断控制、UART/GPIO/SPI/I2C/Timer/PWM 驱动、GPIO0.IOFCFG 引脚复用和 CoreMark 运行环境。裸机 BSP 同时作为 RT-Thread Nano 移植的底层平台代码。

软件通过普通加载/存储指令访问 MMIO 寄存器，不使用专用 IO 指令。sys_defs.h 中的基地址需要与 axi_interconnect、axi2apb 和 perip_top 的地址译码一致；所有外设寄存器访问使用 volatile 类型或等效封装；外设开关、GPIO0.IOFCFG 复用位和 SoC 顶层端口需要保持一致。

### 1.2 系统启动流程设计

#### 1.2.1 启动脚本实现

启动代码由 startup.S 实现。复位后 PC 进入 \_start，此时软件不能假设 .bss 已清零，也不能使用普通 C 栈帧。启动脚本先设置 gp 和 sp，再清零 .bss，随后设置机器模式陷入入口，最后调用 SystemInit 和应用入口。裸机配置进入 main；RT-Thread 配置进入内核启动函数。

启动脚本 startup.S 按 RISC-V 裸机启动顺序初始化运行环境。程序入口 \_start 首先设置全局指针寄存器 gp，其取值由链接符号 \_\_global_pointer\$ 给出；随后设置栈指针 sp，栈顶地址由链接脚本提供。完成这两个寄存器初始化后，C 函数调用、全局变量访问和栈上局部变量分配才具备确定的地址基础。

    _start:
    .option push
    .option norelax
    la gp, __global_pointer$
    .option pop
    la sp, _sp

寄存器初始化后，启动脚本执行内存段初始化。BSS 段保存未初始化的全局变量和静态变量，按 C 语言运行时约定必须在进入 main 前清零。启动代码使用起止地址循环清零 BSS 区间。若软件镜像采用 ROM 到 RAM 的加载方式，还需要在该阶段复制 DATA 段；当前 u_imem/u_dmem 初始化流程下，DATA 段内容可由存储初始化文件直接提供。

启动脚本根据构建配置选择裸机入口或 RT-Thread 入口，并设置机器模式陷阱入口。仿真构建可附加仿真结果寄存器清理逻辑，上板构建则使用正常的异常入口和外设初始化流程。

#### 1.2.2 中断向量表配置

异常和中断入口由 mtvec 指定。启动阶段将 mtvec 指向 trap_entry.S 中的入口地址；RT-Thread 配置下可选择 RTOS 的软件中断入口。trap_entry.S 在入口处保存调用处理函数会破坏的临时寄存器和参数寄存器，读取 mcause 后进入向量表分发。向量表为原因号 3、7、11 设置分流入口：原因号 3 在断点异常和机器软件中断之间分流，原因号 7 在存储访问错误和机器定时器中断之间分流，原因号 11 在机器模式 ecall 和机器外部中断之间分流。分流函数通过 mcause 最高位判断当前事件是同步异常还是异步中断。

启动脚本在设置陷入入口后调用 SystemInit，完成 UART0、xprintf 输出和基础平台状态初始化。随后进入 main 或 RTOS 启动入口；若应用入口返回，启动代码进入保持循环。

#### 1.2.3 链接脚本设计

链接脚本 link.lds 定义程序在地址空间中的布局和各个段的分配策略。软件侧保留 itcm/dtcm 两个区域名称，用于区分指令侧镜像内容和数据侧镜像内容；硬件侧对应的是 AXI4-Lite 总线上的 IMEM/u_imem 指令存储器从设备和 DMEM/u_dmem 数据存储器从设备。IMEM 的基地址为 0x8000_0000，容量为 128 KB，主要存放程序代码段、只读数据段以及异常向量表；DMEM 的基地址为 0x8010_0000，容量为 64 KB，主要存放可读写数据段、BSS 段以及堆栈空间。

链接脚本为 RT-Thread 的组件表、初始化函数表和 finsh/MSH 命令表保留独立段，并设置对齐约束。脚本同时定义栈、堆和各段起止地址，供启动代码、内存管理和运行时库使用。

### 1.3 CLINT 驱动设计与实现

#### 1.3.1 CLINT 架构分析

CLINT（Core Local Interrupt Controller）提供机器模式软件中断（MSIP）和机器模式定时器中断（MTIP）相关寄存器。Alkaid 的 CLINT 寄存器接口按 RISC-V 特权架构的机器模式中断语义实现。

CLINT 寄存器采用 MMIO 映射，基地址由 sys_defs.h 定义。MSIP 用于软件中断触发和清除，MTIME 提供 64 位单调递增计数，MTIMECMP 保存定时器比较值；当 MTIME \>= MTIMECMP 时，硬件置位机器模式定时器中断请求。

CLINT 驱动用 CLINT_Type 结构体描述寄存器布局，并通过 volatile 约束编译器优化。RV32 软件访问 64 位 MTIME/MTIMECMP 时需要拆分为两个 32 位访问，驱动在读取和重装比较值时应避免高低字跨越导致的时间值不一致。

软件侧对 CLINT 的访问全部是普通 MMIO 读写，不直接参与硬件陷入状态机。硬件 clint_swi 负责 APB/AXI 寄存器访问并输出 timer_irq/soft_irq，核心内的 clint.sv 再结合 mstatus/mie、当前指令有效位、EXU 暂停和原子操作忙状态决定是否进入陷入处理。因此，软件驱动只需要维护寄存器值和中断清除顺序，不需要手动生成 PC 重定向。

### 1.4 软件中断机制

软件中断由 MSIP bit0 控制。写 1 触发机器模式软件中断，写 0 清除请求；在单核配置中，该中断主要用于 RTOS 调度请求或软件触发的异步事件。

驱动提供 CLINT_SetSWIRQ() 和 CLINT_ClearSWIRQ()。软件中断处理函数必须清除 MSIP，否则返回后会再次进入同一中断。

    __STATIC_FORCEINLINE void CLINT_SetSWIRQ(void)
    {
    CLINT->MSIP |= CLINT_MSIP_MSIP_MSK;
    }

### 1.5 定时器中断实现

CLINT 定时器为裸机延时、性能计时和 RTOS 节拍提供时基。MTIME 按固定频率递增，MTIMECMP 保存下一次中断触发点。

驱动提供 CLINT_SetCompareValue()、CLINT_GetCompareValue()、CLINT_SetLoadValue() 和 CLINT_GetLoadValue()。周期节拍由 SysTick_Config() 初始化，并在定时器处理函数中通过 SysTick_Reload() 写入下一次比较值。

SysTick_Reload() 在计算下一次比较值时处理 64 位加法溢出。若发生回绕，驱动重新建立计数基准，避免比较值落在已过期区间。

定时器中断服务函数必须先设置下一次 MTIMECMP，再进入上层节拍处理。若先执行较长的软件处理再重装比较值，当前 MTIME 可能已经越过旧比较值，导致返回后立即再次进入定时器中断。RTOS 节拍路径中，SysTick_Reload() 与 rt_tick_increase() 的顺序需要保持这一约束。

### 1.6 PLIC 驱动设计与实现

#### 1.6.1 PLIC 架构设计

PLIC（Platform-Level Interrupt Controller）管理外设中断请求，包括中断使能、优先级仲裁和向量输出。Alkaid 的 PLIC 支持 11 个中断源，每个中断源独立配置使能位和 8 位优先级。

PLIC 寄存器包括 int_en、mvec、marg、int_pri、vectable 和 objtable。int_en 控制中断源是否参与仲裁，int_pri 保存优先级，vectable/objtable 保存软件处理函数指针和参数，mvec/marg 输出当前仲裁结果。

PLIC 驱动用 PLIC_type 结构体描述寄存器布局，并保留硬件地址空洞以匹配 RTL 地址映射。

PLIC 的软件可见结果不是传统 claim/complete 寄存器，而是硬件维护的 mvec/marg。mvec 保存当前获胜中断源的处理函数指针，marg 保存对应参数。设备处理函数执行后需要清除外设自身的挂起状态；PLIC 驱动没有额外 completion 写回动作。如果外设挂起未清除，PLIC 仲裁会在返回后再次选择同一源。

### 1.7 中断优先级管理

每个 PLIC 中断源可配置 0 到 255 的优先级，数值越大优先级越高。当前硬件中，是否参与仲裁由 int_en 位决定，priority 0 只是最低权重，不等同于屏蔽。软件若要关闭某个中断源，应调用 plic_disable_irq() 清除 int_en；若只把 priority 写成 0，该源在已使能且 pending 的情况下仍可能作为最低优先级候选参与仲裁。

驱动通过 plic_set_priority() 写入优先级，并检查中断源编号范围，避免访问未定义寄存器地址。

    void plic_set_priority(uint8_t irq_id, uint8_t priority)
    {
    if (irq_id < PLIC_NUM_SOURCES)
    {
    PLIC->int_pri[irq_id] = priority;
    }
    }

#### 1.7.1 中断向量化处理

PLIC 支持按中断源配置处理函数指针和参数。驱动通过 plic_set_handler() 写入 vectable 和 objtable，外部中断入口读取 mvec/marg 后调用对应处理函数。

外部中断处理顺序为：外设置位请求，PLIC 仲裁并更新 mvec/marg，CPU 进入机器模式外部中断，陷入入口分发到外部中断处理函数，外部中断处理函数调用 plic_dispatch()，设备处理函数清除外设侧挂起标志后返回。

默认处理函数 plic_default_handler() 用于未注册中断源。若系统允许中断嵌套，设备处理函数需要满足可重入要求，并对共享寄存器或缓冲区加保护。

#### 1.7.2 中断使能控制

PLIC 的中断使能控制采用位映射方式，int_en 寄存器的每一位对应一个中断源的使能状态。驱动提供 plic_enable_irq() 和 plic_disable_irq() 控制单个中断源；这两个函数只修改目标位，不改变其它中断源的使能状态。

中断能否进入 CPU 取决于三类条件：外设侧 pending、PLIC int_en 使能、CSR 全局中断使能及 mie.MEIE。优先级只影响多个有效源之间的选择，不单独决定中断是否被屏蔽。

plic_init() 将所有中断源设置为禁用、优先级 0，并安装默认处理函数，使软件启动阶段的外部中断状态确定。

### 1.8 APB 外设驱动与引脚复用

Alkaid 软件侧通过 sys_defs.h 统一描述 APB 外设地址和寄存器结构。ALKAID_PERIPH_BASE=0x8400_0000，各外设按 4 KB 间隔排列：PWM/Timer 位于 0x8400_0000，SPI0 位于 0x8400_1000，I2C0/I2C1 位于 0x8400_2000/0x8400_3000，UART0/UART1 位于 0x8400_4000/0x8400_5000，GPIO0/GPIO1 位于 0x8400_6000/0x8400_7000。驱动通过 volatile 结构体访问寄存器，所有 MMIO 操作最终经 LSU 的 M1 AXI4-Lite 端口、AXI 互连和 AXI2APB 桥到达 perip_top。

UART、SPI、I2C、GPIO、PWM 驱动不使用专用 IO 指令，也不直接感知 AXI/APB 握手。软件必须保证两点：第一，基地址和寄存器偏移与 RTL 地址译码一致；第二，对外设状态寄存器的轮询和中断清除必须按外设语义执行，不能被编译器合并或重排成普通内存访问。

GPIO0 引脚复用是当前 BSP 中最明确的软硬件接口。硬件没有独立引脚复用寄存器模块，GPIO0 的 IOFCFG 位就是顶层引脚复用选择：位值为 0 时对应顶层引脚作为普通 GPIO0 使用，位值为 1 时接入外设功能。pinmux.h 将 GPIO0\[0:30\] 的复用关系写成命名宏，pinmux.c 只提供两类原语：pinmux_select_gpio0(mask) 清除 IOF 位回到 GPIO，pinmux_select_gpio0_iof(mask) 置位进入外设功能。面向用户的 pinmux_select_uart1()、pinmux_select_spi0() 等函数只是这些掩码的清晰封装。

UART0 使用独立顶层引脚，通常作为调试串口；UART1、I2C0、I2C1、SPI0 和 PWM 输出依赖 GPIO0.IOFCFG 选择外设功能。因此硬件 GUI 中若关闭 GPIO0，依赖 GPIO0 引脚复用的外设选项应灰化；软件若未调用对应引脚复用选择函数，即使 APB 外设寄存器可访问，外部引脚也不会切换到外设功能。

| 复用功能 | GPIO0 位 | 软件选择函数 | 顶层引脚方向 |
|:--:|:--:|:--:|:--:|
| PWM | GPIO0\[0:15\] | `pinmux_select_pwm()` | 输出 |
| UART1 | GPIO0\[16\] RX，GPIO0\[17\] TX | `pinmux_select_uart1()` | RX 输入，TX 输出 |
| I2C0 | GPIO0\[18\] SCL，GPIO0\[19\] SDA | `pinmux_select_i2c0()` | 双向开漏 |
| I2C1 | GPIO0\[20\] SCL，GPIO0\[21\] SDA | `pinmux_select_i2c1()` | 双向开漏 |
| SPI0 | GPIO0\[22\] SCK，GPIO0\[23:26\] CSN0..3，GPIO0\[27:30\] DQ0..3 | `pinmux_select_spi0()` | SCK/CSN 输出，DQ 按模式双向 |

表45 GPIO 引脚复用控制与软件接口表

温湿度气压/OLED 应用进一步验证了 BSP 外设驱动与引脚复用接口的可用性。应用中的 thp_i2c 抽象层提供硬件 I2C 和软件 I2C 两种后端：硬件 I2C 后端复用 BSP 中的 i2c_setup()、I2C 寄存器定义和 pinmux_select_i2c0()，通过APB I2C0 控制器产生 START、WRITE、READ、STOP 等总线操作；软件 I2C 后端则直接操作 GPIO0\[18:19\]，通过切换 GPIO 输出方向实现开漏 SCL/SDA 行为。默认配置使用 GPIO0\[18\] 和 GPIO0\[19\] 作为 I2C 总线引脚，便于在不依赖专用 I2C 控制器时完成板级传感器调试。

为了避免外设异常导致系统阻塞，I2C 抽象层在访问过程中加入了 ACK 检查、超时判断、STOP 释放和控制器复位逻辑。当传感器未连接、地址无响应或总线状态异常时，驱动会返回错误并继续保持 RT-Thread Nano 命令行可用，而不是长时间停留在轮询等待中。该设计提高了外设应用在真实板级环境下的鲁棒性。

### 1.9 中断异常处理机制

#### 1.9.1 异常向量表设计

trap_entry.S 定义异常和中断入口。硬件进入陷入处理时写入 mepc/mcause/mtval/mstatus 等 CSR，软件入口保存处理函数可能破坏的寄存器，读取 mcause 后进入向量表分发。

异常原因号 3、7、11 在异常和中断两类事件中含义不同。向量表为这些原因号设置分流函数；分流函数读取 mcause 最高位判断当前事件类型，再把同步异常、软件中断、定时器中断和外部中断分发到不同处理函数。

异常向量表中的所有处理函数都定义为弱符号，这种设计允许应用程序根据需要重新定义特定的异常处理函数，而无需修改 BSP 源代码。对于未定义的异常处理函数，系统会使用默认处理函数，通常是一个无限循环，用于调试和问题定位。

入口保存的寄存器集合是面向 C 异常处理函数的最小调用现场：ra、t0-t2、a0-a7、t3-t6 以及原 mepc。处理函数返回后，入口恢复 mepc 和上述寄存器，再执行 mret。因此，裸机异常入口适合短处理函数、错误定位和外设中断分发；若要进行线程切换，必须使用 RT-Thread 的上下文切换入口，因为线程切换还需要保存完整线程栈帧和调度状态。

#### 1.9.2 上下文保存与恢复

RISC-V 架构的异常处理需要保存和恢复处理器的上下文信息，包括通用寄存器、控制状态寄存器等。虽然 RISC-V 硬件会自动保存一些关键状态信息（如 pc、mcause、mtval 等），但大部分寄存器仍需要软件手动保存。

裸机陷入入口保存的是 C 处理函数调用所需上下文，不等同于完整线程上下文。RT-Thread 的线程切换由 context_gcc.S 单独实现，保存/恢复线程栈帧、mstatus、mepc 以及可选 FPU 状态。

硬件进入陷入处理时已经在 CSR 中保存异常 PC、原因和附加值；软件入口不重写这些 CSR，只负责把 C 代码可能使用的通用寄存器保存到当前栈。若处理函数需要修改返回地址，可以显式写 mepc；否则入口会把保存的 mepc 写回，确保 mret 返回到硬件记录的地址。

#### 1.9.3 中断嵌套支持

若软件在处理函数中重新打开全局中断，高优先级外部中断可抢占当前处理函数。该模式要求处理函数可重入，并要求共享状态具备临界区保护。

BSP 提供优先级配置、使能控制和默认处理函数，但是否允许嵌套由上层软件策略决定。

默认裸机处理函数不主动重新打开 mstatus.MIE，因此中断处理过程按非嵌套方式运行。若应用需要嵌套中断，应在保存必要软件现场、确认当前外设挂起状态可重入之后，再显式打开全局中断；处理结束前应恢复原中断使能状态。PLIC 优先级只决定多个已使能外部中断之间的仲裁顺序，不会自动为软件建立临界区。

RTOS 配置下还需要考虑调度临界区。软件中断可触发线程切换，外部中断处理函数可能唤醒线程或发送 IPC 对象；这些操作必须通过 RT-Thread 的中断进入/退出接口通知内核。直接在裸机处理函数中调用调度相关 API，而不执行 RTOS 中断上下文封装，会导致调度状态与嵌套层级不一致。

### 1.10 内存管理设计

#### 1.10.1 内存布局规划

Alkaid 软件镜像采用分离的指令存储区和数据存储区。硬件上对应 IMEM/u_imem 与 DMEM/u_dmem 两个 AXI4-Lite 存储器从设备：IMEM 基地址为 0x8000_0000，用于 .text、.rodata 和异常入口；DMEM 基地址为 0x8010_0000，用于 .data、.bss、堆和栈。

内存布局的规划需要考虑不同类型数据的特点和访问模式。程序代码通常在运行过程中不会改变，因此放置在 IMEM 指令存储区；已初始化的全局变量和静态变量需要在编译时确定初值，并放置在 DMEM 可读写区域；未初始化的全局变量和静态变量构成 BSS 段，在系统启动时被清零。

链接脚本导出 .bss 起止、堆区起止和栈顶符号，供启动代码、运行时库和 RTOS 初始化使用。若改变 IMEM/DMEM 地址或容量，需要同步更新链接脚本、存储器拆分脚本和硬件顶层参数。

#### 1.10.2 堆栈管理

栈放置在 DMEM 高地址端并向低地址增长。链接脚本定义默认栈大小和栈顶符号，启动代码据此设置 sp。

栈大小需要按应用调用深度、中断嵌套深度和 RTOS 线程数量配置。裸机入口只有一个主栈；RTOS 构建中还需要为每个线程分配独立栈区，并由上下文切换代码保存线程私有的 sp。如果允许中断嵌套，主栈或当前线程栈必须额外预留嵌套处理函数的保存现场和局部变量空间。

#### 1.10.3 运行时库支持

为了支持标准 C 库，BSP 提供堆区起止地址和基础系统调用封装。裸机程序可使用简单堆管理器；RT-Thread 构建通过 rt_system_heap_init() 建立内核堆区。

标准输出重定向到 UART 控制台。printf、CoreMark 输出、Dhrystone和 RT-Thread 控制台最终通过 UART APB 寄存器发送字符。性能测试中，计时区应避免频繁字符输出，因为 UART 轮询发送会引入大量 APB 访问和等待时间；CoreMark 只在计时前后输出摘要，避免把串口吞吐计入核心执行性能。

### 1.11 系统集成与测试

#### 1.11.1 BSP 集成验证

BSP 集成验证包括启动、异常、中断、外设和性能五类。启动验证检查 gp/sp 设置、.bss 清零和 UART0 输出；异常验证检查非法指令、ecall、ebreak 入口；中断验证检查 CLINT 软件/定时器中断和 PLIC 外部中断；外设验证检查 UART/GPIO/SPI/I2C/PWM 的 APB 访问和引脚复用设置；性能验证检查 CoreMark 分数、CRC、周期数和 IPC。

外设验证需要同时覆盖寄存器访问和顶层引脚选择。以 UART1、I2C0/I2C1、SPI0 和 PWM 为例，APB 寄存器可访问只说明外设实例存在；只有 GPIO0.IOFCFG 中对应位被设置后，信号才会路由到 GPIO0 顶层引脚。测试程序应先调用对应 pinmux_select\_() 函数，再检查外设输出或输入行为。

#### 1.11.2 性能优化与兼容性保证

BSP 性能相关修改主要影响中断入口指令数、UART 输出开销、CoreMark 计时源和内存布局。对比性能数据时，需要同时固定硬件参数、编译选项、计时源和 CoreMark 迭代次数。

### 1.12 BSP 覆盖范围

裸机 BSP 覆盖启动、链接、CLINT、PLIC、UART、GPIO、SPI、I2C、PWM、引脚复用、运行时库接口和基础测试支撑。BSP 修改应保持 MMIO 地址、寄存器位定义、中断号和硬件参数一致，并通过裸机测试、CoreMark、RT-Thread 启动和外设访问测试检查。

## 2 编译器优化

Alkaid GCC -mtune 不建模全部 RTL 细节，只抽象会影响调度决策的微架构参数：单发射、有限提交 ID 记分牌、单项等待队列、整数乘除延迟、加载使用延迟、可前递路径、分支重定向代价和慢非对齐访问。编译器据此在加载或长延迟指令后安排可移动的独立指令，以降低等待槽中出现 RAW 停顿的概率。

### 2.1 -mcpu=alkaid 与 ISA 选择

工具链包中提供 alkaid 微架构描述。用户可以通过 -mtune=alkaid 使用调度模型，也可以通过 -mcpu=alkaid 同时选择默认 ISA 与 tune。Alkaid mtune 包的 -mcpu=alkaid 面向较完整的软件构建，选择 rv64imac_zicsr_zifencei_zba_zbb_zbs 一类配置；硬件 RTL 仍然通过 XLEN、ENABLE_C、ENABLE_A、ENABLE_ZBA/ZBB/ZBS 等参数裁剪。因此，编译器配置和硬件配置必须在构建系统中成对选择：RV32IM 基础配置不应直接使用带 C/A/Zb/RV64 的默认 -mcpu。

### 2.2 微架构注册与调度参数

GCC 后端通过 RISCV_TUNE("alkaid", alkaid, alkaid_tune_info) 注册 Alkaid 调优模型，并在 RISC-V 调优模型枚举和选项表中加入 alkaid。调度参数中最重要的是 issue_rate=1、整数乘法/除法开销、加载存储代价、分支代价、慢速非对齐访问，以及允许的指令融合模式。

Alkaid 是单发射核，编译器不能假设同周期发出两条普通整数指令；但硬件支持有限乱序完成和 WBU 仲裁，因此调度模型也不应把所有长指令都当作全流水线阻塞。比较合理的抽象是：发射资源每周期一个，ALU 结果可以快速前递，加载结果有固定延迟，MUL/DIV 产生更长写回延迟，WBU 端口冲突由硬件处理但仍应避免过密堆叠。

| 调度参数 | 硬件依据 | 编译器影响 |
|:--:|:--:|:--:|
| `issue_rate = 1` | Dispatch 单发射 | 不生成依赖双发射吞吐的调度假设 |
| `memory_cost` | 同步 DMEM/AXI4-Lite 加载延迟 | 加载后尽量填入独立指令，减少加载使用暂停 |
| `branch_cost` | BRU 在 EXU 阶段确认并可能冲刷 | 对不可预测分支保守估计前端气泡 |
| `slow_unaligned_access = true` | 非对齐访存为可选功能，基础配置关闭 | 编译器避免主动生成非对齐高频访问 |
| `fusible_ops` | LUI+ADDI、AUIPC+ADDI 类地址形成常见 | 让地址常量生成更贴近硬件前端和 ALU 资源 |

表46 面向编译器的指令调度模型参数表

### 2.3 指令调度参数与融合策略

Alkaid 的硬件瓶颈通常来自短距离依赖，而非单条 ALU 指令延迟。例如加载后立即执行分支、加载后立即生成存储地址、MUL 后立即使用结果，都会使 HDU 检测到生产指令未完成。编译器调度的作用是在这些依赖间隔中插入可移动的独立指令，减少硬件旁路网络和等待槽承担的压力。

指令融合策略主要用于减少前端和 ALU 压力。LUI+ADDI、AUIPC+ADDI 是常见地址和常量形成序列，允许融合后，GCC 可以在保持语义的情况下减少不必要的中间依赖。融合不等价于硬件真正“一条指令执行两件事”，而是告诉编译器这类序列在 Alkaid 上代价较低，调度时不应过度拉开。

### 2.4 流水线资源与冒险建模

alkaid.md 中的资源模型围绕一个发射资源、ALU 资源、MUL/DIV 写回延迟和写回通道建模。它和 RTL 的关系如下：

| GCC 模型元素 | RTL 对应结构 | 说明 |
|:--:|:--:|:--:|
| 发射资源 | IFU/IDU/Dispatch 单发射路径 | 每周期最多一条指令进入执行侧 |
| ALU 延迟/旁路 | `exu_alu` 与 EXU 局部 ALU 旁路暂存区 | 普通整数结果可被短距离后继消费 |
| 加载延迟 | `exu_lsu` 同步 RAM/AXI 返回 | 加载使用不能被编译器假设为同拍可用 |
| 整数乘法延迟 | `exu_mul` 与 WBU/MUL 旁路暂存区 | 乘法结果晚于 ALU，调度器应填充独立指令 |
| 整数除法延迟 | `exu_div` 顺序除法状态机 | DIV 是长延迟低吞吐操作，不能密集排布 |
| 写回资源 | `wbu` 仲裁与小 FIFO | 多结果同拍完成可能冲突，调度上可适当分散 |

表47 面向 GCC 编译器的流水线资源建模映射表

### 2.5 分支预测与控制转移建模

编译器不复刻硬件 BPU 的 BTB/GShare/TAGE 状态，而采用静态近似。基础模型将后向条件分支视为更可能跳转，将前向条件分支视为默认不跳转；JAL、JALR、调用、返回等控制转移按不同重定向代价建模。该近似与基础 BPU 策略一致，避免把增强 BPU/TAGE 的程序特化结果固化到通用编译器模型中。

对 CoreMark 这类小型基准程序，硬件性能计数可能显示某些前向 BNE/BGEU 有很高跳转率，但这不一定适用于 Dhrystone 或真实应用。因此 GCC 模型保持通用 BTFNT 近似，硬件侧则通过参数化 BPU 和目标程序计数进行评估。这样的分工可以避免编译器把 CoreMark 专用规律固化成全局优化，导致其它程序性能回退。

### 2.6 软硬协同收益评估

-mtune=alkaid 的收益来自减少硬件已经难以低成本消除的停顿，而不是替代硬件冒险处理。硬件仍必须正确处理所有 RAW/WAW、冲刷和异常；编译器只是提高“独立指令填空”的概率。评估 mtune 时需要同时看 CoreMark 分数、周期数、IPC、CRC，以及加载使用、分支回滚、WBU 冲突等硬件计数。若分数提升但 CRC 错误，或只对单一基准程序有效而对通用程序回退，就不能作为默认工具链策略。

## 3 RT-Thread Nano 操作系统移植

### 3.1 概述

本节说明 RT-Thread Nano 在 Alkaid RISC-V 处理器上的移植内容。RT-Thread Nano 是 RT-Thread 的裁剪版本，适用于存储资源受限的嵌入式系统。Alkaid 平台移植工作主要包括 libcpu 适配、陷入/中断入口、CLINT 节拍、PLIC 外部中断、UART 控制台、堆区初始化和 CoreMark 运行接口。

### 3.2 libcpu 移植适配

RT-Thread 的 libcpu 部分提供线程上下文、异常入口和中断分发接口。Alkaid 适配文件位于 deps/software-level/rt-thread/libcpu/risc-v/alkaid，主要包含 context_gcc.S、interrupt_gcc.S、trap_common.c 和 cpuport.h。

context_gcc.S 实现 rt_hw_context_switch_to、rt_hw_context_switch 和 rt_hw_context_switch_interrupt。线程切换以线程控制块中的栈指针作为切换依据，保存当前线程栈指针后切换到目标线程栈，并在 rt_hw_context_switch_exit 处恢复寄存器返回。cpuport.h 根据 ARCH_RISCV_FPU、ARCH_RISCV_FPU_S、ARCH_RISCV_FPU_D 选择浮点寄存器保存指令和宽度；未启用浮点扩展时，浮点上下文保存代码不会参与构建。

interrupt_gcc.S 定义 SW_handler，用于 RT-Thread 调度相关的软件中断入口。该入口保存通用寄存器和必要 CSR 状态；若启用 FPU，则保存浮点寄存器；随后进入 RT-Thread 调度出口恢复目标线程上下文。裸机 trap_entry.S 在 RTOS_RTTHREAD 配置下把机器软件中断分流到 SW_handler，使软件中断与 RT-Thread 调度接口一致。

trap_common.c 维护 rv32irq_table\[ISR_NUMBER\]。rt_hw_interrupt_init() 将所有中断向量初始化为默认处理函数；rt_hw_interrupt_install() 安装处理函数和参数；rt_hw_interrupt_mask()、rt_hw_interrupt_umask() 通过 PLIC 使能位控制外部中断。该表是 RT-Thread 设备驱动注册中断入口的统一软件接口。

### 3.3 BSP 初始化与中断接入

rt_hw_board_init() 是 RT-Thread BSP 的板级入口。完整 RT-Thread BSP 的初始化顺序为：初始化 libcpu 中断表，配置 CLINT 定时器节拍，注册机器软件中断，初始化 PLIC，打开机器外部中断，注册 PLIC 分发入口，初始化堆区，注册 UART 串口设备，设置控制台设备，并在启用组件初始化时调用 rt_components_board_init()。Nano BSP 保留同类初始化步骤，但实现更轻量：板级代码会初始化中断、CLINT 节拍、PLIC、GPIO0 默认状态和 UART0 控制台，并按配置初始化组件和用户堆区。

系统节拍使用 CLINT 的 mtime/mtimecmp。rt_hw_ticksetup() 根据 SOC_TIMER_FREQ / RT_TICK_PER_SECOND 计算节拍周期，调用 SysTick_Config() 写入比较值，并把 MachineTimer_IRQn 安装到 timer_irq_handler。完整 RT-Thread BSP 的定时器处理函数先调用 SysTick_Reload() 设置下一次比较值，再通过 rt_interrupt_enter()、rt_tick_increase()、rt_interrupt_leave() 更新内核时基。Nano BSP 的定时器处理函数也先重装比较值，再调用 rt_tick_increase()，符合“先消除当前定时器条件，再推进内核节拍”的顺序要求。

软件中断处理函数调用 CLINT_ClearSWIRQ() 清除 MSIP。外部中断由 MachineExternal_IRQn 进入 plic_dispatch_wrapper()，再调用 BSP 的 plic_dispatch()。PLIC 分发函数读取硬件输出的 mvec/marg，将其解释为处理函数指针和参数并执行；具体设备处理函数由 plic_set_handler() 写入 vectable/objtable。这个分发方式要求设备驱动在自己的中断处理函数内清除外设挂起位，否则返回后 PLIC 会继续报告同一中断源。

### 3.4 UART 控制台与串口设备

RT-Thread UART 驱动位于 deps/software-level/rt-thread/bsp/HAL_Drivers/drv_uart.c。驱动把 UART0/UART1 注册为 RT-Thread 串口设备，设备名为 uart0 或 uart1，注册标志包含 RT_DEVICE_FLAG_RDWR \| RT_DEVICE_FLAG_INT_RX。

UART 配置函数复用裸机 uart_init()，并根据 RT-Thread serial_configure 设置波特率、停止位和奇偶校验。alkaid_putc() 直接调用 uart_write() 发送单字符；alkaid_getc() 读取 UART LSR 的 RX 就绪位，若无数据返回 -1，若有数据则调用 uart_read()。因此当前控制台输入路径是“串口框架 + UART LSR 查询”，文档不把它描述为自定义环形缓冲区和信号量方案。

UART中断控制由alkaid_control() 处理。打开 RT_DEVICE_CTRL_SET_INT 时，驱动使能对应 PLIC IRQ，设置优先级，注册 uart_irq_handler，设置 UART RX FIFO 阈值，并打开接收阈值中断。中断处理函数进入 RT-Thread 中断上下文后调用 alkaid_uart_isr()；该函数在 LSR 表示有接收数据时调用 rt_hw_serial_isr(serial, RT_SERIAL_EVENT_RX_IND)，由 RT-Thread 串口框架完成后续通知。

Nano BSP 中的控制台输出使用更直接的轮询函数。rt_hw_console_output() 遍历字符串，遇到 \n 时先发送 \r，再调用裸机 uart_write() 发送字符；rt_hw_console_getchar() 查询 UART0 的 LSR 接收就绪位，未收到字符时短暂延时。完整串口设备驱动和 Nano 控制台驱动因此属于两个层次：前者接入 RT-Thread serial 设备模型和 PLIC 中断，后者用于最小系统的控制台输入输出。

### 3.5 堆区、组件初始化与 finsh/MSH 命令行

RT-Thread 堆区起止地址由链接脚本符号 \_end 和 \_heap_end 给出。启用 RT_USING_HEAP时，rt_system_heap_init((void)HEAP_BEGIN, (void)HEAP_END) 建立内核堆区。该堆区用于线程栈、IPC 对象、设备对象以及应用侧动态分配。

堆区初始化必须晚于链接脚本符号可用、早于需要动态分配对象的组件初始化。完整 RT-Thread BSP 在 RT_USING_HEAP 打开时先建立堆区，再注册串口和组件；Nano BSP 在 RT_USING_USER_MAIN && RT_USING_HEAP 条件下建立用户堆区。两者都依赖 \_end/\_heap_end 与 DMEM 地址范围一致，否则动态分配可能覆盖栈或静态数据。

finsh/MSH 命令依赖链接脚本保留命令表段。link.lds 需要在 .text 相关区域保留 FSymTab 和 VSymTab：

    . = ALIGN(4);
    __fsymtab_start = .;
    KEEP((FSymTab))
    __fsymtab_end = .;
    . = ALIGN(4);
    __vsymtab_start = .;
    KEEP((VSymTab))
    __vsymtab_end = .;
    . = ALIGN(4);

KEEP 防止链接器在垃圾回收未显式引用符号时丢弃命令表。系统启动后，finsh 通过起止符号遍历命令表，实现命令行命令自动注册。

温湿度气压/OLED 应用通过 MSH_CMD_EXPORT_ALIAS(thp_cmd, thp, ...) 注册 thp 命令，依赖上述 FSymTab 命令表保留机制完成自动发现。系统启动后，用户可以在 MSH 中直接输入 thp、thp read、thp auto、thp status 等命令，无需在 main 中手动调用应用入口。这说明 RT-Thread Nano 的组件初始化、命令表保留、UART 控制台输入输出和应用级命令分发均已在 Alkaid 平台上正常工作。

### 3.6 温湿度气压/OLED MSH 应用

为了验证 RT-Thread Nano 在 Alkaid SoC 上承载真实嵌入式外设应用的能力，本项目新增了温湿度气压传感器与 OLED 显示应用。该应用位于 deps/software-level/rt-thread-nano/applications/thp/，由 MSH 命令层、I2C 抽象层、传感器适配层和 OLED 显示层组成。用户通过 MSH 命令 thp 触发一次传感器读取，系统会自动完成 I2C 设备探测、传感器数据采集、数据换算、UART 终端打印以及 OLED 页面刷新。

应用的软件结构分为四层。thp_app.c 负责 MSH 命令解析、单次读取、后台刷新线程和状态管理；thp_i2c.c 负责 I2C 访问抽象，支持 GPIO 开漏模拟 I2C 和 APB I2C0 硬件控制器两种后端；thp_sensor.c 负责不同传感器的初始化、探测、原始数据读取和物理量换算；thp_oled.c 负责 SSD1306 OLED 初始化和 128x64 页面模式刷新。这样的分层方式使上层应用不直接依赖具体传感器型号，也不直接操作底层 I2C 寄存器或 GPIO 时序。

当前应用支持 AHT30、HDC3020、BME280 和 BME680 四类环境传感器。AHT30 和 HDC3020 提供温湿度数据，BME280 提供温度、湿度和气压数据，BME680 在此基础上还支持气体电阻数据。应用会读取所有已探测到的在线传感器，并在终端逐行打印结果；OLED 侧则采用紧凑格式显示最新采样值。若某一传感器未连接或无响应，应用会跳过该设备，不影响其它在线设备读取。

该应用默认使用 GPIO0\[18\] 作为 I2C SCL，GPIO0\[19\] 作为 I2C SDA。软件 I2C 模式下，驱动通过 GPIO 输入/输出方向切换实现开漏总线行为；硬件 I2C 模式下，可通过 APB I2C0 控制器完成总线传输，并由 pinmux_select_i2c0()将 GPIO0\[18:19\] 切换为 I2C0 外设功能。OLED 默认地址为 0x3c，按 SSD1306 页面模式整页连续写入，以减少 I2C 传输中的命令开销。

|                      |                                                     |
|:--------------------:|:---------------------------------------------------:|
|         命令         |                        功能                         |
|         thp          | 读取一次温湿度气压数据，打印到终端，并刷新一次 OLED |
|       thp read       |           read 与 thp 相同，执行单次读取            |
|   thp \<seconds\>    |           按指定秒数间隔启动后台刷新线程            |
| thp auto \<seconds\> |                        同上                         |
|       thp off        |                  关闭后台OLED刷新                   |
|      thp status      |           查看后台刷新状态和最后一次读数            |
|      thp reset       |      清除传感器在线状态，下次读取时重新初始化       |

表48 thp相关命令表

后台刷新功能通过 RT-Thread 线程实现。应用创建 thpauto 线程后，线程会按照用户指定的时间间隔周期性读取传感器并刷新 OLED。为了避免用户手动执行 thp 命令时与后台线程同时访问 I2C 总线，应用使用 RT-Thread semaphore对传感器读取和 OLED 刷新过程进行互斥保护。该机制验证了 RT-Thread Nano 在线程、IPC、延时调度和 MSH 命令交互方面的基本能力。

从系统验证角度看，THP 应用覆盖了比 CoreMark 更完整的软硬件路径。CoreMark 主要验证 CPU 执行性能和计时统计，而 THP 应用同时涉及 UART 控制台输入输出、MSH 命令注册、RTOS 线程调度、GPIO 引脚复用、I2C 总线访问、外部传感器协议解析和 OLED 显示刷新。因此，该应用可以作为 Alkaid SoC 外设可用性和 RT-Thread Nano 应用承载能力的综合验证用例。

<img src="media/image8.jpeg" style="width:3.66319in;height:4.16944in" alt="7f01c6ecc107974feb93b39141c78f37" />

图7 THP 命令运行结果显示

<img src="media/image9.png" style="width:5.76458in;height:3.62083in" alt="8f3713e38cef8d3a75d2c8e16cc36ace" />

图8 THP 命令运行输出图

### 3.7 移植结果

RT-Thread Nano 在 Alkaid 平台上的当前适配范围包括：

1. RISC-V 线程上下文切换、软件中断调度入口和可选 FPU 上下文保存。
2. 基于 CLINT 定时器的 RTOS 节拍，以及基于 PLIC 的外部中断分发。
3. UART0/UART1 串口设备注册、同步字符发送、RX 就绪查询和 RX 中断通知。
4. 堆区初始化、组件初始化、finsh/MSH 命令段保留和 CoreMark 命令运行环境。

该移植使 Alkaid 能运行 RT-Thread Nano、响应定时器/软件/外部中断，并通过 UART 控制台执行基本命令和测试程序。在应用层验证方面，RT-Thread Nano 已能够运行温湿度气压/OLED MSH 应用。该应用通过 thp 命令完成环境传感器探测、I2C 数据读取、UART 终端输出和 OLED 显示刷新，并支持后台线程周期刷新。该结果说明 Alkaid 平台上的 RT-Thread Nano 不仅具备基础启动、线程切换、定时器节拍和串口控制台能力，还能够支撑带有真实外设交互的嵌入式应用。

# RISC-V CPU 性能与验证报告

## 1. 验证平台介绍

本项目搭建了一个基于Linux环境的自动化仿真平台，用于对本项目开发的代号alkaid的RISC-V处理器进行行为级仿真验证。该平台利用了开源工具Verilator进行快速自动化仿真，并结合了RISC-V GCC工具链来编译和执行测试程序，通过MAKE实现快速编译仿真模型和运行测试。

### 1.1 仿真工具介绍

本工作主要使用的仿真工具及相关组件包括：

#### 1.1.1 Verilator

Verilator是一个高性能的开源Verilog/SystemVerilog仿真器。它通过将 Verilog/SystemVerilog 代码转换为优化了的 C++ 或 SystemC 模型，然后编译这些模型去生成高速的可执行仿真程序。因此Verilator非常适合对复杂的数字逻辑设计进行快速的功能仿真和回归测试。

Verilator的作用是将“Alkaid” RISC-V处理器的SystemVerilog设计以及测试平台，转换为可执行的C++仿真模型。

#### 1.1.2 RISC-V GNU Compiler Toolchain

GNU Compiler Toolchain (GCC)是一套完整的交叉编译工具链，包括 C/C++ 编译器、汇编器 (as)、链接器 (ld)、反汇编器 (objdump)、二进制转换工具 (objcopy) ，专门用于为 RISC-V 架构生成可执行代码。

GCC的作用是编译项目 c_src/ 目录下的C语言和汇编语言测试程序，以及deps/software-level/test/isa_test/目录下的标准 RISC-V指令集测试套件（通常是汇编文件.S）。编译生成的目标文件.elf 会被转换成Verilog readmemh兼容的十六进制格式，格式为.verilog 文件，其内容类似 .mem或.hex，用于初始化仿真模型中的指令寄存器。

#### 1.1.3 GNU Make：

GNU Make是一个强大的构建自动化工具，通过读取 Makefile 文件来管理和执行编译、链接、仿真、清理等一系列任务。在本仿真平台中，Makefile 系统是实现自动化、标准化和可重复测试流程的核心，其有效性体现在以下几个方面：

**自动化构建与依赖管理：** 项目的主 Makefile 及子目录中的 Makefile定义了整个仿真平台的构建流程。通过明确的Make目标，如 compile_test_src, test, run，make 工具能够自动完成从仿真模型编译、测试程序编译到测试执行的全部过程，并确保只重新构建已更改的部分，提高了构建效率和正确性。

**集成化工具链管理：** Makefile 负责调用Verilator和RISC-V GCC工具链，并传递必要的编译选项和参数。平台通过脚本自动下载和准备这些工具链，进一步简化了环境搭建，保证了不同用户和环境下测试的一致性。

**标准化的测试执行与结果判定：** make test_all 指令是平台有效性的一个关键体现。它能够自动发现并序贯执行所有预定义的指令集测试用例。如下方代码片段所示，该目标通过 foreach 循环遍历 \$(SELF_TESTS) 变量中包含的所有测试程序，并为每个测试调用 make test 命令来运行单个仿真。以下是make test_all的代码片段：

<figure>
<img src="media/image10.png" style="width:5.75486in;height:1.75347in" alt="1bd4889f39df3e0c9f60ab2758ab966a" />
<figcaption><p>图9 仿真平台Makefile中test_all目标的代码</p></figcaption>
</figure>

在每个单独测试执行完毕后，平台会生成日志文件。test_all 目标最后通过 find 命令和 find_test_fail.sh 脚本自动检查所有日志，汇总并报告测试通过或失败的情况，实现了测试结果的自动判定。

**便捷的调试支持：** Makefile 中的 run 目标和test目标在执行单个自定义测试程序时，集成了仿真结束后自动调用 GTKWave 打开波形文件.vcd以及使用文本编辑器Vim/GVim打开反汇编文件.dump的功能，提供了方便快捷的调试入口。

#### 1.1.4 GTKWave：

GTKWave是一个开源的波形查看器，用于分析数字电路仿真产生的波形文件，通常是 .vcd格式。

在本平台中，通过 make run 命令可以自动打开波形查看器（如果系统中安装了 GTKWave 并且测试平台配置为生成波形）。这对于调试处理器行为、观察内部信号变化非常有用。

### 1.2 Testbench 说明

测试的核心是测试平台tb_top.v，它负责实例化被测设计，并集成指令加载、仿真运行控制、状态监控与结果输出等模块。测试平台的主要设置包括：

#### 1.2.1 宏定义文件预处理指令

include "defines.svh"

包含了项目中共享的宏定义，例如复位有效电平、指令使能信号、握手信号、指令操作码、译码信息、总线宽度、信号位宽。

defines.svh头文件中包含了config.svh文件。

include "config.svh"

config.svh定义了内存及其地址的配置、内存映射地址信息、内存初始化控制、总线宽度定义和寄存器位宽与数量的等配置。其中内存初始化控制针对指令寄存器设计的，定义宏INIT_ITCM为指令储存器读取.mem文件的使能信号，并定义ITCM_INIT_FILE宏作为.mem文件的路径。该选项仅在用于FPGA部署时才启用，仿真时测试程序将通过测试平台加载到指令储存器。

#### 1.2.2 ToHost程序地址定义

define PC_WRITE_TOHOST 32'h00000040

这是一个预定义的内存地址。测试程序在执行结束时，会向这个地址写入预设值，测试平台通过监控对该地址的写入值来判断测试是否结束以及测试结果。该地址定义来源于RISC-V官方指令集测试平台框架的编译结果，如图10所示：

<figure>
<img src="media/image11.jpeg" style="width:5.09722in;height:0.81944in" alt="文本 描述已自动生成" />
<figcaption><p>图10 程序反编译结果中的ToHost程序地址</p></figcaption>
</figure>

#### 1.2.3 测试程序加载

测试平台通过 \$value\$plusargs("itcm_init=%s", testcase) 从仿真命令的参数中获取测试用例的名称；然后使用 \$readmemh({testcase, ".verilog"}, prog_mem); 从一个与测试用例同名但后缀为.verilog 的文件中读取十六进制机器码。这个.verilog 文件是由RISC-V GCC工具链将汇编(.S)或C源代码(.c)编译并转换得到的，加载指令文件的代码如图11所示。

<figure>
<img src="media/image12.jpeg" style="width:4.74583in;height:3.30972in" alt="文本 描述已自动生成" />
<figcaption><p>图11 测试用例解析部分代码</p></figcaption>
</figure>

读取到的机器码会被按照小端序格式重新排列，并逐字写入到被测SoC内部的指令寄存器中。写入的目标路径由宏ITCM_INIT_FILE指定。ITCM 宏可以用来直接访问仿真模型中ITCM的存储阵列 mem_r。

ITCM 被定义为 alioth_soc_top_0.u_cpu_top.u_mems.u_itcm。

#### 1.2.4 测试结束与结果判断机制：

测试平台并不直接监控物理内存地址 tohost，而是采用了通过特定寄存器值和程序计数器PC状态来判断测试结束和结果的方式。这与 riscv-tests 框架中写入 tohost 区域的机制在目的上是一致的，即让测试程序能够将其运行状态通知给Verilator平台。

测试完成标志：测试平台通过宏 PC_WRITE_TOHOST定义了write_tohost的程序地址。当被测处理器的 PC 执行到这个地址时，可认为测试程序已经执行完成。

测试通过或失败的判定：

1.  测试平台监控 PC 何时到达 PC_WRITE_TOHOST 地址，如图12所示。

<figure>
<img src="media/image13.jpeg" style="width:4.28542in;height:4.05833in" alt="文本 描述已自动生成" />
<figcaption><p>图12 测试平台监控PC端到达host的计数器逻辑</p></figcaption>
</figure>

当PC第8次到达该地址时，测试平台会检查通用寄存器 x3 的值。如果 x3 == 1，则判定为 TEST_PASS。如果 x3 != 1，则判定为 TEST_FAIL，并会打印出所有通用寄存器的值以供调试。

<figure>
<img src="media/image14.jpeg" style="width:3.20069in;height:3.29097in" alt="文本 描述已自动生成" />
<figcaption><p>图13 测试平台判断测试结束与测试结果的逻辑</p></figcaption>
</figure>

测试平台通过直接观察 x3 和PC，省略了物理内存写入的步骤。这种机制与 riscv-tests 中使用 gp 寄存器存储测试编号，将 gp 的值写入 tohost 物理内存地址是相同的原理。仿真完成后，测试结果打印界面如图14所示。

<figure>
<img src="media/image15.jpeg" style="width:5.0625in;height:3.24306in" alt="文本 描述已自动生成" />
<figcaption><p>图14 测试结果打印界面</p></figcaption>
</figure>

#### 1.2.5 超时退出机制：

测试平台引入了一个基于仿真周期计数cycle_count的超时机制。如果仿真运行超过一定周期数，如这里是 cycle_count\[20\] == 1'b1，则会强制结束仿真并打印 "Time Out !!!"，以防止因程序错误导致的无限循环。超时检测逻辑如图15所示。其中NO_TIMEOUT的条件编译宏被定义为1，代表超时检测逻辑被激活。

<figure>
<img src="media/image16.jpeg" style="width:3.0625in;height:2.02083in" alt="文本 描述已自动生成" />
<figcaption><p>图15 超时检测逻辑</p></figcaption>
</figure>

### 1.3 验证平台说明

#### 1.3.1 FPGA 平台型号

上板验证平台采用正点原子 Artix-7 FPGA 开发板，FPGA 芯片完整型号为 xc7a200tfbg484-3。该硬件平台作为本文所有 FPGA 时序、资源、功耗与功能验证数据的统一基准。

#### 1.3.2 烧录工具版本

使用 Vivado 2024.2 进行综合、实现、时序/资源/功耗分析，并使用 Vivado Hardware Manager 完成比特流下载与上板调试。

#### 1.3.3 上电与串口交互测试说明

上板验证使用 Vivado 2024.2 平台进行逻辑综合、FPGA 实现、比特流生成和下载，目标器件统一设置为 Artix-7 xc7a200tfbg484-3；测试程序通过 ITCM 初始化或比特流固化方式加载，运行结果通过串口日志、IPC 计数器和 LED 状态共同确认。

#### 1.3.3.1 约束文件编写

上板验证按照正点原子 Artix-7 xc7a200tfbg484-3 开发板资料配置 clk、rst_n、led_fail、led_pass 等物理管脚，并在 Vivado 中对目标时钟进行约束。

核心约束如下（以正点原子 Artix-7 xc7a200tfbg484-3 开发板资料为准）：

    # 系统主时钟 (50MHz,连接到 FPGA 管脚 R4)

    create_clock -period 20.000 -name sys_clk [get_ports sys_clk]

    set_property PACKAGE_PIN R4 [get_ports sys_clk]

    set_property IOSTANDARD LVCMOS15 [get_ports sys_clk]

    # 复位信号 (低电平有效, 连接到 FPGA管脚U7)

    set_property PACKAGE_PIN U7 [get_ports sys_rst_n]

    set_property IOSTANDARD LVCMOS15 [get_ports sys_rst_n]

    # LED 输出

    set_property PACKAGE_PIN Y7 [get_ports led_fail]

    set_property PACKAGE_PIN W7 [get_ports led_pass]

    set_property IOSTANDARD LVCMOS15 [get_ports led_fail]

    set_property IOSTANDARD LVCMOS15 [get_ports led_pass]

LED 物理管脚对应开发板底板原理图第 2 页，见图16。顶层模块的输出信号 led_pass 连接到 LED3，led_fail 连接到 LED2。

<img src="media/image17.png" style="width:5.45208in;height:1.01528in" />

图16 正点原子 Artix-7 xc7a200tfbg484-3 开发板的 LED 对应管脚示意图

开发板电路版图如图17所示，其中包含 LED 的布局位置。

<img src="media/image18.png" style="width:5.24653in;height:3.30694in" alt="IMG_256" />

图17 正点原子 Artix-7 xc7a200tfbg484-3 开发板的电路版图

#### 1.3.3.2 Block Design搭建

上板验证时先将本项目设计的RISC-V CPU封装成IP，随后搭建Block Design，使用Clocking Wizard调整时钟频率，模块连接图如图18所示：

<figure>
<img src="media/image19.png" style="width:4.16458in;height:1.33889in" alt="MMCM降频模块" />
<figcaption><p>图18 系统顶层的Block Design示意图</p></figcaption>
</figure>

其中，clk_wiz_0 模块通过 MMCM 实现时钟的分频与优化，接收外部物理时钟信号 sys_clk 并输出系统时钟 clk_out1，驱动 fpga_top_0 模块中包含的 RISC-V 处理器核心。系统复位由 sys_rst_n 提供，经时钟锁定信号 locked 控制，实现稳定复位逻辑。

fpga_top_0模块是处理器的顶层封装，集成了本设计实现的 alkaid_cpu_v1_0 RISC-V 处理器核。该模块提供两个用于测试反馈的输出信号：led_pass和led_fail，二者用于在上板验证时指示测试结果状态，连接至两个LED灯。

在本次正点原子 Artix-7 开发板验证中，led_pass 和 led_fail 分别连接到两个板载 LED，用于区分测试通过与测试失败状态。

### 1.4 被测处理器与验证关注点

被测对象为 Alkaid RV32IM_Zicsr 处理器及其 SoC 封装。处理器支持 RV32I 基础整数指令、RV32M 整数乘除法指令和 Zicsr 控制状态寄存器扩展；流水线采用 IF、ID、Dispatch、WB 五级结构，EX 阶段不同执行单元具有不同延时，因此整体设计为顺序单发射、乱序写回。

SoC 层面采用 AXI-Lite 总线并支持 Outstanding 传输，集成 UART、GPIO 等基础外设，同时包含自主设计的 PLIC 与 CLINT，用于支持外部中断和定时器中断。该结构使验证不仅覆盖单条指令正确性，也覆盖中断、外设访问和实时操作系统运行能力。

流水线效率优化主要包括 ALU 结果旁路、WBU 写回数据前递、IDU 保留站结构和 HDU 冒险检测优化。设计中使用深度为 4 的指令追踪缓冲区（ITB）记录在执行指令的写回寄存器和提交 ID，用于检查 RAW/WAW 冒险并在长指令乱序写回场景下维护提交状态。

分支预测实现静态和动态两个版本。静态版本采用 BTFN 策略，即后向分支预测跳转、前向分支预测不跳转；动态版本采用组相联 BTB、GShare 和 RAS 组合结构，并在 BHT 弱状态下引入 BTFN 回退策略，以降低冷启动和低置信度场景下的预测失误。后续性能对比即围绕这两个版本展开。

## 2. 模块级仿真与验证

### 2.1 模块级验证概述

本项目围绕 Alkaid RISC‑V CPU 开展模块级验证工作，核心覆盖 CPU 内部 8 个关键模块组。执行单元采用 `exu` 顶层作为唯一 DUT 边界，通过其公开接口统一验证 ALU、BRU、MUL、DIV、LSU、CSR、旁路和顶层控制功能；不再把 EXU 的子模块拆成独立签核 DUT。GPR、RVC 解压和 PLIC 优先级仲裁等非 EXU 叶子模块仍采用隔离自检。整核模块聚焦用例、riscv-dv 随机程序、Spike 架构差分以及代码/功能覆盖率共同组成签核闭环。所有测试平台均采用自检式设计，自动打印 PASS/FAIL 并保存 manifest、仿真日志、差分报告和覆盖率报告。

本次验证遵循严格统一的验证原则，以 Testbench 内部明确实现的激励驱动与结果检查逻辑作为唯一判定准则，不引入任何额外假设与主观推断；将 Testbench 自带的标准化任务，包括 axi_respond、chk、check_result、make_addi 等作为整个验证流程的核心执行单元，保障激励生成、数据交互、结果比对的规范性与一致性；以 Testbench 实时打印的单条用例 PASS/FAIL 状态及最终整体测试汇总结果作为第一手验证结论，波形文件与仿真日志仅作为辅助复核证据，用于人工追溯异常时序、信号状态与执行细节，确保验证结果客观、严谨且可追溯。整套模块级验证体系实现了流程标准化、判定自动化、环境通用化，为 Alkaid RISC‑V CPU 的功能正确性与稳定性提供了全面可靠的模块级保障。

### 2.2 模块清单与关键模块说明

IFU: 维护 PC、发起取指请求、处理返回指令、执行分支预测，并把指令及预测元数据送入 IDU。

IDU: 取回指令转换为后级可使用的结构化控制信息。

DISPATCH: 根据译码结果选择执行单元，并在进入 EXU 前完成发射可行性判断。

EXU: 收稳定流水载荷，完成具体计算、访存、控制流校验、异常输出和写回请求。

GPR: 整数通用寄存器组，x0 写保护、写回并读回、RAW bypass。

CSR: mtvec 写入（ex vs clint 路径）、minstret 自增示例。

WBU: LSU 优先级、ALU 写回在 LSU 空闲时被转发。

#### 2.2.1 Feature list

表中“聚焦用例”在真实 `core_top` 层级运行，用于证明目标模块及相应流量
确实被激活；功能正确性还必须由 `tohost=1` 和 Spike 32 个 GPR 架构
签名逐字比较共同确认，不能仅以模块信号出现过一次作为通过条件。

| Feature ID | 模块组 | 详细功能点 | EXU 顶层/聚焦用例 |
| --- | --- | --- | --- |
| F-IFU-01 | IFU、IFetch、AXI master、BPU、BRU | 复位取指、顺序 PC、请求/响应握手、JAL/JALR、六类条件分支、循环与返回、跳转刷新、前后端停顿 | `alkaid_ifu_test` + `alkaid_branch_jump` |
| F-IDU-01 | IDU、decode、ID pipe、RVC | RV32IM/Zicsr opcode、funct3/funct7、立即数、源/目的寄存器、执行单元选择、非法/压缩编码处理 | `alkaid_idu_test` + `alkaid_arithmetic`；RVC 叶子穷举 |
| F-DISPATCH-01 | Dispatch、HDU、reserve stack、bypass | 发射、结构冒险、RAW/WAW、长延迟等待、旁路、flush、commit ID 生命周期 | `alkaid_dispatch_test` + `alkaid_random` |
| F-EXU-ALU | EXU/ALU | ADD、SUB、SLL、SLT、SLTU、XOR、SRL、SRA、OR、AND、LUI、AUIPC、JUMP link；result/rd/commit ID；AGU forward；输出反压与 stall | `exu_feature_tb`（DUT=`exu`）+ `alkaid_alu_test` + `alkaid_arithmetic` |
| F-EXU-BRU | EXU/BRU | BEQ、BNE、BLT、BGE、BLTU、BGEU、JALR、预测回滚/目标错误、FENCE 和非对齐分支；redirect/rollback、预测器更新、JALR bit0 清零 | `exu_feature_tb`（DUT=`exu`）+ `alkaid_ifu_test` + `alkaid_branch_jump` |
| F-EXU-MUL | EXU MUL wrapper/`mul` | MUL、MULH、MULHSU、MULHU；低位积、有符号/混合/无符号高位积；长延迟 result/rd/commit ID | `exu_feature_tb`（DUT=`exu`）+ `alkaid_muldiv_test` + `alkaid_arithmetic` |
| F-EXU-DIV | EXU DIV wrapper/`div` | DIV、DIVU、REM、REMU；负数商/余数、除零、`INT_MIN/-1` 溢出；长延迟 result/rd/commit ID | `exu_feature_tb`（DUT=`exu`）+ `alkaid_muldiv_test` + `alkaid_arithmetic` |
| F-EXU-LSU | EXU/LSU | LB/LBU/LH/LHU/LW、SB/SH/SW；AXI 握手、符号扩展、address/data/strb、rd/commit ID | `exu_feature_tb`（DUT=`exu`）+ `alkaid_lsu_test` + `alkaid_load_store` |
| F-EXU-CSR | EXU CSR unit | CSRRW、CSRRS、CSRRC；GPR 返回旧值，CSR 地址和读改写新值 | `exu_feature_tb`（DUT=`exu`）+ `alkaid_csr_clint_test` + `alkaid_csr` |
| F-EXU-BYPASS | EXU bypass bank | ALU 双 bank、LSU/MUL 源选择和旁路后的分支比较 | `exu_feature_tb`（DUT=`exu`） |
| F-EXU-TOP | EXU 顶层控制 | ALU/CSR backpressure、外部中断 redirect、访存/取指非对齐、写回抑制、ECALL、EBREAK、MRET 导出 | `exu_feature_tb`（DUT=`exu`） |
| F-WBU-01 | WBU、GPR、writeback FIFO | ALU/LSU/MUL/DIV 多源仲裁、FIFO、rd/commit ID、x0 写抑制、RAW/WAW 最终值 | `alkaid_gpr_test`、`alkaid_wbu_test` + 全部 Spike 差分用例 |
| F-PLIC-01 | PLIC/arbiter | empty/single/multiple/all source、最高优先级、同优先级 tie-break、17-source 仲裁参数边界 | `alkaid_plic_arbiter_test` + `plic_priority_arbiter_parameter_tb` |
| F-CORE-01 | core_top、ctrl | 至少 16 条提交、各执行单元活动、前后端持续推进、`tohost` 协议、超时保护 | `alkaid_core_system_test` + 五个基础回归和两个 stress |

EXU 顶层的 `exu_cg` 覆盖 8 类功能单元、13 类 ALU、11 类分支、4 类
乘法、4 类除法、除零、8 类 LSU、3 类 CSR 和 backpressure，共
64/64 bins 命中。GPR 覆盖 32 个地址、双读口、forwarding 和 x0；RVC
覆盖 quadrant、funct3 和 legal；PLIC 覆盖 winner、valid count、tie
和 empty。整核 covergroup 则覆盖 11 类 opcode、branch/load/store/ALU/
SYSTEM funct3、funct7、rd 分区、GPR 写使能和各流水级/执行单元活动。

#### 2.2.2 Test case list

| Case ID | Test class/程序 | 激励内容 | 自动判定标准 |
| --- | --- | --- | --- |
| TC-EXU-ALU | `exu_feature_tb` | 13 类基础 ALU/link 操作、AGU forward 和输出 backpressure | EXU result/rd/cid、forward valid/data、stall 正确 |
| TC-EXU-BRU | `exu_feature_tb` | 6 类条件分支、JALR、预测回滚/目标错误、FENCE、非对齐 | EXU redirect/rollback、预测器更新、目标地址和非对齐抑制正确 |
| TC-EXU-MUL | `exu_feature_tb` | MUL/MULH/MULHSU/MULHU | EXU 长延迟结果、rd/cid 正确且无超时 |
| TC-EXU-DIV | `exu_feature_tb` | DIV/DIVU/REM/REMU、除零和 `INT_MIN/-1` 溢出 | EXU 商/余数、特殊结果、rd/cid 正确且无超时 |
| TC-EXU-CSR | `exu_feature_tb` | CSRRW/CSRRS/CSRRC | EXU 旧值返回及 CSR 新值/地址正确 |
| TC-EXU-LSU | `exu_feature_tb` | 5 类 load、3 类 store 和 AXI 响应 | EXU load 扩展值及 store address/data/strb 正确 |
| TC-EXU-BYPASS | `exu_feature_tb` | ALU 双 bank、LSU/MUL 旁路和旁路分支比较 | 三类来源数据及分支结果正确 |
| TC-EXU-TOP | `exu_feature_tb` | ALU/CSR backpressure、中断、非对齐、ECALL、EBREAK、MRET | EXU stall、写回抑制、redirect、异常/返回导出正确 |
| TC-UNIT-GPR | `alkaid_gpr_test` | x1–x31 双口读写/直通，向 x0 写全 1 | 两读口读回和 forwarding 正确，x0 恒零，功能覆盖率≥99% |
| TC-UNIT-RVC | `alkaid_rvc_test` | 8 个定向编码和全部 65536 个 16 位编码 | 定向解压值正确，所有输入无 X 输出，功能覆盖率≥99% |
| TC-UNIT-PLIC | `alkaid_plic_arbiter_test` | empty、single、8 个 winner、tie、64 个随机事务 | valid/winner ID 正确，功能覆盖率≥99% |
| TC-PLIC-PARAM17 | `plic_priority_arbiter_parameter_tb` | `NUM_SOURCES=17`，source 16 最高优先级、source 0 tie-break、清空请求 | 无数组越界；依次得到 max ID 16、低 ID 0 和 valid=0 |
| TC-FOCUS-IFU | `alkaid_ifu_test` | 执行 `alkaid_branch_jump` 镜像 | 有指令提交、`tohost=1`、Spike 32/32 GPR match |
| TC-FOCUS-IDU | `alkaid_idu_test` | 执行 `alkaid_arithmetic` 镜像 | 观察到 OP/OP-IMM，程序及 Spike 差分通过 |
| TC-FOCUS-DISPATCH | `alkaid_dispatch_test` | 执行 `alkaid_random` 镜像 | GPR 写回≥8 次，程序及 Spike 差分通过 |
| TC-FOCUS-ALU | `alkaid_alu_test` | 执行 `alkaid_arithmetic` 镜像 | 观察到非 M 扩展 ALU 操作，程序及 Spike 差分通过 |
| TC-FOCUS-MULDIV | `alkaid_muldiv_test` | 执行 `alkaid_arithmetic` 镜像 | 观察到 M 扩展指令，程序及 Spike 差分通过 |
| TC-FOCUS-LSU | `alkaid_lsu_test` | 执行 `alkaid_load_store` 镜像 | load 和 store 均出现，程序及 Spike 差分通过 |
| TC-FOCUS-CSR | `alkaid_csr_clint_test` | 执行 `alkaid_csr` 镜像 | 观察到 SYSTEM/CSR，程序及 Spike 差分通过 |
| TC-FOCUS-WBU | `alkaid_wbu_test` | 执行 `alkaid_arithmetic` 镜像 | 观察到 GPR 写回，程序及 Spike 差分通过 |
| TC-DV-ARITH | `alkaid_arithmetic` | RV32IM 算术、移位、比较、乘除和数值 corner | `tohost=1`，Spike 32/32 GPR match |
| TC-DV-RANDOM | `alkaid_random` | 有界混合算术、分支、load/store、依赖和循环 | `tohost=1`，Spike 32/32 GPR match |
| TC-DV-BRANCH | `alkaid_branch_jump` | 条件分支、JAL/JALR、循环、调用与返回 | `tohost=1`，Spike 32/32 GPR match |
| TC-DV-LSU | `alkaid_load_store` | 对齐 byte/halfword/word load/store 与依赖 | `tohost=1`，Spike 32/32 GPR match |
| TC-DV-CSR | `alkaid_csr` | 已实现 machine CSR 的稳定读改写 | `tohost=1`，Spike 32/32 GPR match |
| TC-DV-LSU-STRESS | `alkaid_load_store_stress` | 3000 指令、4 子程序、LSU hazard/WAW | seed 20260730，Spike 32/32 GPR match |
| TC-DV-RANDOM-STRESS | `alkaid_random_stress` | 4000 指令、4 子程序、混合 hazard/loop | seed 20260731，Spike 32/32 GPR match |

用例定义、模块到测试映射和更完整的验证证据分别保存在
`deps/tools/alkaid_coverage_suite.json`、`verif/uvm/module_manifest.yaml`
和 `verif/VALIDATION_REPORT.md`。

### 2.3 验证环境搭建

#### 2.3.1 仿真目录与依赖

根目录下test/存放TB与报告；核心RTL位于deps/hardware-level/src/alkaid/rtl/core目录下；

Makefile 与 SIMULATION.md 提供标准化编译运行入口；使用 +incdir 或显式列出 RTL 文件以确保 defines.svh 被包含。

#### 2.3.2 Testbench 规范

本项目模块级验证针对时钟复位、任务函数、超时机制及日志输出均制定了统一规范，确保所有 Testbench 行为一致、仿真稳定可靠且便于自动化评估。时钟与复位采用全局统一方案，全局定义 reg clk=0; 并通过 always \#5 clk=~clk 生成 10ns 周期时钟，复位信号 rst_n 默认初始为 0，保持若干时钟周期后再置 1，完成标准上电复位序列。任务与函数遵循明确约定，激励任务统一封装指令发送、总线响应、跳转配置等操作，包括 send_inst、axi_respond、apply_jump 等标准化任务，用于统一驱动输入激励；检查任务严格采用 chk 任务实现自动比对，传入名称、预期值与实际值，使用 === 全等判断避免 X 态、Z 态导致的误判，自动输出 PASS/FAIL 并累计错误计数。仿真稳定性方面采用带超时保护的等待机制，所有等待事件均通过带最大计数上限的 for 循环实现，在指定周期内等待时钟沿与目标条件，超时未满足则直接判定失败，彻底避免仿真挂死。日志输出采用结构化固定格式，每个测试用例均包含统一头尾标识，以模块名 + 用例编号 + 结果的规范形式打印，例如 \[tb_ifu\] TC-02 PASS: ...，便于脚本抓取、CI 集成与自动化结果评估，整套规范全面保障验证环境的一致性、稳定性与可自动化能力。

#### 2.3.3 仿真桩（stubs）与隔离技巧

AXI 从端桩：实现 AR 接受逻辑、延迟响应 RDATA、支持 RRESP 模拟错误；

Memory stub：对 EXU 外部的 AXI 从端使用轻量级响应模型，产生 load 返回和 store 握手。EXU 模块签核不替换内部 ALU、BRU、MUL、DIV、LSU、CSR 或 bypass 实现，`exu_feature_tb` 编译并实例化真实 `exu` 及其全部子模块。

#### 2.3.4 各模块详细验证报告

每节按“目标 → 原理/特性 → TB 方法 → 关键用例 → 预期结果与判定规则 →仿真测试结果说明”结构展开

### 2.4 各模块验证报告

#### 2.4.1 IFU（Instruction Fetch Unit）

本次指令取指单元的验证工作，主要围绕程序计数器计算、取指请求的发送与返回、分支预测标记、流水线暂停和刷新机制，以及总线读取错误处理这几项核心功能展开，其目的是确保取指单元完全按照设计要求稳定工作。

验证平台实现了总线从端的模拟模型，能够监测取指请求有效信号和地址信号，按照测试逻辑控制响应时间，返回对应指令数据，还支持配置响应延迟和错误状态，平台里封装了总线响应、发起跳转、等待指令输出等常用任务，方便快速搭建测试场景，同时通过检查任务自动比对指令地址、指令内容和状态信号，在日志里记录时间点和握手过程。

验证用例全面覆盖了复位状态检查、顺序取指、主动跳转、取指阶段暂停、总线错误处理，每个用例都有明确的判断条件，确保功能正常。最终仿真结果通过日志和波形共同确认，日志会记录每个用例的开始结束、关键总线握手时间点、指令有效信号触发时的地址和数据，波形重点查看取指地址、返回数据、指令有效信号的时序关系，在暂停场景下专门确认请求有效信号保持为低，保证整个取指单元的行为完全符合设计要求。

#### 2.4.2 IDU（Instruction Decode Unit）

指令译码单元的验证，目的是检查指令解析是否准确、指令缓存队列的工作机制、立即数符号拓展是否正确，以及能否识别非法指令。

验证平台直接生成标准指令作为激励，实时监测缓存队列的满空和计数状态，内部自带参考模型，把被测模块输出的译码信息、立即数、寄存器地址和正确结果自动对比，再通过检查任务完成自动判断，把对比过程记录在日志里。

验证用例包括加法立即数指令解析、缓存队列溢出、流水线清空与暂停、非法指令检测，每一项都有明确的判断标准。仿真结果通过日志和波形查看，日志记录每个用例的执行过程、指令编码、参考结果和实际输出，波形重点查看指令存入到译码输出的延时、队列满信号和暂停信号的对应关系，以及清空和暂停对流水线的控制作用，确保译码单元功能正常。

#### 2.4.3 DISPATCH

指令分发单元的验证，主要是为了确认译码结果到执行单元的转发逻辑是否正确、操作数旁路信号能否正常生成，以及在流水线暂停和清空时的控制行为是否符合设计要求。

验证平台直接输入简化后的译码信息来模拟译码单元的输出，以此检查执行单元分发是否正确；再构造寄存器地址匹配的场景，验证旁路选择信号是否正常触发，最后通过检查任务自动比对请求信号、操作数和旁路信号，把时序和状态记录在日志中。

验证用例包括算术逻辑单元指令分发、流水线暂停冻结、操作数旁路转发，每一项都有明确的判断条件。仿真结果通过日志和波形共同查看，日志会记录每个用例的开始与结束、分发信号、操作数、旁路状态以及对比结果，波形重点关注分发流水线的输入输出、暂停期间的状态保持，以及旁路信号的变化时刻，确保指令分发单元功能稳定可靠。

#### 2.4.4 EXU（Execution Unit）

验证以 `exu` 顶层作为唯一 DUT，重点覆盖真实 ALU、BRU、MUL、DIV、LSU、CSR、旁路单元及顶层仲裁/控制。所有请求均通过 EXU 公开输入端口发送，结果只通过 EXU 的寄存器写回、CSR 写回、redirect、AXI、bypass、stall 和异常导出端口判定；测试不直接驱动或 force 子模块端口，也不以内部实现信号作为 pass 条件。

ALU 场景覆盖 ADD、SUB、SLL、SLT、SLTU、XOR、SRL、SRA、OR、AND、LUI、AUIPC 和 JUMP link，并检查 AGU forward；BRU 场景覆盖六类条件分支、JALR、预测错误回滚、JALR 预测目标错误、FENCE、预测器更新和非对齐抑制；MUL/DIV 场景覆盖全部 8 类 RV32M 运算、除零和 `INT_MIN/-1` 溢出，并检查长延迟完成时的结果、rd 和 commit ID；CSR 场景覆盖 CSRRW、CSRRS、CSRRC 的旧值返回及新值写回；LSU 场景通过 EXU 外部 AXI 响应模型覆盖 LB/LBU/LH/LHU/LW 和 SB/SH/SW，检查符号扩展、地址、写数据与 byte strobe。另有 ALU 双 bank、LSU/MUL 旁路、旁路分支比较、ALU/CSR backpressure、中断写回抑制和 redirect、非对齐导出、ECALL、EBREAK 和 MRET 场景。

测试共执行 204 项自动检查，最终输出 `EXU_FEATURE_TEST_PASS pass=204 fail=0`。功能覆盖模型命中 64/64 bins，`EXU_FUNCTIONAL_COVERAGE` 与 URG group coverage 均为 100.00%。因此 EXU 子模块虽按功能拆分为独立 test case 追踪，实际均在同一个真实 EXU 顶层实例中验证。

#### 2.4.5 GPR（General Purpose Register File）

验证处理器通用寄存器组的完整功能，重点包括寄存器常规读写操作的正确性、x0 寄存器硬件写保护特性，以及同周期写 - 读直通的 RAW 旁路转发行为。其功能原理为寄存器写操作采用时钟同步触发，仅在时钟有效沿完成数据写入，读操作则通过组合逻辑直接输出，保证零延迟响应；寄存器组支持同周期 RAW 写读直通功能，当同一周期对相同地址执行写和读操作时，读数据会优先转发当前周期写入的最新数据，实现数据旁路；同时 x0 寄存器具备硬件级写保护机制，无论施加何种写入操作均不会生效，读回数值恒定为 0。

测试平台通过针对性激励实现全面功能验证，基础读写测试在时钟沿驱动写使能信号、目标地址与写入数据，在下一周期发起读操作并比对数据一致性；RAW 旁路测试在同一周期同时驱动相同地址的写和读操作，校验读端口是否正确返回当前周期的写入数据；x0 写保护测试向 x0 寄存器写入任意测试数据，检查读回数值是否始终保持为 0，测试过程通过封装 chk 自动检查任务完成读写数据、旁路结果、x0 状态的自动比对，并完整记录操作时序与测试日志。

测试围绕核心功能设计关键用例并明确判定标准，x0 寄存器写保护用例向 x0 写入任意数据后，读回值必须保持 0，不满足则判定用例失败；寄存器常规读写用例向 x1 写入固定数据 0xDEADBEEF，下一周期读出数据需与写入值完全一致，不一致则判定失败；RAW 写读直通用例在同一周期对同一寄存器执行写和读操作，读数据需直接转发当前写入数据，不满足则判定失败。

仿真结果通过日志与波形双重方式呈现，日志会完整打印每条测试用例的开始与结束状态、读写地址、写入数据、读出数据、RAW 旁路状态及最终比对结果，直观展示 PASS/FAIL 状态；波形则重点标注寄存器写时序、读数据跳变节点、RAW 旁路选择信号的切换逻辑，以及 x0 寄存器恒为 0 的硬件特性，确保寄存器组功能与时序均符合设计要求。

#### 2.4.6 CSR（Control and Status Registers）

验证 CSR 控制状态寄存器的核心功能，重点覆盖寄存器读写优先级、64 位性能计数器自增与溢出进位逻辑，以及 CLINT 与执行单元写冲突的处理机制。其功能原理为 CSR 模块具备明确的写操作优先级，执行单元 EX 的写请求优先级高于 CLINT 写请求，确保核心执行操作优先生效；mcycle、minstret 采用 64 位计数器设计，按高低字节分别存储，当低位计数值溢出时会自动触发高位自增，完成完整 64 位计数流程；同时支持 mcountinhibit、mcounteren 等控制寄存器，可灵活配置计数器自增使能或禁止状态，实现精准的计数控制。

测试平台通过针对性激励场景完成全面功能验证，写优先级测试在同一周期同时驱动 EX 与 CLINT 并发写请求，校验最终寄存器值是否符合优先级规则；计数器边界测试向 mcycle 写入 0xFFFFFFFF 最大值，激励自增一个周期后检查低位是否清零、高位是否正常自增，验证溢出进位逻辑；指令计数测试通过输入多次有效指令信号 inst_valid，检查 minstret 计数值是否同步增长，确保指令计数准确性；测试全程采用 chk 自动检查任务完成 CSR 读写数值、计数器变化、写冲突处理结果的自动比对，并完整记录时序与状态信息。

测试围绕核心功能设计关键用例并明确判定标准，EX 写 mtvec 用例通过执行单元向 mtvec 写入指定数据，读回数据需与写入值一致，不一致则判定用例失败；CLINT 写生效用例在无 EX 写请求的场景下，验证 CLINT 写操作可正确生效，未生效则判定失败；minstret 指令计数用例在 inst_valid 信号有效时，确认 minstret 数值随有效指令同步增长，未正常增长则判定失败；mcycle 溢出用例在低位全 1 状态下自增，必须实现低位清零、高位加 1，不满足则判定失败。

仿真结果通过日志与波形实现可视化呈现，每条测试用例都会打印开始与结束标识、写入周期、写入数值、读回数值、计数器变化情况及最终比对状态，直观展示测试结果；波形则重点标注 64 位计数器低位溢出节点、高位更新的时钟沿位置，以及 EX 与 CLINT 写冲突的处理时序，全面验证 CSR 模块功能、时序与冲突处理逻辑均符合设计要求。

#### 2.4.7 WBU（Write Back Unit）

本次仿真测试主要目标是验证写回单元 WBU 的多项核心功能，包括多通路写回请求的仲裁策略、内部 FIFO 空满状态与 ready 反压握手语义，以及提交 commit 信号的生成逻辑和与写回通路的时序对齐关系。WBU 内部采用固定优先级的写回仲裁机制，其中 LSU 访存写回请求拥有最高优先级，可优先抢占和响应多路同时写回；内部通过深度 FIFO 缓存写回事务，当 FIFO 满额度占用时会主动拉低 ready 信号向上游施加反压，阻止后续事务写入，FIFO 弹出释放空间后 ready 自动恢复正常；对于多周期长指令执行完毕后，模块会同步生成 commit_valid 有效标志与 commit 编号，配合流水线完成 HDU 内部资源回收，保证指令按序提交。

测试平台采用分层激励完成功能覆盖，并发写回测试同时施加 LSU、ALU、MUL 多路写回使能请求，校验模块仲裁选路顺序和输出写回数据的正确性；FIFO 边界测试持续向 FIFO 连续压入事务直至写满，监测满状态下 ready 是否正确拉低，再通过弹出事务观察 ready 信号能否及时恢复，验证完整反压逻辑；commit 时序测试模拟长指令流水执行完成场景，核查 commit 有效信号与 commit 编号是否和写回通路严格时序对齐。整个测试环境依托封装的 chk 自动检查任务，对仲裁选择结果、FIFO 空满状态、反压握手及 commit 信号做自动比对校验，并日志全程记录内部决策与时序过程。

测试设计三条关键用例并明确判定标准，TC-WBU-01 用于验证 LSU 写回优先级，当 LSU 与 ALU 同时发起写回请求时，仲裁输出必须优先选择 LSU 通路数据，不符合优先级规则则判定失败；TC-WBU-02 验证 FIFO 满空与反压机制，要求 FIFO 满载时 ready 置为无效，执行弹出操作后 ready 正常恢复，反压逻辑异常则判定失败；TC-WBU-03 校验提交时序对齐，长指令执行结束后 commit_valid 与 commit_id 需同步正确输出，若出现时序偏移或信号不匹配即判定用例失败。

仿真结果通过日志打印与波形观测联合分析，日志逐条输出每个测试用例的起止信息、各路写回请求来源、仲裁选路结果、FIFO 深度计数值、ready 握手状态以及 commit 信号有效情况；波形则重点观测 FIFO 计数增减变化、ready 反压建立与撤销时序、commit 提交信号和写回数据通路的边沿对齐关系，完整核验 WBU 仲裁策略、FIFO 反压握手及指令提交时序均符合设计规范。

### 2.5 各模块仿真部分波形

各个模块经过testbench仿真后，得到的部分波形如下图所示：

<figure>
<img src="media/image20.jpeg" style="width:4.83333in;height:2.55417in" />
<figcaption><p>图19 IFU仿真部分波形</p></figcaption>
</figure>

<figure>
<img src="media/image21.jpeg" style="width:4.75625in;height:2.50694in" />
<figcaption><p>图20 IDU仿真部分波形</p></figcaption>
</figure>

<figure>
<img src="media/image22.jpeg" style="width:4.8375in;height:2.57431in" />
<figcaption><p>图21 DISPATCH仿真部分波形</p></figcaption>
</figure>

<figure>
<img src="media/image23.jpeg" style="width:4.9125in;height:2.58611in" />
<figcaption><p>图22 EXU仿真部分波形</p></figcaption>
</figure>

<figure>
<img src="media/image24.jpeg" style="width:5.17708in;height:2.76597in" />
<figcaption><p>图23 GPR仿真部分波形</p></figcaption>
</figure>

<figure>
<img src="media/image25.jpeg" style="width:4.99861in;height:2.79861in" />
<figcaption><p>图24 CSR仿真部分波形</p></figcaption>
</figure>

<figure>
<img src="media/image26.jpeg" style="width:5.45139in;height:2.9125in" />
<figcaption><p>图25 WBU仿真部分波形</p></figcaption>
</figure>

### 2.6 TB自动比对结果

IFU测试结果如图26所示，测试覆盖了复位行为、顺序取指、跳转处理和流水线暂停四种关键场景，验证了 AXI 总线握手信号的时序正确性，以及跳转地址、暂停控制逻辑的响应符合预期，没有出现指令有效信号错误或总线交互超时问题。

<figure>
<img src="media/image27.png" style="width:5.76806in;height:2.20278in" />
<figcaption><p>图26 IFU TC测试结果</p></figcaption>
</figure>

IDU测试结果如图27所示，测试覆盖了寄存器写使能、写地址、立即数译码和指令暂停信号生成，验证了译码输出与指令字段的匹配性，以及异常指令的暂停控制逻辑正确，确保译码输出的控制信号和数据通路无错误。

<figure>
<img src="media/image28.png" style="width:5.76806in;height:1.16456in" />
<figcaption><p>图27 IDU TC测试结果</p></figcaption>
</figure>

DISPATCH测试结果如图28所示，测试覆盖了 ALU 指令请求的生成和操作数转发逻辑，验证了分发单元能正确识别运算指令并向执行单元转发操作数，确保指令在流水线中的分发路径和数据通路无阻塞或错误转发问题。

<figure>
<img src="media/image29.png" style="width:5.15524in;height:1.11161in" />
<figcaption><p>图28 DISPATCH TC测试结果</p></figcaption>
</figure>

图29保留了 EXU 基础场景的波形证据；当前自动签核已扩展为 EXU 顶层完整功能回归，覆盖 ALU、BRU、MUL、DIV、LSU、CSR、bypass 和顶层控制。回归完成 204 项检查且零失败，64/64 功能覆盖 bin 全部命中。

<figure>
<img src="media/image30.png" style="width:4.49779in;height:1.09927in" />
<figcaption><p>图29 EXU TC测试结果</p></figcaption>
</figure>

GPR 测试结果如图30所示，通用寄存器组的读写和数据转发功能全部验证通过。测试覆盖了 x0 恒零特性、单寄存器读写、RAW 数据旁路和多寄存器并发读写场景，验证了寄存器组的基础读写操作和数据前递逻辑正确，无数据冒险或寄存器值错误问题。

<figure>
<img src="media/image31.png" style="width:4.69786in;height:2.14305in" />
<figcaption><p>图30 GPR TC测试结果</p></figcaption>
</figure>

CSR 测试结果如图31所示，表明控制状态寄存器的基础读写功能验证通过。测试覆盖了 mtvec 寄存器的写入操作，以及 Clint 中断相关的寄存器交互逻辑，验证了控制状态寄存器的配置通路正确，能正确响应系统控制指令的写入请求。

<figure>
<img src="media/image32.png" style="width:4.88165in;height:1.19883in" />
<figcaption><p>图31 CSR TC测试结果</p></figcaption>
</figure>

WBU 测试结果如图32所示，表明写回单元的优先级仲裁和数据写回功能验证通过。测试覆盖了 LSU 与 ALU 写回请求的优先级处理，以及 ALU 运算结果的寄存器写回逻辑，验证了多源写回请求的仲裁机制正确，数据能按优先级正确写入目标寄存器。

<figure>
<img src="media/image33.png" style="width:5.76806in;height:0.94722in" />
<figcaption><p>图32 WBU TC测试结果</p></figcaption>
</figure>

### 2.7 自动回归、差分与覆盖率签核

2026 年 7 月 29 日完成的签核回归采用 seed 1。Synopsys 系统环境执行
5 个基础 riscv-dv/Spike 差分用例和 8 个模块聚焦用例，全部通过；
普通 Verilator 环境的 5 个基础用例全部通过；移植验证包后的 Verilator
环境执行相同 5 个基础用例和 8 个聚焦用例，也全部通过。每个基础程序的
RTL 最终 32 个 GPR 均与 Spike 逐字一致。两项非默认长回归
`alkaid_load_store_stress`（seed 20260730）与
`alkaid_random_stress`（seed 20260731）同样通过 32/32 GPR 差分。
EXU 顶层模块回归完成 204 项自动检查且零失败，64/64 功能覆盖 bin 全部
命中，URG group coverage 为 100%。三个非 EXU 隔离 test class
（GPR、RVC、PLIC arbiter）也全部为 `UVM_ERROR=0`、`UVM_FATAL=0`，
每项功能覆盖率均为 100%，合并 URG group coverage 为 100%；
17-source PLIC 参数边界用例输出 `PLIC_PARAMETER_TEST_PASS`。原有
MUL、DIV、AGU 和 hot-cache 子模块测试仍可用于调试，但不作为模块签核
DUT；MUL/DIV 的正式模块级结论来自真实 `exu` 顶层实例。

| 后端与范围 | 原始 line | 审计后 line | 其他原始代码覆盖率 | 功能覆盖率 |
| --- | ---: | ---: | --- | ---: |
| Synopsys/URG，EXU 顶层模块环境 | 90.47% | 不使用排除 | condition 73.04%，toggle 52.18%，FSM 68.75%，branch 78.57% | 64/64 bins，group 100.00% |
| 普通 Verilator，core RTL | 235/301=78.07% | 235/235=100.00% | branch 79.52%，expr 90.97%，toggle 67.34% | 不作为签核源 |
| 验证包+Verilator，core RTL | 235/301=78.07% | 235/235=100.00% | branch 79.52%，expr 90.97%，toggle 67.34% | 不作为签核源 |
| Synopsys/URG，functional core | 88.58% | 99.16% | condition 78.81%，toggle 72.82%，FSM 68.75%，branch 80.48% | group 100.00% |

本报告中的“代码覆盖率达到 98%”特指默认 RV32IM 配置下功能核的**审计
后 line coverage**。原始覆盖率报告始终保留；branch、condition/
expression、toggle 和 FSM 仍按原始值列出，当前不宣称达到 98%。
不可达项仅限默认配置关闭的 RV64/Zb/misaligned/hot-cache/fast-redirect
代码、闭合状态机非法状态恢复、elaboration 常量构造，以及由单发射和
固定 DTCM 握手契约证明不可达的复用 IP 路径。每条规则均绑定 RTL
SHA-256 和行号；URG 排除文件也绑定 SHA-256，并使用 `-excl_strict`
检查，任何 RTL 变化、未命中规则、已覆盖点被排除或文件被手改都会使
回归失败。

回归曾发现两项 RTL 缺陷：一是参数化 PLIC 在 17 source 配置下的数组
越界，二是目的寄存器为 x0 的长延迟 MUL/DIV 完成事件未释放 dispatch
记账。两项问题均已修复并加入回归，其中 PLIC 修复对应 commit
`ce13f8e5`，MUL/DIV 修复对应 commit `c2820fe7`。

主机执行回归编排、riscv-dv、GCC、Spike、Make 和结果检查；Synopsys
工具容器仅运行穿透编译、`simv` 和 URG。完整系统回归命令如下：

```bash
python3 verif/scripts/riscv_dv_regress.py --resume --seed 1
make riscv_dv_verilator
make riscv_dv_uvm
make -f verif/Makefile module-coverage
```

Synopsys 回归 manifest 位于
`build/verif/riscv_dv/regression/manifest.json`，原始和审计后功能核
报告分别位于
`coverage/core_functional_raw/dashboard.txt` 与
`coverage/core_functional_adjusted/dashboard.txt`。详细 feature list、
test case list、覆盖率排除原则和逐项证据见
`verif/VALIDATION_REPORT.md`。

## 3. 系统级仿真与验证

### 3.1 官方指令集测试

本项目所使用的测试用例主要来源于 RISC-V 官方指令集测试，其位于deps/software-level/test/isa_test/test_src文件夹。这些测试用例为RISC-V官方测试框架定义,如RVTEST_IO_INIT，RVTEST_IO_WRITE_STR，RVTEST_IO_CHECK，RVTEST_PASS, RVTEST_FAIL等，这些宏在 riscv_test.h 和test_macro.h等相关的头文件中被定义，并最终通过写入特定寄存器或内存地址与测试平台交互。

每个测试用例是一个独立的汇编文件.S，其基本结构遵循riscv-tests的规范：

包含测试宏定义头文件，即riscv_test.h和test_macro.h，这些头文件位于deps/software-level/test/isa_test/test_libs，定义了RVTEST_PASS, RVTEST_FAIL, TESTNUM 等宏。

定义测试的ISA类别，例如 RVTEST_RV32U 或 RVTEST_RV32I。

采用RVTEST_CODE_BEGIN和RVTEST_CODE_END这两个关键字，分别作为实际的测试代码的开始标志和结束标志。

测试代码通过执行特定指令序列，并将结果与预期值比较。使用 RVTEST_PASS 宏，将1写入x3寄存器并执行ecall；若使用 RVTEST_FAIL 宏，则将一个非1的错误码写入TESTNUM寄存器来指示测试失败。随后将进入write_tohost程序将测试结果写入定义的tohost内存地址来指示测试结果。

#### 3.1.1 ADD指令测试用例

a\. 测试目的：

本测试用例旨在全面验证 RV32I 指令集中的有符号数加法指令add在各种操作数情况下的运算正确性。测试覆盖了以下方面：

**基本算术运算：** 包括0值相加、正数相加、正负数相加（结果为正、为负、为0）、负数相加。

**边界条件和溢出情况：** 测试涉及最大正整数、最小负整数、以及可能导致溢出的操作的加法操作。

**源/目的寄存器相关性：** 测试源操作数寄存器与目的寄存器相同的情况（例如 add x10, x10, x5）。

**数据旁路 (Bypassing/Forwarding)：** 测试当 add 指令的源操作数是紧邻前序指令的计算结果时，处理器流水线的旁路机制是否能正确工作，确保数据及时传递，避免流水线停顿。该测试覆盖了不同距离，如0级、1级、2级旁路，以及源操作数1、源操作数2、两个源操作数同时被旁路的情况。

**0寄存器 x0作为源或目的**：测试当源操作数或目的操作数为 x0 时的行为。

b\. 核心测试代码片段解析：

该测试用例主要通过预定义的宏 TEST_RR_OP以及其他扩展宏，如 TEST_RR_SRC1_EQ_DEST, TEST_RR_DEST_BYPASS, TEST_RR_ZEROSRC1等来生成具体的测试序列。其中宏 TEST_RR_OP用于测试 R型指令，两个源寄存器与一个目的寄存器。一个典型的 TEST_RR_OP 宏调用如图33所示：

<figure>
<img src="media/image34.jpeg" style="width:3.79167in;height:2.54167in" alt="图形用户界面, 文本 描述已自动生成" />
<figcaption><p>图33 TEST_RR_OP宏调用示例代码</p></figcaption>
</figure>

旁路测试宏，包括TEST_RR_DEST_BYPASS(test_num, depth, inst, result, val1, val2 )和TEST_RR_SRC12_BYPASS 、TEST_RR_SRC21_BYPASS则会构造特定的指令序列来测试在不同流水线深度下的数据前递，如图34所示。

<figure>
<img src="media/image35.jpeg" style="width:3.04167in;height:3.02083in" alt="文本 中度可信度描述已自动生成" />
<figcaption><p>图34 TEST_RR_BYPASS宏调用示例代码</p></figcaption>
</figure>

c\. 与预期结果比较：

对于每一个 TEST_RR_OP 宏调用，预期的结果是执行 add 指令后，目的寄存器的值与宏参数中指定的 result 值相等。如果所有测试点都满足预期结果，则整个 add.S 测试用例通过。最终，测试程序会通过 RVTEST_PASS 宏来指示测试通过。如果任何一个测试点失败，会跳转到 fail 标签，并通过 RVTEST_FAIL 宏来指示失败。

d\. 仿真验证与结果：

使用本报告1.1节所述的Verilator仿真平台，在WSL环境下执行以下命令来编译并运行 rv32ui-p-add 测试用例：

编译所有测试程序：

**make** compile_test_src

运行 add 指令测试用例：

**make** test TESTCASE=rv32ui-p-add

仿真结束后，测试平台会根据被测处理器写入x3寄存器的值以及 PC 是否到达特定结束地址来判断测试是否通过，并在终端打印 "TEST_PASS" 或 "TEST_FAIL"。

#### 3.1.2 其他指令测试用例

本项目采用的所有测试程序均与官方指令集测试一致,测试内容包括ui,um,mi三种指令测试。具体测试代码和测试框架详见官方仓库[riscv-tests](https://github.com/riscv-software-src/riscv-tests/tree/355f1fb9b8a7142bee718e4123fea0aa8f49c319/isa)中的内容。

### 3.2 裸机 CoreMark 测试

在本次测试中，我们选用CoreMark作为处理器性能评测的标准测试程序。CoreMark由EEMBC（嵌入式微处理器基准测试联盟）开发，广泛用于评估嵌入式系统的CPU性能。其测试内容涵盖整数运算、控制结构、数组操作及内存访问等典型嵌入式应用场景，能够较为全面地反映处理器在实际应用中的表现。

在仿真平台上进行CoreMark测试时，首先需要确保测试环境的稳定性与一致性。测试平台基于RT-Thread Nano操作系统，采用GCC 15.1.0编译器，编译选项为-O2优化等级。测试过程中，CoreMark的运行参数如任务栈空间、种子值等均按照官方推荐配置，确保测试结果的可比性。测试用例的主程序通过RT-Thread的shell命令行（MSH）接口启动。测试程序会自动初始化相关参数，启动定时器并记录测试开始与结束时的系统tick数，从而精确计算出CoreMark的运行时间。

在测试过程中，CoreMark会输出包括迭代次数、总运行时间、每秒迭代次数（Iterations/Sec）、编译器版本、编译参数、内存分配方式等详细信息。所有输出信息均通过串口或仿真终端实时显示，便于后续分析与比对。为保证测试的准确性，CoreMark要求测试持续时间不少于10秒，实际测试中我们根据平台性能适当调整迭代次数，确保满足该要求。测试完成后，程序会自动校验结果的正确性，并输出验证信息，确保测试过程未受到异常干扰。

### 3.3 RT-Thread UTest测试

在设计的验证中，额外了选用 RT-Thread Utest 框架作为软件功能正确性与稳定性验证的标准工具。Utest 是 RT-Thread 官方提供的轻量级单元测试框架，广泛应用于嵌入式系统的软件验证环节。其测试内容涵盖接口调用、边界条件、逻辑控制、内存管理等典型应用场景，能够较为全面地反映系统在不同功能模块上的可靠性。

在仿真平台上进行 Utest 测试时，首先需要确保测试环境的稳定性与一致性。测试平台基于 RT-Thread操作系统，采用 GCC 15.1.0 编译器，编译选项为 -O2 优化等级。测试过程中，Utest 的运行参数如线程栈空间、优先级、超时时间等均按照官方推荐配置，确保测试结果的可比性。各个测试用例通过 RT-Thread 的 shell 命令行（MSH） 接口启动，框架会自动完成用例注册、调度和结果统计。

在测试过程中，Utest 会输出包括测试用例名称、执行结果（通过/失败）、断言信息、运行时日志等详细内容。所有输出均通过串口或仿真终端实时显示，便于开发者对比与分析。为保证测试的准确性，部分测试用例设置了严格的超时时间与结果校验机制，确保测试过程中未受到异常干扰。测试完成后，系统会自动统计测试总数、通过率及失败详情，并输出验证信息，帮助快速定位潜在问题。

通过上述流程，能够有效评估软件在 RT-Thread Nano 环境下的功能正确性与稳定性，为后续系统优化与功能扩展提供可靠的数据支撑。

## 4. 测试用例说明

### 4.1 指令程序测试介绍

选用RISC-V官方指令集测试的中的汇编测试程序，通过仿真报告中所述的仿真的平台进行编译，编译之后在/build/test_compiled中可以得到一些输出文件，包括.dump和.mem文件等，如图35所示。

<figure>
<img src="media/image36.png" style="width:5.72361in;height:1.06806in" />
<figcaption><p>图35 test_compiled目录下的所有汇编文件</p></figcaption>
</figure>

其中.dump和.verilog文件分别对应.S文件的反汇编与小端序十六进制机器码。以rv32ui.S的系列文件为例，展示alioth simulator调用Makefile编译出的三种文件的格式。

add.S是通过调用"riscv_test.h""test_macros.h"中的指令宏来简化指令的编写，代码片段如图36所示：

<figure>
<img src="media/image37.png" style="width:3.72667in;height:4.48121in" />
<figcaption><p>图36 add.S汇编代码片段</p></figcaption>
</figure>

之后Makefile将.s编译为反汇编文件.dump，.dump的格式是大端序的，代码片段如图37所示：

<figure>
<img src="media/image38.png" style="width:3.20228in;height:5.69654in" />
<figcaption><p>图37 rv32ui-p-add.dump反汇编代码片段</p></figcaption>
</figure>

最后.dump文件被编译为小端序的十六进制机器码，类型为.verilog。rv32ui-p-add.verilog代码片段如图38所示：

<figure>
<img src="media/image39.png" style="width:2.72498in;height:6.41327in" />
<figcaption><p>图38 rv32ui-p-add.verilog汇编代码片段</p></figcaption>
</figure>

.verilog文件会被编译为十六进制的指令文件.mem，.mem文件中的指令遵循大端序。这里rv32ui-p-add.verilog编译成的.mem文件被重命名为prog.mem文件，其代码片段如图39所示：

<figure>
<img src="media/image40.png" style="width:3.30295in;height:5.28613in" />
<figcaption><p>图39 prog.mem代码片段</p></figcaption>
</figure>

ITCM的初始化功能由config.svh中的INIT_ITCM宏设置，当其设置为1时，将启用在gnrl_ram.sv模块中，通过调用\$readmemh函数来加载prog.mem文件以初始化ITCM。以及宏ITCM_INIT_FILE定义了prog.mem文件的路径。内存初始化的宏如图40所示。

<figure>
<img src="media/image41.png" style="width:4.46736in;height:0.56944in" />
<figcaption><p>图40 内存初始化的宏</p></figcaption>
</figure>

这些宏定义将在ITCM的gnrl_ram模块例化时传入。gnrl_ram模块在被例化时通过传递INIT_MEM参数作为\$readmemh的使能信号，以决定该函数是否读入prog.mem来初始化RAM。gnrl_ram.v有关初始化RAM的代码片段如图41所示：

<figure>
<img src="media/image42.png" style="width:5.97778in;height:3.40903in" />
<figcaption><p>图41 gnrl_ram.sv的初始化代码片段</p></figcaption>
</figure>

本设计的RV32I的特色功能是支持RV32M指令集和Zicsr拓展指令集。RV32UM指令集和Zicsr拓展指令集的测试用例编译过程与RV32UI指令集的一致，故不再赘述。

### 4.2 指令程序

#### 4.2.1 rv32ui的加法测试指令程序

**add.s文件：**

    # See LICENSE for license details.

    #include "riscv_test.h"

    #undef RVTEST_RV64U

    #define RVTEST_RV64U RVTEST_RV32U

    #include "../rv64ui/add.S"

    # See LICENSE for license details.

    # Test add instruction.

    #include "riscv_test.h"

    #include "test_macros.h"

    RVTEST_RV64U

    RVTEST_CODE_BEGIN

    #-------------------------------------------------------------

    # Arithmetic tests

    #-------------------------------------------------------------

    TEST_RR_OP( 2, add, 0x00000000, 0x00000000, 0x00000000 );

    TEST_RR_OP( 3, add, 0x00000002, 0x00000001, 0x00000001 );

    TEST_RR_OP( 4, add, 0x0000000a, 0x00000003, 0x00000007 );

    TEST_RR_OP( 5, add, 0xffffffffffff8000, 0x0000000000000000,
    0xffffffffffff8000 );

    TEST_RR_OP( 6, add, 0xffffffff80000000, 0xffffffff80000000, 0x00000000
    );

    TEST_RR_OP( 7, add, 0xffffffff7fff8000, 0xffffffff80000000,
    0xffffffffffff8000 );

    TEST_RR_OP(8,add,0x0000000000007fff, 0x0000000000000000,
    0x0000000000007fff );

    TEST_RR_OP(9,add, 0x000000007fffffff, 0x000000007fffffff,
    0x0000000000000000 );

    TEST_RR_OP(10, add, 0x0000000080007ffe, 0x000000007fffffff,
    0x0000000000007fff );

    TEST_RR_OP( 11, add, 0xffffffff80007fff, 0xffffffff80000000,
    0x0000000000007fff );

    TEST_RR_OP( 12, add, 0x000000007fff7fff, 0x000000007fffffff,
    0xffffffffffff8000 );

    TEST_RR_OP( 13, add, 0xffffffffffffffff, 0x0000000000000000,
    0xffffffffffffffff );

    TEST_RR_OP( 14, add, 0x0000000000000000, 0xffffffffffffffff,
    0x0000000000000001 );

    TEST_RR_OP( 15, add, 0xfffffffffffffffe, 0xffffffffffffffff,
    0xffffffffffffffff );

    TEST_RR_OP(16,add,0x0000000080000000,0x0000000000000001,
    0x000000007fffffff );

    #-------------------------------------------------------------

    # Source/Destination tests

    #-------------------------------------------------------------

    TEST_RR_SRC1_EQ_DEST( 17, add, 24, 13, 11 );

    TEST_RR_SRC2_EQ_DEST( 18, add, 25, 14, 11 );

    TEST_RR_SRC12_EQ_DEST( 19, add, 26, 13 );

    #-------------------------------------------------------------

    # Bypassing tests

    #-------------------------------------------------------------

    TEST_RR_DEST_BYPASS( 20, 0, add, 24, 13, 11 );

    TEST_RR_DEST_BYPASS( 21, 1, add, 25, 14, 11 );

    TEST_RR_DEST_BYPASS( 22, 2, add, 26, 15, 11 );

    TEST_RR_SRC12_BYPASS( 23, 0, 0, add, 24, 13, 11 );

    TEST_RR_SRC12_BYPASS( 24, 0, 1, add, 25, 14, 11 );

    TEST_RR_SRC12_BYPASS( 25, 0, 2, add, 26, 15, 11 );

    TEST_RR_SRC12_BYPASS( 26, 1, 0, add, 24, 13, 11 );

    TEST_RR_SRC12_BYPASS( 27, 1, 1, add, 25, 14, 11 );

    TEST_RR_SRC12_BYPASS( 28, 2, 0, add, 26, 15, 11 );

    TEST_RR_SRC21_BYPASS( 29, 0, 0, add, 24, 13, 11 );

    TEST_RR_SRC21_BYPASS( 30, 0, 1, add, 25, 14, 11 );

    TEST_RR_SRC21_BYPASS( 31, 0, 2, add, 26, 15, 11 );

    TEST_RR_SRC21_BYPASS( 32, 1, 0, add, 24, 13, 11 );

    TEST_RR_SRC21_BYPASS( 33, 1, 1, add, 25, 14, 11 );

    TEST_RR_SRC21_BYPASS( 34, 2, 0, add, 26, 15, 11 );

    TEST_RR_ZEROSRC1( 35, add, 15, 15 );

    TEST_RR_ZEROSRC2( 36, add, 32, 32 );

    TEST_RR_ZEROSRC12( 37, add, 0 );

    TEST_RR_ZERODEST( 38, add, 16, 30 );

    TEST_PASSFAI

    L

    RVTEST_CODE_END

    .data

    RVTEST_DATA_BEGIN

    TEST_DATA

    RVTEST_DATA_END

**rv32ui-p-add.dump代码片段：**

    Disassembly of section .text.init:

    00000000 <_start>:

    0: 1440006f j 144 <reset_vector>

    00000004 <trap_vector>:

    4: 34051073 csrw mscratch,a0

    8: 00001517 auipc a0,0x1

    c: ff850513 add a0,a0,-8 # 1000 <test_trap_data>

    10: 01e52023 sw t5,0(a0)

    14: 01f52223 sw t6,4(a0)

    18: 34202f73 csrr t5,mcause

    1c: 040f4863 bltz t5,6c <other_interrupts>

    20: 00800f93 li t6,8

    24: 07ff0863 beq t5,t6,94 <write_tohost>

    28: 00900f93 li t6,9

    2c: 07ff0463 beq t5,t6,94 <write_tohost>

    30: 00b00f93 li t6,11

    34: 07ff0063 beq t5,t6,94 <write_tohost>

    38: 00100f93 li t6,1

    3c: 0bff0a63 beq t5,t6,f0 <ifetch_error_handler>

    40: 00500f93 li t6,5

    44: 0dff0463 beq t5,t6,10c <load_error_handler>

    48: 00700f93 li t6,7

    4c: 0dff0e63 beq t5,t6,128 <store_error_handler>

    50: 00000f13 li t5,0

    54: 000f0463 beqz t5,5c <trap_vector+0x58>

    58: 000f0067 jr t5

    5c: 34202f73 csrr t5,mcause

    60: 000f5463 bgez t5,68 <handle_exception>

    64: 0040006f j 68 <handle_exception>

    …………

    Disassembly of section .data:

    00001000 <test_trap_data>:

    ...

    Disassembly of section .tohost:

    00001040 <tohost>:

    ...

    00001080 <fromhost>:

    ...

    Disassembly of section .riscv.attributes:

    00000000 <.riscv.attributes>:

    0: 4541 .insn 2, 0x4541

    2: 0000 .insn 2, 0x

    4: 7200 .insn 2, 0x7200

    6: 7369 .insn 2, 0x7369

    8: 01007663 bgeu zero,a6,14 <trap_vector+0x10>

    c: 0000003b .insn 4, 0x003b

    10: 7205 .insn 2, 0x7205

    12: 3376 .insn 2, 0x3376

    14: 6932 .insn 2, 0x6932

    16: 7032 .insn 2, 0x7032

    18: 5f31 .insn 2, 0x5f31

    1a: 326d .insn 2, 0x326d

    1c: 3070 .insn 2, 0x3070

    1e: 665f 7032 5f32 .insn 6, 0x5f327032665f

    24: 697a .insn 2, 0x697a

    26: 32727363 bgeu tp,t2,34c <test_9+0x18>

    2a: 3070 .insn 2, 0x3070

    2c: 7a5f 6669 6e65 .insn 6, 0x6e6566697a5f

    32: 32696563 bltu s2,t1,35c <test_10+0x8>

    36: 3070 .insn 2, 0x3070

    38: 7a5f 6d6d 6c75 .insn 6, 0x6c756d6d7a5f

    3e: 7031 .insn 2, 0x7031

    40: 0030 .insn 2, 0x0030

    42: 0108 .insn 2, 0x0108

    44: 0b0a .insn 2, 0x0b0a

**rv32ui-p-add.verilog**文件：与.mem文件只有大小端序的区别，此处省略。

**prog.mem**文件：见技术数据压缩包，为保证报告的可读性，此处不再展示。

#### 4.2.2 rv32ui的乘法测试指令程序

为了保证该报告的可读性，这里只展示rv32um-p-mul.dump的内容：

    # See LICENSE for license details.

    # Test mul instruction.

    #include "riscv_test.h"

    #include "test_macros.h"

    RVTEST_RV64U

    RVTEST_CODE_BEGIN

    # Arithmetic tests

    TEST_RR_OP(32,mul,0x0000000000001200,0x0000000000007e00,
    0x6db6db6db6db6db7 );

    TEST_RR_OP(33,mul,0x0000000000001240,0x0000000000007fc0,
    0x6db6db6db6db6db7 );

    TEST_RR_OP( 2, mul, 0x00000000, 0x00000000, 0x00000000 );

    TEST_RR_OP( 3, mul, 0x00000001, 0x00000001, 0x00000001 );

    TEST_RR_OP( 4, mul, 0x00000015, 0x00000003, 0x00000007 );

    TEST_RR_OP(5,mul,0x0000000000000000,0x0000000000000000,
    0xffffffffffff8000 );

    TEST_RR_OP(6,mul, 0x0000000000000000, 0xffffffff80000000, 0x00000000 );

    TEST_RR_OP(7,mul,0x0000400000000000,0xffffffff80000000,
    0xffffffffffff8000 );

    TEST_RR_OP(30,mul,0x000000000000ff7f,0xaaaaaaaaaaaaaaab,
    0x000000000002fe7d );

    TEST_RR_OP(31,mul,0x000000000000ff7f,0x000000000002fe7d,
    0xaaaaaaaaaaaaaaab );

    # Source/Destination tests

    TEST_RR_SRC1_EQ_DEST( 8, mul, 143, 13, 11 );

    TEST_RR_SRC2_EQ_DEST( 9, mul, 154, 14, 11 );

    TEST_RR_SRC12_EQ_DEST( 10, mul, 169, 13 );

    # Bypassing tests

    TEST_RR_DEST_BYPASS( 11, 0, mul, 143, 13, 11 );

    TEST_RR_DEST_BYPASS( 12, 1, mul, 154, 14, 11 );

    TEST_RR_DEST_BYPASS( 13, 2, mul, 165, 15, 11 );

    TEST_RR_SRC12_BYPASS( 14, 0, 0, mul, 143, 13, 11 );

    TEST_RR_SRC12_BYPASS( 15, 0, 1, mul, 154, 14, 11 );

    TEST_RR_SRC12_BYPASS( 16, 0, 2, mul, 165, 15, 11 );

    TEST_RR_SRC12_BYPASS( 17, 1, 0, mul, 143, 13, 11 );

    TEST_RR_SRC12_BYPASS( 18, 1, 1, mul, 154, 14, 11 );

    TEST_RR_SRC12_BYPASS( 19, 2, 0, mul, 165, 15, 11 );

    TEST_RR_SRC21_BYPASS( 20, 0, 0, mul, 143, 13, 11 );

    TEST_RR_SRC21_BYPASS( 21, 0, 1, mul, 154, 14, 11 );

    TEST_RR_SRC21_BYPASS( 22, 0, 2, mul, 165, 15, 11 );

    TEST_RR_SRC21_BYPASS( 23, 1, 0, mul, 143, 13, 11 );

    TEST_RR_SRC21_BYPASS( 24, 1, 1, mul, 154, 14, 11 );

    TEST_RR_SRC21_BYPASS( 25, 2, 0, mul, 165, 15, 11 );

    TEST_RR_ZEROSRC1( 26, mul, 0, 31 );

    TEST_RR_ZEROSRC2( 27, mul, 0, 32 );

    TEST_RR_ZEROSRC12( 28, mul, 0 );

    TEST_RR_ZERODEST( 29, mul, 33, 34 );

    TEST_PASSFAIL

    RVTEST_CODE_END

    .data

    RVTEST_DATA_BEGIN

    TEST_DATA

    RVTEST_DATA_END

#### 4.2.3 rv32ui的除法测试指令程序

**div.S的内容如下：**

    # See LICENSE for license details.

    # Test div instruction.

    #include "riscv_test.h"

    #include "test_macros.h"

    RVTEST_RV64U

    RVTEST_CODE_BEGIN

    #-------------------------------------------------------------

    # Arithmetic tests

    #-------------------------------------------------------------

    TEST_RR_OP( 2, div, 3, 20, 6 );

    TEST_RR_OP( 3, div, -3, -20, 6 );

    TEST_RR_OP( 4, div, -3, 20, -6 );

    TEST_RR_OP( 5, div, 3, -20, -6 );

    TEST_RR_OP( 6, div, -1<<63, -1<<63, 1 );

    TEST_RR_OP( 7, div, -1<<63, -1<<63, -1 );

    TEST_RR_OP( 8, div, -1, -1<<63, 0 );

    TEST_RR_OP( 9, div, -1, 1, 0 );

    TEST_RR_OP(10, div, -1, 0, 0 );

    TEST_PASSFAIL

    RVTEST_CODE_END

    .data

    RVTEST_DATA_BEGIN

    TEST_DATA

    RVTEST_DATA_END

其他的测试指令程序见附件的技术数据压缩包和本设计的Github仓库URL地址：https://github.com/riscv-software-src/riscv-tests

### 4.3 上板运行流程说明

本设计的上板验证流程基于 Xilinx Vivado 2024.2 完成，主要步骤如下：

#### 4.3.1 Vivado工程实现与比特流生成

本设计在 Xilinx Vivado 2024.2 环境下完成逻辑综合与实现。针对目标器件 xc7a200tfbg484-3，在约束文件 constraint.xdc完成主时钟、复位信号及 LED 接口的管脚约束和电平标准的设置。随后配置Clocking Wizard，将外部时钟进行降频或升频后输出，供处理器核心运行。

完成逻辑综合和布局布线后，对实现结果进行时序分析，检查各目标频率点是否满足约束。本

在验证设计功能与性能的基础上，进一步生成 FPGA 配置所需的比特流文件 .bit，用于后续在正点原子FPGA开发板上的功能测试与验证。

#### 4.3.2 上板功能验证

本设计的顶层模块 fpga_top.sv包含 led_pass 和 led_fail 两个输出端口，分别连接到开发板上的两个不同的LED的管脚上。当FPGA成功加载比特流并运行预置的测试程序prog.mem后，通过观察这两个LED的亮灭状态可以初步判断测试程序是否通过。若 led_pass 点亮，则表示测试通过；若 led_fail 点亮，则表示测试失败。

## 5. 测试结果

### 5.1 RISC-V 官方指令集测试结果

#### 5.1.1 ADD指令测试结果

ADD指令测试结果如下图42所示，可见终端上打印出“PASS”字样，表明测试成功。

<figure>
<img src="media/image43.jpeg" style="width:5.62986in;height:2.41736in" alt="文本 描述已自动生成" />
<figcaption><p>图42 ADD指令测试结果</p></figcaption>
</figure>

#### 5.1.2 RV32指令集测试结果

本项目在Verilator平台上通过了RV32I和RV32M以及A/C zba,zbb,zbs指令集测试，如下图 43, 44, 45所示。此外，图中还展示了运行相应测试程序所耗的周期数和IPC。

<figure>
<img src="media/image44.jpeg" style="width:3.39653in;height:3.42986in" alt="图片包含 电脑, 大, 高, 游戏机 描述已自动生成" />
<figcaption><p>图43 RV32I指令测试结果</p></figcaption>
</figure>

<figure>
<img src="media/image45.jpeg" style="width:4.72917in;height:1.07639in" alt="电脑屏幕的照片上有字 低可信度描述已自动生成" />
<figcaption><p>图44 RV32M指令测试结果</p></figcaption>
</figure>

<figure>
<img src="media/image46.png" style="width:5.76806in;height:4.63681in" />
<figcaption><p>图45 RV32 A/C zba,zbb,zbs指令测试结果</p></figcaption>
</figure>

#### 5.1.3 RV64指令集测试结果

本项目在Verilator平台上通过了RV64I和RV64M以及A/C zba,zbb,zbs指令集测试，结果如图46、47所示。此外，图中还展示了运行相应测试程序所耗的周期数和IPC。

<figure>
<img src="media/image47.png" style="width:5.17153in;height:7.22708in" />
<figcaption><p>图46 RV64I和RV64M指令测试结果</p></figcaption>
</figure>

<figure>
<img src="media/image48.png" style="width:5.30833in;height:6.34097in" />
<figcaption><p>图47 RV64 A/C zba,zbb,zbs指令测试结果</p></figcaption>
</figure>

### 5.2 裸机 CoreMark 测试结果

本节展示 CoreMark 测试在 RT-Thread Nano 环境下能够正常运行并完成结果校验。图48为 普通配置CoreMark 测试输出截图，图49为性能优先配置测试输出截图，涵盖测试参数、运行时间、性能指标及相关配置信息；

<img src="media/image49.png" style="width:5.76806in;height:1.91597in" />

<figure>
<img src="media/image50.png" style="width:5.76806in;height:1.56111in" />
<figcaption><p>图48 普通版本CoreMark在仿真平台上的测试输出</p></figcaption>
</figure>

图49 性能优先配置CoreMark在仿真平台上的测试输出

可以看到，CoreMark 测试在本平台上顺利完成并通过 CRC 校验，说明运行环境和计时输出有效。

### 5.3 RT-Thread UTest测试结果

为了进一步验证设计的CPU的功能正确性，移植了 RT-Thread 并使用其提供的 Utest 单元测试框架对内核的基础功能进行了全面验证。测试共运行 12 个测试用例，覆盖范围包括：

1.断言机制（uassert）

验证了布尔判断、整数/字符串比较、指针判空等常见断言操作，确保系统在运行过程中能够正确发现并定位逻辑错误。

2.内存管理（Memory Management）

测试了 malloc/free、realloc 等动态内存分配与释放操作，验证了内存管理模块在不同场景下的正确性与稳定性。

3.进程间通信（IPC）

包括事件（event）、邮箱（mailbox）、消息队列（message queue）的创建、发送、接收与删除等操作，确保系统能够可靠地支持任务间的数据交互。

4.互斥锁（Mutex）

测试了静态与动态互斥锁的获取与释放，以及带有优先级继承（PI）的互斥锁在优先级反转场景下的处理能力。

5.信号机制（Signal）

涉及信号的安装、屏蔽、发送与等待等功能，测试过程中成功收到了预期的信号事件（如 received signal 30），表明异步通信机制运行正常。

6.线程管理（Thread Management）

验证了线程的创建、调度与退出等行为，确保操作系统内核的多任务管理功能正确实现。

从测试日志可以看到，每个测试用例均经历了 启动（started）—执行（unit test）—结束（finished） 的完整过程，且最终结果均显示为 PASSED，未出现任何异常或失败情况。部分测试还输出了额外的运行信息，用于进一步确认执行结果的有效性。

测试结果如下图50所示，本次 Utest 测试结果表明：在 RT-Thread Nano + GCC 15.1.0 环境下，系统的内核功能均能正确运行，整体表现稳定可靠。这为后续系统的功能扩展与性能优化提供了坚实的验证基础。

<img src="media/image51.png" style="width:4.5605in;height:7.37054in" />

图50 RThread-Utest测试

### 5.4 上板性能验证报告

本节汇总基础配置和性能优先配置两个硬件版本的仿真与 FPGA 实测数据。硬件环境统一为正点原子 Artix-7 FPGA 开发板，目标芯片完整型号为 xc7a200tfbg484-3；综合、实现、功耗和时序分析工具为 Vivado 2024.2。

验证数据包括指令覆盖率、分支预测准确率、IPC、CoreMark/MHz、DMIPS/MHz 、资源占用率、功耗和时序裕量。其中，指令覆盖率限定在 RV32IM_Zicsr 已实现指令集合内；Debug 与非对齐访存属于当前未实现/未声明支持范围。

#### 5.4.1 FPGA 时序、资源与功耗结果

综合表49的 FPGA 综合与实现数据，Alkaid 处理器在可扩展性与时序收敛上均达到了预期设计指标。在默认配置下，SoC 表现出极高的轻量化优势，全系统仅消耗 6294 个 LUT，其中u_core仅占 4144 LUT，极低的空间占用使其非常适合资源受限的嵌入式应用场景。当升级至“性能优先配置”并引入 TAGE 高级分支预测器、深度 64 的 LSU热点缓存等复杂硬件后，核心u_core的 LUT 消耗增长约 89.5%（增至 7853 LUT），这种资源增长完全符合高级预测表与相联度匹配逻辑的硬件开销预期，而 RAMB36（48个）与 DSP（7个）等硬核资源在配置切换时保持绝对稳定，证明了全系统特性的模块化解耦与可配置性设计的成功。在时序表现方面，两种配置下的最差正向时序裕量（WNS）与最差保持时序裕量（WHS）均保持为正值，未发生任何时序违规，成功在 FPGA 平台上实现良好收敛；其中性能优先配置下由于引进了 TAGE 算法和 LSU 前递匹配等复杂组合逻辑，使得关键路径延迟有所增加，WNS 变化至 1.179 ns，揭示了高级外设与复杂缓存是后续主频进一步提升的潜在关键路径。总体而言，Alkaid 架构设计合理，既能在低资源形态下提供完备的 RISC-V 基础计算能力，亦能通过灵活开启高性能模块实现平滑性能跃升，展现出了优秀的软硬件协同设计潜力与硬件稳定性。

<table>
<caption><p>表49 FPGA 实现资源与时序功耗汇总</p></caption>
<colgroup>
<col style="width: 3%" />
<col style="width: 20%" />
<col style="width: 7%" />
<col style="width: 5%" />
<col style="width: 11%" />
<col style="width: 7%" />
<col style="width: 9%" />
<col style="width: 9%" />
<col style="width: 9%" />
<col style="width: 7%" />
<col style="width: 7%" />
</colgroup>
<tbody>
<tr>
<td style="text-align: center;">配置</td>
<td style="text-align: center;">主要设置</td>
<td style="text-align: center;">SoC Slice LUT</td>
<td style="text-align: center;">SoC FF</td>
<td style="text-align: center;">SoC RAMB36</td>
<td style="text-align: center;">SoC DSP</td>
<td style="text-align: center;"><code>u_core</code> Slice LUT</td>
<td style="text-align: center;"><code>u_core</code> FF</td>
<td style="text-align: center;"><code>u_core</code> DSP</td>
<td style="text-align: center;">WNS
(ns)</td>
<td style="text-align: center;">WHS
(ns)</td>
</tr>
<tr>
<td style="text-align: center;">默认配置</td>
<td style="text-align: center;">RV32IM+Zicsr，C/A/Zba/Zbb/Zbs/非对齐访存/LSU 热点缓存/增强 BPU/TAGE 关闭，外设采用 UART0+GPIO0 默认设置</td>
<td style="text-align: center;">6294</td>
<td style="text-align: center;"><code>5379</code></td>
<td style="text-align: center;"><code>48</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;">4144</td>
<td style="text-align: center;"><code>2535</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;"><code>0.181</code></td>
<td style="text-align: center;"><code>0.029</code></td>
</tr>
<tr>
<td style="text-align: center;">性能优先配置</td>
<td style="text-align: center;">RV32IMAC+Zba/Zbb/Zbs，非对齐访存打开，LSU 热点缓存深度 64，增强 BPU 与 TAGE 打开，外设采用 UART0+GPIO0 默认设置</td>
<td style="text-align: center;"><code>9972</code></td>
<td style="text-align: center;"><code>6555</code></td>
<td style="text-align: center;"><code>48</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;"><code>7853</code></td>
<td style="text-align: center;"><code>3723</code></td>
<td style="text-align: center;"><code>7</code></td>
<td style="text-align: center;"><code>1.179</code></td>
<td style="text-align: center;"><code>0.035</code></td>
</tr>
</tbody>
</table>

#### 5.4.2 分支预测与 IPC 统计

<figure>
<img src="media/image52.png" style="width:5.78681in;height:1.20417in" alt="b5723de4933bf1b63fa295cb4bb26926" />
<figcaption><p>图51 默认配置的分支预测准确率</p></figcaption>
</figure>

<figure>
<img src="media/image53.png" style="width:5.74722in;height:1.27292in" alt="5208b48d596029dc29c39c60209667b6" />
<figcaption><p>图52 性能优先配置的分支预测准确率</p></figcaption>
</figure>

从实验结果可以看到，full 配置下的分支预测准确率略低于基础配置，但 IPC 反而从 0.8035 提升到 0.8270。这说明分支预测准确率并不是唯一影响性能的因素，预测发生的时机以及预测失败/成功时对流水线的影响同样重要。

基础配置中的分支预测需要在取到指令之后才能进行，因此预测结果会受到指令 RAM 访问延迟的影响。在预测结果产生之前，取指前端无法立即切换到目标地址，会引入与 RAM 延迟相关的气泡。同时，由于 IFU 中通过 ID 跟踪取指返回数据，当分支预测导致 PC 改变后，之前已经发出的取指请求返回的数据 ID 与当前期望 ID 不一致，需要被丢弃或冲刷，这会进一步浪费前端带宽。full 配置启用了 BTB 相关预测机制后，可以在取指阶段直接根据当前 PC 给出目标地址预测，不必等到指令返回后再判断分支目标。因此对于预测正确的分支，前端几乎可以无气泡地跳转到目标地址，减少了取指停顿和无效指令丢弃。虽然该配置下统计得到的分支预测准确率略低，但每次预测正确所节省的周期更多，整体前端供指效率更高，因此最终 IPC 仍然提升。

因此，full 配置的优势不完全体现在预测准确率上，而更多体现在预测时机提前和分支代价降低上。实验中 full 配置 IPC 高于基础配置，说明提前预测带来的流水线气泡减少，抵消了准确率小幅下降的影响，并提升了整体执行效率。

#### 5.4.3 Dhrystone 测试结果

Dhrystone测试结果显示 full 版在 Dhrystone 上更倾向于漏预测 taken 分支，也就是很多实际跳转的分支没有预测成taken。Dhrystone 分支模式简单、循环短，基础版默认的 legacy loop/correlation predictor 已经很适合；full 的 enhanced/TAGE 配置在这个小程序上没有训练出优势，反而增加了误预测。

<figure>
<img src="media/image54.png" style="width:5.76389in;height:0.73542in" alt="0ad49cef2f4c7cb0dccb2d5c7c90cc4d" />
<figcaption><p>图53 默认配置版本的Dhrystone测试结果</p></figcaption>
</figure>

<figure>
<img src="media/image55.png" style="width:5.76667in;height:0.76528in" alt="bfced56cf57135492f1559ed9c82cca5" />
<figcaption><p>图54 性能优先配置版本的Dhrystone测试结果</p></figcaption>
</figure>

### 5.5 验证结果总结说明

综上，本设计在仿真层面完成了模块级 Testbench、官方 RISC-V 指令集测试、CoreMark 和 RT-Thread 5.2.1 UTest 验证；在 FPGA 层面基于正点原子 Artix-7 xc7a200tfbg484-3 开发板完成综合实现、时序分析、资源统计、功耗估算与上板功能验证。

指令覆盖方面，当前已覆盖 RV32IM、RV64IM、A/C、Zba、Zbb、Zbs 指令集，已实现指令覆盖率为 100%。
