# P3 基于 P4 的面积收敛说明

配套的逐层级 A200T 审计、候选 RTL 落点和验证矩阵见 [P3 A200T 面积审计与 RTL 收敛方案](p3_a200t_area_audit.md)。本文件保留候选之间严格隔离的实测结果与取舍记录；审计文档中的面积预期不替代这里的实测签核数字。

## 目的和验收边界

本文独立记录 P3（`PIPELINE_STAGES=3`）基于 P4 的面积收敛设计、证据口径和待验证项。P3 不是通过修改默认微架构配置、扩大 BHT 或加入综合约束来取得面积结果；它应当是 P4 共用 RTL 外壳上的静态精简配置。

当前 A200T 目标如下：

| 配置 | 器件与频率 | 核心面积目标 | 时序目标 |
| --- | --- | ---: | --- |
| P3 | `xc7a200tfbg484-3`，50 MHz | `u_core <= 3000 LUT` | 完整 SoC routed WNS > 0 |
| P4 | `xc7a200tfbg484-3`，100 MHz | `u_core <= 3500 LUT` | 完整 SoC routed WNS > 0 |

P3 必须继续使用共享的 ALU/分支比较运算器、可移植 RTL 写回逻辑，且不得使用 `max_fanout`、`FORCE_MAX_FANOUT`、`KEEP`、`DONT_TOUCH` 或 FPGA 原语来掩盖 RTL 问题。

## 为什么旧 P3 会比 P4 大

已完成的 P4 A200T 100 MHz routed 参考实现为：`u_core=3349 LUT`、WNS `+0.060 ns`。旧的高性能 P3 筛选实现虽然只有 50 MHz 目标，却得到约 `u_core=3495 LUT`。

层级报告表明差异不在短流水线本身：

| 模块 | 旧 P3 LUT | P4 LUT | 观察 |
| --- | ---: | ---: | --- |
| Dispatch/HDU | 1055 / 1045 | 965 / 107 | P3 专用 owner RAM、类别票据和写回所有者表主导了额外面积 |
| EXU | 764 | 888 | P3 已节省通用旁路网，节省被 HDU 反向抵消 |
| WBU | 487 | 396 | P3 的 inverse owner map 与仲裁/旁路残留造成额外面积 |

因此，“P3 面积大于 P4”是专用冒险控制没有收敛造成的实现问题，而不是少一级流水线的必然代价。

## P4 派生的 P3 候选结构

候选方案保留 P4 的顶层接口、译码、ALU/分支共享关系、LSU 和 WBU 完成协议；仅在 `PIPELINE_STAGES == 3` 的 elaboration 分支中替换通用旁路记分牌。以下是目标微架构契约，不应在完成 CoreMark、MUL/flush 覆盖和 full route 前表述为已经签核的实现结果。

### 四个统一 transport tag

P3 应使用四个统一 tag，而非旧实验中将 tag 固定分成“两个 LSU + 两个普通写者”。每个 tag 保存：

- `transport_live`：物理 transport 仍可能有响应，决定 tag 是否可重用；
- `arch_live`：响应仍属于当前架构路径，决定 RAW/WAW 可见性和 GPR 写回；
- `slot_rd_addr`：目的寄存器；
- `slot_ordered`：会产生 tag 的 CSR、分支 link 等指令的有序语义元数据。

所有可写 GPR 的指令（包括 ALU、MUL、DIV、load、CSR 和 jump link）都应占用统一 tag，直到 WBU 给出 `commit_valid`。普通 store 不写 GPR，不占该 tag，仍通过原 LSU/barrier 协议保持顺序。不做 completion 同周期重用，避免旧 completion 与新请求使用相同 ID。

### CAM 取代 owner RAM

RAW 和 WAW 应由四项 destination CAM 完成：对 `rs1`、`rs2` 和 `rd` 分别比较所有 `arch_live` tag。P3 对全部写者做 WAW 阻塞，因此每个架构目的寄存器至多对应一个 live tag，CAM 命中天然唯一。

这应替代旧 P3 的双份按寄存器索引 owner RAM、WAW 类别位、ALU result-bank 状态，以及 WBU 的 32 项 inverse owner map。P3 的 wait slot 仍保存 tag ID，仅用于匹配 WBU 的已寄存 completion 并采样正确的数据。

