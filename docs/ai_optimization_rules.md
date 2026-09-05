# AI Optimization Rules

本文档记录后续 AI 协作优化 Alkaid core 时必须遵守的工程规则。它优先级高于临时实验想法，用来防止长上下文下忘记目标、误用快路径或把不可综合/不可收敛的方案当作有效优化。

## Reference Docs

- 旁路和前递定义、当前信号语义、MUL 旁路边界: `docs/history/bypass_forwarding_knowledge_base.md`
- LSU hot cache 设计思路、load-dependent branch 瓶颈、实现边界和 PPA 结果: `docs/history/lsu_hot_cache_design.md`
- no-DBPU 静态分支预测设计、CoreMark/Dhrystone profile、BHT 面积边界: `docs/history/no_dbpu_static_branch_prediction_design.md`
- MUL 可变延时状态机、低位快路径和流水吞吐实验: `docs/log/mul_variable_latency_experiment.md`
- 关键路径优化历程、Vivado 综合结果、失败实验和经验: `docs/log/critical_path_optimization_summary.md`
- FPGA 时序/面积优化闭环方法、可迁移策略、案例和反模式: `docs/fpga_timing_area_optimization_knowledge.md`
- 有限乱序 dispatch、HDU、wait-slot、WBU 仲裁和冒险机制: `docs/history/out_of_order_cpu_design.md`
- 动态分支预测分支的 BTB/BHT/RAS/TAGE 设计说明: `docs/history/branch_prediction_design.md`
- RISC-V C/A 指令扩展的宏隔离、指令定义、IFU stream buffer、LSU AMO 实现和验证结果: `docs/history/riscv_ac_extension_design.md`

## Hard Constraints

- 仿真、综合和实现命令必须从本仓工程根目录执行，避免使用旧 build 或旧 RTL 副本。
- 若需要交付给 `/home/etc/FPGA/jichuangsai/alioth_soc` 工程，修改本仓 RTL 后必须同步更新该 Vivado 工程中的 RTL 副本。
- 最终目标不是仿真分数单点最高，而是 Vivado 工程时序验证通过。
- 真实 FPGA 面积、时序和闭合测试必须使用本仓根目录的 `make vivado_alioth_soc`，不能使用 `core_top`、`soc_top` 或本仓 `syn/*` 探索脚本作为验收依据。`syn/core_top`、`syn/soc_top` 旧报告只能作为历史调试材料，禁止写入 checkpoint 指标或用来判断是否满足当前 C/A `4750 LUT` / WNS 目标。
- `make vivado_alioth_soc` 会先同步本仓 RTL 到 `/home/etc/FPGA/jichuangsai/ip_soc/src`，刷新/导出 alioth_soc IP 并同步当前 generated `ipshared/*/src`，再用 Vivado project-mode `launch_runs` 执行 OOC IP synth、wrapper synth 和 implementation。
- ITCM/DTCM/TCM RAM 必须使用同步读取模型来优化 FPGA 时序和 BRAM 推断；禁止用组合读 RAM、异步读 RAM 或地址握手当拍直通数据作为默认设计。
- AXI/TCM 读响应必须来自已记录的地址请求或 outstanding 计数；禁止同周期 read response、`FAST_RVALID` 兼容端口、read-through FIFO-empty fast path 等伪延迟优化。
- IFU/LSU 不能依赖发出 `AR` 当拍就取得对应 `RDATA`。任何 fetch/load 性能优化必须在同步 RAM 延迟真实存在的前提下，通过前递、旁路、队列唤醒、预取或冲突缓解完成。
- 删除同周期响应、异步 RAM 或 fast path 时，禁止同时收窄 IFU/LSU 的 outstanding/队列深度来“简化”控制。IFU 取指请求、LSU 输入请求、LSU load 跟踪和 store 数据缓冲当前都必须保留 4-entry 能力；若要缩减，必须先给出 CoreMark/Dhrystone、队列 stall、时序和面积的独立证据。
- 当前 C/A 面积目标只考核真实 `alioth_soc` Vivado hierarchy 中的 CORE hierarchy LUT，目标为 `4750 LUT` 以内。口径为 alioth_soc custom IP 内的 `u_core` 层级，例如 GUI hierarchy `alioth_soc_t1_wrapper/.../inst/u_core` 或 OOC IP DCP `alioth_soc_t1_alioth_soc_0_0` 内的 `u_core`；SoC wrapper、IP shell、外设层级面积不作为本阶段优化目标。
- RV32/RV64 性能对比必须使用同一套 CoreMark 源码和可解释的同类编译参数；禁止为了跑分修改 CoreMark 程序本体。若正在定位 RV64 基础性能，必须显式关闭所有 B 扩展，即 `ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0`，不得把 Zba/Zbb/Zbs 结果作为 RV32/RV64 基线比较。
- C/A 优化绝不能让 RV32IM 基线劣化。当前 RV32IM 硬基线为 CoreMark `293.703007`、full alioth_soc impl `u_core=4480 LUT`、post-route physopt WNS `+0.764ns`；任何会影响 C/A 关闭 elaboration 的修改都必须用 `ALKAID_ENABLE_C/A`、`HAS_C/HAS_A` 或 generate 块做结构隔离，并在最终 checkpoint 单独记录 RV32IM CoreMark、真实 alioth_soc 面积和时序。
- RV32IM 性能底线不能套用 C/A 的放宽标准。`ENABLE_C=0 ENABLE_A=0` 的 RV32IM、以及 RV32IM 下通过宏打开的独立功能候选，都必须保持 CoreMark `293.703007`；此前 `289`/`290` 级性能余量只适用于 C/A 面积时序收敛阶段，不能用来接受 RV32IM baseline 或 RV32IM macro-on 回归。
- RV64 专属优化必须用宏定义或 generate 块隔离结构本身，保证 RV32 elaboration 中不会出现新增寄存器、mux、控制扇入或探测逻辑；不能只依赖 `IS_RV64 ? value : 0` 让综合器“应该会优化掉”。任何 RV64-only RTL 修改都要单独记录 RV32 CoreMark 与 smoke 结果，证明 RV32 基线未漂移。
- RV64 P5 PERF 的 cache+ping-pong 性能红线：`XLEN=64`、`PIPELINE_STAGES=5`、100 MHz、`Zba/Zbb/Zbs/Zbc=1`、`C/A=0`、非对齐访问、LSU hot cache `64x1`、CSR read predecode、I$ `2048x2`/D$ `4096x2`（D$ prefetch=1、outstanding=4）、AXI master/slave ping-pong 均为 1 级、enhanced BPU+4x128 TAGE。基线为 `317.839707 Iterations/Sec`（`3.17839707 Iterations/MHz`）、分支预测准确率 `91.8729%`、CRC `e714/1fd7/8e3a/e714`。后续影响该配置的 RTL 必须保持 CRC 正确且不得低于该分数；`04857136` 与 `ab2beb36` 的 RTL tree 相同，前者的实测结果可作为后者的代码基线。
- RV64 P5 PERF 上述性能红线的机器可读配置、真实 UART 摘录和复测方法保存在 [`verif/baselines/`](../verif/baselines/README.md)。使用 `python3 scripts/coremark_rv64_cache_gate.py` 检查；只认程序原始 `Iterations/Sec`，不认测试台 `COREMARK_CYCLE_ESTIMATE`。这是 1 轮、未满 10 秒的仿真回归基线，不是正式合格的 CoreMark 成绩。每次接受性能提升时必须上调已保存的分数底线，禁止用时序收益抵消退分、下调门槛或以不同配置替换基线。
- probe、性能计数器、debug FIFO、PC history 和临时观测信号只能放在 testbench/bind 模块中，禁止插入可综合 RTL。已确认无用的 RTL 观测变量要直接删除，不能用 `ifndef SYNTHESIS` 暂时包住后留在设计里。
- 时序通过之后再做面积优化。当前版本发现新的 Vivado implementation 控制回路长路径，阶段已切回 timing-first；面积优化和性能补偿只能在不恶化 post-route timing 的前提下继续。
- 面积优化的首要方向是结构复用和无用逻辑精简，例如 ALU/BRU/AGU 加法器复用、控制路径去冗余、FIFO/表项合理缩减。
- 优先采用架构级优化和 RTL 写法/QoR 优化，例如减少重复寄存、压缩控制编码、拆分 valid/payload reset、局部化高扇出控制、改善小 FIFO/RAM 推断；不要为了追单点跑分无脑增大 BPU/BTB/BHT/RAS/loop/correlation 表项。预测器参数调整只能作为有 profile 和 PPA 证据的低成本裁剪或补偿手段，且不能掩盖结构性面积/时序问题。
- 当前阶段禁止新增 `(* max_fanout = ... *)`、`keep` 等属性去硬压时序；必须优先通过 RTL 写法、局部信号复用、组合深度拆分、握手路径裁剪和微架构隔离解决 500-path 报告中的真实长路径。
- 阅读关键路径报告时不要只盯最差 1 条路径；对 500 条 max timing path 要批量抽样多读几类，按 source/destination hierarchy、公共控制网、公共数据 mux、CE/WE/reset 扇入、IFU/dispatch/IDU/EXU/LSU 边界路径聚类。优先挑改进明显、验证风险低、不会伤 RV32IM 基线的代码写法优化点，例如公共子表达式局部化、默认值/输出 mux 收窄、无效扩展路径宏隔离、valid/payload 控制拆分、减少同一控制信号跨模块扇入；单条最差路径只作为入口，不能替代 500-path 的结构性判断。
- 时序写法优化要先用真实 alioth_soc synthesis 阶段筛负优化：优先跑 `make vivado_alioth_soc_synth` 或 `make vivado_alioth_soc_ip_synth` 并导出 constrained 500-path/面积报告；若 synth WNS、关键路径形态、u_core LUT 或公共控制扇入明显变差，应立即回退，不必等待完整 implementation。只有 synth 阶段明显正向、接近目标边界或准备写 checkpoint 的候选，才继续跑完整 `make vivado_alioth_soc` post-route physopt；所有 synth-only 结论必须标注为中间筛选，不能当最终验收。
- 面积优化不是无差别阉割性能路径。优先裁剪命中少、对 CoreMark/Dhrystone/ISA 无收益或与其他前递/旁路重复覆盖的路径；对 LSU load-use、MUL operand、branch compare、MEM/JALR 地址等热点路径，只有在 Vivado 面积收益明确且性能仍有足够余量时才允许收紧。
- 当前 C/A CoreMark `289` 级结果已经可接受，优化优先级切换为时序和面积；不要再为了 `289.x -> 290` 增加快速前递、BPU 增强、reserve FIFO 深度或握手复杂度。该放宽只适用于 C/A，不适用于 RV32IM。MEM/store/AMO 相关快速前递若只是提升性能余量、但在 500-path timing 中反复形成跨 dispatch/EXU/BRU/IFU 的长组合路径，应优先裁剪、局部化或用宏隔离，而不是继续为追分保留。
- 当前 C/A 闭合目标线为 full alioth_soc post-route physopt WNS `>= +0.3ns`、CORE LUT `<= 4750`，并保持 CoreMark `Iterations/Sec >= 289`。同步 RAM 后观察到的 `303.044996` 是当前已知最高点，不是面积收敛阶段必须保持的性能目标；历史 `329+`/`340+` 数据来自不同约束或更重探针，不能覆盖当前面积/时序目标。
- BPU/PC hash/RAS/loop/correlation 的增强即使能提升 CoreMark，也可能直接落在 IFU/SBPU/PC 关键路径上。当前 AC 面积时序闭合阶段不依赖 BPU 增强换性能；若历史提交混入 BPU 改动，必须独立成性能增强 commit，并在主优化线 revert 后再验证面积和时序。
- CoreMark 的有效优化手段应优先来自前递、EXU 内部旁路、冒险/记分牌优化、wait-slot 唤醒、多 way/低成本冲突缓解等微结构改进。
- 默认 BHT 必须保持 `32-entry agree BHT`。当前 C/A 面积候选保留 `4-entry C-mode loop predictor` 作为热点前向性能底线；这不是 BHT 扩容。已验证继续缩 loop entries、loop count 或 JALR BTB 会让 CoreMark 跌破 `289`，后续不能再把这类裁剪当作默认低风险面积优化。任何 BHT 扩容都必须同时给出面积、时序和通用性收益证明，并在验证后明确写入规则才可成为默认值。

