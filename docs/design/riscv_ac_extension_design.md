# RISC-V A/C Extension Design

本文档记录 Alkaid CPU 的 RISC-V C 压缩指令扩展和 A 原子指令扩展设计。目标是让扩展通过宏定义独立打开，关闭宏后不影响 RV32 基线的 RTL elaboration、综合面积、时序和 CoreMark 性能。

## 1. Design Goals

### 1.1 功能目标

- 支持 RV32/RV64 的 C extension，IFU 接收 16-bit/32-bit 混合指令流，并在进入 IDU 前统一解压为 32-bit base instruction。
- 支持 RV32/RV64 的 A extension，包括 LR/SC 和 AMO read-modify-write 指令。
- 增加 `rv32uc`、`rv64uc`、`rv32ua`、`rv64ua` riscv-tests，作为扩展功能回归。
- C/A 扩展关闭时，原 RV32I/M/Z* 基线功能、性能、面积和时序不漂移。

### 1.2 PPA 与工程约束

- 真实 FPGA 验收必须使用根目录 `make vivado_alioth_soc`，不能使用单独 core/soc 综合脚本代替。
- `ENABLE_C=0 ENABLE_A=0` 时:
  - CoreMark 应保持基线 `293.703007`。
  - full `alioth_soc` implementation 的 `u_core` 面积应保持约 4.5k LUT 量级。
  - post-route WNS 必须为正。
- C/A 扩展开启后:
  - 功能优先，时序必须通过。
  - 面积允许高于基线，因为扩展不属于默认 RV32 面积约束口径。
- 新增结构必须用宏定义或 generate 结构隔离。不能只依赖 `HAS_A ? signal : 0` 让综合器删除寄存器。

## 2. Build-Time Configuration

### 2.1 Make 参数

顶层构建参数:

```makefile
ENABLE_C=0/1
ENABLE_A=0/1
```

这些参数会传入仿真、riscv-tests 编译和 Vivado project flow。

当 `ENABLE_C=1` 时，构建系统额外传入:

```text
ALKAID_ENABLE_C=1
```

当 `ENABLE_A=1` 时，构建系统额外传入:

```text
ALKAID_ENABLE_A=1
```

`ENABLE_C/A` 主要用于 Make/软件编译层判断，`ALKAID_ENABLE_C/A` 用于 RTL 结构级宏隔离。这样可以清楚区分“配置值”和“是否实例化硬件”。

### 2.2 RTL 宏

`config.svh` 中定义:

```systemverilog
`ifdef ALKAID_ENABLE_C
`define HAS_C 1
`else
`define HAS_C 0
`endif

`ifdef ALKAID_ENABLE_A
`define HAS_A 1
`else
`define HAS_A 0
`endif

`define HAS_A_RV64 (`IS_RV64 && `HAS_A)
```

设计规则:

- C/A 关闭时，不应实例化新增寄存器、FIFO、FSM、大 mux 或新增 bus bit。
- A 扩展会改变 MEM decinfo bus 宽度，因此 `DECINFO_MEM_BUS_WIDTH` 使用 `ifdef ALKAID_ENABLE_A` 做结构级条件编译。
- C 扩展需要额外传递 `inst_len_2`，相关 pipeline storage 在关闭 C 时应常量为 0 或不综合。

## 3. C Extension Instruction Definition

C extension 指令长度由低两位判断:

| `inst[1:0]` | 指令长度 |
| --- | --- |
| `2'b11` | 32-bit instruction |
| 其他 | 16-bit compressed instruction |

硬件在 IFU 中将 16-bit compressed instruction 解压为等价 32-bit instruction。IDU、dispatch、EXU 不需要理解 C 原始编码，只处理解压后的普通 RV32/RV64 指令。

### 3.1 Quadrant 0: `op = 2'b00`

| `funct3` | RV32/RV64 指令 | 解压结果 | 备注 |
| --- | --- | --- | --- |
| `000` | `c.addi4spn` | `addi rd', x2, nzuimm` | `nzuimm=0` 为非法/保留，输出 `INST_NONE` |
| `010` | `c.lw` | `lw rd', offset(rs1')` | RV32/RV64 均支持 |
| `011` | `c.ld` | `ld rd', offset(rs1')` | 仅 RV64 |
| `110` | `c.sw` | `sw rs2', offset(rs1')` | RV32/RV64 均支持 |
| `111` | `c.sd` | `sd rs2', offset(rs1')` | 仅 RV64 |

当前没有实现浮点压缩指令，例如 `c.flw/c.fld/c.fsw/c.fsd`。

### 3.2 Quadrant 1: `op = 2'b01`

