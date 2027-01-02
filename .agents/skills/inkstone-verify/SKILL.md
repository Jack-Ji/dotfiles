---
name: inkstone-verify
description: 验证 Inkstone 修改是否解决真实操作问题，选择隔离回归、PTY、Mock ACP、持久化或 Kaiju 宿主验证方法，界定覆盖范围。
---

# 验证 Inkstone

先确定可观察的失败条件和最接近用户的可用环境。测试文件均在 nvim/tests/，优先扩展原有夹具。按需读取对应指南。

- 面板、补全、窗口和路径看 [UI](references/ui.md)。
- Dev、PTY、热重载看[终端](references/terminal.md)。
- AI、权限和配额看 [ACP](references/acp.md)。
- 多文件事务、撤销、Feedback、Org、遥测和会话看[持久化](references/persistence.md)。
- 嵌入工作区及 Go 插件看 [Kaiju](references/kaiju.md)。

技能与手册用 `./nvim/tests/run.sh --only skills` 检查可达性、夹具和脚本语法。行为对照另看[评估](../inkstone-eval/SKILL.md)。专项回归可用 `--only org_ext`、`--only ai` 等。先查看摘要的实际通过和跳过项，区分环境故障与行为回归。

从仓库根运行 ./nvim/tests/run.sh，可用 NVIM_BIN 选择 Neovim。单独调试也沿用脚本中的临时 XDG、配置链接和环境清理，避免在真实笔记、状态目录或反馈文件上做破坏性测试。
异步断言等待明确事件或状态，设定超时，失败时输出关键值。清理自己启动的进程、定时器和夹具。
每次重构或移除功能时同步审计并清理过时/历史遗留测试（避免残留 `"old :X removed"` 之类一次性断言），禁止硬编码本机路径或未门控的 POSIX 权限检查，跨平台夹具优先复用 `nvim/tests/test_helpers.lua`（`tempdir()`、`check_dir_mode_0755()`、`mock_acp_cmd()`、`pty_io_preamble()`）。
报告原场景前后结果、实际运行的套件和跳过项。区分源码推断、模拟输入、真实进程及真实宿主。缺少平台或设备时给出最短剩余验收路径。

普通回归保留临时 HOME 和 XDG 隔离，真实供应商测试使用模拟 CLI。交互式子 Neovim 在 `--cmd` 中设置测试后端，避免启动后才改配置。只读 Go 缓存可改用临时 GOCACHE，已有依赖齐全时可用 GOPROXY=off。不得用真实账号补齐夹具。
