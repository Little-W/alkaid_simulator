# Critical Path Optimization Summary

## Background

本轮优化的目标是降低关键路径压力，特别是关闭 `WBU -> GPR` 的组合前递路径，并用更局部、更短的旁路路径维持性能。

详细的 no-DBPU 静态分支预测设计、统计和推导记录见 `docs/history/no_dbpu_static_branch_prediction_design.md`。

- 起始 checkpoint: `142fb79 checkpoint before critical path optimization`
- 实现提交: `295d091 optimize critical bypass timing paths`
- 历史第一阶段性能目标: CoreMark `Iterations/Sec > 310`
- 第一阶段 CoreMark: `315.020161`
- 历史第二阶段目标: 在 no-DBPU 面积约束下强化旁路/冒险和分支性能，CoreMark `Iterations/Sec > 325`
- 第二阶段 CoreMark: `326.064273`
- 2026-06-20 旧 fast-response 闭合候选: CoreMark `329.919763`，Dhrystone `304825 DPS`
- 2026-06-20 Vivado 实现: post-route phys-opt WNS `+0.024ns`、TNS `0.000ns`、WHS `+0.054ns`，core LUT `4999 <= 5000`

## 2026-06-20 Synchronous RAM Restoration Addendum

后续为了真实 FPGA 时序，ITCM/DTCM/TCM 已统一为同步读，IFU/LSU 不再允许同周期 read response 或 `FAST_RVALID` fast path。此前一度把 IFU/LSU outstanding 收窄来简化同步 RAM 控制，这是错误方向；当前规则要求 IFU 取指请求、LSU 输入请求、LSU load 跟踪和 store 数据缓冲继续保持 4-entry 能力。

同步 RAM 前提下的历史恢复点:

- `sbpu.sv` 固定 `32-entry agree BHT + 16-entry loop predictor`，BHT 扩容仍不是默认优化手段。
- `dispatch.sv` 保留小型结果前递保持结构；EXU-local ALU 旁路从多 entry bank 收敛为 ALU `last_result_reg`，并增加受限 LSU load-next relay。
- MEM/JALR/branch 地址回到 dispatch 侧 `shared_addr_sum` 前置加法器；AGU 只处理访存类型、mask、store data 和 misalignment。这里恢复的是共享地址加法，不是恢复完整 dispatch AGU。
- Store barrier 只等待 older store/CSR/BJP/other ordered busy，不再因 older LOAD/DIV 写回 scoreboard 阻塞；LSU 队列负责保持内存请求顺序。
- 恢复点 CoreMark: `Iterations/Sec 295.928030`、program cycles `407708`、IPC `0.7837`、CRC `0xe714`。
- ISA smoke: `rv32ui-p-lw/sw/beq/jalr/st_ld/ld_st`、`rv32um-p-mul/div` 全部 PASS。
- 关键统计: ALU->ALU RAW `to_alu_qstall=0`，说明 EXU-local ALU bypass 覆盖基准场景；剩余性能瓶颈集中在 load->mem、mul/div RAW、wait-slot 和 BJP order。

## 2026-06-20 Area-First Target Update

最新 Vivado implementation 暴露出 DTCM/LSU 数据经地址/控制路径回到 dispatch/HDU CE 的长路径，优化重点临时从面积收敛切回 timing-first；面积优化只能在 routed timing 重新通过后继续。

- 面积目标只考核 CORE hierarchy LUT，目标为 `<= 4950`。
- 性能底线下调为 CoreMark `Iterations/Sec >= 290`，CRC 仍必须正确。
- 同步 RAM 后观察到的 CoreMark `303.044996` 是当前最高性能点，不是面积优化阶段的硬目标。
- 面积优化优先采用复用、控制去冗余、无收益前递/旁路清理和小 FIFO/表项收敛；不能恢复异步 RAM、同周期 read response、ALU 组合乘法或扩大 BHT 来换分。

当前面积优先候选:

- `COMMIT_ID_WIDTH=2`，HDU/commit slot 仍保持 4-entry 能力。
- WBU FIFO 收敛为 `MUL=1`、`ALU=2`；DIV/CSR 不再实例化写回 FIFO，只在仲裁可接收时 ready。
- 移除 EXU 多 entry ALU bypass bank，ALU/MEM-store-data 使用 ALU `last_result_reg`；LSU next-cycle relay 只覆盖 ALU、条件 BRU compare 和 store-data，不恢复 MEM/JALR 地址 load-next。`31500c9` 进一步删除 EXU 侧 load-use MEM late address correction，LSU 地址只使用 dispatch AGU packet。
- `dispatch_pipe.sv` 的 FU request/op 控制由流水后的 `dec_info_bus` 重新派生，删除单独控制位寄存；DIV/CSR EXU-local pass 在 HDU、dispatch_pipe 和 EXU 侧置零，MUL pass 保留。
- `sbpu.sv` 保持 `32-entry agree BHT`，并使用 `2-entry loop predictor`、2-bit trip counter 补回 290 分底线。
- 当前 checkpoint: `31500c9`。
- 当前 CoreMark: `Iterations/Sec 291.076751`、program cycles `415602`、IPC `0.7708`、CRC `0xe714`。
- `make test_all DUMPWAVE=0` 返回成功；已知旧项仍为 `rv32ui-p-ma_data`、`rv32mi-p-breakpoint`、`rv32mi-p-illegal`、`rv32mi-p-instret_overflow`、`rv32mi-p-shamt` 失败，`rv32mi-p-ma_fetch` 未完成。
- 当前 Vivado 仍需用 `make vivado_alioth_soc` 或 `make vivado_alioth_soc_impl` 重新确认 CORE hierarchy LUT 和 routed timing。

## 2026-06-20 Historical Fast-Response Closed Candidate

本节记录移除同步 RAM 伪 fast response 之前的历史候选。它曾同时闭合性能、时序和面积，但不代表当前同步 RAM/面积优先默认 RTL；保留本节只用于追溯设计演进和避免重复踩坑。

关键 RTL 取舍:

- `dispatch.sv` 保留 `FORWARD_HOLD_DEPTH=2`，只保持 ALU/MUL 完成结果；LSU 继续 direct forwarding，不写入 `forward_hold`。
- `exu.sv` 保留 `ALU_BYPASS_DEPTH=3` 的 EXU-local ALU result bypass bank，只喂 ALU 和 AGU store-data。
- BRU/MUL/DIV/CSR 的 ALU bypass 消费者已置零；分支比较和 MUL operand 通过 dispatch direct forwarding/forward_hold 解决。
- `hdu.sv` 关闭 WAW stall，依赖 WBU slot-level latest filtering 保证同寄存器多生产者下只提交最新结果。
- `wbu.sv` 使用 `MUL_FIFO_DEPTH=1`、`ALU_FIFO_DEPTH=2`、`DIV/CSR_FIFO_DEPTH=0`，并删除全寄存器 latest map。
- `sbpu.sv` 保持 `32-entry agree BHT + 16-entry loop predictor`，未采用 BHT 扩容。

最终性能:

- CoreMark: `Iterations/Sec 329.919763`、`Total ticks 303233`、`cycles 362981`、`insts 319664`、`IPC 0.8807`、CRC `0xe714`。
- Dhrystone `DHRY_ITERS=2000`: `DHRYSTONE_METRIC RUNS=2000 CYCLES=656113 DPS=304825`，整体程序 `735412 cycles`、`583908 insts`、`IPC 0.7940`。

最终 Vivado implementation:

- 命令: `make vivado_soc_top XLEN=32 VIVADO_CORE_LUT_LIMIT=5000 VIVADO_RUN_IMPL=1 VIVADO_OPT_DIRECTIVE=ExploreArea`
- Core budget: `CORE_LUTS=4999`、`CORE_LUT_LIMIT=5000`、`RESULT=PASS`
- Post-route phys-opt timing: WNS `+0.024ns`、TNS `0.000ns`、WHS `+0.054ns`、THS `0.000ns`
- Core hierarchy LUT: `u_dispatch=1996`、`u_hdu=330`、`u_exu=1535`、`u_ifu=294`、`u_wbu=634`

拒绝的关键探针:

- `ALU_BYPASS_DEPTH=2`: CoreMark `326.882845`，拒绝。
- `FORWARD_HOLD_DEPTH=1`: CoreMark `328.256302`，拒绝。
- `FORWARD_HOLD_DEPTH=3`: CoreMark `329.363406`，弱于 depth2，拒绝。
- HDU FIFO depth2: CoreMark `322.830578`，拒绝。
- 恢复 WAW stall 替代 WBU latest filtering: CoreMark `324.439368`，拒绝。
- 关闭 MEM store-data bypass: CoreMark `326.336675`，拒绝。
- 移除 MUL/branch compare 当前周期 ALU direct forwarding: CoreMark `322.563996`，拒绝。
- BHT 扩容只作为受控探针，不作为默认修复手段。

## Main Changes

### WBU and GPR

- 关闭 `WBU -> GPR` 读口组合前递。
- `gpr.sv` 的读数据只来自寄存器堆本身和 `x0` 特判，不再经过 WBU 写回数据 mux。
- `wbu.sv` 删除 writeback latest/cache 跟踪逻辑，只保留 LSU/FIFO/direct 写回仲裁和寄存化 commit 输出。
- 结果是 WBU 复杂仲裁不再参与 GPR read critical path。

### Dispatch Bypass

- 在 `dispatch.sv` 强化当前指令和 wait-slot 的旁路唤醒能力。
- ALU/LSU/CSR 结果可直接用于 RAW ready 判定和 wait-slot 数据更新。
- WBU commit 前递被保留在 dispatch 内部，但加入 commit-id 约束，避免旧 WBU commit 覆盖更新的 HDU 依赖。
- BJP 的同周期 ALU 前递被禁用，避免 BRU compare 继续拉长 dispatch 组合路径。
- 给 ALU operand 加了 dispatch 内的快速数据选择路径，送入 `dispatch_pipe` 的 ALU operand 不再完全依赖 `dispatch_logic` 宽组合结果。

### AGU and MEM

- 将原本 dispatch 侧的 AGU 地址、写掩码、写数据、misaligned load/store 判断移出关键路径。
- `dispatch_logic.sv` 中 MEM 地址/掩码/写数据输出改为常量，实际 AGU 在 `exu.sv` 中根据已寄存的 pipe operand 计算。
- `core_top.sv` 的 CLINT misaligned load/store 信号改由 EXU AGU 输出。
- 这样 dispatch 到 EXU 的组合内存地址路径被切断。

### BJP and BRU

- `dispatch_logic.sv` 中 BJP adder 只保留 `PC + imm` 的 PC-relative 目标。
- JALR target 计算和 branch compare 移到 `exu_bru.sv`。
- BRU 内部重新计算 compare，避免 dispatch 侧 compare 结果跨模块形成长控制链。
- `misaligned_fetch` 改成直接按目标地址低位和实际跳转类型判断，少走 `jump_addr_o`/`jump_flag` 大 mux。

### No-DBPU Static Branch Prediction

- 当前 `out_of_order_no_dbpu` 分支仍以面积为硬约束，不引入 BTB/BHT/TAGE 等动态状态表。
- 原始静态策略只预测后向条件分支 taken，也就是典型的 loop back-edge。
- CoreMark profile 显示，前向分支不是整体都适合预测 taken，但不同 branch 类型差异很大。
- 前向 `BEQ` 的 taken 率偏低，约 `4820/26418`，预测 taken 会显著增加误预测。
- 前向 `BNE` 的 taken 率很高，约 `1569/1984`，适合补充预测 taken。
- 前向 `BGEU` 的 taken 率也很高，约 `3333/4245`，适合补充预测 taken。
- 因此最终策略是:

```text
predict_taken = branch && (backward || forward_bne || forward_bgeu)
```

- 该策略只增加 `funct3` 解码和少量组合判断，没有新增预测表、历史寄存器或训练路径。
- 对 no-DBPU 分支来说，它用很小面积换掉了一批 CoreMark 热点前向分支 rollback，是比动态预测器更符合当前分支定位的折中。
- 该策略不会改变 JAL/JALR 的既有处理；JAL 仍直接预测跳转，JALR 仍由执行级修正。

### HDU

- `hdu.sv` 恢复 WAW 阻塞，确保关闭 WBU-to-GPR 前递后仍然保持顺序正确性。
- `rs*_dep_valid_o` 不再依赖 `lsu_load_bypass_i`，切掉 LSU forward 到 HDU dep-valid 的长反馈。
- `lsu_load_bypass_i` 仍用于 busy entry release，保留 LSU load-use 性能收益。
- rollback 逻辑避免直接进入 slot-free/slot-live 组合路径，只保留时序侧处理。

### AXI Interconnect

- 将 `axi_interconnect.sv` 中区域命中函数的 mask/shift 组合逻辑替换为高位 tag 比较。
- M1 read/write grant 和 ready 直接按对应 slave ready 形成 transaction，减少全局 OR ready 回馈。
- M1 read response mux 优先 DTCM，再 IMEM/APB/CLINT/PLIC，减少常用数据路径绕行。

## Validation Results

### CoreMark

命令:

```sh
make coremark DUMPWAVE=0
```

结果:

- `Iterations/Sec = 315.020161`
- `Total ticks = 317458`
- `PERF_METRIC: CYCLES=387867 INSTS=319582 IPC=0.8239`
- `crclist = 0xe714`
- `crcmatrix = 0x1fd7`
- `crcstate = 0x8e3a`
- `crcfinal = 0xe714`
- `Errors detected` 来自 CoreMark 单次迭代不足 10 秒的有效性提示，不是 CRC 错误。

### ISA Smoke

命令:

```sh
make alkaid_test DUMPWAVE=0
for t in rv32ui-p-jalr rv32ui-p-add rv32ui-p-lw rv32ui-p-sw rv32ui-p-beq rv32mi-p-csr rv32um-p-mul rv32um-p-div; do
  make test DUMPWAVE=0 SIM_ROOT_DIR=$PWD TEST_PROGRAM=$PWD/build/test_compiled/$t SIM_TOOL=verilator5 -C build
done
```

结果:

- `rv32ui-p-jalr`: PASS, `CYCLES=256`, `INSTS=160`, `IPC=0.6250`
- `rv32ui-p-add`: PASS, `CYCLES=615`, `INSTS=478`, `IPC=0.7772`
- `rv32ui-p-lw`: PASS, `CYCLES=455`, `INSTS=321`, `IPC=0.7055`
- `rv32ui-p-sw`: PASS, `CYCLES=752`, `INSTS=533`, `IPC=0.7088`
- `rv32ui-p-beq`: PASS, `CYCLES=464`, `INSTS=310`, `IPC=0.6681`
- `rv32mi-p-csr`: PASS, `CYCLES=238`, `INSTS=177`, `IPC=0.7437`
- `rv32um-p-mul`: PASS, `CYCLES=609`, `INSTS=472`, `IPC=0.7750`
- `rv32um-p-div`: PASS, `CYCLES=403`, `INSTS=147`, `IPC=0.3648`

### Vivado Synthesis

命令:

```sh
make vivado_soc_top_clean
make vivado_soc_top VIVADO_RUN_IMPL=0
```

结果:

- `synth_design` completed successfully
- Errors: `0`
- Synthesis critical warnings: `0`
- Warnings: `943`
- Core LUT budget: `4898 <= 5000`, PASS
- Setup WNS: `-1.229ns`
- Setup TNS: `-363.229ns`
- Setup failing endpoints: `780`
- Hold WHS: `0.048ns`
- Hold failing endpoints: `0`
- Top setup path:
  - Source: `u_core/u_dispatch/u_dispatch_pipe/rs2_rdata_ff/qout_r_reg[0]/C`
  - Destination: `u_core/u_dispatch/u_dispatch_pipe/div_op2_ff/qout_r_reg[16]/D`
  - Data Path Delay: `11.079ns`
  - Logic Levels: `26`

### No-DBPU Static Branch Prediction Pass

命令:

```sh
make coremark DUMPWAVE=0
```

结果:

- `Iterations/Sec = 326.064273`
- `Total ticks = 306793`
- `PERF_METRIC: CYCLES=377137 INSTS=319575 IPC=0.8474`
- `BRANCH_METRIC: total=68872 cond=57920 taken=33532 pred=29284 rollback=5848 jal=6472 jalr=4480`
- `BRANCH_PROFILE: fwd=34865 fwd_taken=10518 back=23055 back_taken=18534`
- `BRANCH_FWD_PROFILE: beq=4820/26418 bne=1569/1984 blt=127/278 bltu=217/695 bge=452/1245 bgeu=3333/4245`
- `crcfinal = 0xe714`
- `Errors detected` 仍来自 CoreMark 单次迭代不足 10 秒的有效性提示，不是 CRC 错误。

ISA smoke 结果:

- `rv32ui-p-jalr`: PASS, `CYCLES=265`, `INSTS=160`, `IPC=0.6038`
- `rv32ui-p-add`: PASS, `CYCLES=726`, `INSTS=478`, `IPC=0.6584`
- `rv32ui-p-lw`: PASS, `CYCLES=527`, `INSTS=321`, `IPC=0.6091`
- `rv32ui-p-sw`: PASS, `CYCLES=854`, `INSTS=533`, `IPC=0.6241`
- `rv32ui-p-beq`: PASS, `CYCLES=446`, `INSTS=310`, `IPC=0.6951`
- `rv32mi-p-csr`: PASS, `CYCLES=283`, `INSTS=177`, `IPC=0.6254`
- `rv32um-p-mul`: PASS, `CYCLES=717`, `INSTS=472`, `IPC=0.6583`
- `rv32um-p-div`: PASS, `CYCLES=430`, `INSTS=147`, `IPC=0.3419`

### Dhrystone Generality Check

命令:

```sh
make dhrystone DUMPWAVE=0 DHRY_ITERS=10000
```

结果:

- 后向 taken baseline: `DHRYSTONE_METRIC: RUNS=10000 CYCLES=3630043 DPS=275478`
- 后向 + 前向 `BNE/BGEU`: `DHRYSTONE_METRIC: RUNS=10000 CYCLES=4050043 DPS=246910`
- 当前增强策略在 Dhrystone 上 benchmark cycles 增加约 `11.57%`，Dhrystone/s 下降约 `10.37%`。
- Dhrystone 前向 `BNE` taken 率只有 `62/130103 = 0.05%`，前向 `BGEU` taken 率只有 `94/10144 = 0.93%`。
- 结论是 `BNE/BGEU` 前向 taken 是 CoreMark profile 特化，不是通用静态分支预测规律；若目标转为通用 benchmark 集，BTFNT baseline 更稳。

Vivado 综合结果:

- `synth_design` completed successfully
- Errors: `0`
- Synthesis critical warnings: `0`
- Core LUT budget: `4894 <= 5000`, PASS
- Setup WNS: `-1.225ns`
- Setup TNS: `-230.030ns`
- Setup failing endpoints: `468`
- Hold WHS: `0.048ns`
- Hold failing endpoints: `0`
- Top setup path:
  - Source: `u_core/u_dispatch/u_dispatch_pipe/rs2_rdata_ff/qout_r_reg[0]/C`
  - Destination: `u_core/u_dispatch/u_dispatch_pipe/div_op2_ff/qout_r_reg[16]/D`
  - Data Path Delay: `11.075ns`
  - Logic Levels: `26`

