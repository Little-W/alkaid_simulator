# RV64 CoreMark 仿真性能基线

五级流水线 PERF + cache + master/slave 双侧 ping-pong，基线代码为
`04b14a65ec9c55a16c868889c79ccbfa59fc4838`。100 MHz 下 CoreMark **原始输出**为
`317.839707 Iterations/Sec`，归一化为 `3.17839707 Iterations/MHz`；
timed conditional branch 准确率 `91.8729%`，总 ticks 为 `314855`。

[基线 JSON](coremark_rv64_p5_perf_cachepp.json) 固定分数底线、CRC、全部配置和原始日志/ELF 的 SHA-256；
[UART 摘录](coremark_rv64_p5_perf_cachepp.uart.txt) 是真实日志中连续原文，不是模拟输出。
原始完整日志路径记录在 JSON 中。本记录未测量 RV64 DCache 命中率，不能用 RV32 命中率代替。

配置是 RV64/64 位物理地址、Zba/Zbb/Zbs/Zbc 开启、C/A 关闭、LSU hot cache 64 项/1 way、
I$ 共 2048 项/2 way、D$ 共 4096 项/2 way 且预取开启、两缓存 outstanding=4、
AXI 两侧 FIFO 各 1 级、enhanced BPU + 4×128 TAGE。NPU 接口关闭，不能把本记录作为 NPU-enabled 验证证据。

本记录是 **1 轮短仿真回归**：原始输出包含不足 10 秒的错误提示及 `Errors detected`。
四项 CRC 全部符合预期，但运行时长不满足 CoreMark 正式成绩要求。
不要删除该提示，也不要将本分数写成正式通过的长时间 CoreMark 成绩。
只采用程序自身 `Iterations/Sec`，不采用 `COREMARK_CYCLE_ESTIMATE`，也不使用打印截断后的秒数重算。

在主仓库根目录复测并检查不得退分：

```bash
python3 scripts/coremark_rv64_cache_gate.py
```

仅核对已有日志（不运行 RTL，不证明该日志对应当前源码或配置）：

```bash
python3 scripts/coremark_rv64_cache_gate.py --check-log verif/baselines/coremark_rv64_p5_perf_cachepp.uart.txt
```

后续同配置修改必须 CRC 正确且分数不低于基线。出现退分不能以时序收益抵消，也不能下调门槛。
新接受的优化若提高分数，应同步上调 JSON 底线并保存新证据，后续与最新接受的成绩比较。
修改程序、编译参数、时钟或配置的测试需单独建档，不得覆盖本基线来掩盖退分。
