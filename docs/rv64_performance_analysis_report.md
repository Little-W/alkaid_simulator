# RV64 CoreMark Performance Analysis Report

## 1. 分析目标

本文记录当前分支 RV64 CoreMark 跑分低于 RV32 的原因分析。目标不是修改 CoreMark 程序来“追分”，而是在同源代码、同类编译参数、关闭所有可选扩展的前提下，区分性能损失来自：

* RTL 流水线效率下降。
* RAW / bypass / LSU / BJP 等硬件冒险处理变差。
* RV64 ABI 和编译器代码生成导致动态指令数增加。
* RT-Thread Nano 环境额外开销或启动行为不可比。

当前分析基于提交：

```text
Commit: 44a4d575
Branch: light_dynamic_bpu_5000
```

测试要求：

* RV32/RV64 使用同一份裸机 CoreMark 源码。
* 不修改 CoreMark 计算逻辑。
* 不启用 B/C/A/Zb 等扩展。
* 不使用 RV64 专用程序 hack。
* probe 只来自 TB/仿真统计路径，不向 RTL 插入综合逻辑。

第 11 节额外记录一次故意修改 `core_matrix.c` 的诊断性 hack。该实验用于量化 RV64
地址扩展/codegen 开销，不作为合规 CoreMark 成绩，也不替代前面同源无 hack 结论。
该 hack 已在后续提交中从裸机和 RT-Thread Nano 的 CoreMark 源码回滚，本文仅保留实验数据和诊断结论。

测试命令：

```sh
make coremark XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
make coremark XLEN=64 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
```

## 2. 核心结论

RV64 当前跑分差的主因不是流水线 IPC 下降，也不是 LSU/bypass 冒险显著恶化，而是同一份 CoreMark 在 RV64 LP64 ABI 下动态执行了更多指令。

关键现象：

| 项目 | RV32 | RV64 | 差异 |
|---|---:|---:|---:|
| CoreMark | 293.703007 | 254.313151 | -13.41% |
| Total ticks | 340563 | 393307 | +15.49% |
| Program cycles | 401220 | 461382 | +14.99% |
| Program instructions | 320124 | 372160 | +16.25% |
| Program IPC | 0.7979 | 0.8066 | RV64 略高 |
| Timed issue_cur | 257887 | 306369 | +18.80% |
| Timed qstall | 39325 | 40317 | +2.52% |
| Timed RAW | 31744 | 32109 | +1.15% |
| Timed branch rollback | 1642 | 2036 | +24.00% |

判断：

* RV64 IPC 比 RV32 略高，说明单条指令平均执行效率没有变差。
* RV64 timed 区间多发射了约 4.85 万条有效指令，几乎可以解释 5.27 万 tick 的主要差距。
* timed RAW 只增加 365 cycles，qstall 只增加 992 cycles，不能解释 13% 以上跑分损失。
* 分支 rollback 增加 394 次，是次要问题，需要优化，但不是主因。

## 3. 裸机性能数据

### 3.1 RV32 裸机结果

```text
CoreMark Size    : 666
Total ticks      : 340563
Iterations/Sec   : 293.703007
Compiler flags   : -O2 -fno-common -funroll-loops -finline-functions --param max-inline-insns-auto=20 -falign-functions=4 -falign-jumps=4 -falign-loops=4
PERF_METRIC: CYCLES=401220 INSTS=320124 IPC=0.7979
TIMED_REGION_METRIC: cycles=340563 issue_cur=257887 issue_wait=18521 capture=18521 qstall=39325 raw=31744 waw=0 barrier=243 bywait=7338 wait_not_ready=7663
TIMED_QSTALL_METRIC: raw=14013 waw=0 barrier=243 bywait=7338 nonqueue=34937 waitfull=549
TIMED_LOAD_RAW: q_alu=0 q_mem=42 q_bjp=13806 cap_alu=1134 cap_mem=8116 lsu_byp_alu=3352 lsu_byp_bjp=17123 lsu_byp_store=44
TIMED_LSU_DETAIL: block_store=0 same_word=0 diff_word=0 lat1=54866 lat2=0 lat3=0 lat4=0 lat5p=0
TIMED_BRANCH_METRIC: total=55151 cond=48855 pred=25354 rollback=1642
```