### flush 与写回契约

- flush 只清 `arch_live`，绝不直接清 `transport_live`；被杀掉的 load/div 等响应仍必须到达 WBU 以释放 transport tag；
- P3 的 `arch_live` 清除必须连接到精确的已分配请求 kill 事件，不能把全部 `CU_FLUSH` 直接接入，否则会误杀正确 JAL link 或更老请求；
- WBU 的 `commit_valid` 独立于 `arch_live`，保证被杀响应会排空；
- GPR `reg_we` 由 `selected_valid && nonzero_rd && selected_stage3_live` 控制，保证被杀响应不会覆盖新架构状态；
- JAL/JALR redirect 的 link 结果保留自己的分配；普通被 redirect 杀掉的当前请求不分配 tag。

### P3 静态裁剪范围

P3 不需要普通 EXU result-bank forwarding，绝大部分数据相关指令可等到 WBU 的寄存完成后再从 wait slot 发射。因此在 P3 elaboration 中：

- `exu_bypass_bank` 不实例化；P4/P5 保留原实例；
- ALU/LSU/MUL 的普通 result-bank bypass valid 固定为无效；
- 应保留受 tag 约束、只服务 held-memory `rs1` 的 ALU→AGU 地址前递；它不是普通 result-bank bypass。若要删除，必须先用独立性能回归证明没有明显掉分；
- L0 hot cache 本身仍正常查找、命中并通过 LSU→WBU 写回；仅禁止 P3 使用不携带数据 bank 的提前 wakeup token；
- P4/P5 仍例化原 `hdu` 和原 registered WBU 分支，新增 P3 liveness 输入在这些配置固定为零。

这是一组参数常量的 RTL 结构裁剪，不改变默认 BPU、cache 容量或 ISA 配置。

## 验证状态与证据隔离

不同候选不得共享 CoreMark 或 PPA 数字。下表把历史 P3 筛选记录与当前 P4 派生候选明确分开。