## Timing Progress

- 优化前主要压力来自 WBU/GPR 前递和 dispatch/AGU 组合路径。
- 中间版本 WNS 曾在 `-3.431ns` 左右，top path 仍有 LSU/AXI 或 WBU 相关路径。
- 关闭 WBU-to-GPR、移动 AGU、简化 AXI interconnect 后，WNS 改善到约 `-2.194ns`。
- 添加 ALU operand fast path 后，WNS 改善到约 `-1.912ns`。
- 简化 BRU `misaligned_fetch` 后，WNS 改善到 `-1.229ns`。
- 当前 top path 已经不是 WBU/GPR，也不是 dispatch AGU，而是 BRU/CLINT/HDU/wait-slot 反馈到 MULDIV operand 的控制数据链。
- no-DBPU 静态分支增强后，CoreMark 从 `315.020161` 提升到 `326.064273`，core LUT 仍在 `5000` 预算内。
- 第二阶段 Vivado top path 仍是 dispatch 内部 `rs2_rdata_ff -> div_op2_ff`，说明分支预测增强没有重新引入 IFU/SBPU 关键路径。

## Experiments Not Kept

- 尝试将 LSU forward 在 `core_top` 侧寄存一拍，CoreMark 下降到约 `281.633020`，性能损失过大，未保留。
- pre-sync 历史探针中尝试关闭 HDU 的 LSU load bypass 输入，CoreMark 曾下降到约 `295.928030`，低于当时目标，未保留；该数字不要和当前同步 RAM 恢复基线混为同一实验。
- 尝试让无 issue 拍的 `issue_dec_info_bus` 不清零，CoreMark 仿真卡住，说明该清零仍参与正确性，已撤回。
- 尝试在 dispatch 侧保留更完整的 AGU 计算，Vivado WNS 变差，未保留。
- 尝试加入 128-entry BHT 动态方向预测，CoreMark 可到约 `336.75`，但 core LUT 增至约 `5397 > 5000`，不符合 no-DBPU 面积约束，未保留。
- 尝试给 MULDIV operand 加更激进的快速路径，对 CoreMark 基本无收益，且会碰到剩余 timing/面积压力，未保留。

## Lessons Learned

- 关键路径优化要先切掉跨阶段的宽组合前递。WBU-to-GPR 这种看似方便的 bypass，会把仲裁、cache、commit id、写数据选择全部压到 GPR read path 上。
- 性能不能只靠 WBU late forwarding。更好的做法是让 EXU 结果在更靠近消费者的位置前递，并用 wait-slot 记录依赖和数据。
- Load-use 性能很敏感。完全关闭 LSU bypass 可以改善结构复杂度，但 CoreMark 会明显掉分；应该保留 LSU 结果对 wait-slot/HDU busy release 的短路径。
- Dispatch 侧不适合恢复完整执行级 AGU/BRU 逻辑。当前允许并保留的是 `shared_addr_sum` 这种 MEM/BJP 共用的前置地址加法器；store mask/data、misalignment 和 branch compare 仍应留在 EXU 内用已寄存 operand 计算。
- 控制反馈比数据 mux 更容易成为下一条关键路径。BRU compare 到 CLINT/misaligned/flush，再回到 dispatch wait/operand，是当前剩余主问题。
- no-DBPU 分支优化不能只套用动态预测思路。动态 BHT 能涨分，但会直接撞上面积预算；低面积分支应该优先利用 workload profile 找稳定的静态模式。
- 静态分支预测不必只看方向。把方向和 branch 类型组合起来，可以避免把所有前向分支一刀切成 not-taken 或 taken。
- CoreMark 里前向 `BNE/BGEU` 是很值钱的预测对象，前向 `BEQ/BLTU/BGE` 则不适合在当前启发式下预测 taken。
- Dhrystone 里前向 `BNE/BGEU` 几乎全不跳，说明该静态特例不具备跨 benchmark 通用性。
- 不要只看 WNS。TNS、failing endpoints、LUT budget、CoreMark 和 ISA smoke 要一起看，否则很容易换来一个 timing 好但性能或正确性差的版本。
- 小改动也要快速跑 CoreMark。几行组合 gating 的变化可能导致 LSU 请求卡死，仿真比肉眼推理可靠。
- Vivado 综合路径里 route 占比长期超过 70%，说明除了逻辑层数，扇出和跨层级反馈也需要继续收敛。