### 3.2 RV64 裸机结果

```text
CoreMark Size    : 666
Total ticks      : 393307
Iterations/Sec   : 254.313151
Compiler flags   : -O2 -fno-common -funroll-loops -finline-functions --param max-inline-insns-auto=20 -falign-functions=4 -falign-jumps=4 -falign-loops=4
PERF_METRIC: CYCLES=461382 INSTS=372160 IPC=0.8066
TIMED_REGION_METRIC: cycles=393307 issue_cur=306369 issue_wait=19710 capture=19710 qstall=40317 raw=32109 waw=0 barrier=222 bywait=7986 wait_not_ready=8313
TIMED_QSTALL_METRIC: raw=14020 waw=0 barrier=222 bywait=7986 nonqueue=36399 waitfull=549
TIMED_LOAD_RAW: q_alu=0 q_mem=42 q_bjp=13806 cap_alu=916 cap_mem=8116 lsu_byp_alu=4108 lsu_byp_bjp=17136 lsu_byp_store=44
TIMED_LSU_DETAIL: block_store=0 same_word=0 diff_word=0 lat1=54845 lat2=0 lat3=0 lat4=0 lat5p=0
TIMED_BRANCH_METRIC: total=56017 cond=49395 pred=26335 rollback=2036
```

## 4. 硬件侧瓶颈拆解

### 4.1 LSU 和 load RAW 不是 RV64 独有主因

RV32 与 RV64 的 timed load RAW 统计几乎相同：

| 项目 | RV32 | RV64 |
|---|---:|---:|
| q_mem | 42 | 42 |
| q_bjp | 13806 | 13806 |
| cap_mem | 8116 | 8116 |
| lsu_byp_bjp | 17123 | 17136 |
| timed LSU lat1 | 54866 | 54845 |

这说明：

* 当前共同热点仍然是 load-dependent branch，即 LSU 数据和 BJP 判断之间的相关路径/等待。
* 但该热点在 RV32/RV64 中几乎一样，不能解释 RV64 相比 RV32 额外损失的 5 万多个 tick。
* 继续优化 LSU->BJP 相关路径对两个模式都有价值，但不是“RV64 为什么更慢”的根因。

### 4.2 RAW / qstall 增量太小，不足以解释分数差

timed 区间：

| 项目 | RV32 | RV64 | 差异 |
|---|---:|---:|---:|
| qstall | 39325 | 40317 | +992 |
| raw | 31744 | 32109 | +365 |
| bywait | 7338 | 7986 | +648 |
| wait_not_ready | 7663 | 8313 | +650 |

这些增加量只有几百到一千级，而总 tick 增量是 52744。也就是说，即使把 RV64 多出来的所有 stall 全部优化掉，仍然无法恢复到 RV32 分数。

### 4.3 分支预测退回是次要问题

RV64 timed branch rollback 从 1642 增加到 2036，增加约 24%。这是明确的优化方向，但绝对数量只有 +394，远小于总损失。

可能原因：

* RV64 编译后代码布局不同。
* RV64 热循环包含更多 index extension 指令，改变分支间隔和 BPU 历史行为。
* 部分 hot loop 中 forward/backward 分支 profile 发生轻微偏移。

后续可以继续用 TB-only PC histogram 统计 rollback PC，定位是否集中在 `matrix_test` 或 list/state 热点函数。

## 5. 软件/ABI/codegen 证据

### 5.1 RV64 静态代码更小，但动态执行更多

构建产物对比：

| 项目 | RV32 | RV64 |
|---|---:|---:|
| ELF text | 32280 | 27800 |
| ELF data | 3544 | 3784 |
| ELF bss | 34808 | 34824 |
| ELF total | 70632 | 66408 |
| static instruction count | 8070 | 6950 |
| program dynamic instructions | 320124 | 372160 |

这组数据很关键：

* RV64 静态代码更小，不是 I-cache/ITCM footprint 变差。
* RV64 动态指令更多，说明热路径代码生成形态更差。
* 问题集中在 hot loop 每轮迭代多执行了指令，而不是程序体积。

