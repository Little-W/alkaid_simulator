# RTL Timing & Area Optimization Skill

## 1. Skill 目标

本 Skill 用于指导 AI 对 Verilog/SystemVerilog RTL 进行时序、面积和综合 QoR 优化分析。AI 的任务不是单纯改写代码，而是从综合器视角判断 RTL 会被推断成什么硬件结构，并给出可验证、可综合、功能等价或明确说明功能变化风险的优化建议。

适用场景：

* 审查 RTL 是否存在时序关键路径风险。
* 审查 RTL 是否存在面积浪费。
* 判断 RTL 编码是否会导致非预期 latch、extra flop、priority logic、large mux、large adder tree、divider、barrel shifter 等结构。
* 给出面向 Design Compiler / HDL Compiler 类综合器的 Verilog 编码建议。
* 在用户提供 RTL 代码后，输出问题定位、优化策略、代码修改建议和验证检查项。

不适用场景：

* 不在没有约束、没有综合报告的情况下断言“必然提升多少 MHz”或“必然减少多少面积”。
* 不修改功能语义，除非用户明确允许。
* 不盲目插入 pipeline，因为 pipeline 会改变 latency。
* 不盲目使用 synthesis directive，因为错误 directive 可能造成仿真/综合不一致。

---

## 2. 核心原则

### 2.1 先保证功能，再优化 QoR

任何 RTL 优化必须遵守以下优先级：

1. 功能等价。
2. 可综合。
3. 无仿真/综合 mismatch。
4. 时序收敛。
5. 面积下降。
6. 功耗与物理实现友好。

如果优化改变 latency、valid-ready 协议、reset 行为、stall 行为、FSM 状态语义，必须明确指出。

---

### 2.2 从综合器视角理解 RTL

AI 需要把 RTL 映射为硬件结构，而不是只从软件代码逻辑理解。

常见 RTL 到硬件映射：

| RTL 写法                         | 可能硬件结构                                    |
| ------------------------------ | ----------------------------------------- |
| `always_ff @(posedge clk)` 中赋值 | Flip-flop                                 |
| 组合 always 中未完整赋值               | Latch                                     |
| `if/else` 链                    | Priority mux 或 priority logic             |
| 完整 `case`                      | MUX / decode logic                        |
| `case (1'b1)` one-hot          | One-hot mux 或 priority logic              |
| `+`, `-`, `*`, `/`             | Adder / subtractor / multiplier / divider |
| `a << variable`                | Barrel shifter                            |
| `a << constant`                | Wiring                                    |
| `data[index]`                  | MUX                                       |
| `array[addr]`                  | MUX 或 memory read                         |
| 多个条件复用大表达式                     | MUX + replicated / shared datapath        |
| 多个寄存器同结构                       | 可能推断 multibit flop                        |

---

## 3. AI 分析 RTL 的标准流程

当用户要求优化 RTL 时，按以下流程工作。

### Step 1：识别优化目标

先判断用户主要目标：

* timing 优先？
* area 优先？
* power 优先？
* latency 可否增加？
* throughput 可否改变？
* 是否允许修改接口？
* 是否允许改变 reset 策略？
* 是否允许加入 pipeline？
* 是否针对 ASIC 综合，还是 FPGA 综合？

若用户没有说明，默认：

* 不改变接口。
* 不改变 latency。
* 不改变时序协议。
* 不改变 reset 行为。
* 优先给出保守 RTL 重构建议，而不是激进架构修改。

---

### Step 2：识别关键路径类型

对 RTL 中每一段逻辑判断属于哪类路径：

1. Arithmetic path：加法器链、乘法器、比较器、除法器。
2. MUX/control path：case/if 选择逻辑、大 MUX、priority chain。
3. Late-arriving signal path：迟到控制或迟到数据进入深组合逻辑。
4. Register path：多余寄存器、错误注册纯组合结果。
5. FSM path：状态译码、next_state 复杂逻辑、输出组合路径。
6. Memory/index path：变量索引、数组读取、动态 part-select。
7. Reset/set path：复杂同步/异步 reset 逻辑。
8. Interface path：ready/valid 组合反馈、stall 组合链。
9. Physical path：宽总线 fanout、高 fanout control、跨模块长连线。

---

### Step 3：判断综合结构和风险

AI 应输出以下判断：

