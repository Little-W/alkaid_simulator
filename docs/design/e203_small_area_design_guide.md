# E203/Hbirdv2 小面积 CPU 设计经验

## 1. 目的与适用范围

本文从 E203/Hbirdv2 的 RTL 中提炼面向 FPGA/ASIC 的小面积设计方法，重点是
执行单元、冒险控制、握手协议和 RTL 写法。它是一份设计知识库，不复制 E203
代码，也不主张将其两级单发射微架构直接移植到 Alkaid。

参考 RTL 根目录：

```text
/home/etc/FPGA/e203_simulator/deps/hardware-level/src/e203/hbirdv2
```

主要阅读对象：

| 文件 | 可学习的主题 |
| --- | --- |
| `rtl/core/e203_exu_alu.v` | 单发射 EXU 的请求仲裁、共享结果选择、commit/writeback 握手 |
| `rtl/core/e203_exu_alu_dpath.v` | ALU/BJP/AGU/MULDIV 共用 datapath、单 shifter、共享 adder/comparator |
| `rtl/core/e203_exu_alu_lsuagu.v` | AGU 只产生微操作和协议，地址/AMO 运算交给共享 ALU |
| `rtl/core/e203_exu_alu_bjp.v` | 分支单元只产生比较/target 请求与控制语义 |
| `rtl/core/e203_exu_oitf.v` | 最小 outstanding-instruction table（OITF）与 RAW/WAW CAM |
| `rtl/core/e203_exu_branchslv.v` | 分支恢复与“面积/时序二选一”的明确边界 |
| `rtl/core/e203_ifu_litebpu.v` | 小预测器只为可获益的控制流支付硬件成本 |

## 2. 总原则

E203 的面积优势不是某一个技巧，而是以下规则同时成立：

1. 单发射保证同一时刻只有一个执行 requestor，因此宽算术单元可以共享。
2. 功能模块保留协议和状态；真正昂贵的 32-bit 算术、比较、移位只保留一份。
3. 长指令只记录退休和依赖所需的最小元数据，不保存整条 decode payload。
4. valid/ready 的所有权单点明确，避免“为了吞吐”形成跨模块组合环。
5. 可选 ISA/功能以 elaboration-time 配置裁掉，而不是让运行时选择器常驻。
6. 每个面积优化都承认时序代价；需要频率时，明确复制少数关键运算，而不是
   让无关功能永久承担复杂 mux 和长扇出。

可以把它概括为：**先证明请求互斥，再共享计算；先保留协议最小状态，再删除
宽 payload；先局部化控制，再讨论门数。**

## 3. 请求者驱动的共享 datapath

### 3.1 共享的正确粒度

`e203_exu_alu_dpath.v` 并没有把 ALU、BJP、AGU 和 MULDIV 的控制状态混成一个
巨型模块。它们仍是独立 requestor：

```text
ALU request    ─┐
BJP request    ─┼──> {op1, op2, one-hot operation} mux ──> shared datapath
AGU request    ─┤                                           │
MULDIV request ─┘                                           ├──> result/flags
                                                         selected requestor
```

每个 requestor 只交付：

- 两个 operand；
- 一热或互斥的 operation bits；
- 该操作是否需要共享资源的 request bit；
- 少量必须跨拍保存的本地状态。

共享 datapath 输出同一份 `adder_res`、比较结果和逻辑结果；ALU、AGU、BJP
分别取自己需要的输出。这样节省的是重复的 carry chain、signed compare tree 和
barrel shifter，而不是牺牲功能单元的可读性。

### 3.2 代码风格：one-hot mask/OR 选择

在 `e203_exu_alu_dpath.v` 大约 413–481 行，E203 用如下概念实现 requestor
选择：

```text
selected_bundle = ({W{alu_req}} & alu_bundle)
                | ({W{bjp_req}} & bjp_bundle)
                | ({W{agu_req}} & agu_bundle);
```

这里的 `bundle` 同时包含 operand 和 operation bits。其优点是：

- 对综合器而言是规则的按位 mux；
- 操作码和数据在同一个选择点，减少散落的条件树；
- 新 requestor 的接入是追加一条一热项，而不是重写多层 `if/else`；
- 输出端也可用同样方式做 one-hot result mux，例如 `e203_exu_alu.v` 的
  writeback data 选择。

但这不是通用替代 `case` 的技巧。**只有 requestor 被仲裁为互斥时才可采用。**
若两个 request 同时为 1，mask/OR 会把 operand 和 operation 混合，必须先：