### 5.2 RV64 生成大量 word/extend 指令

静态反汇编指令频次：

| 指令 | RV32 | RV64 |
|---|---:|---:|
| addi | 993 | 442 |
| lw | 613 | 94 |
| sw | 417 | 0 |
| ld | 0 | 354 |
| sd | 0 | 260 |
| addiw | 0 | 383 |
| addw | 0 | 174 |
| slliw | 0 | 120 |
| srliw | 0 | 93 |

RV64 使用 LP64 ABI，指针和 `size_t` 是 64 bit，但 CoreMark 数据类型大量保持 16/32 bit：

```text
CORE_TICKS uint64_t
ee_u32     uint32_t
ee_s32     int32_t
MATDAT     ee_s16
MATRES     ee_s32
```

因此 RV64 热循环经常需要在 32-bit CoreMark 语义和 64-bit 地址/寄存器语义之间转换，产生 `addiw/addw/slliw/srliw` 以及显式扩展。

### 5.3 `matrix_test` 热循环样例

RV32 的矩阵循环更偏向指针递增：

```asm
lhu   t3,0(a5)
addi  a5,a5,2
add   t4,s1,t3
sh    t4,-2(a5)
```

RV64 的同类循环反复把 32-bit index 扩展成 64-bit byte offset：

```asm
slli  a5,a1,0x20
srli  s6,a5,0x1f
add   s7,s1,s6
lhu   t3,0(s7)
addiw a5,a1,1
addw  t4,t3,s3
sh    t4,0(s7)
```

这类模式在 unroll 后重复出现。单个元素访问相比 RV32 多了 shift/extend/address formation 指令，直接推高 timed `issue_cur`。

初步判断：

* CoreMark 的矩阵部分使用 `ee_u32 N/i/j/k` 和 `MATDAT/MATRES` 的 16/32-bit 数据。
* RV64 编译器需要保持 32-bit 算术溢出语义，同时又要生成 64-bit 地址。
* 当前 GCC 在 RV64 下没有把这类循环稳定优化成 RV32 那样的 pointer bump 形态。

## 6. 为什么 RV64 总线宽度没有带来 CoreMark 优势

“RV64 天然应该更快”只在 workload 能利用更宽数据路径时成立。当前裸机 CoreMark 的主要数据结构并不是 64-bit 批量处理：

* `MATDAT` 是 16 bit。
* `MATRES` 是 32 bit。
* list/state 大量使用 8/16/32-bit 字段。
* CoreMark 标准逻辑本身以 32-bit 算术为主。

同时，LSU 统计显示 RV32/RV64 内存请求和延迟非常接近：

| 项目 | RV32 | RV64 |
|---|---:|---:|
| LSU ar | 61493 | 61349 |
| LSU aw | 18161 | 17992 |
| read_req | 61656 | 61508 |
| lat1 | 60506 | 60362 |
| timed lat1 | 54866 | 54845 |

因此当前 RV64 没有把总线宽度转化为更少内存事务，反而因为 LP64 ABI 和 32-bit CoreMark 语义付出了更多指令开销。

## 7. RT-Thread Nano 当前样本不可比

本次尝试运行：

```sh
make rt_thread_nano XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
```

仿真启动后进入 shell：

```text
RT-Thread Operating System
msh >
```

默认 `main.c` 只有在定义 `RT_NANO_AUTORUN_COREMARK` 时才自动运行 CoreMark：

```c
#ifdef RT_NANO_AUTORUN_COREMARK
    extern int core_mark(int argc, char *argv[]);
    core_mark(0, (char **)0);
#endif
```

所以当前 RTTnano 样本不能与裸机结果直接比较。后续需要使用可重复的自动运行方式：

```sh
make rt_thread_nano XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0 EXTRA_CFLAGS=-DRT_NANO_AUTORUN_COREMARK
make rt_thread_nano XLEN=64 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0 EXTRA_CFLAGS=-DRT_NANO_AUTORUN_COREMARK
```

或者由 testbench 注入 `core_mark` 命令。两种方式都必须保持 RV32/RV64 参数一致。

## 8. 当前根因排序