* 该代码会推断出什么结构？
* 哪些信号可能在 critical path 上？
* 是否存在不必要的 priority logic？
* 是否存在不必要的 latch？
* 是否存在不必要的 register？
* 是否存在过宽的中间结果？
* 是否存在可常量传播但被 input port 隐藏的常量？
* 是否存在 `x/z`、`casex/casez`、incomplete sensitivity list、blocking/nonblocking 混用等 mismatch 风险？
* 是否需要通过综合报告确认？

---

## 4. 时序优化规则

### 4.1 常量必须让综合器可见

如果某个值在综合时是常量，应优先使用 `parameter` / `localparam`，而不是让上层把 input port 接常量。

不推荐：

```verilog
module alu (
    input  logic mode_const,
    input  logic [7:0] a, b,
    output logic [7:0] y
);
assign y = mode_const ? (a + b) : (a - b);
endmodule
```

如果 `mode_const` 永远为 1，但它是 input，子模块综合时可能无法做常量传播。

推荐：

```verilog
module alu #(
    parameter bit MODE_ADD = 1'b1
)(
    input  logic [7:0] a, b,
    output logic [7:0] y
);
assign y = MODE_ADD ? (a + b) : (a - b);
endmodule
```

效果：

* 常量参与表达式可触发 constant propagation。
* 常量移位可变成 rewiring。
* 常量加法可能变成 incrementer。
* 常量分支可以被删除。
* 面积和时序通常更好。

---

### 4.2 控制中间位宽，避免无意扩展或截断

算术表达式的中间位宽会影响综合结构和功能。

风险示例：

```verilog
logic [3:0] t;
logic [3:0] a, b;
logic [5:0] c, z;

assign t = a + b;
assign z = t + c;
```

这里 `a + b` 的进位被截断到 4 bit，功能上不同于：

```verilog
assign z = a + b + c;
```

优化规则：

* 明确中间结果位宽。
* 如果需要保留 carry，声明更宽中间变量。
* 如果故意截断，写注释说明。
* 对 signed/unsigned 混合表达式要显式 cast。
* 不要让综合器猜测你是否需要 overflow。

推荐：

```verilog
logic [4:0] sum_ab;
assign sum_ab = {1'b0, a} + {1'b0, b};
assign z = sum_ab + c;
```

---

### 4.3 减少长加法链

长表达式可能形成串行加法链：

```verilog
assign y = a + b + c + d + e;
```

优化方式：

1. 平衡加法树：

```verilog
logic [W:0] s0, s1;
assign s0 = a + b;
assign s1 = c + d;
assign y  = s0 + s1 + e;
```

2. 如果允许增加 latency，加入 pipeline：

```verilog
always_ff @(posedge clk) begin
    s0_r <= a + b;
    s1_r <= c + d;
    y_r  <= s0_r + s1_r + e_r;
end
```

注意：

* 平衡树不改变 latency。
* pipeline 改变 latency，必须同步 valid、ready、sideband 信号。
* 对面积优先场景，可能选择资源共享，而不是并行加法树。

---

### 4.4 避免除法器出现在关键路径

变量除法通常非常昂贵：

```verilog
assign q = a / b;
```

优化策略：

* 如果 divisor 是 2 的幂，改成移位。
* 如果 divisor 是常量，考虑乘倒数近似或常量除法优化。
* 如果必须除法，考虑多周期 divider。
* 对低频路径，可以资源共享 divider。
* 对高频路径，应使用 pipeline divider 或算法改写。

---

### 4.5 变量移位会推断 barrel shifter

```verilog
assign y = x << shamt;
```

如果 `shamt` 是变量，通常会推断 barrel shifter，面积和延迟都可能较大。

优化策略：

* 若 shift amount 可枚举，使用 case 并检查是否可减少分支。
* 若 shift amount 范围远小于位宽，应限制 shamt 宽度。
* 若 shift amount 是常量，用 localparam 固化。
* 若时序不收敛，可分级 pipeline。

---

### 4.6 Late-arriving control：把选择放到输出附近

如果一个迟到控制信号先选择输入，再经过很长 datapath：

```verilog
assign ptr    = ctrl_late ? ptr1 : ptr2;
assign offset = base - ptr;
assign addr   = address - offset;
assign count  = addr + b;
```

则 `ctrl_late` 会穿过 MUX 后进入后续算术路径，容易成为 critical path。

优化为预计算两个 datapath，最后再选择：

```verilog
assign offset1 = base - ptr1;
assign offset2 = base - ptr2;

assign addr1 = address - offset1;
assign addr2 = address - offset2;

assign count1 = addr1 + b;
assign count2 = addr2 + b;

assign count = ctrl_late ? count1 : count2;
```

