# 历史设计目录

`docs/history` 保存已经不再作为当前 RTL 设计依据的方案，供追溯设计演进和理解取舍时参考。这里的文档不能作为当前接口、参数、时序或性能结论的唯一依据

本轮整理以提交 `4e0102f3b1d176e0bbd09e9b0a4937d54debf413`（2026-07-17）为时间边界。首次编写早于该提交、且之后没有形成当前版本说明的设计文档统一归档到本目录；过程性实验记录仍放在 `docs/log`

## 当前已归档内容

- [旧增强 BPU 三路查询设计](enhanced_bpu_design.md)：描述 `alternate`、`successor` 和三份预测表副本，当前 RTL 已改为单一 `query_pc_q` 查询状态，当前说明见 [`../design/single_table_bpu_refactor.md`](../design/single_table_bpu_refactor.md)
- [No-DBPU 静态分支预测设计](no_dbpu_static_branch_prediction_design.md)：只适用于旧 `out_of_order_no_dbpu` 分支的静态方向策略，当前增强 BPU 查询说明见 [`../design/single_table_bpu_refactor.md`](../design/single_table_bpu_refactor.md)
- [E203/Hbirdv2 小面积 CPU 设计经验](e203_small_area_design_guide.md)：外部 CPU 参考设计的整理，不代表当前 Alkaid 的模块实现或配置
- [早期分支预测设计解读](branch_prediction_design.md)：边界提交前的分支预测、BHT、loop predictor、RAS 和 TAGE 说明
- [早期旁路与前递知识库](bypass_forwarding_knowledge_base.md)：边界提交前的 RAW、旁路和前递设计记录
- [LSU hot cache 早期设计](lsu_hot_cache_design.md)：边界提交前的热点缓存方案和性能分析
- [有限乱序发射早期设计](out_of_order_cpu_design.md)：边界提交前的 dispatch、HDU、等待槽和写回设计
- [RISC-V C/A 扩展早期设计](riscv_ac_extension_design.md)：边界提交前的压缩指令和原子指令扩展说明
- [时序、流水线冒险与接口兼容早期报告](timing_hazard_interface_design_report.md)：边界提交前的关键路径和接口设计记录

当前设计、验证报告、综合报告和性能报告仍统一放在 [`../design/`](../design/)，实验过程记录放在 [`../log/`](../log/)
