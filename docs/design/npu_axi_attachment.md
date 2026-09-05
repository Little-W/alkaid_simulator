# NPU AXI 接口

`ENABLE_NPU_AXI=1` 在 `alkaid_soc_top` 导出两组完整 AXI4-Full 接口；要求 `XLEN=64`，物理地址和数据均为 64 位，外部 ID 为 8 位。

| SoC 端口 | SoC 方向 | 用途 |
|---|---|---|
| `NPU_DMA_AXI_*` | Slave | 接收 NPU 的 DMA 读写请求，经 M2 访问 DTCM |
| `NPU_CTRL_AXI_*` | Master | 将 CPU 对 NPU 控制窗口的访问经 OM3 发往 NPU |

默认关闭接口，RV32 开启时直接报错。接口宽度参考 `/media/proj_tmp/Transformer_NPU/rtl/top/npu_single_core_top.sv` 的 64 位数据和 8 位 ID；Alkaid 端地址仍保留用户要求的 64 位。实际连接该 NPU 的 24 位本地控制地址时，在 SoC 地址窗口译码之后连接低 24 位；本仓库没有实例化加速器本体。

DMA 边界复用 `npu_axi_master_boundary`。它包含 AW/W/B/AR/R 五个独立 FIFO，深度取 `AXI_PINGPONG_MASTER_STAGES`。现有 M2 仲裁每次允许一个未完成读和一个未完成写，边界分别保留完整 8 位请求 ID，在返回最后读 beat 或写响应时还原；窄 CPU fabric 使用 ID 0。控制接口将 CPU ID 显式零扩展至 8 位。OM3 继续使用 `AXI_PINGPONG_SLAVE_STAGES` 控制的完整五通道 FIFO。

当前 DMA 只支持 DTCM 窗口，默认地址 `0x8010_0000–0x8010_ffff`。其它 DMA 地址不会返回 DECERR，而是保持未接受；这不是任意目标的 DMA 路由接口。NPU 控制窗口默认 `0x9000_0000–0x90ff_ffff`。

DMA 与 CPU DCache、LSU hot cache 不一致。DMA 写入 CPU 已缓存的数据后，CPU 可能读到旧值；`fence` 不能代替尚未实现的缓存失效接口。因此，这个版本不能用于共享缓存数据的 CPU/NPU 协同执行。接口综合及独立传输验证不证明缓存一致性。

Vivado 同步流程支持 `ENABLE_NPU_AXI=1 XLEN=64`，在 BD 导出两组外部 AXI 总线及 `npu_axi_clk`、`npu_axi_resetn`。这些总线保持实际外部输入/输出，避免常量绑扎导致逻辑被优化掉。生成的 `alkaid_npu_boundary.xdc` 使用同一个 SoC 时钟，并给 AXI 输入/输出设置 0.5 ns 最大、0 ns 最小外部延时预算。这个预算必须与最终 NPU 集成约束核对；当前未完成含 NPU 接口的 120 MHz 综合时序验证。

验证入口：

```sh
make -f verif/Makefile run_case module/directed/axi_interconnect_npu module/directed/axi_interconnect PARALLEL_JOBS=1
```

NPU 用例实例化与 SoC 相同的 DMA 边界，覆盖 8 位非零 ID、64 位完整数据/字节使能、SIZE=3、对齐访问、四 beat 读写 burst、响应背压下排队的不同 ID，以及 CPU/NPU 的 DTCM 并发请求。控制窗口放在 4 GiB 以上，并检查完整 64 位控制读写数据。该用例使用两侧 FIFO 和 DCache，但没有覆盖 CPU 已缓存地址被 DMA 修改的场景。