### 8.1 一级主因：RV64 动态指令数膨胀

证据：

* RV64 program instructions 比 RV32 多 52036。
* RV64 timed `issue_cur` 比 RV32 多 48482。
* RV64 IPC 没有下降，反而略高。
* 反汇编显示 RV64 hot loop 反复执行 32-bit word op 和 32->64 address extension。

这是当前分数差的主要来源。

### 8.2 二级问题：RV64 分支 rollback 略高

证据：

* timed rollback 从 1642 增加到 2036。
* 影响量级不足以解释主差距，但会进一步放大 RV64 热循环变长后的开销。

建议后续定位 rollback PC 和 BPU 命中情况，确认是否需要 RV64 下 decode/branch classify 的宏保护修复。

### 8.3 共同瓶颈：load-dependent BJP

证据：

* RV32/RV64 timed `q_bjp=13806` 完全相同。
* `lsu_byp_bjp` 基本相同。

这是 RV32/RV64 共同瓶颈，不是 RV64 独有退化。优化它可以提升共同基线，但不能解释 RV64 为什么比 RV32 差。

## 9. 后续验证和修复策略

### 9.1 先补动态 PC/函数级 profile

目标：证明多出来的 RV64 指令集中在哪些函数和 PC。

实现原则：

* 只在 testbench 中做 probe。
* 不向 RTL 添加综合计数器。
* 按 commit PC 统计 retired instruction histogram。
* 将 PC 通过 `addr2line` / `objdump` 映射到函数，例如 `matrix_test`、`core_bench_matrix`、`core_bench_list`。

预期结果：

* RV64 extra issue 大概率集中在 `matrix_test` 或矩阵相关函数。
* 如果不是，则继续检查 list/state 或 BSP/time/printf。

### 9.2 检查 RV64 编译器代码生成，而不是修改 CoreMark 源码

允许做的是对比和诊断：

* 比较 RV32/RV64 `core_matrix.o` 反汇编。
* 比较 `matrix_test`、`matrix_mul_*`、`core_bench_list` 的动态 retired PC。
* 试验编译参数只能作为诊断，不作为最终 CoreMark hack。

不应做的是：

* 改 CoreMark 数据类型。
* 为 RV64 单独改 benchmark 计算逻辑。
* 开启 RV64 专用 B 扩展后拿来和 RV32 baseline 比较。

### 9.3 RTL 侧只做有证据的 RV64 修复

后续 RTL 检查重点：

* RV64 `addw/addiw/slliw/srliw` 是否在旁路分类中等价于 ALU fast result。
* RV64 word op 是否错误进入较慢或不可连续发射路径。
* RV64 branch compare 操作数的 bypass 信息是否与 RV32 一致。
* RV64 decode 中 JAL/JALR/branch 分类是否与 RV32 完全一致。
* RV64 MULW/DIVW/REMW 相关 hazard 是否存在额外 wait。

当前统计没有显示硬件冒险是主因，但这些点如果出错，会使 RV64 在 codegen 已经不利的情况下进一步掉分。

### 9.4 优化共同瓶颈时不要破坏 RV32 基线

load-dependent BJP 仍然是共同大头：

```text
TIMED_LOAD_RAW q_bjp = 13806
```

如果后续优化 LSU bypass/BJP 等路径，需要遵守：

* RV32 基线性能不能下降。
* RV64 专用逻辑必须用宏定义包裹。
* 不引入影响 Vivado 时序的长组合路径。
* 不向 RTL 添加 probe。

## 10. 当前阶段结论

在关闭所有扩展、同源 CoreMark、同类 flags 下，RV64 跑分低于 RV32 的主要原因是动态指令数增加，而不是当前 RTL 的 IPC、LSU latency、RAW stall 或 bypass 机制明显退化。

因此下一步不应该优先大改 LSU/旁路来“修 RV64”，而应该先用 TB-only retired-PC profile 确认 RV64 extra instructions 的函数分布；若集中在 `matrix_test`，则说明 RV64 劣势主要来自 LP64 ABI 下 32-bit CoreMark 热循环代码生成。如果 profile 发现 RV64 word-op 或 branch-op 因硬件分类错误产生额外等待，再做宏保护的 RTL 修复。

