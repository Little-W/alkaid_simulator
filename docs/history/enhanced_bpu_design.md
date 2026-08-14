# 增强 BPU 设计说明

## 1. 文档目的

本文说明当前 RTL 中 enhanced_bpu 的完整工作方式，重点解释以下问题

- BPU 预测的对象是什么，预测结果由哪些表共同决定
- 为什么需要 BTB、BHT、全局历史、循环预测器、RAS 和可选 TAGE
- 为什么固定 32 位指令模式需要当前查询、备用查询和下一地址查询三条查询路
- 预测为跳转但实际不跳转，以及预测不跳转但实际跳转时，地址和控制信号如何传递
- BPU 如何与 IFU、AXI 取指、dispatch、EXU 和 BRU 配合
- 执行结果如何训练 BTB、BHT、全局历史、循环预测器、RAS 和 TAGE
- 各项寄存、复制存储和窄控制信号设计具体解决了什么时序或面积问题

本文以以下 RTL 为准

| 文件 | 作用 |
| --- | --- |
| deps/hardware-level/src/alkaid/rtl/core/enhanced_bpu.sv | 增强 BPU 的表结构、查询、预测、训练和取指预测信息保存 |
| deps/hardware-level/src/alkaid/rtl/core/ifu.sv | 将 BPU 接入 IFU，并产生下一次 BPU 查询地址 |
| deps/hardware-level/src/alkaid/rtl/core/ifu_ifetch.sv | 保存取指 PC，选择顺序地址、预测地址、中断地址和 BRU 修正地址 |
| deps/hardware-level/src/alkaid/rtl/core/core_top.sv | 连接 dispatch、IFU、EXU 和 BRU |
| deps/hardware-level/src/alkaid/rtl/core/exu_bru.sv | 计算真实控制转移结果、生成修正事件并生成增强 BPU 训练信息 |
| deps/hardware-level/src/alkaid/rtl/core/exu.sv | 将 BRU 训练信息寄存后送入 IFU |
| deps/hardware-level/src/alkaid/rtl/core/dispatch_pipe.sv | 保存预测结果，并为固定 32 位条件分支产生备用地址和备用全局历史 |
| deps/hardware-level/src/alkaid/rtl/core/ifu_axi_master.sv | 将 IFU PC 发到 AXI，并保存 AXI 地址请求与指令响应的对应关系 |

本文只讨论设计含义，不要求运行 Vivado，也不把当前工程中的旧版 sbpu 当成增强 BPU 的内部实现

## 2. 先记住四个结论

### 2.1 BPU 不执行分支指令

BPU 只根据取指 PC 和已经训练出的表项，提前猜测

1. 当前 PC 是否对应控制转移指令
2. 条件分支是否跳转
3. 跳转目标地址是什么
4. 当前预测对应的全局历史是什么

真正的寄存器比较、加法、JALR 目标计算和异常检查仍由 EXU、BRU 以及相关执行单元完成

### 2.2 BTB 负责“这是什么控制转移以及目标在哪里”，BHT 和 TAGE 负责“条件分支是否跳转”

BTB 表项保存 PC 标签、控制转移类别、目标地址、方向提示和有效位  
BHT、TAGE 和循环预测器只对 BPKIND_BRANCH 这类条件分支决定方向  
JAL、CALL、RET、INDIRECT 和 ICALL 不需要用 BHT 决定方向，它们被视为应当跳转

### 2.3 三条查询路不是三种不同算法，而是同一组预测结构的三个并行读地址

当前 RTL 的三条查询路是

| 查询路 | 查询地址 | 主要用途 |
| --- | --- | --- |
| 当前查询路 | 当前准备预测的 PC | 形成当前控制转移预测 |
| 备用查询路 | 当前条件分支的相反方向 PC | 方向判断晚于预测结果时，直接取得另一方向的预测 |
| 下一地址查询路 | 已选预测目标地址 | 当前指令预测跳转后，继续预测目标处的下一条控制转移 |

因此，“有三个表”更准确的理解是：BTB 和 BHT 各有三份并行读副本，分别服务三个查询地址；TAGE 每个表还另外保存训练读副本

### 2.4 EXU 的真实目标不会直接接到 AXI 地址通道

AXI 地址通道的值来自 IFU 当前 PC，最终由 ifu_axi_master 产生 M_AXI_ARADDR  
EXU 的真实跳转结果先作为 BRU 修正地址或 BPU 训练输入进入 IFU 控制逻辑，IFU 再在 PC 寄存器处选择下一次取指地址  
这样可以避免让较晚到达的 ALU 或 BRU 宽地址结果直接穿过 BPU 表读地址网络和 AXI 请求地址选择器

## 3. BPU 在处理器中的位置

### 3.1 主要数据流

固定 32 位指令模式下，一次典型的预测数据流如下

    IFU 当前预测 PC
            |
            v
    enhanced_bpu 查询 BTB、BHT、TAGE、循环表和 RAS
            |
            +--> 当前预测结果
            |       |
            |       v
            |   IFU 形成 normal_predict_pc
            |
            +--> 预测目标地址
            |       |
            |       v
            |   下一地址查询路继续读取预测表
            |
            +--> pred_taken、pred_target、pred_ghr、类别
                    |
                    v
              随取指请求保存，随指令送到 dispatch 和 EXU

执行级的真实结果沿另一条方向返回

    dispatch / EXU / BRU
            |
            +--> 条件方向修正事件
            +--> 通用跳转地址修正事件
            +--> enhanced BPU 训练信息
                            |
                            v
                    enhanced_bpu 更新表项

### 3.2 IFU 的两个不同职责

IFU 同时承担两个容易混淆的职责

1. 维护真正送往取指接口的 PC
2. 向 BPU 提供下一次预测查询所需的 PC

固定 32 位增强路径中，IFU 的 pc 和 BPU 的 predictor_pc 不是同一个组合信号  
IFU 的 pc 是当前真正维护的取指地址，BPU 的 predictor_pc 是由已寄存预测结果接力形成的下一次表查询地址  
两者通过 lookup_advance_i、预测输出和 IFU 的 PC 寄存器保持周期对应，而不是每一拍把 pc_i 直接送入 BTB、BHT 和 TAGE
lookup_advance_i 只控制已寄存预测数据是否前进，不应该把当前拍的宽跳转地址直接作为 BPU RAM 的读地址

## 4. 配置项和工作范围

### 4.1 增强 BPU 的主要参数

| 参数 | 含义 |
| --- | --- |
| ENABLE_C | 是否允许压缩指令，影响 PC 对齐位和顺序地址计算 |
| BPU_BTB_SETS | BTB 表项数量，实际按地址宽度取不小于 2 的二次幂 |
| BPU_GSHARE_ENTRIES | BHT 表项数量 |
| BPU_GHR_BITS | 全局历史寄存器位数 |
| ENABLE_BPU_LOOP_PRED | 是否启用循环预测器 |
| BPU_LOOP_ENTRIES | 循环预测表项数量 |
| BPU_LOOP_TAG_WIDTH | 循环预测表标签位数 |
| BPU_LOOP_COUNT_WIDTH | 循环次数和当前迭代次数的位数 |
| BPU_ENH_RAS_DEPTH | RAS 深度，设为 0 时不使用 RAS |
| ENABLE_BPU_TAGE | 是否启用 TAGE 方向预测器 |
| BPU_TAGE_TABLES | TAGE 的历史表数量 |
| BPU_TAGE_ENTRIES | 每张 TAGE 表的表项数量 |
| BPU_TAGE_TAG_WIDTH | TAGE 标签位数 |
| BPU_TAGE_HIST0 至 BPU_TAGE_HIST3 | 各张 TAGE 表使用的历史长度 |

### 4.2 三种指令配置下的路径

| 配置 | 增强 BPU 查询方式 | 条件方向错误处理 |
| --- | --- | --- |
| ENABLE_BPU_ENHANCED=0 | 使用旧版 BPU 或不使用 BPU | 由旧路径处理 |
| ENABLE_BPU_ENHANCED=1、ENABLE_C=0 | 固定 32 位前瞻查询，支持当前、备用和下一地址查询 | 使用两个条件专用事件和备用查询结果 |
| ENABLE_BPU_ENHANCED=1、ENABLE_C=1 | 当前 PC 的直接查询 | 继续使用通用恢复，因为顺序地址可能是 PC+2 或 PC+4 |

当前设计不再使用 ENABLE_ENHANCED_COND_RECOVERY 这个独立参数  
固定 32 位增强模式由 ENABLE_BPU_ENHANCED && !ENABLE_C 自动启用条件专用恢复  
条件 BHT 和全局历史训练也随增强 BPU 路径直接启用

## 5. BPU 需要解决的基本问题