## Multiplier Rules

- 铁令: 禁止为了 CoreMark 把低位 `MUL/MULW` 直接塞进 ALU 或 dispatch 快路径做 `32x32` 组合乘法器。
- 禁止新增 `DECINFO_ALU_MUL` / `ALU_OP_MUL` 一类 ALU MUL op-bit，也禁止在 `exu_alu.sv` 中用 `*` 实现 `MUL/MULW`。
- `32x32` 组合乘法器会制造长路径，尤其会破坏 RV64 和 FPGA 综合时序，是不可取方案。
- 乘法器应统一收敛在 `mul.sv` / `exu_mul.sv` 架构内，ALU 中不要重新引入 MUL 计算逻辑或乘法选择器。
- RV64 下不能增加单个乘法器复杂度。乘法仍应保持 16x16 分段思路，避免形成 64x64 或宽组合归约关键路径。
- 如果要恢复低位 MUL 性能，应优先研究:
  - 更好的流水线相位和结果前递。
  - MUL 完成到 dispatch wait-slot 的前递。
  - EXU 内部真正的 MUL 结果旁路。
  - WBU 仲裁冲突缓解。
  - 对 CoreMark 热点相关链的冒险释放优化。
- 若实验发现流水线吞吐未被使用，不能直接退化成宽组合乘法；应先用统计数据证明状态机/流水线/旁路之间的面积、性能、时序取舍。

## Bypass And Forwarding Rules

- 对外讨论可统一使用 `RAW relay` 表示“用于提前解除 RAW 的数据/控制传递”。在实现上必须继续区分两个子类:
  - `dispatch forwarding`: 结果进入 dispatch 侧保持结构。当前只允许服务 MEM/AGU 的 `shared_addr_sum` rs1，且必须先打一拍进入 hold，不能把完成数据直接送入 dispatch 组合计算。
  - `EXU-local bypass`: 数据留在 EXU 内部 FU 到 FU，不回到 dispatch。
- 旁路 bypass 指 EXU 内部 FU 到 FU 的直接数据路径，不回到 dispatch。
- 前递 forwarding 指结果送回 dispatch 侧保持结构的路径，用于 AGU 提前求址，不用于 BJP compare、JALR 或通用 dispatch operand。
- ALU/LSU/MUL 的 EXU-local bypass 数据必须来自结果 bank 或等价寄存保持结构。ALU/LSU bypass 的消费者应在生产者写入 bank 的同一拍发射；该拍 HDU/dispatch 只传递 hit 与 bank id，消费者下一拍到达 EXU 时 bank 数据已经稳定。
- EXU-local bypass 的 release valid 必须等价于对应 bank 的 write enable。当前 ALU bank 在 `exu_alu_reg_we_o` 为真时写入；若 WBU backpressure 同拍发生，EXU stall 会冻结 dispatch_pipe，使消费者不能越过未接收的结果，因此 release 不能额外等待 `wbu_alu_ready_o`。
- 禁止使用 LSU AR 握手、`load_bypass_next`、TCM 读预判等“数据尚未写入 bank”的信息提前放行消费者。LSU 写回 id 同拍可用于解除 RAW，因为同拍也会写入 LSU bypass bank。
- bypass 和 forwarding 的数据通路不同；当前规则不再要求二者表现延时一致。EXU consumer 走 bank bypass，MEM `shared_addr_sum` rs1 走 registered dispatch forwarding，若 MEM 地址依赖 LSU load 数据，则不能靠 EXU-local bypass 放行。
- 对同一个 RAW 消费点，bypass 和 forwarding 通常二选一；若同时存在，必须证明二者覆盖不同等待窗口，而不是重复选择同一份数据。
- `shared_addr_sum` 是 dispatch 侧共享前置加法器，服务 MEM 地址和 BJP 目标地址，包括 JAL/branch 的 `PC+imm` 以及 JALR/MEM 的 `rs1+imm`。这是为了复用地址加法、缩短 EXU/AGU/BRU 内部路径；禁止把 MEM 地址重新搬回 AGU 组合计算，除非 Vivado 时序和 CoreMark 同时证明收益。
- `shared_addr_sum` 的 rs1 操作数属于 dispatch forwarding/提前求址，无法靠 EXU-local bypass 在 EXU 内部修正。BJP/MEM 这类消费者可以同时存在“地址 forwarding”和“比较/store-data bypass”，统计和文档应统一放在 `RAW relay` 下，再分别标注子类。
- 当前先不对 dispatch 内的前递/旁路输入控制打一拍；若 Vivado 时序显示 forward 路径过长，再只对 forward 控制/数据做定向处理，bypass 控制仍应保持收到可旁路信息即可放行。
- ALU->ALU RAW 是旁路正确性的基准: 相关 ALU consumer 不应产生 qstall 气泡；若出现气泡，优先检查不必要的 RAW 等待、forward_hold 命中窗口和 HDU ready 判定。
- BRU compare 不能简单改成直接消费 ALU result。2026-06-22 探针把条件分支 BEQ/BNE/BLT/BGE 判断改为复用 ALU SUB/SLT 结果，并补齐 branch->ALU bypass 控制后，CoreMark 功能和分数保持 `286.802496`，但 alioth_soc OOC synth 10ns WNS 从正数恶化到 `-1.168ns`，最差路径为 `dispatch_pipe/pass_ctrl_ff[7] dispatch_lsu_bypass_op1 -> ALU carry/subtract -> IFU/branch control CE`。该方案虽把 CORE LUT 降到约 `4827`，但违反“综合 WNS 为正”，默认禁止；若未来重试，必须先对 branch compare result 打拍或重构控制路径，而不能恢复 LSU bank -> ALU carry -> ctrl 的组合链。
- 不要把 MUL 结果送回 dispatch 的路径命名为 bypass。
- 不要复用 `mul_pass_op*` 表示 MUL 结果旁路；该类信号已有“当前 MUL 操作数使用 ALU 类旁路”的语义。
- WBU 到 GPR 的组合前递保持关闭，不能为了性能重新把复杂 WBU 仲裁塞回 GPR 读路径。
- EXU 结果旁路消费者必须用 per-consumer hit、CoreMark/Dhrystone 和时序/面积统计证明；命中少或无收益的消费者应删除。
- 任意新增前递路径必须同时检查:
  - 是否拉长 dispatch 组合路径。
  - 是否破坏 wait-slot 数据捕获。
  - 是否正确处理 commit-id、WAW 和 flush。
  - 是否在 RV32/RV64 下都正确。