收益：

* `ctrl_late` 只控制最后一级 MUX。
* 控制路径变短。

代价：

* datapath 复制。
* 面积增加。
* 输入负载增加。
* 动态功耗可能增加。

适用条件：

* timing 优先。
* late control 确认为关键路径。
* 面积预算允许。
* 复制的 datapath 不过大，或仅复制关键后缀。

---

### 4.7 Late-arriving data：把迟到数据放到靠近输出的 MUX

如果某个 data 输入迟到，不应让它穿过多级选择链。应重构 if/case，把迟到 data 的分支单独提出来，在输出附近选择。

通用模式：

```verilog
// 先计算不含 late_data 的默认路径
always_comb begin
    y_fast = ...;
end

// 最后一级再选择 late_data
always_comb begin
    if (late_condition)
        y = late_data;
    else
        y = y_fast;
end
```

注意：

* `late_condition` 必须与原始分支条件等价。
* 需要避免引入 latch。
* 最后一级 MUX 的选择条件也不能过于复杂，否则会把问题转移到 control path。

---

### 4.8 Late-arriving data/control 的选择原则

| 情况                             | 优先策略                              |
| ------------------------------ | --------------------------------- |
| late control 早期选择后进入大 datapath | 复制 datapath，把 MUX 放最后             |
| late data 位于多级 MUX 前端          | 把 late data 分支移到输出附近              |
| late signal 是高 fanout enable   | 复制 enable、局部化控制、加寄存器              |
| late signal 是 reset/set        | 简化 reset/set 条件，必要时使用专用 directive |
| 面积严格受限                         | 不复制 datapath，优先逻辑重排或约束优化          |
| latency 可增加                    | 加 pipeline 是最强 timing 手段          |

---

## 5. 面积优化规则

### 5.1 不要把纯组合输出注册成额外 flop

不推荐：

```verilog
always_ff @(posedge clk) begin
    count <= count + 1;
    and_bits <= &count;
    or_bits  <= |count;
    xor_bits <= ^count;
end
```

这里 `and_bits/or_bits/xor_bits` 被注册，若它们只是 `count` 的组合函数，会多推断 3 个 flop。

推荐：

```verilog
always_ff @(posedge clk) begin
    count <= count + 1;
end

always_comb begin
    and_bits = &count;
    or_bits  = |count;
    xor_bits = ^count;
end
```

收益：

* 减少寄存器数量。
* 降低面积和时钟功耗。
* 组合输出会随 `count` 变化。

风险：

* 输出时序从 registered output 变为 combinational output。
* 如果外部接口要求 registered output，不能这样改。
* 需要确认 latency 和 glitch 容忍度。

---

### 5.2 分离时序逻辑和组合逻辑

推荐 RTL 模板：

```verilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        state <= IDLE;
    else
        state <= next_state;
end

always_comb begin
    next_state = state;
    out        = '0;

    unique case (state)
        IDLE: begin
            if (start)
                next_state = BUSY;
        end

        BUSY: begin
            out = 1'b1;
            if (done)
                next_state = IDLE;
        end

        default: begin
            next_state = IDLE;
        end
    endcase
end
```

优点：

* 避免无意额外寄存器。
* 避免 latch。
* FSM 更容易被综合器识别。
* 更容易 debug 和形式验证。

---

### 5.3 避免无意 latch

组合逻辑中，任何输出必须在所有路径赋值。

不推荐：

```verilog
always_comb begin
    if (en)
        y = a;
end
```

会推断 latch，因为 `en=0` 时 y 保持旧值。

推荐：

```verilog
always_comb begin
    y = '0;
    if (en)
        y = a;
end
```

或者：

```verilog
always_comb begin
    if (en)
        y = a;
    else
        y = '0;
end
```

AI 判断规则：

* 组合 always 中所有 reg/logic 输出是否有默认值？
* 每个 case 是否有 default？
* 每个 if 是否有 else？
* for/while 内赋值是否覆盖所有执行路径？

---

### 5.4 谨慎保留 unloaded register

综合器通常会删除未连接到输出或无负载的寄存器。如果用户希望保留 debug/status/scan/DFT 相关寄存器，需要显式说明。

但从面积优化角度：

* 未使用寄存器应删除。
* 保留寄存器会增加面积和时钟功耗。
* 不要为了“信号名好看”随意 keep/preserve。

---

### 5.5 利用 multibit flop 降低面积和功耗

当多个寄存器：