### 5.1 为什么顺序取指不够

如果处理器每次只取 PC+4，遇到 JAL 或条件分支时，必须等指令经过译码和执行，才能知道下一个 PC  
这个等待会让取指端暂时不知道应该读取哪一段指令

BPU 的目的不是保证猜对，而是在真实结果产生前给出一个足够可靠的下一地址  
猜对时，取指可以继续向目标地址推进  
猜错时，BRU 给出修正地址，IFU 丢弃错误路径上的请求和指令

### 5.2 BPU 对不同控制转移使用不同规则

| BPKIND 类别 | 方向来源 | 目标来源 |
| --- | --- | --- |
| BPKIND_BRANCH | BHT、TAGE 或循环预测器 | BTB 保存的分支目标 |
| BPKIND_JAL | 固定为跳转 | BTB 目标 |
| BPKIND_CALL | 固定为跳转 | BTB 目标，同时训练 RAS |
| BPKIND_RET | 固定为跳转 | RAS 顶部地址，RAS 为空时使用 BTB 目标 |
| BPKIND_INDIRECT | 固定为跳转 | BTB 保存的间接目标 |
| BPKIND_ICALL | 固定为跳转 | BTB 保存的间接目标，同时训练 RAS |

这里的“固定为跳转”只表示预测器的方向选择，不表示执行结果一定正确  
例如 JALR 的寄存器值改变后，BRU 仍可能发现目标地址错误

## 6. 存储结构

### 6.1 BTB

BTB 用当前 PC 的一部分作为索引，用剩余高位作为标签  
命中必须同时满足初始化完成、表项有效和标签相等

每个 BTB 表项包含以下信息

| 字段 | 用途 |
| --- | --- |
| valid | 表项是否可以参与预测 |
| backward | 条件分支立即数是否为负，用于 BHT 尚不可靠时的静态方向提示 |
| tag | 判断当前 PC 是否与表项属于同一地址 |
| kind | 区分条件分支、JAL、CALL、RET 和间接控制转移 |
| target | 控制转移指令的目标地址 |

固定 32 位、128 项 BTB 的当前代码保留了 PC 高位折叠规则  
折叠只作用于索引位，标签仍然单独比较  
该规则是固定参数下的地址组织方式，不是运行时选择项

### 6.2 BHT 和 GShare

BHT 的每一项是两位饱和计数器

| 计数器状态 | 方向 |
| --- | --- |
| STRONG_NOT_TAKEN | 强预测不跳转 |
| WEAK_NOT_TAKEN | 弱预测不跳转 |
| WEAK_TAKEN | 弱预测跳转 |
| STRONG_TAKEN | 强预测跳转 |

条件分支完成后，计数器根据 real_taken_i 加一或减一，并在两端饱和  
索引由对齐后的 PC 位和全局历史按位异或得到

    bht_index = aligned_pc_bits XOR folded_ghr

当前 RTL 中有 bht、bht_alt 和 bht_successor 三个读副本  
它们写入相同的真实结果，但在同一拍使用不同 PC 和不同全局历史查询

BHT 的更新不要求条件分支实际跳转  
预测跳转和实际不跳转时，BHT 仍然会收到一次“不跳转”训练  
这点与 BTB 的写入条件不同

### 6.3 全局历史寄存器 GHR

GHR 记录最近若干次控制转移的实际方向  
当前更新方式是将 real_taken_i 移入历史寄存器，具体位方向由 RTL 中的 ghr_after_update 定义

GHR 参与两类工作

1. 与 PC 组合生成 BHT 索引
2. 与 PC 及历史长度组合生成 TAGE 的索引和标签

预测结果携带 pred_ghr_o，指令进入 EXU 后再由 BRU 通过 bp_enh_update_ghr_o 送回训练路径  
这样 TAGE 更新能够使用产生该预测时的历史，而不是使用更晚时刻已经改变的 GHR

### 6.4 循环预测器

循环预测器只对反向条件分支进行训练  
每一项主要保存

| 数据 | 含义 |
| --- | --- |
| loop_valid | 表项是否有效 |
| loop_tag | 判断当前反向分支是否对应此项 |
| loop_trip | 已观察到的循环总次数 |
| loop_iter | 当前已经进行到第几次 |
| loop_conf | 当前次数模式是否足够可信 |

当命中且置信度足够时，循环预测器根据 loop_iter 是否到达 loop_trip-1 决定本次是否跳转  
循环预测器结果优先于 BHT 或 TAGE 的基础方向结果  
它适合修正“前若干次都跳转、最后一次不跳转”这类普通两位计数器不容易精确表示的模式

### 6.5 RAS

RAS 保存 CALL 或 ICALL 的返回地址

- CALL 或 ICALL 执行时，把 update_next_i 写入栈顶并增加栈指针
- RET 执行时，减少栈指针
- 预测 RET 时，若栈非空，使用栈顶地址作为目标
- 栈为空时，使用 BTB 目标作为保底地址

RAS 只负责返回地址的快速预测，不负责确认返回地址正确  
BRU 仍会比较实际 JALR 目标和 pred_target_i

### 6.6 TAGE

TAGE 是可选的多历史长度方向预测器  
每张表使用不同的历史长度，并使用 PC 与 GHR 形成索引和标签  
一张表的表项通常包含

- 标签
- 两位方向计数器
- 有效位
- 两位有用程度计数器

预测时，TAGE 从最长历史表开始寻找有效标签命中项  
命中项称为当前提供方向的表项，较短历史表或基础 BHT 可作为备用方向  
有用程度会影响新表项分配，避免频繁覆盖仍有价值的预测

当前 RTL 中 TAGE 的每张表由 enhanced_bpu_tage_lutram 包装  
该包装为同一表提供四个独立读副本

| 读副本 | 地址来源 | 用途 |
| --- | --- | --- |
| pred_entry | 当前查询路索引 | 当前 PC 预测 |
| alt_pred_entry | 备用查询路索引 | 相反方向 PC 预测 |
| successor_pred_entry | 下一地址查询路索引 | 目标处的连续预测 |
| update_entry | 训练 PC 索引 | 读取真实结果对应的旧表项 |

四个副本接收相同写入  
同一拍发生写入和读取且索引相同，RTL 通过旁路直接把待写数据送给对应读出，避免训练后的新状态要等额外一拍才可见

## 7. 为什么需要三条查询路

这是理解当前增强 BPU 的关键

### 7.1 当前查询路

当前查询路使用 predictor_pc

它查询

- btb_entry
- bht
- 各张 TAGE 表的 pred_entry
- 循环预测表的当前索引
- RAS 当前栈顶

当前查询路回答“当前准备处理的 PC 应该往哪里走”

### 7.2 备用查询路

备用查询路使用 alternate_predictor_pc 和 alternate_predictor_ghr  
这两个值由 dispatch 根据已经保存的预测方向计算，并随指令一起寄存

固定 32 位条件分支的两条相反方向地址是

| 已保存的预测方向 | 正常地址 | 相反方向地址 |
| --- | --- | --- |
| 预测跳转 | BTB 预测目标 | 当前分支的顺序地址 branch_pc+4 |
| 预测不跳转 | 当前分支的顺序地址 branch_pc+4 | BTB 预测目标 |

因此，备用地址不是“当前 PC 再查一次”  
它是当前条件分支的另一条实际可能路径

备用查询路同时使用备用 GHR  
原因是当前分支跳转和不跳转会产生不同的历史序列  
如果只替换 PC 而不替换 GHR，备用方向处的 BHT 或 TAGE 查询可能使用错误的历史

### 7.3 下一地址查询路

下一地址查询路使用当前已经选出的预测目标地址

例如

    当前分支 PC       = 0x100
    BTB 目标地址      = 0x200
    当前顺序地址      = 0x104

如果预测 0x100 跳转，下一地址查询路查询 0x200  
如果预测 0x100 不跳转，下一地址查询路查询 0x104

该查询的目的不是修改当前分支的方向，而是提前得到目标处下一条控制转移的预测  
如果 0x200 处又是一个预测跳转，IFU 可以继续使用第二个目标，形成连续的预测跳转

### 7.4 为什么只查当前 PC 会损失什么

只查当前 PC 在功能上可以完成一次预测，但当前分支完成选择后，下一周期才能知道下一地址处是否有控制转移  
这样会带来以下代价

1. 每次预测跳转后，目标处的预测要晚一拍开始
2. 连续 JAL、跳转表或循环中的多次跳转不能连续提供目标
3. 条件方向错误发生时，IFU 需要重新访问另一条路径，而不是直接使用已经查好的备用结果
4. 为弥补延迟，可能需要增加额外前瞻级或更宽的地址选择器

