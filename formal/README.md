# Alkaid 核心 RTL 形式验证说明

本目录是 Alkaid 核心关键模块的 SymbiYosys 形式验证环境。验证目标是用可重复执行的 `prove` 与 `cover` 任务检查局部模块逻辑错误、接口阻塞条件、关键状态可达性和回归风险。

当前已覆盖 23 个关键模块/单元，包含寄存器堆、旁路网络、ALU/BRU/MUL/DIV、HDU、AGU、LSU 浅层主路径、CSR、取指、压缩指令流、译码、调度、全局控制、指令保留 FIFO、写回 FIFO、WBU、RVC 解压、IFU AXI master、CLINT 软件/定时器中断寄存器和静态分支预测单元。全量 `make -C formal prove` 与 `make -C formal cover` 均已通过。

## 运行命令

前提：环境中需要可执行 `sby`、`yosys`、`yosys-smtbmc` 和 Yices。

```sh
# 全量安全性质证明
make -C formal prove

# 全量可达性覆盖
make -C formal cover

# 单模块 prove + cover
make -C formal gpr
make -C formal exu_bypass_bank
make -C formal mul

# 单独运行某个任务
make -C formal idu_decode_prove
make -C formal ifu_axi_master_cover

# 清理 SymbiYosys 输出目录
make -C formal clean
```

每个目标由 `<target>.sby` 定义 `prove` 和 `cover` 两个任务。成功时对应输出目录会生成 `PASS`；cover 任务还会生成可查看的见证波形。输出目录已由 `.gitignore` 忽略。

注意：不要把同一批目标的 `prove` 和 `cover` 对同一个工作目录并行启动。SymbiYosys 会删除并重建 `<target>_prove` / `<target>_cover` 目录，外部并行调度可能触发状态数据库竞争。建议按上面的全量命令顺序执行。

## 覆盖矩阵

| 目标 | DUT | prove 模式/深度 | 已验证重点 |
| --- | --- | --- | --- |
| `gpr` | `core/gpr.sv` | k-induction / 8 | x0 恒零、同周期读写旁路、复位期不伪前递、影子寄存器一致性 |
| `exu_bypass_bank` | `core/exu_bypass_bank.sv` | k-induction / 8 | ALU 双 bank、LSU/MUL 前递源、legacy/associative 两种选择实现一致 |
| `exu_alu` | `core/exu_alu.sv` | BMC / 1 | RV32 基础 ALU 运算、比较输出、旁路操作数、写回/暂停协议 |
| `exu_bru` | `core/exu_bru.sv` | k-induction / 1 | 条件分支、JAL/JALR、目标对齐、异常抑制、预测更新接口 |
| `hdu` | `core/hdu.sv` | BMC / 8 | RAW/WAW/结构/屏障冒险，总阻塞组合逻辑，旁路解除依赖 |
| `agu` | `core/agu.sv` | BMC / 1 | RV32 load/store 类型、写掩码、非对齐 load/store 判定 |
| `exu_csr_unit` | `core/exu_csr_unit.sv` | BMC / 1 | CSRRW/CSRRS/CSRRC 写数据、CSR/寄存器写回有效、CSR stall |
| `ifu_ifetch` | `core/ifu_ifetch.sv` | BMC / 5 | PC 复位、快速重定向、跳转、stall/ARREADY 保持、取指地址对齐 |
| `dispatch_logic` | `core/dispatch_logic.sv` | BMC / 1 | decode 信息到 ALU/BRU/MEM/MULDIV/CSR/SYS 控制信号的组合映射 |
| `rvc_decompressor` | `core/rvc_decompressor.sv` | BMC / 1 | C 扩展关键指令解压、非法/保留编码、RV32/RV64 差异路径 |
| `mul` | `core/mul.sv` | BMC / 5 | MUL/MULH/MULHU 接受-完成时序、停顿保持、元数据透传、零/一等边界语义 |
| `div` | `core/div.sv` | BMC / 38 | 除零短路径、DIVU-by-1 长路径、busy/valid 互斥、停顿保持、元数据透传 |
| `reg_wb_fifo` | `utils/reg_wb_fifo.sv` | BMC / 6 | 深度 1/2 FIFO 的 empty/full/count、出队数据与提交 ID 顺序 |
| `wbu` | `core/wbu.sv` | BMC / 6 | LSU/CSR/MUL/ALU 写回路径、FIFO 背压、CSR 透传、输出保持 |
| `csr` | `core/csr.sv` | BMC / 4 | CSR 读写旁路、EX/CLINT 优先级、mstatus/mtvec/mepc/mie mirror |
| `idu_decode` | `core/idu_decode.sv` | BMC / 1 | RV32 关键编码译码、寄存器读写使能、立即数、非法 RV64-only 指令 |
| `ifu_axi_master` | `core/ifu_axi_master.sv` | BMC / 5 | AR 通道请求、redirect 优先级、stall 条件、读响应错误粘滞 |
| `sbpu` | `core/sbpu.sv` | BMC / 1 | 静态预测接口、valid/stall 抑制、JAL 预测 taken 与目标地址 |
| `ctrl` | `core/ctrl.sv` | BMC / 1 | jump 被 EX stall 抑制、CLINT flush 合并、IF/ID/dispatch stall 位映射 |
| `inst_reserve_stack` | `core/inst_reserve_stack.sv` | BMC / 8 | 深度 2 指令保留 FIFO 顺序、push/pop/flush/full、压缩长度与增强 BPU 元数据 |
| `ifu_c_stream` | `core/ifu_c_stream.sv` | BMC / 8 | 16/32 位指令流拆分、上半字缓存、stall/flush、跨 fetch word 拼接 |
| `clint_swi` | `core/clint_swi.sv` | BMC / 8 | AXI-Lite 读写响应、B/R valid 保持、MSIP 到 soft_irq 镜像、timer_irq 可达 |
| `exu_lsu` | `core/exu_lsu.sv` | BMC / 6 | RV32 非原子/非 split/无 hot-cache 环境下 AXI 常量、ready、普通 load/store/响应可达 |