* 同 clock。
* 同 reset/set。
* 同 enable。
* 位宽相邻或结构一致。
* 目标库支持 multibit flop。

可以考虑 multibit inference。

收益：

* 面积下降。
* clock pin 数减少。
* clock tree power 下降。
* 物理布局更规则。

风险：

* 目标库不一定支持。
* 过度打包可能影响 placement。
* reset/enable 不一致会阻止合并。
* ECO 粒度变差。

AI 建议格式：

> 这里的 `q[7:0]` 是同 clock/reset 的寄存器组，可考虑允许综合器推断 multibit flop；但是否收益取决于标准单元库和 P&R 策略，需要检查 `report_multibit` 或综合报告。

---

### 5.6 面积优先时考虑资源共享

如果多个运算不会同周期同时使用，可以共享硬件。

面积优先写法：

```verilog
always_comb begin
    case (sel)
        2'd0: y = a + b;
        2'd1: y = c + d;
        2'd2: y = e + f;
        default: y = '0;
    endcase
end
```

可能综合为：

* 一个 adder + 输入 MUX。
* 或多个 adder + 输出 MUX。

具体取决于约束和综合选项。

面积优化建议：

* 对低频路径，鼓励资源共享。
* 对 critical path，资源共享可能恶化时序，因为输入 MUX 会进入 adder 前端。
* 对 timing 优先路径，可能需要 precompute 多个结果再选择。

---

## 6. MUX / case / if 优化规则

### 6.1 优先用 case 表达普通 MUX

普通多路选择推荐：

```verilog
always_comb begin
    unique case (sel)
        2'd0: y = d0;
        2'd1: y = d1;
        2'd2: y = d2;
        2'd3: y = d3;
        default: y = '0;
    endcase
end
```

原因：

* case 更接近 MUX 语义。
* if/else 更容易被推断成 priority chain。
* case 更容易让综合器推断 MUX_OP。

---

### 6.2 if/else 表示 priority，不要误用

如果业务逻辑有优先级，使用 if/else 是合理的：

```verilog
always_comb begin
    if (flush)
        action = FLUSH;
    else if (stall)
        action = HOLD;
    else if (valid)
        action = FIRE;
    else
        action = IDLE;
end
```

如果没有优先级，应使用 case 或 one-hot case。

---

### 6.3 one-hot MUX 必须保证 one-hot 条件真实成立

one-hot 写法：

```verilog
always_comb begin
    y = '0;
    unique case (1'b1)
        sel[0]: y = d0;
        sel[1]: y = d1;
        sel[2]: y = d2;
        sel[3]: y = d3;
        default: y = '0;
    endcase
end
```

要求：

* 任意时刻最多一个 sel bit 为 1。
* 如果使用 directive 告诉综合器 one-hot，必须有断言验证。
* 如果 one-hot 假设不成立，综合结果可能和仿真不一致。

建议加断言：

```verilog
`ifndef SYNTHESIS
always_comb begin
    assert ($onehot0(sel));
end
`endif
```

---

### 6.4 不要在需要 MUX 推断时使用复杂控制表达式

不推荐：

```verilog
always_comb begin
    if ((a == 1'b0) && (b == 1'b1))
        y = d0;
    else
        y = d1;
end
```

如果希望综合器识别为 MUX，先提取控制变量：

```verilog
logic [1:0] ctrl;

always_comb begin
    ctrl = {a, b};

    unique case (ctrl)
        2'b01: y = d0;
        default: y = d1;
    endcase
end
```

规则：

* MUX 控制表达式尽量是简单变量。
* 复杂条件先 decode 成中间控制信号。
* 多级条件应检查是否会形成 priority chain。

---

### 6.5 `infer_mux` 类 directive 应谨慎使用

使用场景：

* 确认目标库有高效 MUX cell。
* 当前综合结果没有推断出期望 MUX。
* timing 报告显示 MUX 结构是关键路径。
* case 分支完整、并行、无复杂 default 优化需求。

不建议使用场景：

* case 不完整。
* 分支含多个可共享算术资源。
* 面积优先且 MUX cell 面积较大。
* 控制表达式复杂。
* 用户没有综合报告，仅凭猜测优化。

---

## 7. FSM 优化规则

### 7.1 FSM 推荐两段式或三段式

推荐结构：

1. state register。
2. next_state combinational。
3. output combinational 或 registered output。

FSM 状态寄存器应：

* 不作为 module port 暴露。
* 不被任意算术表达式使用。
* 只用于 case 或 equality comparison。
* 始终推断为 flip-flop，而不是 latch。
* 状态赋值只使用定义好的状态值。
* 一个 module 中尽量只放一个主要 FSM。