1. 在发射层保证至多一个 request；或
2. 显式实现优先级仲裁并把 grant 而非 request 输入 datapath。

新设计还应对该选择向量补充 `$onehot0(select)` 的仿真或形式断言。E203 的
正确性依赖单发射架构契约；不能把这种隐含约束当作任意多发射/多响应路径都成立。

### 3.3 共享 adder 同时承担多种语义

E203 将 add、sub、signed/unsigned compare、branch compare、地址生成以及可选的
MULDIV 局部步进统一到 `adder_res`。典型写法是：

- 用 `op_add`/`op_sub` 选择补码加法；
- 对 unsigned compare 关闭符号扩展，对 signed compare 保留符号扩展；
- 从减法结果的符号、相等和进位推导 `<`、`>`、`==` 等 flags；
- ALU、BJP、AGU 只消费各自需要的 result/flag。

这比为 BRU、AGU 各放一个 `+` 和 compare tree 面积小得多。关键前提仍然是
同一拍不会要求共享 adder 同时完成两个独立运算。

### 3.4 一个特别值得学习的点：单 shifter

`e203_exu_alu_dpath.v` 用一套左移硬件完成 `SLL/SRL/SRA`：

- 右移先进行位反转；
- 共享左移；
- 再反转回来；
- 算术右移再叠加符号 mask；
- `op_shift` 对输入和移位量做 gate，避免无关切换。

这是一项典型的“用少量位级改写换一个大单元”的优化。代价是路径经过反转与
mask，故适合 P3 一类低频面积优先配置；若 shifter 是高频关键路径，必须实测
而非机械照搬。

## 4. 功能单元应拥有协议，不应拥有重复运算器

### 4.1 AGU 的边界

`e203_exu_alu_lsuagu.v` 明确将 AGU 定义为地址/AMO 的协议、状态机和 bus
接口拥有者，而不是 32-bit ALU 的拥有者。它产生 `agu_req_alu_{op1,op2,op}`，
从共享 datapath 接回 `agu_req_alu_res`。

这种划分有三个好处：

- load/store/AMO 的 pending、error、unaligned 等状态只存在于 LSU；
- 普通地址 `rs1 + imm` 不会复制一条 AGU adder；
- AMO 的 add/and/or/xor/min/max 也可重用 ALU 的逻辑与比较资源。

### 4.2 BJP 的边界

分支模块同样发出 compare 与 target 相关请求，而不是独立实例化比较器。需要
注意的是，E203 并不强迫一个共享 adder 同时完成比较和 target：

- 条件比较由共享 ALU flags 完成；
- `e203_ifu_litebpu.v` 让 IFU 为预测路径产生必要的 next-PC 加法 operand；
- `e203_exu_branchslv.v` 处理错误预测后的恢复地址。

因此，复用算术资源的前提是微架构已把并行需求拆开。若一个 CPU 在 EX 同拍
必须既比较 `rs1/rs2`、又计算 `PC+imm`，直接删除一条 adder 会把两者串行化，
可能造成更差的频率或 branch penalty。

### 4.3 MULDIV 的可选共享

`E203_SUPPORT_SHARE_MULDIV` 使 MULDIV 可借用 ALU 的较宽 adder 及少量
shared buffer。它展示了一个重要策略：

- 多周期算法最适合共享单周期 datapath，因为它每拍只需要一次局部 add/sub；
- 共享的对象是 datapath，不是全部 MULDIV 状态；
- 通过 elaboration-time `ifdef`，不需要该能力的配置不会留下 mux 和寄存器。

对于低频 P3，应该优先比较“多周期 DIV 借用现有 add/sub”与“独立窄 divider”
的综合结果；不能假设窄 divider 必然更小。Alkaid 已有反例：18-bit 两半减法
方案因额外 state/mux 增加到约 375 LUT，而当前实现约 340 LUT。

## 5. 长指令状态：OITF 的最小化思维

### 5.1 只存退休真正需要的信息

`e203_exu_oitf.v` 为每个 outstanding long instruction 保存：

- valid；
- rd index、rd write-enable、FPU tag；
- PC（仅用于长指令异常定位）；
- 分配与退休指针。

它不保存完整指令、两个 operand、所有 decode control 或多份数据结果。依赖检测
只对活跃 entry 的 destination 做 CAM，与当前 rs1/rs2/rs3/rd 比较。

可迁移原则是：