## 形式验证流程

每个验证目标由三层组成：

1. DUT：实际 RTL 模块。
2. `*_formal.sv`：形式 harness，负责声明任意输入、实例化 DUT、构建参考模型、写入 `assert` 和 `cover`。
3. `*.sby`：SymbiYosys 配置，定义 `prove` / `cover` 模式、深度、文件列表和求解器。

执行链路如下：

```text
make -C formal prove / cover
        |
        v
    <target>.sby
        |
        +-- 读取 harness、DUT、公共头文件
        +-- Yosys 展开顶层形式环境
        +-- smtbmc + Yices 搜索状态空间
        |
        v
  prove 检查所有 assert，cover 搜索所有 cover
        |
        v
  <target>_prove/PASS 或 <target>_cover/PASS
```

具体逻辑：

- 输入建模：harness 使用 `(* anyseq *)` 声明外部输入，让求解器枚举位宽范围内的所有可能取值；只在必要协议位置添加 `assume`，避免用过强约束掩盖错误。
- 参考模型：组合模块在 harness 中直接计算期望输出；有状态模块使用影子寄存器、影子 FIFO 或历史跟踪变量表达期望状态。
- 安全性质：`assert` 描述任何可达状态都必须满足的不变量，例如写回数据保持、阻塞信号等价关系、CSR 读写优先级、FIFO 顺序。
- 覆盖性质：`cover` 描述关键路径必须可达，例如同地址 GPR 写通、两个 ALU bank 前递、CSR 写回、长除法完成、AXI 取指握手。
- 回归判定：`prove` 和 `cover` 都通过才认为该目标完成；前者证明没有反例，后者确认关键路径不是不可达的空性质。

## 关键性质说明

### 寄存器堆与旁路网络

`gpr` 证明 x0 恒零、同地址有效写入可以同周期读通、复位期和无效写入不会把 `wdata_i` 错误前递到读端。`exu_bypass_bank` 维护影子 ALU/LSU/MUL bank，证明两个操作数端口在所有选择编码下都返回对应来源的数据，并同时覆盖 legacy 与 associative mux 实现。

### 执行单元

`exu_alu` 用独立参考模型覆盖 ADD/SUB/XOR/OR/AND/SLL/SRL/SRA/SLT/SLTU/LUI/AUIPC/JUMP 等 RV32 基础操作，并单独检查有符号/无符号比较输出。`exu_bru` 检查条件分支、JAL/JALR 目标、低位对齐、异常/未对齐抑制以及分支预测更新信号。

`mul` 和 `div` 是多周期单元，重点验证接口时序、停顿保持、busy/valid 关系和关键边界语义。乘法没有把任意 32x32 乘积完全展开为全域等价性质，因为该性质对当前求解器代价过高；当前 harness 选择了更稳定的时序/元数据不变量和零、一、高位操作等边界语义作为回归保护。除法覆盖除零短路径和 DIVU-by-1 长路径，搜索深度 38 能到达迭代完成点。

### 冒险、调度、访存地址与写回