## 2026-06-22 MUL Bank Bypass Checkpoint

- checkpoint base: `058f2d26 checkpoint: restore LSU bank bypass to branch compare`。
- 修改内容: 恢复 2-entry MUL result bypass bank；HDU 记录 MUL result 的 `commit_id -> bank`，dispatch_pipe 传递 hit/bank bit，EXU 内部 ALU/BRU/MUL/store-data operand mux 直接取 ALU/LSU/MUL bank。MEM address `shared_addr_sum` 仍不吃 LSU/MUL bypass。
- 附带修正: wait-slot BJP 由 LSU/MUL bypass 唤醒时同步置位 `bjp_pass_op*`，避免 BRU 被放行后仍使用旧 operand。
- CoreMark: `Iterations/Sec 255.477436`、program cycles `464509`、IPC `0.6899`、CRC `0xe714`；相对 `058f2d26` 的 `253.982444` 只恢复约 `+1.49` 分。
- ISA smoke: `rv32um-p-mul/mulh/mulhu/mulhsu`、`rv32ui-p-beq/bne/blt/bge/lw/sw/st_ld/jalr` PASS。
- alioth_soc OOC synth 10ns: `u_core=4380 LUT / 3235 FF`，WNS `-0.033ns`，TNS `-0.070ns`，hold WNS `0.171ns`。
- Top OOC setup path: `inst/u_axi_interconnect/m0_imem_r_cnt_dfflr/qout_r_reg[2]/C -> inst/u_core/u_dispatch/u_hdu/fifo_alu_bank_valid_reg[0]/D`，logic levels `21`，data path delay `9.992ns`，route `7.507ns`。
- 结论: 面积和 synth timing 仍在阶段规则内，但性能收益较小、WNS 变紧；下一步不应继续盲目扩大 bypass，而应压缩 HDU bank-valid 写使能控制链，并优先分析 `LOAD_RAW_QSTALL bjp`、`IFU pcstall`、`wait_not_ready` 等主瓶颈。

## Next Steps

- 将 dispatch wait-slot 的 operand 更新逻辑拆分，避免 BRU/CLINT 异常反馈直接进入 MULDIV operand D 端。
- 考虑对异常/跳转反馈做一级局部寄存或更明确的 valid-kill 协议，减少全局 flush 对宽 operand mux 的影响。
- 将 DIV/MUL operand 的 dispatch_pipe 写入条件进一步局部化，使非 MULDIV 指令时不需要走完整 wait-slot RAW 选择链。
- 针对当前 top path 做模块内重构，而不是继续扩大旁路网络。
- no-DBPU 分支后续继续保持无状态预测；如果要引入 BHT/BTB/TAGE，应放到动态分支预测分支中评估。
- 可以继续用 testbench 的 `BRANCH_*` profile 输出观察新 workload，再决定是否加入其他 branch-type 静态特例。
- 若 no-DBPU 默认目标切到通用 benchmark 集，建议给静态预测策略增加 profile 开关，或者回到更保守的 BTFNT。
- 后续若要真正闭合 100MHz，应跑实现阶段 `VIVADO_RUN_IMPL=1`，结合 post-place/post-route 报告判断 route 是否能由布局优化吸收。