```text
architectural lifetime / dependency tag  ≠  full execution payload
```

Payload 由持有它的执行单元或局部 FIFO 管理；全局表只保存“谁尚未退休、谁会写
哪个寄存器、异常归属何处”。这会显著减少宽寄存器、flush 清零网络和全局 mux。

### 5.2 用 generate 让深度 1 退化为最小逻辑

OITF 针对 `E203_OITF_DEPTH > 1` 和 depth=1 分别 elaboration：

- 多 entry 用环形读写指针加翻转位判断 full/empty；
- depth=1 直接用唯一 valid bit，不保留无意义的 pointer/compare 逻辑。

这是值得普遍采用的参数化风格：参数化不应只改变数组长度，也应消除该深度下
永远不可达的控制结构。

### 5.3 主动打断 ready 组合环

OITF 中有一条特别重要的注释：`dis_ready` 故意不使用同拍 `ret_ena`，即使这样
会少利用一个“retire 与 allocate 同拍”的机会。原因是要切断：

```text
ALU writeback valid → OITF retire → OITF ready → dispatch ready → ALU valid
```

这个取舍非常成熟：吞吐收益很小、但组合环会让时序、形式验证和复位后行为都变得
脆弱。对 Alkaid 的对应规则是：不要让 WBU completion、HDU full、dispatch
accept 和 EXU valid 在一个周期相互反馈；宁可用一拍窄 token 交接。

## 6. valid-ready 代码风格

E203 的接口命名与逻辑组织有很强的一致性：

- `*_i_valid` / `*_i_ready`：输入事务握手；
- `*_o_valid` / `*_o_ready`：输出事务握手；
- `*_hsked = valid & ready`：将真正状态更新点显式命名；
- `*_set`、`*_clr`、`*_ena`、`*_nxt`、`*_r`：单 bit 状态的 set/clear/enable/
  next/current 五元组；
- `*_req_alu_*`：跨模块传递的是微操作请求，而非泛化的大 payload；
- `*_op` 与 `*_sel`：清楚区分“该单元被选中”和“该单元内部的操作”。

推荐的 RTL 模板：

```text
event      = valid & ready
state_set  = condition_that_creates_state
state_clr  = condition_that_consumes_state
state_ena  = state_set | state_clr
state_nxt  = state_set | ~state_clr
```

该写法使优先级显式：set 与 clear 同拍时，`state_nxt` 为 1。若设计需要 opposite
priority，就应明确写出来并补同拍分配/完成测试，不要依赖多段 `always` 的隐含
优先级。

### 6.1 `CUT_READY`：主动用吞吐换 ready-path 时序

通用 buffer `sirv_gnrl_pipe_stage`（`rtl/general/sirv_gnrl_bufs.v`）给出一个
很好的结构范例：

- `CUT_READY=0` 时，空位或同拍 pop 都可让输入 ready，因此支持同拍 pop/push；
- `CUT_READY=1` 时，输入 ready 只依赖本地是否为空，downstream ready 不再向
  upstream 组合传播；
- 代价是满 buffer 在 pop 当拍不能补入，可能引入 bubble。

这并非免费优化。它适合 ready 链成为关键路径或有组合环风险的接口，不应在吞吐
热点上默认开启。E203 的 FIFO 对不同深度做了特化：depth=0 为直通，depth=1 才
由 `CUT_READY` 决定是否可同拍 pop/push，depth>1 的 ready 则主要由 full 状态
决定。因此，不应笼统地宣称“所有 FIFO 的 CUT_READY 都会降低吞吐”。

同一文件的 bypass buffer 还说明：空时直接旁路可避免延迟，满时再吸收反压；但
input-valid/data 到 output 的组合路径仍然存在。若这条 bypass 数据路径是关键
路径，就应关闭旁路或改成明确寄存器边界，而不能把 bypass 当作无条件时序优化。

### 6.2 reset 只给控制状态，不给无效宽 payload

OITF entry 的 valid、指针和控制 bit 有复位；rd、PC 等 payload 只在 allocation
时写入，entry 无效时其值无需定义。这样避免对宽寄存器布置 reset 网络。可迁移
规则是：只要所有消费者都受 valid 保护，宽数据不需要为复位付出 LUT/扇出成本；
但必须保证 flush/reset 后没有任何旁路或 debug 逻辑绕过 valid 读取旧 payload。

## 7. 配置、代码组织与综合友好性

### 7.1 编译期裁剪，而不是运行时开关