---

### 7.2 FSM 编码选择

常见编码：

| 编码      | 优点         | 缺点         | 适用              |
| ------- | ---------- | ---------- | --------------- |
| binary  | flop 少，面积小 | decode 可能慢 | 面积优先，小 FSM      |
| one-hot | decode 快   | flop 多     | timing 优先，状态数中等 |
| gray    | 状态翻转少      | 编码约束强      | 低功耗或跨域特殊场景      |
| custom  | 针对输出/转移优化  | 维护复杂       | 高性能手工优化         |

AI 建议：

* 不要盲目建议 one-hot。
* 状态少时 binary 面积更好。
* 状态 decode 是 critical path 时，可以考虑 one-hot。
* 输出强依赖状态 bit 时，可以定制编码。
* 最终应通过综合报告比较。

---

## 8. reset / set 优化规则

### 8.1 reset 策略影响面积、时序和物理实现

异步 reset：

优点：

* 上电初始化直接。
* 不依赖 clock。

缺点：

* reset tree 复杂。
* recovery/removal 检查。
* 可能影响 retiming。
* 可能阻止部分优化。

同步 reset：

优点：

* 时序检查统一。
* 更利于综合优化和 retiming。
* 物理实现更简单。

缺点：

* 需要 clock 才能 reset。
* reset 逻辑进入 D path，可能影响 timing。

AI 建议：

* 不随意改变 reset 类型。
* 若 reset 不是架构必须，避免给所有 datapath flop 加 reset。
* control/status 寄存器通常需要 reset。
* 大型 datapath 寄存器如果可由 valid 位保护，可考虑不 reset。

---

### 8.2 简化 reset 条件

不推荐复杂 reset：

```verilog
if (rst | (flush & err & mode & ~mask))
    q <= '0;
else
    q <= d;
```

优化：

```verilog
assign rst_q = rst | local_clear;

always_ff @(posedge clk) begin
    if (rst_q)
        q <= '0;
    else
        q <= d;
end
```

规则：

* reset/set 信号尽量简单。
* 复杂条件提前局部 decode。
* 高 fanout reset/clear 需要关注 buffer tree 和物理实现。
* 同步 reset 的复杂逻辑会进入 D path。

---

## 9. signed/unsigned 优化与风险

### 9.1 显式处理 signed/unsigned

不推荐：

```verilog
logic signed [7:0] a;
logic [7:0] b;
assign y = (a < b);
```

这里 signed 和 unsigned 混合，比较可能按 unsigned 处理。

推荐：

```verilog
assign y = (a < $signed({1'b0, b}));
```

规则：

* signed 表达式中所有 operand 都应 signed。
* unsigned operand 会污染整个表达式。
* part-select、bit-select、concatenation 通常产生 unsigned 结果。
* 比较器、乘法器、加法器的 signedness 会影响硬件和功能。

---

### 9.2 常量要写明位宽和符号

不推荐：

```verilog
assign y = a + 1;
```

推荐：

```verilog
assign y = a + 8'd1;
```

或 signed：

```verilog
assign y = a + 8'sd1;
```

---

## 10. 仿真/综合 mismatch 检查

AI 审查 RTL 时必须检查以下风险。

### 10.1 不要用 `x/z` 参与综合语义比较

风险：

```verilog
if (a == 1'bx)
    y = 1'b0;
```

综合中 x/z 不代表真实硬件值，可能导致仿真和综合不一致。

建议：

* 不使用 `x` 作为真实判断条件。
* `z` 仅用于 tri-state 建模或 testbench。
* 内部总线尽量不用 tri-state，使用 mux。

---

### 10.2 sensitivity list 使用 `always_comb` 或 `always @*`

不推荐：

```verilog
always @(a or b) begin
    y = a & b & c;
end
```

仿真缺少 `c` 触发，综合可能仍按完整组合逻辑处理。

推荐：

```verilog
always_comb begin
    y = a & b & c;
end
```

---

### 10.3 时序逻辑使用 nonblocking assignment

推荐：

```verilog
always_ff @(posedge clk) begin
    q <= d;
end
```

组合逻辑使用 blocking assignment：

```verilog
always_comb begin
    y = a & b;
end
```

不要在同一个 always block 中对同一变量混用 blocking 和 nonblocking。

---

### 10.4 函数和任务使用 automatic

推荐：