三条查询路的作用分别是“当前分支”“当前分支的另一方向”和“当前选中地址的下一次预测”，三者承担的时间位置不同，不能简单视为重复读取

## 8. 一次预测是怎样产生的

以下按固定 32 位路径说明

### 8.1 形成查询 PC

IFU 通过 enhanced_predict_pc 接口把当前预测位置送给 BPU

- 非压缩模式：enhanced_predict_pc = pc，但该输入只代表 IFU 当前 PC，不是当前非压缩主查询的直接 RAM 索引
- 压缩模式：enhanced_predict_pc = pred_inst_addr，并由直接查询路径使用该地址

固定 32 位模式下，主查询索引来自 BPU 内部的 predictor_pc
该地址由已经寄存的预测结果继续计算，具体关系在 8.6 节说明  
AXI 未准备好或 IFU 暂停时，lookup_advance_i 可以阻止预测数据寄存器前进，但不应改变表的异步读地址

### 8.2 BTB 索引和标签比较

BPU 从 PC 中取对齐后的索引位，并在固定 128 项非压缩配置下按既有规则折叠部分地址位  
同时从 PC 高位取标签，与 BTB 表项标签比较

只有以下条件全部成立才算 btb_hit

    btb_init_done
    AND btb_entry.valid
    AND btb_entry.tag == pc_tag

未命中时，BPU 不产生控制转移预测，顺序地址继续作为默认下一地址

### 8.3 得到条件方向

当 BTB 类别为 BPKIND_BRANCH 时，方向选择顺序为

    循环预测器可信结果
        > TAGE 结果
        > BHT 结果或静态 backward 提示
        > 不跳转默认值

当 BHT 计数器处于弱状态时，当前实现还会结合 BTB 保存的 backward 位形成基础方向提示  
启用 TAGE 后，TAGE 负责基础方向；循环预测器命中且可信时覆盖 TAGE 方向

### 8.4 得到目标地址

不同类别的目标地址来源如下

- 条件分支：btb_hit_target
- JAL 和 CALL：btb_hit_target
- RET：RAS 栈顶，RAS 为空时为 btb_hit_target
- INDIRECT 和 ICALL：btb_hit_target

这里的 BTB 目标是预测阶段早先训练得到的地址  
它不是本次 EXU 正在计算的 ALU 结果

### 8.5 形成预测输出

BPU 输出的主要信号含义如下

| 输出 | 含义 |
| --- | --- |
| branch_taken_o | 当前已经选中的控制转移是否预测跳转 |
| branch_addr_o | 当前预测使用的目标地址 |
| lookahead_taken_o | IFU 形成下一次查询 PC 时使用的方向 |
| lookahead_target_o | 预测跳转时使用的目标地址 |
| lookahead_sequential_o | 预测不跳转时使用的顺序地址 |
| pred_taken_o | 随当前指令保存的方向预测 |
| is_pred_branch_o | 随当前指令保存的条件分支预测标志 |
| is_pred_jalr_o | 随当前指令保存的 JALR、RET 或间接跳转类别标志 |
| pred_target_o | 随当前指令保存的目标地址 |
| pred_ghr_o | 产生该预测时使用的 GHR |

IFU 使用

    normal_predict_pc =
        lookahead_taken ? lookahead_target : lookahead_sequential

这三个输出用于形成预测控制和保存当前指令的预测信息  
固定 32 位模式下，IFU 的实际预测 PC 更新使用 branch_taken_o 和 branch_addr_o，经 ifetch_generic_predict、predict_jump_addr_i 和 ifu_ifetch 的 pc_nxt 完成  
normal_predict_pc 当前连接到 enhanced_bpu 的 pc_next_i，但 pc_next_i 在 enhanced_bpu.sv 中没有参与查询或 PC 选择，因此不能把 normal_predict_pc 视为当前 AXI 地址来源

### 8.6 当前固定 32 位路径的真实查询状态

这一节专门说明当前 RTL 中最容易误解的地址关系

固定 32 位增强路径有四类地址输入或内部地址

| 地址 | 当前用途 |
| --- | --- |
| pc_i | IFU 当前维护的 PC，非压缩主查询不直接使用它作为 RAM 索引 |
| predictor_pc | 当前查询路的索引地址，用于 BTB、BHT、TAGE 和循环表 |
| alternate_predictor_pc | dispatch 提供的条件分支相反方向地址 |
| successor_predictor_lookup_pc | 当前预测目标处的查询地址，用于下一地址查询表 |

正常查询路的地址关系如下

    lookup_pred_sequential_r
             |
             v
    normal_lookup_sequential
             |
             v
    selected_lookup_sequential
             |
             v
    predictor_pc
             |
             +--> BTB 索引和标签
             +--> BHT 索引
             +--> TAGE 索引和标签
             +--> 循环预测表索引

正常情况下，normal_lookup_sequential 直接来自 lookup_pred_sequential_r  
只有普通跳转地址修正已经在 IFU PC 寄存位置登记后，lookup_recovery_valid_i 才会让它暂时改用 lookup_recovery_sequential_i

下一地址查询路的关系如下

    已寄存的当前目标
             |
             v
    normal_lookup_target
             |
             v
    successor_predictor_lookup_pc
             |
             +--> successor BTB 索引和标签
             +--> successor BHT 索引
             +--> successor TAGE 索引和标签
             +--> successor 循环表索引

RET 是一个特殊情况  
normal_lookup_target 需要在 BTB 目标和 RAS 栈顶之间选择，下一地址查询必须使用选择后的返回地址，而不能只使用 BTB 原始 target

### 8.7 lookup_*_r 如何产生下一次 predictor_pc

BPU 不直接把当前 pc_i 作为下一次查表地址，而是把一次查表的结果保存到 lookup_*_r，再由这些寄存器产生下一次地址

在一次正常查询推进中，BPU 同时准备两个地址候选

    predictor_pc                  = 当前预测对象的顺序候选
    successor_predictor_lookup_pc = 当前预测对象的目标候选

当前预测对象的方向已经由 selected_lookup_taken 给出后，BPU 用 capture_successor_lane 选择下一条真正要接续的预测状态

    capture_successor_lane = selected_lookup_match && selected_lookup_taken

如果当前预测为跳转

    capture_predictor_pc = successor_predictor_pc
    保存 successor BTB/BHT/TAGE 查询结果

如果当前预测为不跳转

    capture_predictor_pc = predictor_pc
    保存正常顺序查询结果

随后在 lookup_advance_i 有效的时钟沿保存

- lookup_pred_sequential_r
- lookup_pred_target_r
- lookup_pred_btb_valid_r
- lookup_pred_btb_tag_match_r
- lookup_pred_branch_kind_r
- lookup_pred_unconditional_kind_r
- lookup_pred_jalr_kind_r
- lookup_pred_ghr_r
- lookup_tage_normal_context_r
- lookup_tage_successor_context_r
- lookup_tage_successor_selected_r

下一周期，selected_lookup_* 从这些寄存器取值，branch_taken_o 和 branch_addr_o 就代表已经选中的下一条预测对象

因此，successor 表项不会单独作为第三个 PC 输出  
它的结果会在 capture_successor_lane 有效时进入 lookup_*_r，随后成为下一周期可见的普通预测状态

### 8.8 固定 32 位路径的逐周期例子

假设当前预测对象为 P

    P 的顺序地址 = S
    P 的预测目标 = T
    T 的预测目标 = U

在周期 N 的组合阶段

1. lookup_*_r 提供 P 的已寄存预测结果
2. branch_taken_o 和 branch_addr_o 告诉 IFU P 是否跳转以及目标是否为 T
3. predictor_pc 查询 S
4. successor_predictor_lookup_pc 查询 T

如果 P 预测跳转，周期 N 的时钟沿同时发生两件事

    IFU：pc_r 写入 T
    BPU：把 T 查询到的预测结果写入 lookup_*_r

周期 N+1 开始时

    IFU 的 pc 已经是 T
    BPU 的 branch_taken_o 和 branch_addr_o 已经对应 T

如果 T 预测跳转，周期 N+1 的时钟沿可以把 IFU PC 更新为 U

这个过程并没有先读取 P、等结果出来后再读取 T
P 的已保存预测状态和 S/T 两条新的表读地址在周期 N 是并行存在的

如果删除 successor，但不改变 predictor_pc 的产生方式，P 预测跳转时 BPU 将无法在周期 N 的时钟沿把 T 的查询结果保存为下一状态  
要删除 successor，必须改成周期 N+1 直接使用 pc_i=T 开始查表，并接受 T 的预测在更晚周期才可见

### 8.9 alternate 的保存和选择

alternate_predictor_pc 直接来自 lookahead_alt_pc_i  
在 dispatch 已经确定当前条件分支和相反方向地址后，BPU 对该地址独立查询 BTB、BHT、TAGE、循环表和 RAS