E203 通过 `E203_SUPPORT_SHARE_MULDIV`、`E203_SUPPORT_AMO`、
`E203_SUPPORT_UNALGNLDST` 等编译期条件，将 optional logic 从 elaborated netlist
中移除。对可配置 CPU，面积最重要的规则是：

- 功能关闭时，端口、状态、mux 输入和控制状态都应消失；
- 不要只把 `enable` 接到 output mask，而让整个功能继续综合；
- 对深度、路数、流水级，使用 `generate` 给小配置单独的最小实现。

Alkaid 的 P3/P4/P5 参数化也应遵循这个模式：P3 专属逻辑必须包在清晰的
generate 分支中，确保 P4/P5 网表不受影响。

一个容易忽略的实践细节是：**选择器常量折叠不等于实例一定消失**。例如小配置
虽然已从 FIFO 输出切换到直通输入，若 FIFO 和其下游 pipe 仍无条件实例化，保守的
综合层级或未剪掉的状态仍可能计入 LUT/LUTRAM。正确写法是在小配置的 generate
分支中根本不 elaboration 这条支路，并为未使用的输出给出局部常量或直通连接。
变更后必须核对 hierarchy utilization，而不是只凭 RTL 中的 ternary 判断面积已省。

### 7.2 以“数据 + 一热控制 bundle”保持局部性

E203 将共享 datapath 的所有 selector 打包在一处，并在结果端做相同风格的 one-hot
选择。这比在多个下游模块重复解码 `opcode` 更容易优化，也让综合器看见明确的
互斥关系。

对时序更敏感的实现，要遵守两点：

1. 宽数据 bundle 的选择应位于本地 boundary，不让 late control 跨核心驱动很多
   CE、valid、RAM write-enable；
2. 若一热信号来自很晚的比较结果，先寄存该窄 control token，不能把它直接送入
   IFU、BPU、FIFO 和 WBU 的宽扇出网络。

### 7.3 注释写“约束与原因”，不只写“做了什么”

E203 的高价值注释通常说明设计动机，例如：

- AGU 在单发射机器中应共享 ALU，否则浪费面积；
- OITF 不用 retire bypass ready，是为了断组合环；
- `E203_TIMING_BOOST` 会复制 two adders，以面积换时序；
- 某些 JALR 预测需要等待依赖清除，因此主动支付一个周期。

这是适合长期维护的代码风格。对每个看似“多余”的寄存器、mask 或不允许同拍
push/pop 的限制，应写明被切断的路径和保持的协议不变量。

### 7.4 总线与 FIFO 只跨拍保存最窄的路由 metadata

`sirv_gnrl_icbs.v` 的多主机 ICB 仲裁展示了另一项常被忽视的面积策略：请求
发出后，response FIFO 只需要记录响应应回到哪个 port 的 ID，而不复制整条
address/data/wmask payload。仲裁、响应 demux 同样以 one-hot/port-id 组织；
单主机 `ARBT_NUM==1` 通过 generate 直接连线。

对于请求-响应接口，优先问“跨拍真的需要保存什么？”：若只是路由归属，保存窄
tag 即可；不要为了方便把全宽 request/response bundle 放进 FIFO。零周期 response
旁路也应作为显式参数，只在其组合路径与协议都已验证时开启。

## 8. 小面积预测器的取舍

`e203_ifu_litebpu.v` 是一个很好的反例提醒：小面积并不等于“完全没有预测”。
它只实现静态、局部且容易证明正确的策略：

- JAL/JALR 默认 taken；
- backward conditional branch 默认 taken；
- JALR x0/x1 走特例；
- 复杂 JALR 在存在依赖时停顿，等待寄存器值可安全读取。

它不尝试用大表、长全局 history 或宽全局 CAM 换取小幅性能收益。原则是：

> 若一条预测路径需要把晚到的执行结果广播回 IFU，先评估其控制网络面积和
> 时序；小核常常更适合保守地停一拍。

这不意味着 Alkaid 性能配置应关闭增强预测器，而是 P3 默认配置应避免为很少
命中的复杂预测保留常驻硬件。

## 9. 面积与时序的明确边界

`e203_exu_branchslv.v` 的 `E203_TIMING_BOOST` 说明了一个健康的取舍：为提高
branch recovery 时序，可以复制两条 adder；默认面积导向路径则复用资源。

因此，每项小面积优化都应回答四个问题：