| 对象 | 检查 | 结果 | 证据状态 |
| --- | --- | --- | --- |
| `dcaf94c3` single-cycle P3（历史基线） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks 286936，cycles 350180 | 已完成的筛选记录，`/tmp/p3_singlemul_cm_default.log` |
| `dcaf94c3` single-cycle P3（历史基线） | performance CoreMark，O0 | 379.247572 Iter/s，`crcfinal=0xe714` | CoreMark 内核完成；日志未见 testbench `Program Done`，不能作为最终签核 |
| `p3_from_p4`（早期 P4 派生试验） | default CoreMark，O0 | 347.531138 Iter/s，`crcfinal=0xe714`，Program Done | 仅早期试验记录，`/tmp/p3_from_p4_default_final.log` |
| `p3_from_p4`（早期 P4 派生试验） | performance CoreMark，O0 | 378.879728 Iter/s，CRC 正确 | 在 Program Done 前主动停止，不能作为通过证据 |
| `p3_p4_area_snapshot`（当前候选） | performance CoreMark，O0 | 曾输出 379.247572 Iter/s 和正确 CRC | 随后模型持续高 CPU、未到 `_start` 终止环/Program Done，已中止；该数字不归入候选性能结果，须 clean rebuild 单独复现 |
| `p3_p4_area_snapshot`（当前候选） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3438 LUT`（3148 logic + 290 LUTRAM），WNS `+2.718 ns`，TNS 0 | 时序筛选通过、面积仍超目标 438 LUT；非 routed，不可签核 |
| `p3_ctrlset_threshold1`（综合策略单变量） | A200T 50 MHz `AreaOptimized_high` + `control_set_opt_threshold=1` | `u_core=3444 LUT`（3154 logic + 290 LUTRAM），WNS `+2.712 ns`，TNS 0 | 比未显式设置的 snapshot 增6 LUT、WNS微降0.006ns；该策略不是P3面积解法，不route |
| `p3_idu_compact`（1-entry elastic skid 试验） | default CoreMark，O0 | 348.461195 Iter/s，`crcfinal=0xe714`，Program Done；351102 cycles | 以单项弹性 skid 替换 P3 的通用 2-entry IRS，P4/P5 不变 |
| `p3_idu_compact`（1-entry elastic skid 试验） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3353 LUT`（3131 logic + 222 LUTRAM），WNS `+2.369 ns`，TNS 0 | 仅比 snapshot 少85 LUT；1-entry 宽寄存器/mux 的 IDU 达794 LUT，未达面积目标，未route |
| `p3_irs_ctrl_compact`（2-entry IRS 窄控制重构） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks286936，cycles350182 | 仅改 P3 `FIFO_DEPTH==2` generate；锁步控制/侧带测试1041 checks通过。保留LUTRAM、fall-through和本地full反压 |
| `p3_irs_ctrl_compact`（2-entry IRS 窄控制重构） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3441 LUT`（3151 logic + 290 LUTRAM），WNS `+2.020 ns`，TNS 0；IDU838 LUT | 尽管锁步和CoreMark通过，重写后的控制映射反而使总核比snapshot增3 LUT、IDU增95 LUT；拒绝且不route |
| `p3_idu_payload`（2-entry legacy-PC 压缩） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks286936，cycles350182 | 仅P3固定宽度/legacy-BPU路径；两份PC改存一份head PC，后继PC由已存token预测metadata/JAL opcode推导。legacy PC锁步覆盖顺序、JAL、pred branch/JALR、flush、满/回绕通过 |
| `p3_idu_payload`（2-entry legacy-PC 压缩） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3506 LUT`（3240 logic + 266 LUTRAM），WNS `+1.879 ns`，TNS 0 | 受控综合已完成。虽把 P3 IRS 的两份宽 PC payload 压为单一 head-PC + 66-bit LUTRAM record，但控制/重综合开销使总核比 3438-LUT snapshot 增 68 LUT，IDU 为843 LUT、HDU571 LUT、WBU590 LUT；属于负优化，拒绝且不route。 |
| `p3_idu_direct`（无 IRS 试验） | default CoreMark，O0 | 336.455641 Iter/s，`crcfinal=0xe714`，Program Done；364720 cycles | 分数仍高于332，但只保留很小余量 |
| `p3_idu_direct`（无 IRS 试验） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3340 LUT`（3118 logic + 222 LUTRAM），WNS `+4.356 ns`，TNS 0 | IRS 被剪除，但 late `stall_id` 使 IFU 宽 payload hold/CE 膨胀，IFU从527升至1240 LUT；未route |
| `p3_hdu_fixedlane`（1 long lane） | default CoreMark，O0 | 304.462197 Iter/s，`crcfinal=0xe714`，394075 cycles | 将动态 tag 固定为2 short + 1 LSU/long lane；吞吐下降显著，拒绝 |
| `p3_hdu_fixedlane`（2 long lanes，原始 no-reuse） | default CoreMark，O0 | 331.038135 Iter/s，`crcfinal=0xe714`，366009 cycles | 静态分配本身未达332；该数字不能代表后续 named-lane refill 版本 |
| `p3_hdu_fixedlane`（2 short + 2 long，初版 matched-completion refill） | default CoreMark，O0 | 344.770520 Iter/s，`crcfinal=0xe714`，Program Done；ticks 290211，cycles 353492 | 初版使 short0/1 与 LSU/fallback 在各自目的地址匹配的 WBU completion 边沿重分配；没有恢复全局 free-list/CAM allocator。23项 ISA 定向程序（RV32UM、访存、跳转/分支、trap/CSR、misaligned）通过；随后加入 serial named-refill，须以该最终 RTL 重跑功能筛选后才可综合 |
| `p3_lsu_single`（单未完成事务 LSU） | default CoreMark，O0 | 279.817335 Iter/s，`crcfinal=0xe714`，Program Done；429525 cycles | `input_full/read_full=159015`，连续访存被串行化；功能正确但远低于332，拒绝且不综合 |
| `p3_hdu_three_tag`（三 transport-tag CAM 试验） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；350182 cycles | 从候选真实目录、显式 `PIPELINE_STAGES=3` 运行；仅证明常用功能，不能替代 trap/flush 覆盖 |
| `p3_hdu_three_tag`（三 transport-tag CAM 试验） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3343 LUT`（3053 logic + 290 LUTRAM），WNS `+2.957 ns`，TNS 0；Dispatch/HDU 为865/858 LUT | 虽将 P3 tag 数从4降至3，destination CAM 和编码逻辑使 HDU 从 snapshot 的627 LUT 增至858 LUT；未达面积目标，拒绝且不route |
| `p3_tag_waddr`（ticket-safe tag→rd WBU 试验） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；350182 cycles | P3 ticket 从 dispatch-pipe 保留到 ALU FIFO/MUL/DIV/LSU metadata；避免 x0、同步 trap killed request、tag reuse 的伪提交 |
| `p3_tag_waddr`（ticket-safe tag→rd WBU 试验） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3368 LUT`（3078 logic + 290 LUTRAM），WNS `+3.281 ns`，TNS 0；HDU491、WBU505、EXU733 LUT | 相比 snapshot 总核减少70 LUT；HDU/WBU分别减少136/75 LUT，但跨层重综合使 IDU归属升至951 LUT，仍超目标368 LUT；不route |
| `p3_ticket_sidecar`（P3 producer `rd` sidecar 收敛） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks286936 | 基于 tag-map；以 ticket+tag map 取代 P3 ALU FIFO/MUL/DIV/LSU 持久化5-bit `rd`。保留并发 LSU 协议 |
| `p3_ticket_sidecar`（P3 producer `rd` sidecar 收敛） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3354 LUT`（3068 logic + 286 LUTRAM），WNS `+3.283 ns`，TNS 0；HDU502、WBU501、EXU731、IDU932 LUT | 比 tag-map 再少14 LUT；ticket FIFO本身67 LUT，跨层归属仍限制总收益。功能/时序筛选通过，仍超目标354 LUT，不route |
| `p3_ticket_sidecar_irs1`（P3 1-entry local IRS skid） | default CoreMark，O0 | 348.461195 Iter/s，`crcfinal=0xe714`，Program Done | 仅将P3 IRS depth2改为带局部反压的fall-through depth1 skid；未将ID stall扩散为IFU宽payload hold。 |
| `p3_ticket_sidecar_irs1`（P3 1-entry local IRS skid） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3270 LUT`（3052 logic + 218 LUTRAM），FF1646，WNS `+3.758 ns`；Dispatch687、HDU673、EXU709、IDU694、IFU527、WBU503 LUT | 相对ticket-sidecar少84 LUT，IFU没有发生direct模式的宽CE反弹；是当前最佳P3面积候选，但距3000 LUT仍270，未route/未合并。报告：`build/worktrees/p3_ticket_sidecar_irs1/build/p3_ticket_sidecar_irs1_a200t50_area_high_ooc_r1/`。 |
| `p3_e203_fixedlane`（P3 fixed producer lanes） | default CoreMark，O0 | 348.461195 Iter/s，`crcfinal=0xe714`，Program Done | 两条 short、一个 LSU、一个 serial 的命名响应 lane；仅允许同名 lane 在匹配 completion 边沿 refill，不恢复通用 free-list。 |
| `p3_e203_fixedlane`（P3 fixed producer lanes） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3369 LUT`（3083 logic + 286 LUTRAM），WNS `+0.025 ns`；HDU539、WBU539 LUT | 相对 ticket-sidecar 增15 LUT，且 WNS 由 +3.283 ns 收窄到 +0.025 ns；固定 lane 的分类/refill 控制未换来净节省，明确拒绝、不route、不合并。报告：`build/worktrees/p3_e203_fixedlane/build/p3_e203_fixedlane_a200t50_area_high_ooc_r1/`。 |
| `p3_ticket_owner_map`（P3 destination owner-map） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks286936，cycles350182 | 仅替换 P3 HDU 的三组 destination-CAM 查询；同周期 completion+alloc、flush 后 stale completion 均有定向回归。 |
| `p3_ticket_owner_map`（P3 destination owner-map） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3424 LUT`（3138 logic + 286 LUTRAM），WNS `+2.837 ns`；HDU460 LUT，IDU938 LUT，WBU591 LUT | `owner_id` 确实推断为 32x2 distributed RAM（`RAM32X1D x6`），HDU 相对 sidecar 减42 LUT，但跨层重综合使整核反增70 LUT；负优化，拒绝且不route。报告：`build/worktrees/p3_ticket_owner_map/build/p3_ticket_owner_map_a200t50_area_high_ooc/`。 |
| `p3_e203_shared_agu`（P3 shared ALU/AGU） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks286936，cycles350182 | P3-only 将 MEM 的 base+imm、store mask 和 misalignment 计算移入 EXU 共享 ALU datapath；P4/P5/P6 静态隔离，未使用原语或时序属性。 |
| `p3_e203_shared_agu`（P3 shared ALU/AGU） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3423 LUT`（3137 logic + 286 LUTRAM），FF1552，WNS `+0.414 ns`；Dispatch749、HDU734、EXU743、IDU748、WBU502 | 相比 ticket-sidecar 的 3354 LUT 增69 LUT，且 WNS 明显收窄；共享 datapath 的控制与跨层重映射成本超过被删地址加法器。明确拒绝、不route、不合并。报告：`build/worktrees/p3_e203_shared_agu/build/p3_e203_shared_agu_a200t50_area_high_ooc/`。 |
| `p3_wbu_compact`（selected-source 试验） | default CoreMark，O0 | 待复跑 | 已存日志误用默认流水线（P5），不能作为 P3 功能证据；必须显式 `PIPELINE_STAGES=3` 重跑 |
| `p3_wbu_compact`（selected-source 试验） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3383 LUT`（3093 logic + 290 LUTRAM），WNS `+2.718 ns`，TNS 0；WBU564 LUT | 面积筛选只少55 LUT，且功能证据待补，不route；不采用 CARRY4，后续仅可试可移植RTL |
| `p3_wbu_rtl_fifo`（可移植 FIFO 试验） | default CoreMark，O0 | 348.772321 Iter/s，`crcfinal=0xe714`，Program Done；ticks 286936 | 命令明确含 `PIPELINE_STAGES=3`，日志 `/tmp/p3_wbu_rtl_fifo_coremark.log` |
| `p3_wbu_rtl_fifo`（可移植 FIFO 试验） | A200T 50 MHz `AreaOptimized_high` 综合 | `u_core=3427 LUT`，WNS `+2.718 ns`，TNS 0；WBU594 LUT | 仅比 snapshot 少11 LUT，WBU反增14 LUT；专用 occupancy 编码是负优化，拒绝，不route |
| P4 参考实现 | A200T 100 MHz full route | `u_core=3349 LUT`，WNS `+0.060 ns` | 可用于检验 P3 是否真正更小；不可与 OOC 数字混用 |

`p3_p4_area_snapshot` 不能继承 `dcaf94c3` 或 `p3_from_p4` 的数字。候选的最终验收必须在同一完整 SoC、同一 source snapshot 的 routed hierarchy 中同时满足 `u_core <= 3000 LUT` 和 WNS > 0。

当前综合的主要层级为：Dispatch 662 LUT（其中 HDU 627；Dispatch 自身仅34）、EXU 775、IDU 743（675 logic + 68 LUTRAM）、IFU 527（381 logic + 146 LUTRAM）、WBU 580（552 logic + 28 LUTRAM）。因此下一轮应优先瞄准 P3 专用 HDU/WBU/IDU；默认配置中 bypass/AGU-forward/hot-cache 锥已经常量折叠，单纯再包一层 generate 预计不会带来可接受的面积收益。

三-tag 试验还说明，不能只按寄存器位数估计面积：三项 CAM 的每项 destination 比较、优先编码、completion decode 与全局 liveness 掩码，在 LUT 映射中比原始四项 owner-RAM 查询更贵。后续 HDU 精简应优先消除重复状态或缩短控制锥，而不是继续减少 transport tag 数。

P3 当前接线中 `hdu_flush_rollback` 被 `PIPELINE_STAGES != 3` 固定为零，所以 HDU 的 `flush_pop_i` 只来自 `clint_int_assert_i`，不会被普通 EXU redirect 触发。异步中断在 `dispatch_long_inst_atom_lock | exu_mem_store_busy` 空闲后才允许断言，因而通常没有更老的 live tag；但同步 exception/mret 路径仍应由 directed trap + outstanding load/store 测试覆盖。候选的全量 `arch_live` 清除不是本轮面积优化可接受的功能签核证据。

对 WBU 的下一项候选是用 HDU 的 P3 `tag -> rd` 表替代各 completion source 携带的五位目的地址。该办法只能在每个跨周期 source 同时保留 `issue_ticket_valid` 时成立：它必须记录发射时该 response 确实取得了 P3 ticket，而不能从返回时的 `waddr != 0`、`arch_live` 或 `slot_valid` 反推。否则 `x0` 写、同步 trap 杀掉的非零写或已刷新 response 在 tag 被复用后会误提交到新指令。安全的选择规则为：same-cycle direct source 从当前 allocation 取得 `{rd, arch_live}`；已排队 source 从其保存的 ticket-valid、transport-live 表和 `tag -> rd` 表取得元数据；`commit_valid` 由 source-valid、ticket-valid、transport-live 决定，而 GPR `reg_we` 还必须叠加 arch-live。该候选预期只是几十 LUT 级的净收益，不能单独承担 438 LUT 缺口。

实测 `p3_tag_waddr` 证实这种方向的局部收益，但也说明必须以 `u_core` 作判据：HDU 从627降至491、WBU从580降至505、EXU从775降至733 LUT，最终总核只由3438降至3368 LUT；综合重新归属使 IDU行从743升至951 LUT。该候选的最差综合路径仍是 P3 IRS `rd_ptr` 到 IFU PC 的读地址/预测控制锥，而非新增 WBU tag-map；其20ns WNS `+3.281ns` 足以作为后续组合候选的时序筛选基线，但面积尚不满足签核。

历史上曾有 P3 CSR/选择数据面使用显式 `CARRY4` 的实验，可作为面积量级参考，但不作为当前可移植 RTL 候选的证据。无论如何，WBU 必须遵守“不使用 FPGA 原语、以 RTL 写法优化”的验收边界；其后续只能以可移植 RTL 重写数据选择/FIFO 结构。

该筛选报告保存在候选 worktree 的 `build/p3_a200t_50m_snapshot_synth/`：`timing_summary_synth.rpt` 与 `utilization_hier_synth.rpt`。报告由 `xc7a200tfbg484-3`、20.000 ns 约束、`XLEN=32 PIPELINE_STAGES=3`、`AreaOptimized_high` 产生。

综合 DCP 的 elaboration 也确认该次面积口径确为默认配置：`ENABLE_LSU_HOT_CACHE=0`、`ENABLE_MISALIGNED_DATA=0`、`ENABLE_ZBA/ZBB/ZBS=0`、`ENABLE_BPU_ENHANCED=0`，使用 legacy BPU。面积收敛不会以扩大默认预测器、打开/关闭 cache 或改变 ISA feature 的方式取得数字。

## 后续准则

1. 在 P3 A200T 50 MHz 综合报告中同时检查 `u_core`、HDU、WBU 和 LUTRAM；不以单模块数字代替总面积。
2. 若 `u_core` 仍高于 3000 LUT，优先处理 WBU 可移植 RTL 数据选择与 HDU transport/CAM；不要简单删除 P3 IRS，除非能同时把 IFU 的宽 payload hold 局部化。也不删 2-entry ALU skid FIFO，除非 CoreMark 重新证明分数仍有足够余量。
3. 通过综合后，串行复跑 default/performance CoreMark，并补跑 RV32M（`MULH/MULHSU/MULHU`）与分支/flush 覆盖。
4. P3 改动合入前至少验证一次 P4 default 构建，证明 P3 generate 裁剪未影响 P4/P5。

## 固定 lane 的最新恢复状态

原始 two-long 固定 lane 的低分并非全部来自容量限制。它还人为禁止了一个 lane 在匹配 completion 同一边沿被自己的下一笔请求重新占用，因而在每个可见完成边界都插入 drain/reallocate bubble。初版恢复只覆盖 `short0`、`short1` 与 LSU/fallback；随后扩展为 `short0`、`short1`、`LSU` 和 `serial` 各自的 **named matched-completion** 可用条件。旧结果已经由 WBU 在该边沿消费，新请求不可能在同一边沿返回；不允许跨 lane 借用 short lane，不引入四项通用 free-list，也不改变默认配置。

初版恢复将 default P3 CoreMark 从331.038135提高到344.770520 Iter/s，仍低于四-tag 参考的348.772321，剩余约3669 cycles可归因于静态 long-lane容量边界。它已经通过常用 ISA 定向回归；serial refill 的最终 RTL 仍需复跑同一功能筛选。两者都尚无 A200T `AreaOptimized_high` 报告。因此当前结论是“初版功能/性能筛选通过，最终RTL待复验和面积筛选”，而不是已接受或已 route。
