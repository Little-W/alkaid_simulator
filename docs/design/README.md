# 设计与出版报告素材目录

`docs/design` 只保存可以直接用于设计说明、验证报告、综合与性能报告以及出版级文档编写的材料。这里的内容描述当前设计、可复核的验证结果和经过整理的工程结论，不保存单次试验过程中的临时记录

## 设计说明

- [Alkaid多核模式设计](Alkaid多核模式设计.md)：双hart硬件、软件、验证与性能设计说明
- [多核CPU设计和一致性处理](多核CPU设计和一致性处理.md)：多核基础、主流Cache一致性协议、原子操作与验证教程
- [架构改进与设计文档同步说明](architecture_update_report.md)：列出受影响模块、接口、配置参数和各设计文档的同步内容
- [单表增强 BPU 设计](single_table_bpu_refactor.md)：当前单表查询时序、恢复路径与旧多表结构的对比
- [Cache 设计说明](axi_ingress_cache.md)：AXI4-Lite Cache、乒乓缓存、ICache、DCache 与 LSU L0 Cache 的结构和边界
- [P3/P4 参数化流水线设计报告](p3_p4_pipeline_design_report.md)：三级、四级和五级流水线的寄存器边界与模块结构差异
- [可配置流水线 profile](pipeline_profiles.md)：流水线配置、验收指标和性能基线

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

已经不再使用的设计版本统一放在 [`../history/`](../history/)，实验计划、候选方案比较、被拒绝方案和过程性 checkpoint 记录统一放在 [`../log/`](../log/)。验证脚本、测试平台、第三方源码和机器生成的 VDB、coverage report、仿真日志仍保留在 `verif/` 与 `build/` 原位置
