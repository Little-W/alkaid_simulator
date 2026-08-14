# 实验记录目录

`docs/log` 保存不能直接作为当前设计结论的过程性材料，包括单次实验、候选方案筛选、被拒绝方案、综合探针和结构分析 checkpoint。记录应保留配置、源码基线、执行命令、结果和保留或放弃的决定，便于复查历史依据

## 当前记录

- [MUL 可变延时实验](mul_variable_latency_experiment.md)
- [P3 A200T 面积审计与 RTL 收敛方案](p3_a200t_area_audit.md)
- [P3 E203 风格面积重写计划](p3_e203_style_rewrite_plan.md)
- [P3 基于 P4 的面积实验记录](p3_p4_area_convergence_note.md)
- [关键路径优化总结](critical_path_optimization_summary.md)
- [RV64 CoreMark 性能分析报告](rv64_performance_analysis_report.md)
- [插图更新与生成提示词](figure_generation_prompts.md)
- [`media/image3.jpeg`](media/image3.jpeg)：未被正式报告引用的历史插图素材
- [`checkpoints/`](checkpoints/)：P5 分支预测、取指控制、综合设置和 RTL 结构分析的独立记录

## 与设计报告的边界

`docs/design` 只引用已经整理为设计结论或报告证据的内容。实验记录中的中间数字、失败尝试和待复现实验不应直接写入当前设计结论；确认有效后，再将稳定结论整理到相应设计报告或性能报告中

验证脚本、测试平台和第三方源码仍保留在 `verif/`，机器生成的仿真日志、VDB 和综合原始报告仍保留在 `build/`。这些文件不复制到文档目录，避免产生两份不一致的结果
