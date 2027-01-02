---
name: inkstone-dev
description: 处理 Inkstone 的功能开发、缺陷修复、重构、系统审核、研发流程维护、源码调查和 FEEDBACK.md 单项或批量追问，按风险选择工作流程。
---

# Inkstone 开发入口

以 dotfiles 为仓库根。遵循 AGENTS.md，非简单任务先读 nvim/DESIGN.md，再读 nvim/FEEDBACK.md。先检查工作树并保护已有改动。根据目标只读相关流程，链接相对当前文件。

| 目标 | 流程 |
| --- | --- |
| 跨子系统审核、审核后实施、技能体系维护 | [审核](playbooks/audit.md) |
| 解释行为、查历史、只读诊断 | [调查](playbooks/investigate.md) |
| 按编号、追问或批量处理反馈 | [反馈](playbooks/feedback.md)，每项按实际类型分流 |
| 恢复预期行为 | [修复](playbooks/bug-fix.md) |
| 新增或改变行为 | [功能](playbooks/feature.md) |
| 保持行为调整结构 | [重构](playbooks/refactor.md) |
| 性能测量与优化 | [性能](../inkstone-perf/SKILL.md) |
| Kaiju 上游版本适配 | [上游同步](../kaiju-upstream-sync/SKILL.md)，按授权范围执行 |

简单文案直接核对。修改共享逻辑时用[影响分析](../inkstone-impact/SKILL.md)查隐含依赖。涉及跨模块状态、进程边界、数据安全或反复失败时先用[架构分析](../inkstone-architect/SKILL.md)。

新增或修改辅助函数前先核对 Neovim 内置 API 是否已覆盖；升级 Neovim 基线版本时须核查运行时 `news.txt`/`deprecated.txt`，迁移废弃接口并同步 `nvim/tests/verify_nvim.lua` 静态守卫。

代码变更用[验证](../inkstone-verify/SKILL.md)复查原场景并运行完整回归。报告行为差异、证据和未验证范围。Lua 或主题变更提醒 :InkstoneReload。只读调查到结论即止，后台自诊断不写文件。普通任务不自动授权提交、推送或并行代理；处理 `FEEDBACK.md` 条目时按反馈流程在验证通过后每条单独本地 commit（仍不自动 push）。

用户要求复盘或同类遗漏重复时用[复盘](../inkstone-reflect/SKILL.md)提炼建议。检查技能链接和示例先运行 `./nvim/tests/run.sh --only skills`。需要比较提示词、模型或技能效果时用[评估](../inkstone-eval/SKILL.md)。