当 lookahead_alt_valid_i 有效时，BPU 保存

- alt_lookup_pred_sequential_r
- alt_lookup_pred_target_r
- alt_lookup_pred_btb_valid_r
- alt_lookup_pred_btb_tag_match_r
- alt_lookup_pred_branch_kind_r
- alt_lookup_pred_unconditional_kind_r
- alt_lookup_pred_jalr_kind_r
- alt_lookup_pred_ghr_r
- alt_lookup_tage_context_r
- alt_successor_lookup_pc_r
- alt_successor_lookup_btb_idx_r

正常预测时，selected_lookup_* 使用 normal 查询状态  
条件方向错误时，IFU 产生 lookahead_alt_select_i，BPU 在时钟沿设置 alt_lookup_selected_r  
随后 selected_lookup_* 改用 alt 查询状态，IFU 不需要等修正后的 PC 重新完成一次完整预测查询

因此 alternate 也不是额外的 PC 输出  
它是条件方向错误后可以直接接管的另一组预测状态

### 8.10 这是不是两次串行查表

不是下面这种串行关系

    先查 P
    得到 T
    再查 T

当前实现的关系是

    已寄存的 P 预测结果
          |
          +--> normal 查询 S
          |
          +--> successor 查询 T

两个查询使用不同读地址，在同一周期并行进行  
时钟沿只选择哪一组结果写回 lookup_*_r

从程序地址顺序看，P、T、U 当然会在不同周期依次成为当前预测对象  
但从表访问实现看，P 的预测状态不是在同周期重新读出，T 的预测也不是等 P 的 RAM 读取完成后才开始，而是已经提前进行

### 8.11 如果改成单路查询，需要承担什么变化

可以把固定 32 位路径改成以下更简单的结构

    当前 PC = pc_i
    当前周期查询 pc_i
    时钟沿把预测目标写入 PC
    下一周期以目标 PC 再查询

这种结构可以删除 successor 查询路和相应表副本，也可以删除部分 lookup_successor 状态  
但必须同时处理以下变化

1. predictor_pc 改为 pc_i
2. `lookup_*_r` 不再提前保存目标处预测结果
3. IFU PC 和 BPU 查询结果的周期对应关系重新定义
4. 连续跳转的目标预测晚一拍
5. 条件方向错误后需要重新查询修正地址
6. AXI 请求槽中的预测字段需要重新确认保存时刻

alternate 也可以用相同方法删除  
条件方向错误时直接把修正后的 PC 送回单路查询，但恢复后的预测状态至少晚一个查询周期

所以，当前三路设计的必要性是微结构层面的，不是算法正确性层面的  
如果目标是减小面积，单路查询是可行方向，但不能只删除三个 RAM 实例而保留现有寄存状态和控制选择

### 8.12 复位后的启动地址和预测状态接力

预测状态接力必须有初始地址，当前实现的初始地址来自两个不同位置

| 对象 | 复位值 | 作用 |
| --- | --- | --- |
| IFU 的 pc_r | PC_RESET_ADDR | 第一个 AXI 取指请求使用的实际 PC |
| lookup_pred_sequential_r | PC_RESET_ADDR + 4 | BPU 第一轮非压缩主查询地址 |
| lookup_pred_target_r | PC_RESET_ADDR + 4 | 复位期间的安全目标值，配合无效控制使用 |
| lookup_pred_valid_r | 0 | 禁止复位后的第一轮寄存状态直接产生控制转移预测 |
| alt_lookup_pred_valid_r | 0 | 启动阶段没有备用条件分支查询 |
| GHR | 0 | 启动时没有历史方向 |

PC_RESET_ADDR 在当前配置中为 0x8000_0000  
因此复位释放后的起始状态近似为

    IFU pc_r                    = 0x8000_0000
    BPU lookup_pred_sequential_r = 0x8000_0004
    BPU lookup_pred_valid_r       = 0

### 8.13 复位释放后的第一轮查询

复位释放后、AXI 地址通道尚未接受第一个请求时

1. IFU 的 pc 仍为 PC_RESET_ADDR
2. BPU 的 predictor_pc 由 lookup_pred_sequential_r 提供，为 PC_RESET_ADDR+4
3. BPU 开始读取 PC_RESET_ADDR+4 对应的 BTB、BHT、TAGE 和循环表，但此时表初始化未完成，读出结果不能形成有效命中
4. 因为 lookup_pred_valid_r 为 0，selected_lookup_match 为假
5. BPU 不对 PC_RESET_ADDR 产生有效控制转移预测

当第一个 AXI 地址请求握手成功时，lookup_advance_i 同时有效  
IFU 在时钟沿将 PC 从 PC_RESET_ADDR 推进到 PC_RESET_ADDR+4  
BPU 在同一个时钟沿把此前已经读取的 PC_RESET_ADDR+4 查询结果写入 lookup_*_r

下一周期开始时

    IFU pc                 = PC_RESET_ADDR + 4
    BPU lookup_*_r          = PC_RESET_ADDR + 4 对应的查询状态
    BPU branch_taken_o      = 0
    BPU is_pred_branch_o    = 0
    BPU pred_target_o       = 安全默认值或无效表项中的目标字段

这样，第一条取指请求使用复位 PC，BPU 同时建立从复位 PC+4 开始的第一组查询状态  
PC_RESET_ADDR+4 只是前瞻查询流水的启动种子，不代表已有有效预测，也不代表 BTB 已经命中

### 8.14 AXI 未准备好时的启动行为

如果第一个周期 M_AXI_ARREADY 为低

- IFU 由于 AXI 背压保持 PC_RESET_ADDR
- lookup_advance_i 为低，BPU 不更新顺序地址、目标和表查询字段，但 lookup_pred_valid_r 会在复位后的第一个时钟沿按当前 RTL 被置为 1
- predictor_pc 仍保持由初始 lookup_pred_sequential_r 形成的 PC_RESET_ADDR+4
- BPU 不会因为重复等待而连续推进预测状态

等到第一个 AXI 地址请求真正握手时，IFU 和 BPU 才在同一个时钟沿分别推进实际 PC 和预测状态  
因此 AXI 背压不会造成“IFU 已经取到下一条指令，但 BPU 预测状态没有对应上”的启动错位

### 8.15 启动地址和表初始化是两件事

复位种子只解决查询流水从哪个地址开始  
BTB、BHT 和 TAGE 的初始化状态另由各自的初始化索引和完成标志控制

- btb_init_done 未完成时，BTB 不允许命中
- bht_init_done 未完成时，BHT 使用 WEAK_NOT_TAKEN
- TAGE 初始化未完成时，TAGE 命中不能参与最终方向
- GHR 从零开始，第一次真实控制转移训练后才获得有效历史

因此启动初期不可能凭空产生有效 BPU 命中，实际过程是

    复位释放
      -> 用 PC_RESET_ADDR 发起第一个取指请求
      -> 用 PC_RESET_ADDR+4 启动 BPU 查询状态
      -> 等待 BTB/BHT/TAGE 初始化
      -> 执行控制转移并写入训练结果
      -> 后续再次访问相同控制转移 PC 时才可能命中

启动初期可能出现以下情况

    predictor_pc 已经开始读取
    但 BTB 尚未允许命中
    BHT 暂时给出弱不跳转
    TAGE 暂时不能提供方向

这不会产生未初始化的跳转目标，因为有效预测还必须同时满足表初始化完成、表项有效和标签命中

### 8.16 查询寄存器有效与 BTB 命中的区别

lookup_pred_valid_r 表示 lookup_*_r 是否已经有一组可以继续使用的查询状态，不表示 BTB 已经命中  
复位时 lookup_pred_valid_r 为 0  
复位释放后的非压缩时序块会在每个非复位时钟沿执行

    lookup_pred_valid_r <= 1'b1

因此，除复位期间外，即使 BTB 未命中，lookup_pred_valid_r 通常仍为 1

真正的 BTB 命中由以下状态共同决定

    lookup_pred_hit_r =
        lookup_pred_btb_valid_r &&
        lookup_pred_btb_tag_match_r

这些状态在 lookup_advance_i 有效时由当前查询结果捕获

| 状态 | 含义 |
| --- | --- |
| lookup_pred_valid_r | 查询寄存器是否可以继续参与流水推进 |
| lookup_pred_btb_valid_r | 对应读出的 BTB 表项有效，且初始化资格已满足 |
| lookup_pred_btb_tag_match_r | 该 BTB 表项标签是否与查询 PC 相等 |
| lookup_pred_hit_r | 有效位和标签都满足，当前查询真正命中 BTB |