```verilog
function automatic logic [7:0] f(input logic [7:0] a);
    logic [7:0] t;
    begin
        t = a + 1'b1;
        f = t;
    end
endfunction
```

避免函数内部静态变量在仿真中保留历史值，而综合按无历史状态处理。

---

### 10.5 避免 defparam

不推荐：

```verilog
defparam u0.WIDTH = 8;
```

推荐：

```verilog
my_module #(
    .WIDTH(8)
) u0 (...);
```

---

## 11. 面向 timing 的常见改写模式

### 11.1 复制计算，减少 late control path

适用：

* late control 选择两个输入后进入大运算。
* timing 违例发生在 control 到 output。
* 面积可接受。

改写：

```verilog
// before
assign y = ctrl ? f(a) : f(b);

// after
assign ya = f(a);
assign yb = f(b);
assign y  = ctrl ? ya : yb;
```

---

### 11.2 先 decode，后 data mux

适用：

* control expression 很复杂。
* 多处分支重复判断。

改写：

```verilog
always_comb begin
    sel_dec = '0;
    unique case (state)
        S0: sel_dec[0] = cond0;
        S1: sel_dec[1] = cond1;
        S2: sel_dec[2] = cond2;
        default: sel_dec = '0;
    endcase
end

always_comb begin
    unique case (1'b1)
        sel_dec[0]: y = d0;
        sel_dec[1]: y = d1;
        sel_dec[2]: y = d2;
        default:    y = '0;
    endcase
end
```

---

### 11.3 插入 pipeline

适用：

* 允许增加 latency。
* arithmetic chain 太长。
* mux + arithmetic 组合太深。
* wide comparator / barrel shifter / multiplier 过慢。

必须同步：

* valid。
* ready 或 stall。
* tag/id。
* sideband。
* exception/error。
* last/end 标志。

---

### 11.4 拆分高 fanout 控制

适用：

* enable/clear/flush 控制大量寄存器。
* timing report 显示 net delay 大。
* 物理实现出现 fanout/congestion 问题。

方法：

* 控制信号局部寄存。
* 分层生成 local enable。
* 按模块复制控制。
* 避免全局组合控制链。

---

## 12. 面向 area 的常见改写模式

### 12.1 删除无用寄存器

检查：

* 寄存器输出是否未使用？
* 是否只用于 debug？
* 是否被后续优化删除？
* 是否由 preserve/keep 强行保留？

建议：

* 面积优先时删除。
* debug 需求用条件宏包裹。
* DFT/scan 需求需和后端确认。

---

### 12.2 共享运算资源

适用：

* 多个运算互斥。
* throughput 要求不高。
* control path 不关键。

模式：

```verilog
always_comb begin
    lhs = '0;
    rhs = '0;

    unique case (op)
        OP0: begin lhs = a; rhs = b; end
        OP1: begin lhs = c; rhs = d; end
        OP2: begin lhs = e; rhs = f; end
        default: begin lhs = '0; rhs = '0; end
    endcase

    y = lhs + rhs;
end
```

代价：

* adder 前增加 MUX。
* timing 可能变差。

---

### 12.3 用状态机复用 datapath

如果同一运算资源可多周期使用：

* 用 FSM 分时复用。
* 增加 latency。
* 减少并行硬件。

适用：

* 面积优先。
* 控制型模块。
* 低吞吐路径。

不适用：

* 每周期都要出结果的 high-throughput datapath。

---

### 12.4 简化比较器

不推荐：

```verilog
assign hit = (wide_bus == 128'h...);
```

若只需要部分字段，改成字段比较：

```verilog
assign hit = (opcode == OP_X) && (id == target_id);
```

优化方向：

* 减少比较位宽。
* 提前过滤高层条件。
* 对常量比较利用 one-hot/encoded field。

---

## 13. synthesis directive 使用规则

### 13.1 directive 不是第一选择

AI 不应首先建议 directive。优先建议：

1. 语义清晰的 RTL。
2. 明确位宽。
3. 分离组合/时序。
4. 简化控制表达式。
5. 结构化 datapath。

只有当 RTL 已清晰但综合器推断不符合预期时，再考虑 directive。

---

### 13.2 常见 directive 的用途