## Branch Prediction Rules

- no-DBPU / 面积优先版本不能混入大容量动态预测器作为默认方案。
- 低面积静态策略必须有 workload profile 支撑，不能靠猜测增加 branch-type 特例。
- 动态预测可在独立分支评估，但必须用 Vivado LUT、WNS/TNS、CoreMark、Dhrystone 或其他 workload 一起判断。
- 增大 BHT 只是一种实验探针，不是默认修复手段；如果面积超过预算或时序变差，应及时撤回。

## Checkpoint Discipline

- 开始一组新实验前先保存 git checkpoint。
- 每完成一个可解释的小阶段就 commit，一条 commit 只记录一个主题。
- commit message 使用简短标题加 `- xxx` bullet 说明关键修改内容。
- 每次成功的 RTL、性能、时序或面积修改后，都必须同步更新相关文档，记录设计动机、实现取舍、验证结果和后续风险。
- 即使尚未达成最终收敛目标，只要出现可解释的显著正向变化，也应保存 checkpoint，记录正向指标、剩余差距和已回退的负优化，方便后续从该点继续探索。
- 发现方向错误时优先基于最近 checkpoint revert/cherry-pick，不在大 diff 上继续叠补丁。
- 不提交无关临时文件、波形、日志、压缩包和 scratch 输出。
- 每次准备跑 Vivado 前记录当前 commit id、CoreMark 分数、ISA smoke 结果和同步到 Vivado 工程的 RTL 文件范围。

## Validation Order

- 小改动先跑相关 ISA smoke，例如 `rv32um-p-mul`、`rv32ui-p-lw/sw/jalr/beq`。
- 影响性能路径后必须跑 CoreMark，并记录 `Iterations/Sec`、cycles、IPC、branch/MUL/WBU/dispatch metrics。
- RV32 达到性能和功能基线后，再检查 RV64 模式不能被破坏。
- Vivado/CoreMark/ISA 验证命令必须从本仓工程根目录发起，默认不要新建临时 worktree 跑验证，以免工具链、generated source、build cache 或 Vivado project 状态不一致。需要和历史 commit 对比时优先用 `git show`/`git diff`/报告归档分析；确需验证历史点时也要回主仓按明确 checkpoint/patch 操作，并先确认工具链和缓存一致。
- 真实闭合必须使用 `make vivado_alioth_soc`；若只跑 synthesis，只允许使用 `make vivado_alioth_soc_synth` / `make vivado_alioth_soc_ip_synth` 作为中间检查，并必须明确标注还不是最终 routed timing。
- 若为避免 100MHz impl 过度偏面积而切到 150MHz 验收，必须在完整 `alioth_soc_t1` 报告中确认 `clk_out1_alioth_soc_t1_clk_wiz_0_0` 周期为 `6.667ns/150.000MHz`，并以 routed/post-route full-project WNS 是否为正作为时序结论；面积仍需同时记录，但要注明该面积可能受到 150MHz timing-driven 实现策略影响，不能和旧 100MHz 面积简单等价比较。
- `make test_all`、CoreMark 和 Dhrystone 只用于功能/性能验证，不能替代 alioth_soc Vivado 面积/时序测试。
- 使用外部 Vivado 镜像工程前，先同步 RTL 副本并记录同步范围。至少同步 `/home/etc/FPGA/jichuangsai/ip_soc/src`，以及 `rv_test.ip_user_files/.../ipshared/*/src`、`rv_test.gen/.../ipshared/*/src` 中当前生成的 alioth_soc IP RTL；hash 目录会随 IP refresh 改变，不能写死旧路径。
- 时序未通过前不进入大面积压缩；时序通过后再做加法器复用、表项缩减、控制逻辑精简等面积优化。

## Real Vivado Flow

- `make vivado_alioth_soc_sync_rtl`:
  - 将本仓 `deps/hardware-level/src/alkaid/rtl` 下的 `*.sv`、`*.svh`、`*.v` 同步到 `/home/etc/FPGA/jichuangsai/ip_soc/src`。

- `make vivado_alioth_soc_sync_ip`:
  - 打开 `/home/etc/FPGA/jichuangsai/alioth_soc/rv_test.xpr`，执行 `update_ip_catalog`、`validate_bd_design`、`generate_target all` 和 `export_ip_user_files`。
  - 将当前 `/home/etc/FPGA/jichuangsai/ip_soc/src` 复制到 Vivado 工程生成的 `rv_test.ip_user_files/.../ipshared/*/src` 和 `rv_test.gen/.../ipshared/*/src`。
  - 删除 alioth_soc custom IP 的 stale OOC DCP、完成标记、派生 netlist 和 wrapper synth DCP，再 reset wrapper synth 和 implementation run，避免继续使用旧 RTL/IP 缓存。

- `make vivado_alioth_soc_ip_synth`:
  - 依赖并执行 `vivado_alioth_soc_sync_ip`。
  - IPI custom IP 的 `alioth_soc_t1_alioth_soc_0_0_synth_1` 在当前 Vivado project 中不稳定暴露为可直接 `get_runs` 的 run；流程通过 `deps/tools/vivado_alioth_soc_launch_run.tcl` 重新 `launch_runs synth_1`，由 wrapper synth 重新物化 alioth_soc OOC IP checkpoint。
  - 产物: `rv_test.runs/alioth_soc_t1_alioth_soc_0_0_synth_1/alioth_soc_t1_alioth_soc_0_0.dcp`。

- `make vivado_alioth_soc_synth`:
  - 依赖并执行 `vivado_alioth_soc_ip_synth`。
  - 检查 wrapper synthesis 已完成。
  - 产物: `rv_test.runs/synth_1/alioth_soc_t1_wrapper.dcp` 和 `alioth_soc_t1_wrapper_utilization_synth.rpt`。
  - RTL 修改后必须先跑到这一步刷新 alioth_soc custom IP OOC DCP。禁止直接用 `vivado_alioth_soc_launch_run.tcl impl_1 ...` 跑实现来判断新 RTL，因为 project-mode 可能复用旧 `alioth_soc_t1_alioth_soc_0_0.dcp`，导致不同 RTL 得到完全相同的 place/route 指标。

- `make vivado_alioth_soc_impl`:
  - 先依赖并执行 `vivado_alioth_soc_synth`。
  - 通过 Vivado project-mode `launch_runs impl_1 -to_step route_design` 执行 implementation。
  - 产物: `rv_test.runs/impl_1/alioth_soc_t1_wrapper_routed.dcp` 和 `alioth_soc_t1_wrapper_timing_summary_routed.rpt`。