因此，BTB 未命中时通常是

    lookup_pred_valid_r       = 1
    lookup_pred_btb_valid_r   = 0 或 lookup_pred_btb_tag_match_r = 0
    lookup_pred_hit_r         = 0
    lookup_pred_taken_r       = 0

lookup_pred_taken_r 和 lookup_pred_branch_r 都以 lookup_pred_hit_r 为前提，所以 BTB 未命中不会产生跳转预测  
lookup_pred_target_r 或 branch_addr_o 在未命中时可能仍携带捕获到的无效目标字段，但由于 branch_taken_o、pred_taken_o 和 is_pred_branch_o 为 0，使用方不能把该目标当作有效跳转地址

selected_lookup_match 与 lookup_pred_hit_r 也不是同一个状态  
前者表示当前哪组查询寄存器可以被选择，后者表示这组寄存器中的 BTB 是否真正命中  
这样设计是为了让 BTB 未命中时仍能保存顺序查询状态，继续沿 PC+4 推进，而不是因为一次 BTB 未命中就停止整个查询流水

### 8.17 BTB 未命中时 lookup_pred_sequential_r 与 IFU PC 的同步

在固定 32 位、没有暂停、没有普通地址修正、没有 alternate 选择的正常路径中，当前设计保持以下关系

    lookup_pred_sequential_r = pc + 4
    predictor_pc              = lookup_pred_sequential_r

这里的 lookup_pred_sequential_r 不是当前 PC，而是当前 PC 的顺序下一地址  
当前 PC 对应的预测结果已经保存在 lookup_*_r 中，predictor_pc 用来提前查询下一条顺序候选

### 8.18 启动时的数值变化

设 R 为 PC_RESET_ADDR，且 BTB 没有命中

复位期间

    IFU pc_r                    = R
    lookup_pred_sequential_r   = R + 4
    predictor_pc                = R + 4
    lookup_pred_valid_r         = 0
    lookup_pred_hit_r           = 0

第一个 AXI 请求握手的时钟沿

    IFU pc_r                    <= R + 4
    lookup_pred_sequential_r   <= R + 8
    lookup_*_r                  <= R + 4 对应的无命中查询结果

lookup_pred_sequential_r 变成 R+8 的原因是当前查询地址为 R+4，BTB 未命中时必须沿该地址的顺序方向继续查询下一地址  
因此在下一个周期

    IFU pc                    = R + 4
    lookup_pred_sequential_r  = R + 8
    predictor_pc              = R + 8

此时 lookup_*_r 描述 R+4 的查询结果，而 predictor_pc 已经开始为 R+8 查询表  
两者正好保持“当前预测状态”和“下一次查表地址”的一拍前瞻关系

### 8.19 BTB 未命中时为什么不会破坏同步

BTB 未命中时，lookup_pred_hit_r 为 0，因而 selected_lookup_taken 为 0  
于是

    capture_successor_lane = 0
    capture_predictor_sequential_pc = predictor_pc + 4

IFU 看到 branch_taken_o 为 0，也沿顺序地址推进

    IFU pc 下一周期 = pc + 4
    BPU lookup_pred_sequential_r 下一周期 = predictor_pc + 4

由于正常情况下 predictor_pc 等于当前 pc+4，所以两边的数值变化相同，仍然满足

    lookup_pred_sequential_r = IFU pc + 4

### 8.20 BTB 命中并预测跳转时的同步

当当前预测对象 P 命中 BTB 且预测跳转到 T 时

    IFU pc 下一周期 = T
    capture_successor_lane = 1
    lookup_pred_sequential_r 下一周期 = T + 4

此时 BPU 保存 successor 查询到的 T 预测状态，下一周期 lookup_*_r 描述 T
同时 lookup_pred_sequential_r 为 T+4，仍然满足当前 PC 加 4 的关系

因此，无论当前 BTB 未命中、命中但不跳，还是命中并跳转，BPU 都不是通过“命中状态”更新顺序寄存器，而是通过最终选中的地址候选更新  
BTB 未命中只是让选择结果固定为顺序路，不会阻止 lookup_pred_sequential_r 继续推进

### 8.21 AXI 背压和跳转修正对同步关系的影响

AXI 未准备好时，IFU 不推进 pc，lookup_advance_i 也为 0，BPU 不推进顺序地址寄存器  
普通地址修正已经写入 IFU PC 后，BPU 使用 lookup_recovery_valid_i 和 lookup_recovery_sequential_i 屏蔽旧查询状态  
固定 32 位条件方向错误则使用已经保存的 alternate 状态，不把较晚的 BRU 地址重新接到 BPU RAM 的读地址

因此，正常顺序推进使用

    pc + 4

预测跳转使用

    target + 4

暂停或普通修正使用已经寄存的 IFU 恢复状态  
这几种情况共同保证 IFU 当前 PC 与 BPU 当前预测状态、下一次查表地址保持周期对应

## 9. 三个地址的具体例子

假设当前已经寄存的预测对象 P 为一个条件分支，BTB 命中目标为 0x200，固定 32 位顺序地址为 0x104  
因此

    P 的顺序候选 = 0x104
    P 的目标候选 = 0x200

### 9.1 预测跳转，实际也跳转

1. lookup_*_r 已经保存 P 的方向和目标预测
2. branch_taken_o 表示 P 预测跳转，branch_addr_o 为 0x200
3. 当前查询路查询 0x104
4. 下一地址查询路并行查询 0x200
5. 时钟沿到来时，IFU 将 PC 更新为 0x200，BPU 将 0x200 的预测结果写入 lookup_*_r
6. 下一周期 BPU 输出已经对应 0x200 的预测结果
7. BRU 最终确认实际目标是否仍为 0x200

如果 BRU 发现目标不是 0x200，这属于目标地址错误，不属于方向错误  
此时使用通用 BRU 修正地址，该地址来自本次执行结果

### 9.2 预测不跳转，实际跳转

1. lookup_*_r 保存的 P 方向为不跳转
2. 当前查询路查询顺序地址 0x104
3. dispatch 提前提供相反方向地址 0x200
4. alternate 查询路查询 0x200，并把结果保存到 alt_lookup_*_r
5. 正常预测使 IFU 继续沿 0x104 取指
6. BRU 发现实际跳转后发出 cond_taken_redirect_o
7. IFU 将 PC 修正为 0x200，BPU 同时选择已经保存的 alternate 查询状态
8. BPU 不需要等修正 PC 进入普通查询路后再重新完成第一次表查询

### 9.3 预测跳转，实际不跳转

1. lookup_*_r 保存的 P 方向为跳转，目标为 0x200
2. 当前查询路查询顺序地址 0x104
3. 下一地址查询路查询 0x200
4. dispatch 提前提供相反方向地址 0x104，并保存该地址的 alternate 查询结果
5. 正常预测使 IFU 向 0x200 取指
6. BRU 发现条件比较结果为不跳转后发出 cond_rollback_redirect_o
7. IFU 将 PC 修正为 0x104，BPU 同时选择 alternate 查询状态
8. 错误路径上的取指请求和指令由既有清除控制取消

## 10. 固定 32 位前瞻路径的寄存行为

### 10.1 为什么需要前瞻寄存器

固定 32 位路径同时包含 BTB 标签比较、BHT 或 TAGE 方向选择、类别译码、目标选择和下一地址形成  
如果所有结果都直接组合返回 IFU，预测地址和预测信息会形成很宽的组合路径

当前 lookup_*_r 已经保存当前预测对象的方向、目标和类别  
因此下一次查询并不是再次读取当前 PC，而是同时准备当前预测对象的两个可能下一地址

    正常查询路       = 当前对象的顺序地址
    下一地址查询路   = 当前对象的预测目标地址

时钟沿根据当前方向选择其中一路写回 lookup_*_r  
这使 IFU PC 更新和 BPU 下一状态保存发生在同一个时钟沿

当前 RTL 将以下结果保存到查询寄存器

- BTB 有效和标签命中结果
- 控制转移类别
- 目标地址
- RAS 返回目标
- 方向预测上下文
- 当前预测 GHR
- 下一地址的 BTB 索引

下一拍由这些寄存结果重建预测结果  
这样 BRU 的较晚恢复事件不会直接进入 BPU RAM 的地址输入

### 10.2 lookup_advance_i 的含义

IFU 用下式产生 normal_lookup_advance

    normal_lookup_advance = !stall_pc && M_AXI_ARREADY

它表示当前取指请求已经可以继续推进，允许 BPU 保存对应的查询结果  
它不是“允许改变预测表读地址”的信号

当 AXI 地址通道没有准备好时

- 当前 PC 仍按照 IFU 的暂停规则保持
- BPU 的表读地址保持由当前预测状态决定
- 已保存的预测结果不被新的无效请求覆盖

### 10.3 通用恢复后的抑制