| `funct3` | RV32/RV64 指令 | 解压结果 | 备注 |
| --- | --- | --- | --- |
| `000` | `c.addi` / `c.nop` | `addi rd, rd, imm` | `rd=x0, imm=0` 解压为 NOP 形式 |
| `001` | `c.jal` / `c.addiw` | RV32: `jal x1, off`; RV64: `addiw rd, rd, imm` | 按 XLEN 区分 |
| `010` | `c.li` | `addi rd, x0, imm` |  |
| `011` | `c.addi16sp` / `c.lui` | `addi x2,x2,imm` 或 `lui rd,imm` | `rd=x2` 走 SP 特例 |
| `100` | ALU compact group | `srli/srai/andi/sub/xor/or/and/subw/addw` | `subw/addw` 仅 RV64 |
| `101` | `c.j` | `jal x0, off` |  |
| `110` | `c.beqz` | `beq rs1', x0, off` |  |
| `111` | `c.bnez` | `bne rs1', x0, off` |  |

### 3.3 Quadrant 2: `op = 2'b10`

| `funct3` | RV32/RV64 指令 | 解压结果 | 备注 |
| --- | --- | --- | --- |
| `000` | `c.slli` | `slli rd, rd, shamt` |  |
| `010` | `c.lwsp` | `lw rd, offset(x2)` | `rd=x0` 非法/保留 |
| `011` | `c.ldsp` | `ld rd, offset(x2)` | 仅 RV64，`rd=x0` 非法/保留 |
| `100` | JR/MV/EBREAK/JALR/ADD group | `jalr x0/x1, rs1, 0`、`add rd,x0,rs2`、`add rd,rd,rs2`、`ebreak` | 按 bit12、rd、rs2 区分 |
| `110` | `c.swsp` | `sw rs2, offset(x2)` |  |
| `111` | `c.sdsp` | `sd rs2, offset(x2)` | 仅 RV64 |

### 3.4 非法/保留指令处理

`rvc_decompressor.sv` 对未实现或保留编码输出 `INST_NONE`。后级 decode 会按普通非法/空指令路径处理。这样可以避免在 IFU 增加异常分类逻辑，也避免让压缩指令异常路径进入取指关键路径。

## 4. C Extension Hardware Implementation

### 4.1 总体路径

相关模块:

- `ifu_ifetch.sv`: 维护取指地址和取指请求。
- `ifu_c_stream.sv`: C extension stream buffer / aligner / decompressor wrapper。
- `rvc_decompressor.sv`: 16-bit compressed instruction 到 32-bit instruction 的组合解压。
- `ifu.sv`: 根据 `HAS_C` 选择是否实例化 C stream。
- `ifu_pipe.sv`、`idu_id_pipe.sv`、`dispatch_pipe.sv`: 传递 `inst_len_2`。
- `sbpu.sv`、`exu_bru.sv`: 使用 `inst_len_2` 修正 link PC 和 RAS push PC。

关闭 C 时，IFU 直接输出 32-bit fetch instruction，`inst_len_2` 恒为 0。

### 4.2 Stream Buffer 设计

`ifu_c_stream.sv` 使用一个 halfword hold register:

```systemverilog
reg        upper_valid;
reg [15:0] upper_half;
reg [31:0] upper_pc;
```

该结构把 32-bit fetch word 看作连续 halfword stream:

1. 如果当前 word 低 16-bit 是 C 指令:
   - 输出解压后的 32-bit instruction。
   - 保存高 16-bit 到 `upper_half`。
   - `upper_pc = fetch_addr + 2`。
2. 如果保存的 `upper_half` 是 C 指令:
   - 下拍直接输出解压结果。
   - 不需要新 fetch word。
   - 通过 `fetch_stall_o` 暂停取指侧，避免覆盖待消费 halfword。
3. 如果保存的 `upper_half` 是 32-bit 指令低半:
   - 等待下一条 fetch word。
   - 使用 `{fetch_low_half, upper_half}` 拼成跨 word 的完整 32-bit instruction。
4. 如果当前 word 低 16-bit 是 32-bit 指令低半:
   - 直接输出完整 32-bit fetch word。

核心判断:

```systemverilog
wire pending_is_32 = upper_half[1:0] == 2'b11;
wire fetch_low_is_32 = fetch_low_half[1:0] == 2'b11;
wire fetch_high_is_32 = fetch_high_half[1:0] == 2'b11;
```

### 4.3 Stall 与 Flush

C stream 的 stall/flush 规则:

- `flush_i` 清空 `upper_valid`，丢弃已缓存 halfword。
- downstream stall 时，`fetch_stall_o=1`，保持当前 stream 状态。
- 如果有 pending compressed halfword，IFU 暂停 fetch，优先输出缓存指令。
- 如果有 pending 32-bit 跨界指令，IFU 不暂停 fetch，因为需要下一 word 的低 16-bit 来拼接。

该策略避免在 IF/ID 后级增加复杂的 PC[1] 拼接 mux，也避免分支 flush 后使用错误 halfword。

### 4.4 PC 与 Link Address

C 扩展开启后，顺序 PC 可能增加 2 或 4。实现中不改变 IDU/EXU 的 32-bit 指令格式，而是额外传递:

```systemverilog
inst_len_2
```

语义:

- `inst_len_2=1`: 当前指令原始长度为 16-bit，link PC 使用 `pc + 2`。
- `inst_len_2=0`: 当前指令原始长度为 32-bit，link PC 使用 `pc + 4`。

使用点:

- `sbpu.sv`: RAS push PC 使用 `pc + (inst_len_2 ? 2 : 4)`。
- `exu_bru.sv`: JAL/JALR link result 使用真实指令长度。
- pipeline flush 后，`inst_len_2` 随对应指令一起被清除。

### 4.5 PC 对齐异常

关闭 C 时，指令地址需要保持 4-byte 对齐。开启 C 后，允许 halfword 对齐，因此只需要检查 bit0。`ifu_ifetch.sv` 中按 `HAS_C` 区分 misaligned 判断，避免 C 关闭时改变原 RV32 行为。

## 5. A Extension Instruction Definition

A extension 使用 opcode:

```text
opcode = 7'b0101111
```

格式:

```text
funct5 aq rl rs2 rs1 funct3 rd opcode
```

当前实现根据 `funct5`、`funct3`、`rs2` 识别原子指令。`aq/rl` bit 被接受，但在当前单核、串行 LSU 模型中不增加额外 fence 行为。

### 5.1 Width Encoding

| `funct3` | 宽度 | 支持范围 |
| --- | --- | --- |
| `010` | `.W` 32-bit word | RV32/RV64 |
| `011` | `.D` 64-bit doubleword | RV64 only |

RV64 下 `.W` 结果写回需要 sign-extend 到 XLEN。

### 5.2 Operation Encoding

| 指令 | `funct5` | 行为 |
| --- | --- | --- |
| `amoadd.w/d` | `00000` | memory = old + rs2, rd = old |
| `amoswap.w/d` | `00001` | memory = rs2, rd = old |
| `lr.w/d` | `00010` | rd = old, set reservation |
| `sc.w/d` | `00011` | reservation hit: memory = rs2, rd = 0; otherwise rd = 1 |
| `amoxor.w/d` | `00100` | memory = old ^ rs2, rd = old |
| `amoor.w/d` | `01000` | memory = old \| rs2, rd = old |
| `amoand.w/d` | `01100` | memory = old & rs2, rd = old |
| `amomin.w/d` | `10000` | signed min |
| `amomax.w/d` | `10100` | signed max |
| `amominu.w/d` | `11000` | unsigned min |
| `amomaxu.w/d` | `11100` | unsigned max |

LR decode 额外要求 `rs2 == x0`。

## 6. A Extension Hardware Implementation

### 6.1 Decode 与 Control Bus

`idu_decode.sv` 中新增 A decode:

- `inst_lr`
- `inst_sc`
- `inst_amoswap`
- `inst_amoadd`
- `inst_amoxor`
- `inst_amoand`
- `inst_amoor`
- `inst_amomin`
- `inst_amomax`
- `inst_amominu`
- `inst_amomaxu`
- `inst_amo_d`
- `inst_amo_w`

A 指令归类为 MEM group:

- LR 和 AMO RMW 有 read phase。
- SC 和 AMO RMW 有 store phase。
- AMO.W 复用 `LW/SW` 宽度控制。
- AMO.D 复用 `LD/SD` 宽度控制，仅 RV64 有效。

`DECINFO_MEM_BUS_WIDTH` 在 A 关闭时保持旧宽度。A 相关 bit 只在 `ALKAID_ENABLE_A` 下存在，避免默认 RV32 baseline 多出 unused bus/mux。

### 6.2 Dispatch/EXU 传递

相关模块:

- `dispatch_logic.sv`: 从 MEM decinfo 解出 atomic 控制。
- `dispatch_pipe.sv`: A 开启时保存 atomic control；A 关闭时输出常量 0。
- `dispatch.sv`、`core_top.sv`、`exu.sv`: 传递 atomic control 到 LSU。
- `exu_lsu.sv`: 实际执行 LR/SC/AMO。