| Directive              | 用途                 | 风险                     |
| ---------------------- | ------------------ | ---------------------- |
| `infer_mux`            | 指示综合器推断 MUX_OP     | 可能增面积，可能破坏资源共享         |
| `infer_onehot_mux`     | 指示 one-hot mux     | one-hot 假设错误会 mismatch |
| `infer_multibit`       | 允许 multibit flop   | 依赖库和物理策略               |
| `dont_infer_multibit`  | 禁止某些寄存器打包          | 可能损失面积/功耗              |
| `keep_signal_name`     | 保留信号名              | 可能 QoR 下降              |
| `preserve_sequential`  | 保留 sequential cell | 增面积，阻止优化               |
| `sync_set_reset`       | 标记同步 set/reset     | 用错会影响 reset 语义         |
| `async_set_reset`      | 标记异步 set/reset     | 依赖库支持                  |
| `full_case`            | 告诉综合器 case 已覆盖     | 错用会 mismatch           |
| `parallel_case`        | 告诉综合器 case 分支互斥    | 错用会 mismatch           |
| `one_hot` / `one_cold` | 告诉综合器控制互斥          | 必须有断言保证                |

---

### 13.3 full_case / parallel_case 风险

AI 必须谨慎。

错误使用 `full_case`：

* 如果 case 实际不完整，综合器可能不生成 latch/default 逻辑。
* 仿真和综合可能不一致。

错误使用 `parallel_case`：

* 如果多个 branch 可能同时为真，综合器可能不生成 priority logic。
* 硬件行为可能和仿真不同。

推荐优先使用 SystemVerilog：

```verilog
unique case (state)
    ...
    default: ...
endcase
```

并配合仿真断言。

---

## 14. AI 输出优化建议的标准格式

当用户给 RTL 代码时，AI 应按以下格式输出。

### 14.1 简短结论

说明主要问题：

> 这段 RTL 的主要时序风险是 `ctrl_late` 在 MUX 后进入加法链；主要面积风险是三个纯组合输出在时序 always 中被注册。

---

### 14.2 问题定位表

| 位置      | 问题         | 可能综合结构       | 影响         | 优先级 |
| ------- | ---------- | ------------ | ---------- | --- |
| line xx | if/else 深链 | priority mux | timing     | 高   |
| line xx | 中间变量位宽过小   | 截断 adder     | 功能/timing  | 高   |
| line xx | 输出被注册      | extra flop   | area/power | 中   |

---

### 14.3 优化方案

每个方案必须包含：

* 原因。
* 改法。
* 是否改变功能。
* 是否改变 latency。
* 面积/时序 tradeoff。
* 需要验证什么。

---

### 14.4 代码修改

给出完整可综合代码，或最小 patch。

要求：

* 使用 `always_ff` / `always_comb`。
* 明确 default assignment。
* 明确 signed/unsigned cast。
* 不引入 latch。
* 不随意改变 reset。
* 不使用不可综合语法。

---

### 14.5 验证清单

至少包括：

* RTL simulation。
* 原始 RTL vs 修改 RTL equivalence check。
* Synthesis `check_design`。
* Timing report 对比。
* Area report 对比。
* Register count 对比。
* MUX / multibit / latch inference report。
* 若改变 latency，更新 testbench 和协议断言。

---

## 15. 快速诊断 Checklist

### 15.1 Timing Checklist

* [ ] 是否存在长加法链？
* [ ] 是否存在变量乘法/除法？
* [ ] 是否存在变量移位？
* [ ] 是否存在大 MUX？
* [ ] 是否存在 if/else priority chain？
* [ ] 是否存在 late-arriving control 在 datapath 前端？
* [ ] 是否存在 late-arriving data 穿过多级 MUX？
* [ ] 是否存在复杂 reset/clear 进入 D path？
* [ ] 是否存在 high fanout enable/flush？
* [ ] 是否可以移动 MUX 到输出附近？
* [ ] 是否可以 precompute 并最后选择？
* [ ] 是否可以平衡 adder tree？
* [ ] 是否允许 pipeline？

---

### 15.2 Area Checklist

* [ ] 是否注册了纯组合输出？
* [ ] 是否有未使用寄存器？
* [ ] 是否有重复 datapath？
* [ ] 是否可以资源共享？
* [ ] 是否存在过宽中间变量？
* [ ] 是否存在不必要 signed 扩展？
* [ ] 是否存在变量除法或 barrel shifter？
* [ ] 是否所有 reset 都必要？
* [ ] 是否可推断 multibit flop？
* [ ] 是否 directive 阻止了优化？
* [ ] 是否 keep/preserve 了不必要信号？

---

### 15.3 Correctness Checklist