通用 BRU 修正或中断写入 IFU PC 后，normal_recovery_valid 在下一拍才反馈给 BPU  
BPU 在看到该标志时，暂时禁止使用已经过期的普通查询结果，并以修正后的顺序地址继续查询

直接条件方向错误使用备用查询路时，不置位这条普通恢复标志  
因为备用地址和备用预测已经提前保存，可以直接切换到备用结果，不需要把正常前瞻结果全部丢弃并等待新查询

## 11. 条件分支的备用地址从哪里来

### 11.1 dispatch 的职责

dispatch 识别六类直接条件分支

- BEQ
- BNE
- BLT
- BLTU
- BGE
- BGEU

它根据当前分支 PC、分支立即数和已经保存的 pred_taken 计算另一方向地址

固定 32 位模式下

    branch_sequential = branch_pc + 4
    branch_target     = branch_pc + sign_extended_imm

然后按 pred_taken 选择

    pred_taken = 1  -> alternate_pc = branch_sequential
    pred_taken = 0  -> alternate_pc = branch_target

同时，dispatch 根据当前预测方向形成备用 GHR，并将 alternate_pc 和 alternate_ghr 保存到 dispatch 流水寄存器  
因此，BRU 不需要在恢复时重新计算另一方向 PC

### 11.2 为什么备用 PC 不是简单的当前 PC

当前 PC 是分支指令自身的地址  
备用 PC 是该分支完成方向选择后，另一条可能执行路径的入口地址

例如

    分支 PC       = 0x100
    分支目标      = 0x180
    顺序地址      = 0x104
    预测跳转      = 1

那么

    当前分支 PC   = 0x100
    正常下一地址  = 0x180
    备用下一地址  = 0x104

如果错误地只用当前 PC 查询，恢复时得到的仍然是分支自身的表项，而不是实际需要继续取指的顺序路径

## 12. 条件方向错误的地址和控制关系

### 12.1 两个条件事件

exu_bru 产生两个互斥的窄事件

| 事件 | 条件 | 统一 jump_addr_o 的值 |
| --- | --- | --- |
| cond_taken_redirect_o | 预测不跳转，实际跳转 | bjp_adder_result_i |
| cond_rollback_redirect_o | 预测跳转，实际不跳转 | bjp_next_pc |

两个事件只说明“哪一种方向错误发生了”  
地址仍复用 jump_addr_o，不再增加另一组条件地址总线

### 12.2 IFU 内部的选择

ifu.sv 对固定 32 位增强模式下的条件恢复使用以下原则

- 条件事件有效时，lookahead_alt_select 选择已经保存的备用预测数据
- ifetch_resolved_jump_addr 使用备用 PC
- 备用 PC 必须与 BRU 的统一 resolved_jump_addr_i 相等
- 普通恢复标志只处理通用地址修正和中断
- 条件事件仍然参与 IFU PC 修正和错误路径清除

ifu_ifetch 的 PC 优先级为

    中断地址
      > 统一 BRU 修正地址
      > 普通预测地址
      > AXI 背压时保持当前 PC
      > 顺序地址

所以“条件专用事件”和“通用恢复地址”不是两套互相独立的地址计算  
前者区分方向错误类型并选择备用查询结果，后者提供统一地址值并保持 IFU 的既有接口

### 12.3 为什么不把条件地址另做两条总线

对“实际跳转”与“实际不跳转”各做一条 32 位地址总线，会增加

- BRU 到 core_top 的两组地址连接
- IFU 的额外地址选择器
- BPU 或 IFU 中更多宽寄存器输入
- 条件结果到宽地址网络的组合路径

当前实现保留两个一位事件，把地址合并为一条 jump_addr_o  
BRU 已经根据真实方向选择 bjp_adder_result_i 或 bjp_next_pc，IFU 只需要按照统一接口使用该结果

## 13. 预测信息怎样随指令到达 EXU

### 13.1 预测信息不是 AXI 数据的一部分

AXI 返回的指令数据只包含取回的指令内容  
BPU 产生的方向、类别、目标和 GHR 需要与对应指令保持一致，所以 IFU 另行保存以下字段

- fetch_pred_taken
- fetch_is_pred_branch
- fetch_is_pred_jalr
- fetch_pred_target
- fetch_pred_ghr

### 13.2 非压缩模式的双槽保存

增强 BPU 在非压缩模式下建立两个双槽数组

1. 地址请求槽：在 AXI 地址请求被接受时保存当前预测信息
2. 指令响应槽：在地址与指令响应转移时复制对应槽内容

地址槽和指令槽通过 IFU AXI 主模块提供的读写指针同步  
响应到达后，BPU 输出与该指令对应的预测字段，而不是直接读取当前 PC 的最新预测

这样即使 AXI 响应晚于请求，预测信息仍和指令保持对应

### 13.3 AXI 地址的真实来源

核心关系是

    ifu_ifetch 选择 pc_nxt
            |
            v
    IFU 保存 pc
            |
            v
    ifu_axi_master.pc_i
            |
            v
    M_AXI_ARADDR = pc_i

固定 32 位增强模式下，预测目标通过 branch_taken_o 和 branch_addr_o 进入 IFU 的预测跳转选择  
BRU 真实目标通过 resolved_jump_addr_i 进入 IFU 的地址修正选择  
两者都必须先经过 IFU 的 PC 选择和寄存，再成为 AXI 地址

normal_predict_pc 当前只是 IFU 与 enhanced_bpu 之间保留的 pc_next_i 接口输入  
当前 enhanced_bpu.sv 没有读取 pc_next_i，因此它不是实际 AXI 地址来源，也不是固定 32 位主查询索引

## 14. dispatch、EXU 和 BRU 的配合

### 14.1 dispatch 保存什么

dispatch 将 BPU 输出随指令保存，至少包括

- pred_taken
- is_pred_branch
- is_pred_jalr
- pred_target
- pred_ghr
- 条件分支备用 PC
- 条件分支备用 GHR

这些字段必须和具体指令一起推进  
不能在 EXU 读取时重新以当前全局 GHR 查询，因为中间可能已经有其他控制转移改变 GHR

### 14.2 BRU 如何判断预测是否正确

对条件分支，BRU 比较

- 实际条件结果 cond_branch_taken_i
- 保存的方向 pred_taken_i

对 JAL、JALR、RET 和间接跳转，BRU 还比较实际目标和 pred_target_i

主要错误类型如下

| 错误类型 | 典型条件 | 处理方式 |
| --- | --- | --- |
| 方向错误，预测不跳实际跳 | !pred_taken_i && cond_branch_taken | 条件专用事件，使用分支真实目标 |
| 方向错误，预测跳实际不跳 | pred_taken_i && !cond_branch_taken | 条件专用事件，使用分支顺序地址 |
| 目标地址错误 | 预测跳且真实目标不等于 pred_target_i | 通用 BRU 地址修正 |
| 未预测到 JAL/JALR | 实际是控制转移但没有相应预测 | 通用 BRU 地址修正 |
| fence 等系统指令导致取指位置改变 | sys_op_fence_i | 通用 BRU 地址修正 |
| 目标未对齐或中断 | 对应异常或中断有效 | 按 IFU 更高优先级规则处理 |

### 14.3 为什么 EXU 还要寄存训练信息

exu_bru 产生增强 BPU 更新字段后，exu.sv 在增强配置下再寄存一拍

寄存字段包括

- bp_enh_update_valid
- bp_enh_update_pc
- bp_enh_update_target
- bp_enh_update_next
- bp_enh_update_kind
- bp_enh_update_taken
- bp_enh_update_ghr

这一步保证训练字段相互对应，并使 BPU 的宽表写入不直接依赖 EXU 当拍的组合结果  
它不会改变真实分支结果，只固定训练信息进入 BPU 的时刻

## 15. BPU 的训练过程

### 15.1 训练输入

enhanced_bpu 的训练接口含义如下

| 输入 | 含义 |
| --- | --- |
| update_valid_i | 当前训练信息是否有效 |
| update_pc_i | 产生控制转移的指令 PC |
| update_target_i | 真实目标地址 |
| update_next_i | 真实顺序下一地址，用于 RAS |
| update_kind_i | 真实控制转移类别 |
| real_taken_i | 条件分支真实方向，或控制转移真实跳转状态 |
| update_backward_i | 条件分支立即数方向 |
| update_ghr_i | 该指令对应的预测历史，用于 TAGE 更新 |

### 15.2 update_kind_i 的分类

BRU 根据指令类别和寄存器编号生成

- 条件分支：BPKIND_BRANCH
- JAL 且写链接寄存器：BPKIND_CALL
- JAL 且不写链接寄存器：BPKIND_JAL
- JALR 返回：BPKIND_RET
- JALR 写链接寄存器：BPKIND_ICALL
- 其他 JALR：BPKIND_INDIRECT
- 非控制转移：BPKIND_INVALID