当前最可靠的性能判断是：

```text
RV32: 293.703007 CoreMark, IPC 0.7979
RV64: 254.313151 CoreMark, IPC 0.8066
主差距: RV64 timed issue_cur +48482，program instructions +52036
```

## 11. `core_matrix.c` 指针化 hack 验证

### 11.1 实验目的

本实验故意修改 CoreMark 矩阵源码，目标是验证第 5 节的判断：RV64 裸机 CoreMark
低分主要来自 `ee_u32` 下标在 LP64 ABI 下生成大量 32->64 地址扩展指令，而不是硬件
流水线 IPC 或 LSU 延迟独有退化。

这不是正式 benchmark 优化路线，原因是它改变了 CoreMark 源码写法。它只用于定位问题：

* 如果 RV64 大幅提升，说明前述 `slli/srli/addiw/addw` 地址形成开销确实是主要损失。
* 如果 RV64 仍明显低于 RV32，才需要继续优先怀疑 RV64 硬件旁路、BPU 分类或 word-op 执行路径。

### 11.2 修改内容

修改两份源码，保持裸机和 RT-Thread Nano 组件口径一致：

```text
deps/software-level/test/coremark/core_matrix.c
deps/software-level/rt-thread-nano/components/CoreMark/core_matrix.c
```

核心写法：

* 只修改 timed 区间反复执行的矩阵函数，保留 `core_init_matrix` 初始化路径原始写法。
* 将热循环内部的 `i*N+j`、`i*N+k`、`k*N+j` 下标地址形成改成显式行/列指针。
* 将矩阵维度和循环变量转换为 `ee_ptr_int`，让 RV64 使用 pointer-width induction。
* `matrix_sum`、`matrix_mul_const`、`matrix_add_const` 使用 `crow/arow` 加 `cp/ap` 线性推进。
* `matrix_mul_vect` 使用 `arow` 与 `B` 指针同步推进，避免每个元素重复计算 `i*N+j`。
* `matrix_mul_matrix` 和 `matrix_mul_matrix_bitextract` 使用 `ap++` 遍历 A 行，使用 `bp += n` 遍历 B 列。

曾经试过只修改 `matrix_mul_matrix` / `matrix_mul_matrix_bitextract` 两个 O(N^3) 函数，RV64
只能从 254.313151 提升到 278.024911。说明 RV64 的瓶颈还分布在 `matrix_sum`、
`matrix_add_const`、`matrix_mul_const` 和 `matrix_mul_vect` 这些 O(N^2) 但高频调用的路径里。

典型变化：

```c
/* old */
C[i*N+j] += (MATRES)A[i*N+k] * (MATRES)B[k*N+j];

/* hack */
acc += (MATRES)(*ap++) * (MATRES)(*bp);
bp += n;
```

### 11.3 测试命令

关闭所有可选扩展，使用同一套 flags：

```sh
make coremark XLEN=64 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
make coremark XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
```

输出中的 `Errors detected` 来自 `ITERATIONS=1` 导致运行时间不足 10 秒；CRC 校验值正确：

```text
seedcrc      : 0xe9f5
crclist      : 0xe714
crcmatrix    : 0x1fd7
crcstate     : 0x8e3a
crcfinal     : 0xe714
```

### 11.4 RV64 hack 结果

```text
CoreMark Size    : 666
Total ticks      : 338074
Iterations/Sec   : 295.928030
PERF_METRIC: CYCLES=405800 INSTS=318507 IPC=0.7849
TIMED_REGION_METRIC: cycles=338074 issue_cur=253599 issue_wait=19028 capture=19028 qstall=39582 raw=32031 waw=0 barrier=214 bywait=7338 wait_not_ready=7663
TIMED_QSTALL_METRIC: raw=13976 waw=0 barrier=214 bywait=7338 nonqueue=34618 waitfull=549
TIMED_LOAD_RAW: q_alu=0 q_mem=42 q_bjp=13806 cap_alu=846 cap_mem=8116 lsu_byp_alu=3244 lsu_byp_bjp=17136 lsu_byp_store=44
TIMED_LSU_DETAIL: block_store=0 same_word=0 diff_word=0 lat1=54733 lat2=0 lat3=0 lat4=0 lat5p=0
TIMED_BRANCH_METRIC: total=54141 cond=48455 pred=26049 rollback=1743
```