### 6.3 LSU Atomic FSM

`exu_lsu.sv` 的 AMO FSM 只在 `ALKAID_ENABLE_A` 下综合:

```text
AMO_IDLE
AMO_AR
AMO_R
AMO_AW
AMO_B
AMO_DONE
```

状态行为:

- `AMO_IDLE`
  - 等待 atomic request。
  - 要求普通 LSU path 空闲: input FIFO、read FIFO、write FIFO 和 write response 都为空。
  - 接受请求时锁存 rd、commit_id、地址、rs2 数据、wmask 和 operation bits。
- `AMO_AR`
  - 发出读地址。
- `AMO_R`
  - 接收旧内存值。
  - LR: 写回旧值，设置 reservation。
  - AMO RMW: 计算 new value，准备写回 memory。
- `AMO_AW`
  - 发出写地址和写数据。
  - AW/W 通道分别用 `amo_aw_done`、`amo_w_done` 跟踪，允许 AXI 两个通道不同拍完成。
- `AMO_B`
  - 等待写响应。
- `AMO_DONE`
  - 输出寄存器写回，下一拍回到 idle。

SC 特例:

- SC 成功: 直接进入 write phase，写 rs2 到 memory，rd 写 0。
- SC 失败: 不发 AXI write，直接 DONE，rd 写 1。
- 每次 SC 都会清除 reservation。

### 6.4 Reservation 模型

当前实现是单核本地 reservation:

```systemverilog
reservation_valid
reservation_addr
```

规则:

- LR 读响应返回时设置 `reservation_valid=1`，记录 LR 地址。
- SC 在接受时比较 `reservation_valid && reservation_addr == mem_addr_i`。
- SC 后清除 reservation。
- AMO RMW 读响应后清除 reservation。
- idle 且 interrupt asserted 时清除 reservation。

该模型满足当前 single-core riscv-tests。若未来接入多核/cache coherence，需要增加外部 store snoop 或 bus invalidation 机制。

### 6.5 Data Alignment And Sign Extension

AMO 读数据从 AXI RDATA 中按地址低位右移:

- RV32: 根据 `addr[1:0]` 选择 byte offset。
- RV64: 根据 `addr[2:0]` 选择 byte offset。

`.W` 操作:

- old word 为 `amo_shifted_read_data[31:0]`。
- RV64 写回 old value 时 sign-extend 到 64-bit。
- new word 写回时在 RV64 中复制成 `{2{amo_new_w}}`，再用 wmask 选择正确 byte lane。

`.D` 操作:

- 仅 RV64。
- old/new 都是 64-bit。

### 6.6 Why Atomic Is Serialized

AMO 不是普通 load/store:

- 它必须保证 read-modify-write 不被普通 LSU 请求穿插。
- 它需要同一条指令同时产生 memory side effect 和 rd writeback。
- 它会占用 AXI read、write address、write data、write response 多个通道。

因此当前实现采用保守串行方案:

- atomic request 只有在普通 LSU 队列完全空闲时接受。
- AMO bus active 时，普通 load/store 的 AR/AW/W/R/B ready/valid 被屏蔽。
- `atomic_stall` 会保持流水线，直到 atomic 指令完成或进入可写回状态。

这样面积和时序较可控，功能也容易验证。性能不是 A extension 的当前优化目标。

## 7. Macro Isolation Details

### 7.1 C Extension Isolation

C extension 关闭时:

- `ifu_c_stream` 不实例化。
- `rvc_decompressor` 不参与 IFU data path。
- `inst_len_2` 在 pipeline 中恒为 0 或不综合额外寄存器。
- PC/link/RAS 回到固定 `pc + 4` 语义。

### 7.2 A Extension Isolation

A extension 关闭时:

- MEM decinfo bus 不包含 AMO bit。
- dispatch/EXU atomic control 输出常量 0。
- `exu_lsu` 的 AMO FSM、reservation registers、AMO data registers、AMO mux 和 RMW datapath 均不综合。
- AXI path 直接使用普通 load/store valid/ready 和 writeback mux。

这个隔离是必要的。早期如果只让 `atomic_req=0`，Vivado 会删除 AMO 寄存器并产生 unused sequential element warning；虽然功能上可能被优化掉，但会污染综合日志，也不符合“宏关闭不影响基线”的要求。

## 8. Test And Verification

### 8.1 ISA Tests

RV32 C/A:

```bash
make test_all TESTCASE=uc,ua XLEN=32 ENABLE_C=1 ENABLE_A=1 \
  ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
```

结果:

- `rv32uc-p-rvc`: PASS
- `rv32ua-p-amoadd_w`: PASS
- `rv32ua-p-amoand_w`: PASS
- `rv32ua-p-amomax_w`: PASS
- `rv32ua-p-amomaxu_w`: PASS
- `rv32ua-p-amomin_w`: PASS
- `rv32ua-p-amominu_w`: PASS
- `rv32ua-p-amoor_w`: PASS
- `rv32ua-p-amoswap_w`: PASS
- `rv32ua-p-amoxor_w`: PASS
- `rv32ua-p-lrsc`: PASS

RV64 C/A:

```bash
make test_all TESTCASE=uc,ua XLEN=64 ENABLE_C=1 ENABLE_A=1 \
  ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
```

结果:

- `rv64uc-p-rvc`: PASS
- `rv64ua-p-*_w`: PASS
- `rv64ua-p-*_d`: PASS
- `rv64ua-p-lrsc`: PASS

### 8.2 Baseline Isolation

宏关闭 RV32 CoreMark:

```bash
make coremark XLEN=32 ENABLE_C=0 ENABLE_A=0 \
  ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0
```

结果:

```text
Iterations/Sec: 293.703007
Cycles: 401220
Insts: 320124
IPC: 0.7979
```

该结果与 RV32 baseline 一致。

### 8.3 Vivado Timing And Area

宏关闭 full alioth_soc:

```bash
make vivado_alioth_soc XLEN=32 ENABLE_C=0 ENABLE_A=0 \
  ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0
```

结果:

```text
u_core LUT: 4500
WNS: +0.547 ns
TNS: 0.000 ns
WHS: +0.052 ns
Timing constraints are met.
```

C/A 开启 full alioth_soc:

```bash
make vivado_alioth_soc XLEN=32 ENABLE_C=1 ENABLE_A=1 \
  ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0
```

结果:

```text
u_core LUT: 5289
WNS: +0.110 ns
TNS: 0.000 ns
WHS: +0.081 ns
Timing constraints are met.
```

层级面积变化重点:

| Mode | `u_core` LUT | `u_ifu` LUT | `u_exu` LUT | `u_lsu_lsu` LUT | `u_dispatch` LUT |
| --- | ---: | ---: | ---: | ---: | ---: |
| C/A off | 4500 | 477 | 1422 | 533 | 1466 |
| C/A on | 5289 | 806 | 1796 | 912 | 1566 |

面积增长主要来自:

- IFU C stream / decompressor / PC length control。
- LSU AMO FSM、RMW datapath、reservation state。
- MEM decinfo 和 dispatch/pipe atomic control bits。

### 8.4 Synthesis Warning Checks

必须检查:

```bash
rg -n "Synth 8-7137|reservation|amo_|ifu_c_stream|rvc_decompressor" \
  /home/etc/FPGA/jichuangsai/alioth_soc/rv_test.runs/*/runme.log
```

要求:

- 不出现新增 `Synth 8-7137` set/reset 同优先级 warning。
- C/A off 时不出现 AMO/reservation unused sequential warning。
- C/A on 时 `amo_state` FSM 可被识别，`ifu_c_stream` 和 `rvc_decompressor` 正常综合。

当前仍可能出现既有 warning:

- `mul.sv` segmented unused sequential element。
- CLINT/PLIC unused sequential element。
- Vivado 工程 IP repository / legacy FPU source missing warning。

这些不是本次 C/A 扩展新增语义风险，但后续综合前仍应继续清理工程 warning。

## 9. Maintenance Notes

- 新增 C 指令时优先在 `rvc_decompressor.sv` 中映射到已有 32-bit 指令，不要让 IDU 同时理解 16-bit 和 32-bit 两套编码。
- 新增 C 相关 PC 逻辑时必须同步检查 `inst_len_2` 是否传到 link/RAS/branch 需要的位置。
- 新增 A 语义时必须保持普通 LSU path 与 atomic path 互斥，不能让 AMO read-modify-write 被普通 load/store 穿插。
- 若未来支持 cache、多核或外部 DMA，需要扩展 reservation invalidation；当前 reservation 只覆盖 single-core local model。
- 不要把 A extension 仅用常量条件关闭。结构级宏隔离是 baseline PPA 不漂移的关键。
- 每次修改 C/A RTL 后至少跑:
  - `rv32uc-p-rvc`
  - `rv32ua-p-lrsc`
  - 一个 `.W` AMO test
  - RV64 下一个 `.D` AMO test
  - 宏关闭 RV32 smoke
  - 影响面积/时序时跑完整 `make vivado_alioth_soc`