* [ ] 组合逻辑是否所有路径赋值？
* [ ] case 是否有 default？
* [ ] 是否避免 latch？
* [ ] 是否避免 x/z 比较？
* [ ] signed/unsigned 是否明确？
* [ ] sensitivity list 是否完整？
* [ ] 时序逻辑是否使用 nonblocking？
* [ ] 组合逻辑是否使用 blocking？
* [ ] 函数/task 是否 automatic？
* [ ] 是否避免 defparam？
* [ ] 是否有 one-hot/full/parallel 假设断言？

---

## 16. 常见优化决策表

| 优化动作           | Timing | Area | Power | Latency | 风险          |
| -------------- | -----: | ---: | ----: | ------: | ----------- |
| 加 pipeline     |   大幅改善 |   增加 |  可能增加 |      增加 | 协议变化        |
| 复制 datapath    |     改善 |   增加 |    增加 |      不变 | 面积变大        |
| 资源共享           |   可能变差 |   改善 |    改善 |    可能增加 | MUX 进入关键路径  |
| 平衡加法树          |     改善 | 可能略增 |   不确定 |      不变 | 位宽需正确       |
| 常量 parameter 化 |     改善 |   改善 |    改善 |      不变 | 参数配置需正确     |
| multibit flop  |     中性 |   改善 |    改善 |      不变 | 依赖库/P&R     |
| 删除多余寄存器        |   可能变差 |   改善 |    改善 |    可能改变 | 输出时序变化      |
| one-hot FSM    |     改善 |   增加 |   不确定 |      不变 | 状态数大时面积高    |
| binary FSM     |   可能变差 |   改善 |   不确定 |      不变 | decode 可能变慢 |

---

## 17. AI 禁止行为

AI 在 RTL 时序/面积优化中不得：

1. 未说明 tradeoff 就建议复制 datapath。
2. 未说明 latency 改变就建议 pipeline。
3. 未验证 one-hot 条件就建议 `parallel_case` 或 `one_hot`。
4. 未检查 case 完整性就建议 `full_case`。
5. 未检查 signed/unsigned 就改算术表达式位宽。
6. 为了面积删除用户可能需要的状态/调试/DFT 寄存器而不说明风险。
7. 把仿真用 `#delay`、`initial`、`force/release` 当作可综合逻辑。
8. 用 `x` 当作真实硬件 don't care 参与功能判断。
9. 在同一个 always block 对同一变量混用 `=` 和 `<=`。
10. 只给“优化建议”，不给验证方法。

---

## 18. 推荐回答模板

当用户提供 RTL 并要求优化时，按此模板回答：

````markdown
我理解你的目标是：在不改变接口和功能的前提下，优化这段 RTL 的时序/面积。

## 1. 主要结论

- 时序主要风险：
- 面积主要风险：
- 是否可能改变 latency：
- 是否建议先综合验证：

## 2. 问题定位

| 代码位置 | 问题 | 推断硬件 | 影响 |
|---|---|---|---|

## 3. 优化建议

### 建议 A：...
- 原因：
- 改法：
- timing 影响：
- area 影响：
- 功能/latency 风险：

## 4. 修改后的 RTL

```systemverilog
...
````

## 5. 验证 checklist

* [ ] RTL simulation pass
* [ ] LEC / equivalence check
* [ ] check_design clean
* [ ] no unintended latch
* [ ] timing report compare
* [ ] area report compare
* [ ] register count compare

```

---

## 19. 最小工程实践建议

如果用户正在做真实 ASIC/FPGA 项目，AI 应建议建立以下报告闭环：

1. 原始 RTL 综合一次，保存 baseline。
2. 查看：
   - `report_timing`
   - `report_area`
   - `report_cell`
   - `report_qor`
   - latch/register/mux/multibit inference report
3. 只针对 top critical path 修改 RTL。
4. 每次只做一种优化，避免混淆原因。
5. 重新综合，对比：
   - WNS/TNS
   - cell area
   - register count
   - combinational area
   - critical path structure
   - fanout
6. 用仿真和等价验证确认功能未变。

---

## 20. 总结

RTL 时序/面积优化的本质是：让综合器看见更多确定信息，同时避免 RTL 无意表达出昂贵硬件结构。

最有效的优化通常来自：

- 常量 parameter 化。
- 明确位宽。
- 分离组合和时序逻辑。
- 避免 latch。
- 控制 MUX/priority 结构。
- 对 late-arriving signal 重排 datapath。
- 在允许时加入 pipeline。
- 面积优先时资源共享。
- timing 优先时适度复制逻辑。
- 使用综合报告闭环验证，而不是凭直觉判断。
```