`hdu` 证明总阻塞信号严格由 RAW、WAW、结构、屏障四类冒险组成，并证明 AGU/旁路来源能够解除对应 RAW 依赖。`dispatch_logic` 证明 decode 信息到执行控制信号的组合映射。`ctrl` 证明 jump/flush/stall 位的全局控制组合关系。`agu` 检查 RV32 load/store 类型、store byte mask 和非对齐访问判定。`exu_lsu` 在非原子、非 misaligned split、无 hot-cache 的 always-ready AXI 环境中覆盖普通 load/store 发起、读响应写回有效、AXI PROT 常量、B/R ready 常开以及 hot-cache 禁用输出。`reg_wb_fifo` 与 `wbu` 覆盖写回 FIFO 顺序、满/空状态、背压、LSU/CSR/MUL/ALU 写回选择和 CSR 透传。

### CSR、译码、取指和预测

`csr` 证明 EX 与 CLINT 端口读写旁路、优先级和 mirror CSR 更新。`exu_csr_unit` 证明 CSR 指令执行侧的写数据生成和写回协议。`clint_swi` 覆盖 CLINT AXI-Lite 读写握手、MSIP 软件中断镜像和 timer_irq 可达性。`idu_decode` 使用固定 RV32 指令编码检查 ALU、BRU、LOAD/STORE、MUL/DIV、CSR 和非法 RV64-only 指令译码。`ifu_ifetch` 与 `ifu_axi_master` 分别检查 PC 更新和 AXI 取指请求/响应协议。`ifu_c_stream` 检查压缩指令流拆分、上半字缓存、stall/flush 和跨 fetch word 拼接。`inst_reserve_stack` 检查 IF/ID 之间指令保留 FIFO 的顺序、flush/full 和预测元数据保持。`rvc_decompressor` 覆盖关键 C 扩展解压路径。`sbpu` 检查当前静态预测单元的接口安全性质。

## 已发现并修复的问题

形式验证发现并固定了两处真实 RTL 问题：

1. `gpr.sv` 同地址读写旁路原先只判断 `we_i`，复位有效时仍可能把写数据前递到读端。现在改为使用包含 `rst_n`、写使能编码和非 x0 地址条件的 `write_en`。
2. `exu_alu.sv` 在 RV32 配置下曾复用算术结果链生成比较输出；当当前操作不是比较类指令时，比较输出可能被加法结果污染。现在改为独立减法比较链，保证比较输出始终只由有效操作数决定。

这两处性质已保留在 formal 回归中，后续修改若重新引入问题会导致 `make -C formal prove` 失败。

另外，为了让 `inst_reserve_stack.sv` 能被 Yosys/SymbiYosys 稳定解析，将 packed struct 的 `$bits(type)` 和显式 cast 改成等价的显式位宽与 packed 赋值。这是工具兼容性修正，不改变 FIFO 打包字段和运行时行为。

## 关于“无死锁”的验证边界

当前结论是模块级安全性质与有界握手/阻塞性质通过，不是整核无界 liveness 定理。

已覆盖的死锁相关风险包括：

- HDU 不会在没有 RAW/WAW/结构/屏障冒险时凭空产生总阻塞。
- FIFO/WBU 在背压场景下保持数据和元数据，不会错误丢失或乱序出队。
- IFU PC、压缩指令流和 AXI master 在 stall、flush、redirect、AR/R 通道条件下满足局部协议。
- MUL/DIV 在被接受请求后能在建模深度内到达关键完成路径，并在下游未 ready 时保持输出。
- `ctrl` 不会把 EX stall 下的 jump 直接放行，CLINT flush 能进入全局 flush 位。
- `clint_swi` 的 AXI 响应 valid 在对端未 ready 时保持，MSIP 与 soft_irq 镜像一致。
- `exu_lsu` 的普通访存主路径在简化 always-ready AXI 环境下可达，且响应时产生写回有效。

未宣称的范围包括：

- 整个 `core_top` 在任意外部内存、AXI、CLINT、中断和 LSU 响应条件下的无界最终响应。
- LSU/cache/外设互连的完整端到端活性；当前 `exu_lsu` 目标是浅层主路径检查，不证明 LSU 内部所有 FIFO、misaligned split、原子操作、hot-cache 和连续请求队列的数据全等价。
- CLINT 64 位 `mtime/mtimecmp` 的完整全域等价；当前 `clint_swi` 保留轻量 AXI/MSIP/timer 可达性质，避免 64 位计数比较把全量回归拖慢。
- 动态/增强 BPU 学习状态的无界正确性；当前 `sbpu` 目标仅覆盖静态预测接口安全性质。

如果后续要证明整机无死锁，需要在顶层连接 IFU、LSU、WBU、CSR、外部总线和中断源，并对外部环境添加公平性假设，例如“已发出的 AXI 请求最终得到响应”。没有这些环境假设，任意外部设备永久不响应会使全系统 liveness 性质不可证明。