CALL 和 ICALL 的判断使用写回寄存器是否为链接寄存器  
RET 的判断使用 JALR 的源寄存器、目标寄存器和立即数形式

### 15.3 BHT 更新

BHT 只有在 update_is_branch 有效时更新  
当前、备用和下一地址三个 BHT 副本使用相同的真实方向进行饱和计数更新

这保证三条查询路在未来看到的是一致的训练结果  
三份表的区别只在读取时使用的 PC 和 GHR，不在训练结果本身

### 15.4 BTB 更新

BTB 写入的表项由以下信息组成

    valid
    backward
    tag(update_pc_i)
    kind
    target(update_target_i)

当前写入规则是

- JAL、CALL、RET、INDIRECT、ICALL 等非条件控制转移有效时写入
- 条件分支只有实际跳转时写入
- 条件分支实际不跳转时不新建或改写 BTB 目标，但仍更新 BHT 和 GHR
- 同一 BTB 表项同时写入当前、备用和下一地址三份副本

条件分支实际不跳转时不写 BTB，是因为没有一个新的跳转目标需要建立  
方向信息仍由 BHT、TAGE 或循环表保存

### 15.5 GHR 更新

当 update_is_control 有效时，GHR 使用真实控制转移方向更新  
对条件分支，real_taken_i 直接表示方向  
对 JAL、JALR、CALL、RET 和间接跳转，真实控制转移成立时方向为跳转

GHR 更新值通过 ghr_after_update 生成  
在非压缩前瞻路径中，BPU 会用更新后的 GHR 形成下一次预测状态，避免同一时刻连续查询仍使用旧历史

### 15.6 循环表更新

循环表只接受反向条件分支

- 新的反向分支可建立或替换对应表项
- 观察到相同循环次数时提高置信度
- 循环继续时增加当前迭代次数
- 最后一轮不跳时结束本轮计数
- 次数不一致时降低置信度或重新观察

循环表的具体状态转移由 enhanced_bpu.sv 中的循环训练时序块实现  
它不会改变 BTB 的目标地址

### 15.7 RAS 更新

RAS 只关注 CALL、ICALL 和 RET

- CALL 或 ICALL：写入 update_next_i
- RET：弹出栈顶
- 非上述类别：不改变 RAS

如果 RAS 已满，当前指针宽度和实现规则决定覆盖方式  
如果 RAS 为空，预测 RET 时回退到 BTB 目标

### 15.8 TAGE 更新

TAGE 更新需要同时读取训练 PC 对应的旧表项和当前预测时保存的上下文  
因此它有独立的 update_entry 读副本，并保存当前提供方向的表号、备用方向、计数器强弱和有用程度等上下文

更新通常包含以下动作

1. 修改提供方向的计数器
2. 根据真实方向和提供方向是否一致调整有用程度
3. 预测失败且没有足够命中时，在更长历史表中分配新项
4. 新项记录训练 PC 的标签、方向和初始有用程度

当前 RTL 具体分配哪一张表由命中、计数器强弱、有用程度和分配选择信号共同决定  
文档中的“提供方向”指当前被 TAGE 选作最终方向的表项，不是新的硬件信号名

## 16. 初始化和无效状态

### 16.1 BTB 初始化

复位后 BTB 表项不能直接被当作有效预测  
BPU 使用 btb_init_done 和初始化索引逐项写入无效值  
初始化完成前，BTB 命中条件强制为假

### 16.2 BHT 初始化

BHT 三份读副本逐项写入 WEAK_NOT_TAKEN  
初始化完成前读出的计数器也按不跳转方向处理

选择弱不跳转的原因是新启动的表没有任何历史依据，默认不跳转不会凭空产生控制转移目标请求  
真实条件分支执行后，计数器逐渐向实际方向移动

### 16.3 TAGE 初始化

启用 TAGE 时，各表通过初始化索引逐项写入无效或默认值  
初始化未完成时，TAGE 命中资格被禁止，方向回退到基础方向预测

### 16.4 GHR 和 RAS 初始化

- GHR 清零
- RAS 栈指针清零
- RAS 内容在栈为空时不参与预测
- 预测器内部有效位在初始化前不能产生命中

## 17. 压缩指令模式为什么走不同路径

压缩指令允许指令长度为 2 字节或 4 字节  
因此顺序地址可能是 PC+2，也可能经过指令流拼接后按字边界推进  
固定 32 位模式中可以直接使用 PC+4 形成相反方向和连续查询地址，压缩模式则不能无条件复用这条规则

当前 ENABLE_C=1 时

- BPU 查询从当前有效指令 PC 开始
- PC_ALIGN_BITS 为 1
- ifu_ifetch 根据指令流处理结果决定顺序地址
- 条件方向错误不使用固定 32 位备用查询恢复
- 条件方向错误继续使用通用恢复地址

这不是预测器算法不能支持压缩指令，而是当前备用地址保存和提前查询方案针对固定 32 位顺序地址设计

## 18. 时序和面积设计原因

本节只说明 RTL 中能够对应到具体对象的原因

### 18.1 三份 BTB 和 BHT 读副本

固定 32 位路径中，同一拍需要分别读取

- 当前预测对象的顺序候选地址
- 条件分支的相反方向地址
- 当前预测对象的目标候选地址

当前预测对象本身的方向、类别和目标已经位于 lookup_*_r，不需要在这一拍重新读取  
normal、alternate 和 successor 副本分别为三个候选地址提供独立读地址

如果只保留一份单读口表，就必须在同一拍轮流读取三个地址，或者在 RAM 前加入地址选择器并增加等待级  
三份读副本让三个异步读地址分别进入各自的表，同时所有副本接收相同训练写入

代价是存储位数增加  
收益是避免顺序候选、相反方向和目标候选争用一个读端口，并保持 IFU PC 更新时下一预测状态已经可用

### 18.2 TAGE 的第四份训练读副本

TAGE 预测读取使用当前、备用和下一地址  
训练时还需要以执行指令 PC 读取旧表项  
如果训练读复用预测读端口，就必须等待某个预测查询完成后再读训练项，或者增加读地址选择器

因此每张 TAGE 表增加 update_entry 副本  
它不是第三条预测路径，而是训练专用读端口

### 18.3 标签比较分组

当前代码将标签异或比较按固定 6 位分组，再对各组结果归并  
这样做的具体对象是 BTB 标签比较器  
它把一个较宽的比较器拆成规则的局部比较结构，便于综合工具形成重复的小比较逻辑

### 18.4 固定 32 位路径的前瞻寄存

被寄存的对象包括 BTB 命中控制、类别、目标、GHR 和 TAGE 上下文  
被隔离的是“表读结果到下一地址选择”的宽组合路径  
未被寄存的是 BRU 当拍才产生的条件事件到 IFU 的窄控制选择

这样可以保持条件事件快速到达 IFU，同时不让 32 位真实目标结果进入 BPU 表地址端

### 18.5 训练写入的旁路

BHT 和 TAGE 都可能在同一拍读写同一索引  
如果 RAM 的读写优先级不确定，刚训练出的方向可能在下一次读取中暂时不可见  
当前实现比较写地址和读地址，命中时直接输出待写数据

旁路对象是计数器、标签、有效位和有用程度等表项数据，不改变 PC 或表索引计算

### 18.6 预测信息 FIFO

AXI 地址请求与指令响应之间可能隔着若干拍  
如果响应时重新读取当前预测器输出，得到的可能已经是另一条指令的预测

当前实现只把方向、类别、目标和 GHR 写入双槽数组，并按照 AXI 请求和指令响应的指针复制  
这条保存路径不改变 AXI 地址，只保证指令和预测信息一一对应

### 18.7 EXU 到 AXI 的隔离

EXU 产生的 bjp_adder_result_i 和 JALR 加法结果属于执行级结果  
这些信号可以参与 BRU 的修正地址和 BPU 训练，但不直接驱动 M_AXI_ARADDR

具体隔离点是

    EXU 真实目标
        -> BRU jump_addr_o
        -> IFU resolved_jump_addr_i
        -> ifu_ifetch 的 pc_r
        -> ifu_axi_master 的 pc_i
        -> M_AXI_ARADDR

只有经过 IFU PC 选择和寄存后，真实目标才会成为 AXI 下一请求地址

## 19. 常见疑问

### 19.1 BPU 为什么不能只查询当前 PC

从功能正确性看，可以只查询当前 PC
当前分支仍然可以在周期 N 预测出目标 T，周期 N+1 把 PC 更新为 T，再在周期 N+1 查询 T  
但这与当前固定 32 位增强路径的寄存状态不同