- `make vivado_alioth_soc` 是默认真实综合+实现闭合目标。后续报告 WNS/TNS、route status 和 utilization 时，以该流程导出的完整工程 `alioth_soc_t1_wrapper_postroute_physopt.dcp` / routed report 为准，不能用 alioth_soc custom IP OOC DCP 代替最终结论。

## Current Reminder

- 2026-06-29 RV32IM lightweight LSU hot-cache checkpoint: 为解决 CoreMark 中 load-dependent conditional branch 高占比瓶颈，在 `ENABLE_LSU_HOT_CACHE` / `LSU_HOT_CACHE_DEPTH` 控制下加入轻量热点 load cache。设计命名和职责边界固定为 dispatch-tagged LSU hot cache: dispatch 侧维护 DTCM line 的 tag/valid shadow 并提前判定 hit，`dispatch_pipe` 只携带 `lsu_hot_cache_hit` 控制位；EXU LSU 侧仅保存 data byte RAM，hit 后作为 EXU-local load bypass 返回数据，不再在 LSU/HDU 长组合路径中做 tag compare 或 load->branch 特殊阻断。cache 深度从 `make.conf`、Vivado define、soc top、core top 透传到 dispatch/exu/exu_lsu；配置宏只保留 `ENABLE_LSU_HOT_CACHE` 和 `LSU_HOT_CACHE_DEPTH` 两个入口，删除 LSU hot-cache 专用的 `ALKAID_ENABLE_LSU_HOT_CACHE` / `HAS_LSU_HOT_CACHE` 别名层。正确性策略为 DTCM-only、misaligned/atomic 保守排除，full store allocate，partial store hit update、partial store miss clear，atomic clear；保持 LSU/IFU 真实同步 RAM 与 existing outstanding/queue 能力，不引入同周期 TCM 响应或 `max_fanout/keep` 属性。验证结果: `make coremark ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64` 得到 CoreMark `304.699687`、ticks `328258`、cycles `388912`、IPC `0.8240`、CRC `0xe714`，`TIMED_LOAD_RAW q_bjp` 从基线 `13806` 降到 `6673`；`rv32ui-p-st_ld` PASS，cycle `724`；`rv32um-p-mul` PASS，cycle `784`。真实 `make vivado_alioth_soc` post-route physopt 报告为 `u_core=4314 LUT`、WNS `+0.532ns`、WHS `+0.072ns`，满足本轮 `CoreMark >= 300`、`u_core < 4600 LUT`、WNS `> +0.3ns` 目标。注意 CoreMark 单 iteration 输出的 `Errors detected` 只是运行时间不足 10 秒提示，CRC 已正确。
- 2026-06-28 RV32IM baseline 150MHz 负优化: 尝试把 `ifu_axi_master` 的 addr/inst/req-id FIFO `empty/full` 从 `count==0/depth` 组合比较改为随 push/pop 同步维护的状态位，目标是截断 IFU AXI/FIFO 状态到 `pc_stall/ar_ready/inst_valid` 的组合路径。Macro-off CoreMark 保持硬底线 `293.703007`、ticks `340563`、cycles `401220`、insts `320124`、IPC `0.7979`、CRC `0xe714`，但完整 `alioth_soc_t1` 150MHz routed 报告 `build/alioth_impl_reports/rv32im_ifu_fifo_flags_150m_routed_full` 为 `u_core=4835 LUT / 2607 FF / 7 DSP`，`clk_out1=6.667ns/150.000MHz`，WNS `-0.974ns`、TNS `-349.739ns`、setup failing endpoints `1192`、WHS `+0.077ns`。post-place physopt 曾到 WNS `-0.736ns`，route 后 post-route physopt 从 `-0.974ns` 逐步估计到约 `-0.749ns` 后 Vivado `Abnormal program termination (11)` 崩溃，没有可用 postroute physopt DCP。500-path 顶部主要是 `IMEM RAMB -> IFU AXI/SBPU -> ifetch pc_r[D]` 和 `dispatch_pipe payload_q[bjp_ctrl] -> ifetch pc_r D/CE`，且路径中出现新增 `inst_fifo_empty_reg_*`/IFU AXI master 组合节点。该 RTL 实验已回退；不要在 RV32IM baseline 下把 IFU FIFO empty/full 简单同步打拍作为 150MHz 收敛方案，除非同时重构 IFU PC 更新 cone 并重新完整验证。
- 2026-06-28 Vivado flow 修复: `make vivado_alioth_soc_impl` 在 150MHz 完整工程 wrapper synth 中曾因 `set_property used_in_implementation false [get_files -all .../alioth_soc_t1_ooc.xdc]` 的 `get_files` 为空失败；`deps/tools/vivado_alioth_soc_sync_ip.tcl` 增加 `ensure_constr_file_registered`，在 `generate_target all/export_ip_user_files` 后把生成的 `rv_test.gen/sources_1/bd/alioth_soc_t1/alioth_soc_t1_ooc.xdc` 注册到 `constrs_1` 并设置 `used_in_implementation false`，这是工具流修复，不改变 RTL/PPA。
- 2026-06-28 RV32IM baseline LSU input FIFO flag checkpoint: 在 `exu_lsu` 输入请求 FIFO 中把 `input_fifo_empty/full` 从 `input_fifo_count` 组合比较改为随 push/pop 同步维护的状态位，目标是移除 500-path 中 `u_lsu_lsu/input_fifo_count_reg -> CLINT/APB/dispatch control` 的公共控制锥；不改变 FIFO 深度、outstanding 能力、接口或 macro-on 非对齐协议，也不使用 `max_fanout/keep` 属性。Macro-off CoreMark 保持 `293.703007`、ticks `340563`、cycles `401220`、insts `320124`、IPC `0.7979`、CRC `0xe714`。OOC synth 中间筛选 `build/alioth_ooc_reports/rv32im_baseline_input_fifo_flags_ooc`: `u_core=4197 LUT / 2585 FF / 7 DSP`，WNS `+0.967ns`、WHS `+0.153ns`。完整工程 `build/alioth_impl_reports/rv32im_baseline_input_fifo_flags_postroute_full`: `u_core=4041 LUT / 2585 FF / 7 DSP`，WNS `+0.481ns`、WHS `+0.073ns`；相对上一 `alu_pass_allowed` 恢复点 `u_core=4036 LUT/WNS +0.465ns` 小幅改善并清除了 `input_fifo_count` 顶部路径簇，但仍低于 RV32IM 硬基线 WNS `+0.764ns`，不能作为最终验收。新的 500-path 顶部聚类为 `IMEM RAMB -> IFU AXI/interconnect/SBPU branch target -> ifetch pc_r D/CE`、`dispatch_pipe bypass_ctrl -> dispatch mem_addr` 和 `inst_reserve_stack WE`；后续优先针对这些公共路径做低风险写法优化。
- 2026-06-28 RV32IM baseline 近期负优化记录: SBPU `branch_addr_o` 非 taken 置零/target gating 在 OOC synth 看似正向 (`u_core=4204 LUT/WNS +1.013ns`)，但完整工程回退到 `u_core=4061 LUT/WNS +0.382ns/WHS +0.064ns`；IFU jump-flush pointer reset macro guard 在完整工程回退到 `u_core=4035 LUT/WNS +0.246ns`；恢复旧 RAS 表达式只跑 OOC 已从 `+0.967ns` 小降到 `+0.963ns`，无继续价值；去掉 BPU PC_XOR/simple low-bit index 会让 RV32IM CoreMark 从 `293.703007` 降到 `293.482344`，低于硬底线。恢复 e84c 式 SBPU target mux、让 RV32IM 下 `branch_addr_o` select 不带 stall/valid gating，CoreMark 虽保持 `293.703007`，但完整工程回退到 `u_core=4052 LUT/WNS +0.303ns/WHS +0.074ns`，最差路径变成 `IMEM/IFU/SBPU jump_flag -> ifetch pc_r CE`。只把 RV32IM 条件分支预测 target 改成 C 模式类似的页内低位加法会导致 CoreMark 仿真卡死；根因是 RV32IM `exu_bru` 中 `pred_branch_target_miss=1'b0`，没有条件分支 target miss 校正。进一步同时开启 RV32IM 完整 branch target miss 校正后，CoreMark 官方分数和 CRC 可保持 `293.703007/0xe714`，但总 cycles 从 `401220` 增到 `401340`，完整工程 `build/alioth_impl_reports/rv32im_target_miss_page_postroute_full` 回退到 `u_core=4117 LUT / 2585 FF / 7 DSP`、WNS `+0.475ns`、WHS `+0.075ns`，500-path 顶部出现 `req_bjp_q -> pred_branch_target_miss -> exu_jump/CLINT saved_pc -> ifetch pc_r` 控制锥；面积和时序均差于 `rv32im_baseline_input_fifo_flags` checkpoint (`4041 LUT/WNS +0.481ns`)，已回退。后续不要靠改 BPU/IFU pointer/RAS 表达式、PC hash、SBPU target don't-care 或 RV32IM 页内近似 target/完整 target-miss 校正来赌 baseline timing，除非有新的 500-path 证据且先通过 CoreMark 硬底线。
- 2026-06-28 RV32IM baseline 负优化: 尝试只在 C 关闭时让 `exu_bru` 内部重新做条件分支 eq/lt/ltu，并从 `exu_bypass_bank` 接入 op1/op2 旁路，目标是把分支比较从 ALU compare flag 长路径解耦。CoreMark 功能和性能保持 `293.703007`、cycles `401220`、CRC `0xe714`，但完整 `alioth_soc_t1_wrapper_postroute_physopt.dcp` 报告 `build/alioth_impl_reports/rv32im_bru_local_cmp_postroute_full` 回退到 `u_core=4063 LUT / 2585 FF / 7 DSP`、WNS `+0.342ns`、WHS `+0.071ns`；500-path 顶部直接出现新增 `u_bru/bru_cmp_sub[31]` carry chain，经 `exu_jump_flag_o/qout_r` 进入 `inst_reserve_stack` WE。该实验已回退；不要在 RV32IM baseline 为了 timing 额外复制 BRU 比较加法链，除非同时切断 reserve-stack/dispatch 对 branch compare cone 的组合依赖。
- 2026-06-28 RV32IM baseline 负优化: 尝试把 RV32IM SBPU 条件分支 target 从 `pc_i + inst_b_type_imm` 精确拆成低 13-bit 加法、carry/sign 选择高位 `pc/high+1/high-1`，希望缩短 `IMEM -> SBPU branch target -> ifetch pc_r[D]` 的指令立即数路径。CoreMark 保持 `293.703007`、cycles `401220`、CRC `0xe714`，OOC WNS 保持 `+0.967ns` 但 `u_core` 从 `4197` 增到 `4266 LUT`；完整工程 `build/alioth_impl_reports/rv32im_branch_target_split_postroute_full` 回退到 `u_core=4088 LUT / 2585 FF / 7 DSP`、WNS `+0.167ns`、WHS `+0.064ns`，最坏路径转为 `IMEM RAMB -> AXI/interconnect -> ifu_axi_master addr_fifo_count[1]`。该实验已回退；不要单独用 branch target 高低位拆加法赌 full-route，综合/OOC 无法暴露其 route 负效应。
- 2026-06-28 RV32IM baseline timing recovery checkpoint: 在 `ALKAID_ENABLE_MISALIGNED_DATA` 关闭时恢复旧的 `alu_pass_allowed = req_alu_i && (!req_bjp_i || bjp_cond_compare)`，只让宏开启的非对齐访存候选继续使用放宽后的 `req_alu_i && !(JAL/JALR)`。该改动确认 `alu_pass_allowed` 放宽确实参与 RV32IM 基线 full-route 劣化，但不是唯一来源。Macro-off CoreMark 保持 `293.703007`、ticks `340563`、cycles `401220`、insts `320124`、IPC `0.7979`、CRC `0xe714`。OOC synth 中间筛选 `build/alioth_ooc_reports/rv32im_baseline_alupass_old_ooc`: `u_core=4202 LUT / 2583 FF / 7 DSP`，WNS `+0.967ns`、WHS `+0.153ns`。完整工程 `build/alioth_impl_reports/rv32im_baseline_alupass_old_postroute_full`: `u_core=4036 LUT / 2583 FF / 7 DSP`，WNS `+0.465ns`、WHS `+0.072ns`，相对当前宏关闭坏点 `u_core=3994 LUT/WNS +0.292ns` 改善 `+0.173ns`，但仍低于硬基线 WNS `+0.764ns`，不能作为最终验收。500-path 顶部转为 `u_lsu_lsu/input_fifo_count -> CLINT mtimecmp CE` 以及 AXI/APB 写控制相关路径；后续继续查 LSU/dispatch/CLINT 控制锥中是否有宏未隔离的新组合依赖。负优化记录: 将 `exu_bypass_bank` 三源 mux 关联改写无条件作用到 RV32IM macro-off 时，CoreMark 虽保持 `293.703007`，OOC synth 中性，但完整工程回退到 `u_core=4032 LUT/WNS +0.239ns/WHS +0.072ns`，最差路径转为 `bypass_ctrl -> reserve stack WE`，该写法只能保留在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏内。
- 2026-06-28 RV32IM misaligned-data PPA 达标 checkpoint: 在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏内重写 `exu_bypass_bank` 三源 bypass mux 的关联形态，保持宏关闭时原 mux 写法不变；新写法按 `bypass_src[1]` 先形成 `{ALU/LSU}` 与 `{ALU/MUL}` 两个候选，再用 `bypass_src[0]` 选择，目标是缓解 500-path 中 `dispatch_pipe bypass_ctrl -> EXU bypass mux -> ALU branch compare -> jump_flag -> IFU pc CE` 的组合/布线压力，不新增 BRU 计算单元、不使用 `max_fanout/keep` 属性。Macro-on 功能/性能: `rv32ui-p-ma_data` PASS，CoreMark `293.703007`、ticks `340563`、cycles `401220`、insts `320124`、IPC `0.7979`、CRC `0xe714`。OOC synth 中间筛选 `build/alioth_ooc_reports/rv32im_misalign_on_bypass_mux_assoc`: `u_core=4318 LUT / 2700 FF / 7 DSP`，WNS `+0.886ns`，面积/时序与上一 checkpoint 中性。完整工程 `alioth_soc_t1_wrapper_postroute_physopt.dcp` 报告 `build/alioth_impl_reports/rv32im_misalign_on_bypass_mux_assoc_postroute_full`: `u_core=4180 LUT / 2700 FF / 7 DSP`，`u_ifu=400 LUT`，`u_ifu_axi_master=186 LUT`，`u_lsu_lsu=640 LUT`，`u_wbu=520 LUT`，WNS `+0.610ns`、TNS `0.000ns`、WHS `+0.060ns`，满足 RV32IM macro-on 非对齐功能当前强化目标 `u_core <= 4400 LUT`、WNS `>= +0.6ns`、CoreMark `293.703007`。相对上一已保存正向点 `u_core=4149 LUT/WNS +0.518ns`，WNS 提升 `+0.092ns`，面积增加 `+31 LUT` 但仍远低于约束；500-path 最差路径转为 `IMEM RAMB -> IFU AXI/interconnect -> ifetch pc_r CE`，原 `bypass_ctrl -> branch compare` 簇已不再位于 worst path 顶部。该显著正向点保存为 `checkpoint/rv32im-misalign-ppa-wns0610-20260628-062244`；后续若继续优化，优先围绕新的 IMEM/IFU pc CE 路径做结构/写法优化，同时保留宏关闭 RV32IM baseline 验证要求。
- 2026-06-28 RV32IM misaligned-data checkpoint: 在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏下加入无状态机的非对齐 load/store split 支持，保持 LSU 输入/读跟踪 outstanding 能力；AGU 在该宏开启时不再对 RV32 misaligned load/store 报异常，宏关闭时 RV32IM 仍走原异常行为。当前正向 PPA 组合为: LSU read response fire 简化、ID flush 时保持 raddr 以避免 flush 值进入 RAW 控制、dispatch pipe 单独寄存 CSR addr、IFU jump flush 只清空 FIFO count 而不把读写指针 reset 放入跳转关键路径。Macro-on 功能/性能: `rv32ui-p-ma_data` PASS，CoreMark `293.703007`、ticks `340563`、cycles `401220`、insts `320124`、IPC `0.7979`、CRC `0xe714`，满足 RV32IM 性能硬底线。OOC synth 中间筛选 `build/alioth_ooc_reports/rv32im_misalign_on_synth_csr_ifuptr`: `u_core=4318 LUT / 2700 FF / 7 DSP`，WNS `+0.886ns`。完整工程 `alioth_soc_t1_wrapper_postroute_physopt.dcp` checkpoint `build/alioth_impl_reports/rv32im_misalign_on_csr_ifuptr_postroute_full`: `u_core=4149 LUT / 2700 FF / 7 DSP`，`u_ifu=394 LUT`，`u_ifu_axi_master=182 LUT`，`u_lsu_lsu=643 LUT`，`u_wbu=519 LUT`，WNS `+0.518ns`、TNS `0.000ns`、WHS `+0.079ns`；该显著正向点已保存为 `checkpoint/rv32im-misalign-ppa-wns0518-20260628-053131`。相对早前 no-FSM/full impl `WNS +0.289ns` 已显著改善，但距离强化目标 `WNS >= +0.6ns` 仍差约 `0.082ns`；后续继续围绕 500-path 中 `dispatch_pipe bypass_ctrl -> EXU branch compare -> jump_flag -> IFU pc CE` 路径做写法优化。负优化记录: EXU bypass one-hot mux 使 full impl WNS 降到 `+0.460ns`，HDU op2 branch ALU/MUL bypass cut 虽 OOC synth WNS `+0.952ns`、`u_core=4362 LUT`，但完整工程 WNS 降到 `+0.268ns` 且路径转移到 IDU/HDU scoreboard；IFU actual/pred jump split 功能和 CoreMark 不变、OOC synth `u_core=4316 LUT/WNS +0.886ns`，route 初始化曾显示 `WNS +0.774ns`，但完整 post-route physopt 只有 `u_core=4133 LUT/WNS +0.345ns`，路径转为 `bypass_ctrl -> branch compare/misaligned_fetch -> reg_update_en -> inst_reserve_stack WE`；bypass select 高/低半控制复制切分功能和 CoreMark 不变，OOC synth 从 `u_core=4318/WNS +0.886ns` 提升到 `u_core=4355/WNS +1.380ns`，但完整工程只有 `u_core=4172 LUT/WNS +0.403ns/WHS +0.079ns`，低于当前正向 checkpoint，最差路径转为 `HDU fifo_valid -> IDU bypass/valid -> dispatch wait_reg_we -> WBU wb_slot_waddr CE`；dispatch_pipe 内将 packed `bypass_ctrl` 解包成独立字段也同样是 synth 假阳性，OOC synth `u_core=4355/WNS +1.380ns`，完整工程降到 `u_core=4171 LUT/WNS +0.390ns/WHS +0.071ns`，最差路径转为 `IMEM RAMB -> LSU/WBU reg_wdata`。这些负优化均已回退。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在宏内让 CLINT 的 jump 保存逻辑复用 `ctrl_jump_flag_o`，以降低 `exu_jump_flag_o` fanout；`rv32ui-p-ma_data` PASS，OOC synth 完全中性 (`u_core=4318 LUT/WNS +0.886ns`)，但完整 `alioth_soc_t1_wrapper_postroute_physopt.dcp` 明显回退到 `u_core=4161 LUT / 2704 FF / 7 DSP`、WNS `+0.162ns`，最差路径转为 `u_wbu/commit_id_ff -> u_dispatch/u_hdu/fifo_latest` 和 `m1_clint_r_cnt -> dispatch_pipe mem_addr`。该实验已回退；后续不要把 raw EXU jump 改接到 CLINT/ctrl 的共享控制网来赌 route。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在 `exu_bru` 宏内拆分 `cond_branch_taken` 与 JALR taken，令 BPU update/misaligned_fetch 少扇出 `branch_cond`；`rv32ui-p-ma_data` PASS，但 OOC synth WNS 仍为 `+0.886ns` 且 `u_core` 从 `4318` 增到 `4322 LUT`，没有 timing 收益，未跑 full impl，RTL 已回退。不要重复做同形态的 BRU taken 控制拆分，除非同时减少实际 500-path 中的 bypass/compare 组合锥。
- 2026-06-28 RV32IM misaligned-data 无收益实验: 尝试在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏内让 `ifu_ifetch` 的 PC hold 只看已汇总的 `stall_pc_i`，去掉裸 `!M_AXI_ARREADY` 到 PC update cone 的重复输入；`rv32ui-p-ma_data` PASS，CoreMark 保持 `293.703007`、cycles `401220`、IPC `0.7979`、CRC `0xe714`，OOC synth 完全中性 (`u_core=4318 LUT/WNS +0.886ns`)，完整工程也完全中性 (`u_core=4149 LUT/WNS +0.518ns/WHS +0.079ns`)，最差路径仍为 `dispatch_pipe bypass_ctrl[2] -> branch compare -> IFU pc CE`。RTL 已回退；不要单独重复该 ARREADY 去冗余，除非同时重构 PC CE 生成结构。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏内把 `ifu_ifetch.pc_r` 的低 16 bit 和高 16 bit 分成两个 always_ff，并分别生成等价但局部化的 PC update enable，目标是降低最差路径中的 PC CE 扇出；`rv32ui-p-ma_data` PASS，CoreMark 保持 `293.703007`、cycles `401220`、IPC `0.7979`、CRC `0xe714`，OOC synth 看起来略降面积 (`u_core=4309 LUT/WNS +0.886ns`)，但完整 `alioth_soc_t1_wrapper_postroute_physopt.dcp` 回退到 `u_core=4153 LUT / 2703 FF / 7 DSP`、WNS `+0.465ns`、WHS `+0.072ns`，最差路径转为 `IMEM RAMB -> IFU/SBPU/AXI -> ifetch pc_r CE`。该实验已回退；后续不要只复制/拆分 PC CE 控制来赌布局，必须同时减少进入 PC update cone 的真实组合依赖。
- 2026-06-28 RV32IM misaligned-data 功能负优化: 尝试在宏内关闭 MUL producer 的 EXU-local bypass，并把 `exu_bypass_bank` 临时收成 ALU/LSU 两源 mux；`rv32ui-p-ma_data` PASS，但 `rv32um-p-mul` FAIL (`fail testnum = 23`)，说明当前 MUL RAW 正确性依赖 MUL bank bypass/release 时序，不是仅影响性能的可裁剪路径。RTL 已回退；后续若要缩短 bypass mux，不能直接删除 MUL producer bypass，必须同步重构 MUL 等待/放行协议并先跑 rv32um smoke。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在 `exu_bru` 宏内把 BEQ/BNE、BLT/BGE、BLTU/BGEU 条件重写成 req 分组加 XOR 反相，以减少 OR-of-AND 形态并保持不新增 BRU 计算单元；branch smoke 与 `rv32ui-p-ma_data` PASS，CoreMark 保持 `293.703007`、cycles `401220`、IPC `0.7979`、CRC `0xe714`。OOC synth 略降到 `u_core=4314 LUT/WNS +0.886ns`，但完整 `alioth_soc_t1_wrapper_postroute_physopt.dcp` 严重回退为 `u_core=4152 LUT / 2712 FF / 7 DSP`、WNS `+0.179ns`、WHS `+0.075ns`，最差路径变为 `dispatch_pipe bypass_ctrl[2] -> branch compare/misaligned_fetch -> exu_jump_flag/reg_update_en -> inst_reserve_stack WE`。该实验已回退；不要单独通过 BRU 条件布尔等价重写来赌 full-route，除非同时切断 `reg_update_en`/reserve-stack WE 对 jump/branch compare cone 的依赖。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在宏内让 `exu_alu.compare_eq` 复用已有 SUB/SLT 加法链的 `adder_res == 0`，以删除独立 32-bit XOR reduction；`rv32ui-p-beq`、`rv32ui-p-bne`、`rv32ui-p-ma_data` PASS，CoreMark 保持 `293.703007`、cycles `401220`、IPC `0.7979`、CRC `0xe714`。OOC synth 面积虽小降到 `u_core=4311 LUT`，但 WNS 从 `+0.886ns` 掉到 `+0.315ns`，最差路径变为 `mul_bank -> bypass_data_op2 -> ALU carry-chain -> branch update -> inst_reserve_stack WE`。该实验已回退；不要用 carry-chain 替代 branch equality tree 来赌时序，综合阶段即可判为负优化。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏内让 `ctrl.jump_flag_o` 直接等于 `jump_flag_i`，去掉 `none_data_hazard_stall` 门控，希望减少 EXU jump 到 IFU PC CE 的组合 cone；`rv32ui-p-ma_data` PASS，CoreMark 保持 `293.703007`、cycles `401220`、IPC `0.7979`、CRC `0xe714`。OOC synth 基本中性 (`u_core=4319 LUT/WNS +0.886ns`)，但完整 `alioth_soc_t1_wrapper_postroute_physopt.dcp` 回退到 `u_core=4149 LUT / 2700 FF / 7 DSP`、WNS `+0.406ns`、WHS `+0.075ns`，最差路径变为 `APB outstanding -> dispatch shared_addr_sum carry -> payload_q[mem_addr][31]`。该实验已回退；不要单独放开 ctrl jump stall gating 来赌 route，full-route 可能把压力转移到 dispatch 地址 carry 链，OOC 不足以判定收益。
- 2026-06-28 RV32IM misaligned-data 负优化: 尝试在宏内把 BPU/JALR update 寄存从 EXU 顶层挪入 `exu_bru`，EXU 直接接 BRU 已寄存输出，目标是减少 branch condition 同时驱动 update 寄存和 IFU redirect 的共享输出路径；`rv32ui-p-ma_data` PASS，CoreMark 保持 `293.703007`、cycles `401220`、IPC `0.7979`、CRC `0xe714`。OOC synth 完全中性 (`u_core=4318 LUT/WNS +0.886ns`，update FF 层级转入 `u_bru`)，但完整工程回退到 `u_core=4189 LUT / 2702 FF / 7 DSP`、WNS `+0.373ns`、WHS `+0.041ns`，最差路径变为 `bypass_ctrl[4] -> ALU signed-compare carry -> misaligned_fetch/CLINT -> reserve/id pipe`。该实验已回退；不要通过搬移 BRU update 寄存来赌布局，full-route 可能扩大 bypass bank select 与 branch/exception cone 的耦合。
- 2026-06-27 C/A post-route checkpoint: 在 C/A 模式下采用 two-stage C 处理，`ifu_c_stream` 只输出 raw 16/32-bit 指令和 `inst_len_2`，`ifu_pipe` 在 IF/ID 寄存后调用 `rvc_decompressor`；SBPU 仅保留轻量 C predecode，并把预测输出改为按 taken 类型局部化，`branch_addr_o` 非 taken 默认值视作 don't-care 以避免 PC 数据 mux 拖入无关路径。保留 `4-entry` C-mode loop predictor、`4-entry` JALR BTB、`128-entry` correlation PHT 和 full JALR tag；不使用 BPU PC_XOR 增强、BRU fast path、MEM/BRU 快速前递或新增 `max_fanout/keep` 属性。CoreMark `289.137675`、ticks `346075`、CRC `0xe714`；timed metrics: `TIMED_BRANCH_METRIC total=55151 cond=48855 pred=25288 rollback=1830`，`TIMED_LOAD_RAW q_bjp=13806`。`make test_all XLEN=32 ENABLE_C=1 ENABLE_A=1 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 TESTCASE=ui,uc,ua` 全 PASS。真实 `make vivado_alioth_soc` post-route physopt 报告 `build/alioth_impl_reports/ac_sbpu_addr_dc_postroute`: `u_core=4722 LUT / 2836 FF / 7 DSP`，`u_ifu=730 LUT`，`u_sbpu=196 LUT`，WNS `+0.306ns`、TNS `0.000ns`、WHS `+0.068ns`。500-path 聚类: `imem_to_ifu_pc count=278 worst=0.306`、`imem_to_ifu_axi count=130 worst=0.307`、`imem_to_ifu_predtarget count=20 worst=0.352`、`other_id_dispatch count=72 worst=0.409`。负优化记录: IFU 1-word fetch buffer 使 `u_core=4919 LUT/WNS +0.009ns`，C-stream raw mux 简化使 `u_core=4773 LUT`，loop count 4 或 loop/JALR 2-entry 使 CoreMark 跌破 289，均不得保留。
- 2026-06-22 current area/timing baseline: 在 `0e96444f` 后将 IDU reserve FIFO depth 从 3 收到 2，并确认 ALU/LSU bypass consumer 都在生产者写入 bank 的同一拍由 HDU/dispatch 放行；ALU release 为 `exu_alu_reg_we_o`，LSU release 为 `exu_lsu_reg_we_o`，均与对应 bank write enable 同义。CoreMark `286.802496`、cycles `411012`、IPC `0.7819`、CRC `0xe714`；alioth_soc OOC synth 10ns: `u_core=4912 LUT / 3850 FF / 4 DSP`，WNS `+0.213ns`、hold WNS `+0.153ns`。该点已满足 `u_core <= 4950` 和 synth WNS 为正，但性能低于 `295`，后续应优先恢复性能且不能扩大 BHT。当前最坏 OOC path 为 `u_axi_interconnect/m0_imem_r_cnt -> u_dispatch/u_dispatch_pipe/mem_addr_ff`，经 LSU/HDU 控制和 `shared_addr_sum`，不是 LSU load data 直接进入 BRU compare。
- 2026-06-22 JALR/WAW/BJP-over-wait checkpoint: 当前候选在 `11c4af49` 后恢复 8-entry JALR target cache + 4-entry RAS、WAW slot-latest、BJP-over-wait，并保持 LSU/ALU/MUL 只经 EXU-local bypass bank 给 EXU consumer 使用。CoreMark `278.619828`、program cycles `424230`、IPC `0.7577`、CRC `0xe714`；timed 瓶颈仍为 `TIMED_LOAD_RAW q_bjp=13806`，说明 load-dependent conditional branch 仍是性能主缺口。ISA smoke `rv32ui-p-lw/sw/st_ld/ld_st/beq/bne/jalr`、`rv32um-p-mul/div`、`rv32mi-p-csr` PASS。alioth_soc OOC synth 10ns: `u_core=4867 LUT / 3746 FF / 4 DSP`，WNS `-0.189ns`、TNS `-26.043ns`、setup failing endpoints `142`，满足 synth WNS > -1 和 `u_core <= 4950` 的迭代约束，但尚未跑 implementation，且 CoreMark 尚低于 290。当前最差 500 条 max path 均从 `u_dispatch/u_dispatch_pipe/pass_ctrl_ff/qout_r_reg[8]` 出发到 `u_ifu/u_ifu_axi_master` addr FIFO CE，核心形态是 `dispatch_lsu_bypass_op1` 高扇出控制进入 branch/flush/IFU CE 链，不是 LSU data 直接进 BRU。下一步优先尝试受限 speculative pending-branch: 仅对 load RAW 阻塞的条件分支生效，先只允许后续单周期 ALU 指令 speculative issue，HDU/WBU 标记并延迟提交，分支错则 kill，避免恢复 LSU->BRU 组合路径。
- 2026-06-22 AGU hold checkpoint: 在 `d41f89e` 基线上只恢复 registered dispatch AGU rs1 hold，数据来源为 ALU/LSU bypass 完成数据，作用范围仅限 MEM `shared_addr_sum` 的 rs1；不恢复 BJP compare、JALR 或通用 dispatch operand 的 LSU 组合前递。CoreMark `266.638225`、program cycles `448632`、IPC `0.7148`、CRC `0xe714`；smoke `rv32ui-p-lw/sw/st_ld/ld_st/jalr/beq/bne` PASS；alioth_soc OOC 10ns synth `u_core=4549 LUT / 3368 FF`，WNS `+0.041ns`、TNS `0.000ns`。当前最差 OOC 路径为 `u_dispatch/u_dispatch_pipe/pass_ctrl_ff/qout_r_reg[8] -> u_ifu` CE 控制扇出，不是 LSU data -> dispatch/BRU 路径。该点仍远低于 CoreMark 290，需要继续恢复 EXU-local load-next bypass/prewake 等性能路径，并重新验证 implementation。
- 当前 RTL 保留 dispatch 侧结果前递/保持结构，但定义上仍属于 forwarding，不属于 EXU-local bypass。它用于覆盖结果完成到 WBU commit 之间的短窗口，不能重新混成“旁路”。
- 2026-06-21 口径修正: 此前读到的 `core_top` OOC synth `4932 LUT`、本仓 `syn/soc_top` 旧 `u_core=4999 LUT` 都不是当前验收口径。真实 alioth_soc OOC IP synth/GUI hierarchy 显示 custom IP `alioth_soc_t1_alioth_soc_0_0` 为 `7572 LUT`，其中 `u_core=5609 LUT`；后续面积优化必须以该 alioth_soc `u_core` 层级为准。
- 当前 RTL 默认保持 `32-entry agree BHT + 2-entry loop predictor`，并已统一同步读取 TCM RAM，删除 IFU/LSU/interconnect/RAM wrapper 的同周期 read response。任何表项、FIFO 或前递缓存缩减都只能面向 CORE LUT 收敛，且不能收窄 IFU/LSU 4-entry outstanding 能力。
- IFU/LSU outstanding 能力必须保留。此前把 IFU/LSU 从 4-entry 收窄到 2-entry 属于严重错误，会把同步 RAM 的真实 1-cycle 延迟放大成取指/访存吞吐退化；修复同周期响应时只能替换响应时序模型，不能阉割流水 outstanding。
- 当前时序优先候选 checkpoint 为 `31500c9`。该点在 `7fc15e5` 的 dispatch AGU packet 基础上，删除 EXU 侧 load-use late MEM address correction: `exu_lsu.mem_addr_i` 只接收 `dispatch_pipe.mem_addr_o`，`mem_pass_op1/current_mem_lsu_next_pass_op1` 固定为 0；非 MEM 指令发射时 dispatch AGU 的 MEM operand 输入清零，避免无用 operand 数据继续驱动 MEM 地址/写数据 D 端。为了不把地址加法搬回 EXU，性能补偿改为启用默认允许的 `2-entry loop predictor`。CoreMark `291.076751`、program cycles `415602`、IPC `0.7708`、CRC `0xe714`，高于当前 `290` 性能底线；`make test_all DUMPWAVE=0` 返回成功，只剩既有 legacy 失败/未完成项。该点仍需重新跑 Vivado implementation 验证真实 WNS/TNS 和 CORE LUT。
- 上一 dispatch AGU 时序候选 checkpoint `7fc15e5` 只删除完整 EXU `agu` 实例，仍保留 load-use 场景的窄 late address correction。CoreMark `291.511194`、program cycles `415300`、IPC `0.7713`、CRC `0xe714`；Vivado opt/post-place 显示 DTCM/LSU 数据可能经地址/控制路径回到 dispatch/HDU CE，因此不再作为当前默认候选。
- 上一时序候选 checkpoint `e04aff8` 在 `495714de` 的 wait data 独立寄存器基础上，进一步把 `wait_rs1_rdata/wait_rs2_rdata` 捕获写使能改为只依赖 wait slot 可用和当前指令可排队；`wait_valid/ready/dep/meta` 仍保持原来的 RAW-qualified 控制。这样可以避免 `current_raw_blocked/current_mem_pass_op1/capture_current_pre` 继续进入 32-bit wait data CE 控制链。CoreMark `291.511194`、program cycles `414835`、IPC `0.7722`、CRC `0xe714`。`495714de` 在 Vivado opt/post-place 仍出现严重控制回路长路径，不能作为时序已闭合点。
- 面积裁剪实验确认 CSR result forwarding/dispatch result-cache/wait-slot 直达唤醒可关闭，CSR 相关 RAW 退回 commit 路径处理。CoreMark 保持 `291.293810`、program cycles `413911`、IPC `0.7722`、CRC `0xe714`；Vivado OOC synth CORE LUT 从 `5168` 降到 `5073`。后续若恢复 CSR direct forwarding，必须先证明性能收益覆盖面积代价。
- MEM 地址 ALU/LSU 前递只允许在 dispatch AGU 入口完成，EXU 不再重新计算 load-use MEM 地址。`31500c9` 后正常 store data/mask/misalign 均随 dispatch AGU packet 打拍，store-data load-next late relay 关闭，`mem_pass_op2` 默认置零且不再作为 EXU-local store-data 修正路径使用。单独完全删除 EXU late address correction 会使 CoreMark 从 `291.511194` 降到 `289.566345`，因此当前用 `2-entry loop predictor` 把分数补到 `291.076751`，而不是恢复 EXU 地址加法。
- DIV 顺序除法面积优化确认有效：`div.sv` 状态机从 one-hot 改为 2-bit binary，用试减法的 borrow 位复用 `trial_remainder >= divisor` 比较，并删除 `dividend < divisor` 提前退出分支；`exu_div.sv` 删除低频 DIV 请求等待缓冲，DIV 忙或写回未接收时直接用现有流水 stall 保持请求。CoreMark 保持 `291.293810`、program cycles `414180`、IPC `0.7735`、CRC `0xe714`；OOC synth CORE LUT 从 `5073` 降到 `4919`，`u_div/exu_div` 从约 `542` 降到 `387`。该改动牺牲连续 DIV 吞吐和少量低值 DIV latency，CoreMark 影响很小；当前已经达成 `4950` CORE LUT 面积目标。
- `make test_all DUMPWAVE=0` 在 `31500c9` 上返回成功；仍存在历史已知失败/未完成项: `rv32ui-p-ma_data`、`rv32mi-p-breakpoint`、`rv32mi-p-illegal`、`rv32mi-p-instret_overflow`、`rv32mi-p-shamt` 失败，`rv32mi-p-ma_fetch` 未完成。后续不能把这些旧项误判为本轮新增回归。
- 上一面积 RAW relay 候选 CoreMark: `295.704012`、program cycles `408127`、IPC `0.7829`、CRC `0xe714`。该点用于对比本轮控制去冗余和小 loop predictor 前的性能，不再代表当前默认 RTL。
- 上一同步 RAM 恢复基线 CoreMark: `295.928030`、program cycles `407708`、IPC `0.7837`、CRC `0xe714`。该点用于对比面积压缩前的性能，不再代表当前默认 RTL。
- 32-entry BHT + 同步 RAM 全面收紧、尚未恢复 outstanding/RAW relay 前的历史低点 CoreMark: `175.011200`、program cycles `671186`、IPC `0.4760`、CRC `0xe714`。该点只能作为反例，不能再当当前基线。
- 仅移除 LSU fast response、尚未全面同步 RAM 前的最近 CoreMark: `298.871461`、program cycles `397323`、IPC `0.8048`、CRC `0xe714`。
- 移除 LSU fast response 前的历史闭合候选: CoreMark `329.919763`、cycles `362981`、IPC `0.8807`、CRC `0xe714`；Dhrystone `DHRY_ITERS=2000` 为 `DPS=304825`。
- 移除 LSU fast response 前曾有一组历史实现结果: post-route phys-opt WNS `+0.024ns`、TNS `0.000ns`、WHS `+0.054ns`、core LUT `4999 / 5000`。该结果来自旧探索口径，不是当前 alioth_soc 验收口径；当前 RTL 必须重新跑 `make vivado_alioth_soc` 后才能记录面积/时序结论。
- BHT 仍保持 `32-entry`。`128-entry`/`512-entry` 曾作为探针带来 CoreMark 增益，但面积、时序和通用性收益不充分，不能作为默认修复手段。当前 `2-entry loop predictor` 是独立小表，不改变 BHT 容量；后续 Vivado 面积若不合格，应优先评估该小表的面积收益比。
- 当前 EXU-local bypass 不再保留多项 ALU result bank；ALU 相关相邻 consumer 只使用 `exu_alu.sv` 的 `last_result_reg`，MUL operand 仍保留对 ALU last-result 的热点 pass，LSU load result 只通过受限 next-cycle relay 喂 ALU、条件 BRU compare 和 store-data。DIV/CSR 消费者已被置零或不接入。若重新打开，必须先证明 hit、性能、时序和面积。
- Store barrier 当前只等待 older store/CSR/BJP/other ordered busy，不再因 older LOAD/DIV 写回 scoreboard 阻塞；该策略依赖 LSU 请求队列保持内存顺序，相关改动必须跑 `rv32ui-p-lw/sw/st_ld/ld_st` smoke。
- 当前 MUL 方向保留“状态机 + MUL forwarding/forward_hold + WBU 冲突缓解”的实验结论；EXU 内部 MUL 结果旁路探针未带来 CoreMark 收益，不能默认恢复。
- `MUL/MULW` 已确认禁止走 ALU `32x32` 组合快路径。低位乘法性能只能继续从 `mul/exu_mul` 流水相位、完成唤醒、forwarding/forward_hold 和 WBU 冲突缓解恢复。
- 同步 RAM + restored IFU/LSU outstanding + `FORWARD_HOLD_DEPTH=8` + `ALU_BYPASS_DEPTH=8` + load-next MEM 地址 relay 曾达到 CoreMark `303.044996`、program cycles `398888`、IPC `0.8013`、CRC `0xe714`，这是当前已知最高性能点。该点没有使用 ALU `32x32` 组合乘法快路径，但面积优先阶段允许为 CORE LUT 收敛在 `290` 底线以上换取性能。
- LSU 写入 `forward_hold` 的实验命中为 `FORWARD_HOLD load=0`，无性能收益，必须保持删除；load-use 优化继续走 LSU 直接前递、next-cycle relay 和 wait-slot 唤醒。
- LSU/IFU 不再允许或消费同周期 TCM read response。`FAST_RVALID` 端口链已删除；load/fetch 返回必须来自已记录读请求的后续响应。