1. 省掉的具体硬件是什么（adder、comparator、FIFO payload、tag RAM、mux）？
2. 新增了什么（仲裁、状态、控制扇出、等待周期）？
3. 最坏路径移到哪里（数据路径、ready path、flush/CE、RAM address）？
4. 该配置的频率/性能预算是否允许这个转移？

禁止把“综合网表小了”直接等同于“设计更好”。P3 的 50 MHz 目标可接受某些
共享化；P4/P5 的频率约束更紧，未必可以。所有候选都应以对应器件的 routed
报告和功能回归为准。

## 10. 面向 Alkaid 的实施清单

### P3 可优先借鉴

- 保持 ALU 与条件 branch compare 共用 flag 计算，避免恢复独立 comparator。
- 保持 MEM `rs1+imm` 与 BJP `PC+imm` 的已有共享地址加法；若移动 AGU 到 ALU，
  必须先确认 branch target 已在其他边界产生，且不会形成两项同拍需求。
- 将 P3 长指令/HDU 状态限制为 destination、commit/liveness 和必要异常 tag；
  不复制 full decode payload。
- 评估 DIV 是否能借用 ALU add/sub；每次独立运行 `rv32um` 与 A200T 综合。
- 把 P3 WBU 维持为 portable RTL；不得用 `CARRY4` 或其他 FPGA primitive 伪造
  面积优势。

### P3 不应照搬

- 不可直接拿 E203 OITF 取代 Alkaid 的 commit-ID/precise-flush 语义。
- 不可删除 branch target 的并行来源，导致条件比较与 target 串行。
- 不可为了省一个 FIFO 破坏 long result 与 JAL/JALR、interrupt、flush 的精确
  写回/重放语义。

### 高频 profile 的反向教训

E203 的共享结构建立在短、局部、单发射控制上。高频 profile 的核心风险不是
ALU 门数，而是 late branch/bypass/redirect 直接扇出到 IFU/BPU/FIFO/WBU。P4/P5
等高频配置应优先：

- 在主流水线边界寄存 redirect control token；
- 保持预读 metadata 的局部、早到路径；
- 只把真正需要延迟的 select/redirect/rollback token 跨边界；
- 让 dispatch pipe 用单点 valid kill，而不是把 raw EXU redirect 广播到所有
  请求与状态机。

## 11. 评审与验证模板

每次采用 E203 类优化时，提交说明至少记录：

| 项目 | 必填内容 |
| --- | --- |
| 互斥证明 | 哪些 requestor 保证不同时占用共享资源；若不能证明，仲裁在哪一层 |
| 删除的硬件 | 原实例/寄存器/FIFO/比较器及其 hierarchy LUT 证据 |
| 新增状态 | valid、tag、owner、rollback/flush 行为和同拍优先级 |
| 协议不变量 | 无重复 issue、无丢 instruction、killed response 不写回、forward progress |
| 功能验证 | CoreMark CRC、相关 ISA directed test、flush/interrupt/长指令交叉 |
| PPA 验证 | 对应 FPGA、约束、OOC 筛选结果与 full-route 结果 |
| 性能影响 | CoreMark 分数、cycle/tick 或关键事件计数的前后比较 |

## 12. 一页速记

```text
单发射互斥  →  共享算术 datapath
长指令最小 tag → 不存宽 payload
valid-ready 单 owner → 不走 completion-to-ready 组合环
one-hot bundle mux → 选择数据和控制在同一处
编译期 generate → 关闭功能就消失硬件
局部 token → 不让 late control 扇出到全核
面积优化先 OOC 筛选，最终以 routed + 功能/性能回归验收
```

## 13. 参考定位

- 共享 requestor/数据通路：`e203_exu_alu_dpath.v` 的 request ports、约 242–285
  行 shared adder，以及约 385–524 行 one-hot bundle mux/shared buffer。
- EXU request/result 选择：`e203_exu_alu.v` 约 681–747 行 request gating 与
  datapath hookup，约 773–857 行 one-hot writeback/commit arbitration。
- OITF 最小状态与 loop break：`e203_exu_oitf.v` 约 82–167 行。
- AGU 共享动机和接口：`e203_exu_alu_lsuagu.v` 文件开头至 AGU-to-ALU interface。
- 面积/时序取舍：`e203_exu_branchslv.v` 的 `E203_TIMING_BOOST` 分支。
- 小预测器的依赖-aware 策略：`e203_ifu_litebpu.v` 约 48–115 行。
