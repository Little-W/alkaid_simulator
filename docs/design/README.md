# 设计与出版报告素材目录

`docs/design` 只保存可以直接用于设计说明、验证报告、综合与性能报告以及出版级文档编写的材料。这里的内容描述当前设计、可复核的验证结果和经过整理的工程结论，不保存单次试验过程中的临时记录

## 设计说明

- [增强 BPU 设计说明](enhanced_bpu_design.md)：BTB、BHT、GHR、TAGE、RAS、查询时序以及 IFU 取指数据流
- [增强 BPU 条件恢复](enhanced_cond_recovery_design.md)：条件分支方向错误时的地址恢复、历史恢复和训练过程
- [当前分支预测设计解读](branch_prediction_design.md)：现有动态与静态预测结构的边界
- [单表异步分支预测器重构说明](single_table_bpu_refactor.md)：单表查询时序与旧多表结构的对比
- [No-DBPU 静态分支预测设计](no_dbpu_static_branch_prediction_design.md)：小型方向预测器、循环预测器和性能边界
- [AXI ingress cache 设计](axi_ingress_cache.md)：AXI 入口、Icache 和 Dcache 结构
- [LSU hot cache 设计](lsu_hot_cache_design.md)：访存热点缓存的结构、性能收益和正确性边界
- [有限乱序发射设计](out_of_order_cpu_design.md)：dispatch、HDU、等待槽、写回和冒险处理
- [旁路与前递知识库](bypass_forwarding_knowledge_base.md)：RAW 处理、旁路边界和执行级数据传递
- [P3/P4 参数化流水线设计报告](p3_p4_pipeline_design_report.md)：三段、四段和五段流水的结构差异
- [可配置流水线 profile](pipeline_profiles.md)：流水线配置、验收指标和性能基线
- [E203/Hbirdv2 小面积 CPU 设计经验](e203_small_area_design_guide.md)：共享运算资源、FIFO 和 valid-ready 设计原则
- [RISC-V C/A 扩展设计](riscv_ac_extension_design.md)：压缩指令和原子指令扩展的隔离方式
- [时序、流水线冒险与接口兼容设计报告](timing_hazard_interface_design_report.md)：关键路径、冒险处理和模块接口约束

## 验证报告

- [Alkaid CPU 验证报告](verification_report.md)：profile、功能列表、测试用例、覆盖率结果和证据路径
- [源码行覆盖率审计](line_coverage_audit.md)：未命中源码行的分类、补充用例和审计结果

## 综合、时序与面积报告

- [Vivado A200T P3/P4/P5 综合、实现与 CoreMark 报告](vivado_a200t_matrix_report.md)：矩阵综合、实现时序和性能结果
- [RTL 结构检查器设计](rtl_structure_checker_design.md)：结构分析结果与 Vivado 时序结果的对照方法

## 出版报告素材

- [Alkaid CPU 设计报告 Markdown 稿](report.md)：出版级报告正文素材
- `Alkaid_CPU_design_report.docx`：Word 报告
- `Alkaid_CPU_design_report.pdf`：PDF 报告
- `media/`：报告插图资源

## 目录边界

实验计划、候选方案比较、被拒绝方案和过程性 checkpoint 记录统一放在 [`../log/`](../log/)，避免把过程记录当作当前设计结论。验证脚本、测试平台、第三方源码和机器生成的 VDB、coverage report、仿真日志仍保留在 `verif/` 与 `build/` 原位置