如果保持当前 predictor_pc 和 lookup_*_r 的产生方式，只删除 successor，P 预测跳转后下一周期并不会自动以 pc_i=T 开始查询  
要采用单路查询，必须重新设计非压缩路径的查询地址、寄存时刻和预测信息保存时刻

单路查询会失去或推迟三项能力

1. 方向错误时立即使用另一条路径的预测
2. 预测跳转后，立即查询目标处的控制转移
3. 在同一前瞻拍内并行准备当前方向和相反方向

只查当前 PC 的实现通常要等目标 PC 成为当前输入后再查询目标处预测，连续跳转的预测状态会晚一个查询周期  
当前三条查询路用存储副本换取并行读取，同时保持现有 lookup_*_r 的周期对应关系

### 19.2 条件分支相反方向 PC 到底是什么

它不是“当前预测目标的下一地址”，也不是“当前 PC 再加一次偏移”  
它是当前条件分支在另一种方向下执行后，下一条应取指的地址

预测跳转时，相反方向 PC 是分支顺序地址  
预测不跳转时，相反方向 PC 是分支目标地址

### 19.3 下一地址查询是不是为了连续跳转

是，但它不是当前 PC 更新的必要条件  
当前预测目标选中后，下一地址查询路立刻用该目标查询 BTB、BHT、TAGE、循环表和 RAS  
如果目标处也预测跳转，IFU 在目标 PC 成为当前 PC 的同一个周期就已经拥有目标处的预测状态  
它不负责计算当前分支目标，只负责提前准备当前选中路径的下一次预测

如果允许目标 PC 成为当前 PC 后再开始查表，successor 可以删除，但目标处的预测会晚一个查询周期

### 19.4 预测为跳转时，目标地址从哪里来

分情况看

- 条件分支：BTB 的 target
- JAL 或 CALL：BTB 的 target
- RET：RAS 栈顶，空栈时为 BTB 的 target
- JALR 或其他间接跳转：BTB 的 target

只有 BRU 在执行级才知道本次真正的 JALR 或分支目标  
BPU 的目标是过去训练结果形成的提前猜测

### 19.5 预测不跳但实际跳时，数据流是什么

    当前分支预测不跳
        -> 正常地址为 branch_pc+4
        -> dispatch 保存备用地址为 BTB target
        -> 备用查询路提前查询 BTB target
        -> BRU 发现实际跳转
        -> cond_taken_redirect_o 有效
        -> IFU 选择备用 PC 和备用预测结果
        -> AXI 从修正后的 IFU PC 发起后续请求

如果真实目标和 BTB 目标不同，则同时属于目标地址错误，必须使用 BRU 真实目标的通用修正

### 19.6 预测跳但实际不跳时，为什么地址是 PC+4

因为固定 32 位模式下，当前分支不跳转的下一条指令就在 branch_pc+4  
BRU 使用 bjp_next_pc 生成统一 jump_addr_o  
备用查询路此前已经以该顺序地址查询了另一条路径

### 19.7 条件专用事件必须和增强 BPU 一起打开吗

当前 RTL 中，条件专用事件只有在 ENABLE_BPU_ENHANCED && !ENABLE_C 时有效  
这不是因为事件本身只能用于增强 BPU，而是因为备用 PC、备用 GHR 和备用查询结果只在固定 32 位增强路径中按当前方案保存

压缩指令使用通用恢复，旧版 BPU 使用旧有恢复，避免把固定 32 位地址假设带入其他配置

### 19.8 cond_taken_redirect_o、cond_rollback_redirect_o 和 ifu_bru_jump_addr 是不是同一个东西

不是

- cond_taken_redirect_o 是一位事件，表示预测不跳但实际跳
- cond_rollback_redirect_o 是一位事件，表示预测跳但实际不跳
- ifu_bru_jump_addr 是 32 位统一地址，表示 IFU 应采用的真实修正地址

两个事件用于选择处理方式  
统一地址用于实际写入 IFU PC  
当前设计保留事件的区别，同时把两种情况的地址合并到一个信号

### 19.9 BHT 和 GHR 更新是不是只有打开某个条件恢复参数才发生

不是  
当前增强 BPU 路径下，条件 BHT、GHR 训练由 ENABLE_BPU_ENHANCED 直接决定  
条件分支实际跳和实际不跳都会更新方向计数器  
条件专用恢复只影响方向错误时如何快速选择备用预测，不控制基础训练是否发生

### 19.10 RAS 为空时 RET 会怎样

RET 仍可产生跳转预测  
当 RAS 为空，当前实现使用 RET 的 BTB 目标作为保底值  
如果执行级发现目标不一致，BRU 通过 JALR 目标比较产生通用地址修正

### 19.11 BPU 的预测目标正确但方向错误，和目标错误有什么区别

方向错误表示条件分支是否跳转猜错  
目标错误表示已经预测跳转，但保存的目标地址不等于执行级真实目标

固定 32 位增强路径只对前一种情况使用条件专用事件  
后一种情况必须保留通用 BRU 修正，因为备用方向地址不能修复一个错误的目标地址

## 20. 建议的阅读顺序

如果第一次阅读代码，建议按下面顺序查看

1. core_top.sv 中增强 BPU、dispatch 和 EXU 的连接
2. ifu.sv 中 normal_predict_pc、lookahead_alt_select 和增强 BPU 实例
3. ifu_ifetch.sv 中 PC 优先级和 normal_recovery_valid
4. enhanced_bpu.sv 中 BTB、BHT 和三条查询路
5. enhanced_bpu.sv 中 TAGE、循环表和 RAS
6. exu_bru.sv 中真实方向、真实目标和训练类别
7. ifu_axi_master.sv 中 AXI 地址请求与指令响应的双槽指针

建议在波形中同时观察以下信号

| 观察组 | 信号 |
| --- | --- |
| 当前预测 | pc_i、branch_taken_o、branch_addr_o |
| 下一地址 | lookahead_taken_o、lookahead_target_o、lookahead_sequential_o |
| 指令携带预测 | pred_taken_o、pred_target_o、pred_ghr_o |
| 备用路径 | lookahead_alt_valid_i、lookahead_alt_pc_i、lookahead_alt_ghr_i、lookahead_alt_select_i |
| 真实结果 | bp_enh_update_pc_i、bp_enh_update_target_i、bp_enh_update_taken_i、bp_enh_update_kind_i |
| 条件修正 | cond_taken_redirect_o、cond_rollback_redirect_o、jump_addr_o |
| IFU PC | pc_o、pc_next_o、M_AXI_ARADDR |

## 21. 验证重点

阅读或验证 BPU 时，至少应覆盖以下场景

- BTB 未命中时顺序取指
- 条件分支连续跳转
- 条件分支连续不跳
- 预测不跳、实际跳
- 预测跳、实际不跳
- 预测跳且 BTB 目标错误
- JAL 和 CALL
- RET 的 RAS 命中
- RAS 为空时 RET
- JALR 和间接跳转
- 循环最后一轮不跳
- BHT 初始化期间的默认不跳
- TAGE 命中、未命中和新表项分配
- AXI 地址背压
- AXI 响应延迟
- 中断与 BRU 修正同时出现
- 非对齐目标
- ENABLE_C=0 和 ENABLE_C=1
- 增强 BPU、旧版 BPU 和无 BPU

## 22. 与条件恢复文档的关系

条件方向错误的专门说明见

[增强 BPU 条件恢复设计](../design/enhanced_cond_recovery_design.md)

该文档集中说明两个条件事件、统一修正地址、IFU 选择规则和断言  
本文补充解释这些事件之前的三条 BPU 查询、备用 PC 的来源、训练过程和 AXI 取指关系

## 23. 总结

当前增强 BPU 可以概括为以下结构

    BTB
      提供控制转移类别和目标地址
    BHT / GShare
      提供基于 PC 和全局历史的基础条件方向
    TAGE
      用多种历史长度提高复杂条件模式的方向预测能力
    循环预测器
      处理有明确循环次数的反向条件分支
    RAS
      快速提供 CALL/RET 返回地址
    三条查询路
      同时准备当前方向、相反方向和选中目标的下一次预测
    IFU
      把预测结果变成下一次 PC，并在真实结果产生后执行地址修正
    AXI
      只接收已经由 IFU 选择并寄存的取指 PC

最容易混淆的两点是

1. 备用 PC 是条件分支的另一条执行路径入口，不是当前 PC 的重复查询
2. 下一地址查询是为了连续准备选中路径的下一次预测，不是为了替代当前分支的方向预测

只要按“当前分支、另一方向、选中目标的下一次预测”区分三条查询路，再按“预测地址、真实修正地址、AXI 请求地址”区分三种地址，当前 BPU 的整体结构就可以清楚地对应到 RTL