相比无 hack RV64：

| 项目 | 无 hack RV64 | 指针化 hack RV64 | 差异 |
|---|---:|---:|---:|
| CoreMark | 254.313151 | 295.928030 | +16.36% |
| Total ticks | 393307 | 338074 | -55233 |
| Program cycles | 461382 | 405800 | -55582 |
| Program instructions | 372160 | 318507 | -53653 |
| Program IPC | 0.8066 | 0.7849 | -0.0217 |
| Timed issue_cur | 306369 | 253599 | -52770 |
| Timed qstall | 40317 | 39582 | -735 |
| Timed RAW | 32109 | 32031 | -78 |
| Timed branch rollback | 2036 | 1743 | -293 |

关键判断：

* RV64 分数从 254.313151 提升到 295.928030，基本抹平了原先与 RV32 的巨大差距。
* program instructions 下降 53653，和无 hack 时 RV64 比 RV32 多出的 52036 条动态指令高度吻合。
* timed `issue_cur` 下降 52770，而 qstall/RAW 只小幅变化，说明收益主要来自少发射指令，不是少 stall。
* IPC 反而略降，进一步说明 RV64 变快不是流水线单指令效率提升，而是动态指令数减少。

### 11.5 RV32 同源 hack 对照

```text
CoreMark Size    : 666
Total ticks      : 336987
Iterations/Sec   : 296.827507
PERF_METRIC: CYCLES=397928 INSTS=316550 IPC=0.7955
TIMED_REGION_METRIC: cycles=336987 issue_cur=254143 issue_wait=18449 capture=18449 qstall=39209 raw=31636 waw=0 barrier=242 bywait=7338 wait_not_ready=7669
TIMED_QSTALL_METRIC: raw=13977 waw=0 barrier=242 bywait=7338 nonqueue=34683 waitfull=549
TIMED_LOAD_RAW: q_alu=0 q_mem=42 q_bjp=13806 cap_alu=1098 cap_mem=8116 lsu_byp_alu=3316 lsu_byp_bjp=17123 lsu_byp_store=44
TIMED_LSU_DETAIL: block_store=0 same_word=0 diff_word=0 lat1=54826 lat2=0 lat3=0 lat4=0 lat5p=0
TIMED_BRANCH_METRIC: total=54099 cond=48419 pred=25837 rollback=1649
```

相比无 hack RV32：

| 项目 | 无 hack RV32 | 指针化 hack RV32 | 差异 |
|---|---:|---:|---:|
| CoreMark | 293.703007 | 296.827507 | +1.06% |
| Total ticks | 340563 | 336987 | -3576 |
| Program cycles | 401220 | 397928 | -3292 |
| Program instructions | 320124 | 316550 | -3574 |
| Timed issue_cur | 257887 | 254143 | -3744 |

RV32 也有小幅收益，说明 pointer bump 写法本身更容易被当前编译器优化。但 RV32 原本没有
LP64 下标扩展开销，所以收益只有约 1%。

### 11.6 结论

`core_matrix.c` 指针化 hack 强力支持前述根因排序：

* RV64 低分的主因是 CoreMark 矩阵热循环在 LP64 ABI 下的 32-bit 下标到 64-bit 地址形成开销。
* 硬件 RAW、LSU latency、load-dependent BJP 仍是共同瓶颈，但不是 RV64 相对 RV32 低 13% 的主因。
* hack 后 RV64 为 295.928030，RV32 为 296.827507，两者基本持平；RV64 没有显著反超，说明该 workload 仍以 16/32-bit 数据和 32-bit 算术为主，64-bit 总线宽度没有明显减少 timed 内存事务。
* 这类源码改写可作为诊断证据，不应作为正式 CoreMark 对外成绩。后续若要让不改源码的 RV64 追平/反超，需要从编译器 codegen、ABI 策略或硬件对 RV64 word/address-extension 指令的执行效率入手。
