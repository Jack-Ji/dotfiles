# Inkstone Neovim 工具集技术设计文档

本文档记录 **Inkstone**（本仓库 `nvim/` 下整套纯内置、零外部插件下载的现代 Neovim 工具集）的架构决策、命名空间规范、跨平台工程设计、Neovim 0.13 原生能力架构及已踩坑点，作为后续持续改进与重构的核心依据。

---

## 1. 设计定位与核心约束

| 原则 | 说明 |
| --- | --- |
| **零二次下载 / 100% 离线** | 不依赖 `lazy.nvim`、`vim-plug`、`coc.nvim`、Node.js 或任何 GitHub 插件拉取；clone 后软链即可使用。 |
| **工具脚本统一使用 Lua** | 开发、测试、构建及技能脚本只使用 Neovim 内置 Lua 和原生 API，独立脚本通过 `nvim -l` 执行，不引入其他语言运行时或第三方脚本库。平台启动脚本保持精简。仅在具体操作需要时通过 `vim.system` 调用相应工具链，如编译或测试 Kaiju 原生插件时调用 Go。 |
| **尽可能依托 Neovim 原生能力** | 使用内置 Lua、`vim.lsp`、`vim.diagnostic`、`vim.snippet`、`vim.text.diff`、`vim.system`、`vim.fs`、`vim.ui` 与 Treesitter。 |
| **无强制外部 CLI / 字体依赖** | 不强制要求 `rg`、`fd`、`fzf` 或 Nerd Font；UI 使用通用 Unicode 符号（`▸` `▾` `▎` `┃` `│` `●`），搜索有则优先加速、无则自动回退。 |
| **跨平台一致体验** | 同时支持 Linux、macOS（含 Bash 3.2 与 `Apple_Terminal`）及 Windows（PowerShell 5.1/7+、NTFS、CRLF、`.cmd`/`.bat` 包装器）。 |
| **默认目录权限 `0755`** | 仓库内及代码运行时新建目录均显式保证 `0755`（`umask 022` / `mkdir -m 0755` / `vim.fs.mkdir(..., { parents = true, mode = 0x1ed })`）。 |
| **高可维护、故障隔离** | 全部自研代码统一收敛在 `inkstone` 命名空间，模块独立且通过 `pcall` 隔离加载，单点故障不阻塞启动。 |
| **个人专用 / 无历史包袱** | 面向单人自用，不保留向后兼容层或旧名称别名；重构时直接清理到位，保持实现简洁。 |
| **功能与入口正交** | 严控命令、快捷键与功能入口数量，避免同义别名和碎片化指令引发功能爆炸；同类操作优先收敛为单一主命令（子命令补全）或面板内局部按键。 |

---

## 2. `inkstone` 统一命名空间规范

整套自研 Neovim 工具集统称为 **Inkstone**，所有对外/全局标识符必须遵循下表：

| 类别 | 规范 | 示例 |
| --- | --- | --- |
| **Lua 根模块** | `require("inkstone")` | `nvim/lua/inkstone/init.lua` |
| **核心模块** | `inkstone.core.*` | `inkstone.core.platform` / `file` / `options` / `filetypes` / `keymaps` / `autocmds` |
| **插件模块** | `inkstone.plugins.*` | `inkstone.plugins.ui` / `picker` / `lsp` / `completion` / `acp` / `ai` ... |
| **高亮组** | `Inkstone*` | `InkstoneStatusNormal`, `InkstoneGitAdd`, `InkstoneFloatSbar`, `InkstoneAiBadge` |
| **Augroup** | `Inkstone*` | `InkstoneCore`, `InkstoneLsp`, `InkstoneCompletion`, `InkstoneFloatScrollbar`, `InkstoneAi` |
| **Namespace** | `Inkstone*` | `InkstonePicker`, `InkstoneExplorer`, `InkstoneOutline`, `InkstoneGitGutter`, `InkstoneAi` |
| **自定义 Filetype** | `inkstone_*` | `inkstone_explorer`, `inkstone_outline`, `inkstone_git`, `inkstone_blame`, `inkstone_help` |
| **Buffer/Window 变量** | `inkstone_*` | `vim.b.inkstone_completion_doc`, `vim.b.inkstone_scrollbar`, `vim.w.inkstone_scroll_hint` |
| **全局配置项** | `vim.g.inkstone_*` | 见下方清单 |

### 全局配置项（`vim.g.inkstone_*`）

#### 基础与界面

- `vim.g.inkstone_root`（`string`）：自定义 Inkstone 根目录覆盖（供遥测定位 `FEEDBACK.md` 与 `DESIGN.md`）。
- `vim.g.inkstone_transparent`（`boolean`）：透明背景开关（需在加载主题前设置）。
- `vim.g.inkstone_term_colors`（`number`）：显式覆盖非 GUI 终端色数档位（`256` / `16` / `8`），未设置时由 `platform.term_colors()` 自动探测。
- `vim.g.inkstone_ui2`（`boolean`）：是否启用 Neovim 0.13 实验性 `vim._core.ui2` 消息与命令行浮层，默认 `false`。
- `vim.g.inkstone_resize_debounce_ms`（`number`）：终端分屏宽度调整的预览合并延迟（毫秒），默认 `160`。
- `vim.g.inkstone_notify_blink_ms`（`number`）：状态栏未读/待处理提醒闪烁间隔（毫秒），默认 `600`。
- `vim.g.inkstone_notify_blink_cycles`（`number`）：状态栏未读与反馈提醒共用一个计时器，默认闪烁 3 轮后常亮，未读标记或各类反馈数量变化时重新计数。Chat 会话列表的 `[NEW]` 使用相同周期数。设 `0` 直接常亮。
- `vim.g.inkstone_reduced_motion`（`boolean`）：全局减少动态效果开关（关闭光标闪烁、未读闪烁及转帧动画，改为静态 `*` 标识），默认 `false`。

#### ACP 与 AI

- `vim.g.inkstone_acp_cmd`（`string[] | string`）：auto 模式下固定 ACP 启动命令，未设置时按 `agy`、`codex-acp`、`dsh` 自动选择。
- `vim.g.inkstone_acp_request_timeout_ms`（`number`）：ACP 控制类 RPC 超时（毫秒），默认 `30000`，dsh 建会话及 dsh/auto 切换默认 `45000`。
- `vim.g.inkstone_acp_prompt_timeout_ms`（`number`）：ACP `session/prompt` 无响应超时（毫秒，流式活跃自动顺延），默认 `180000`。
- `vim.g.inkstone_ai_auto`（`boolean`）：是否默认开启实时 AI 代码分析，默认 `true`。
- `vim.g.inkstone_ai_debounce_ms`（`number`）：编辑停顿防抖延迟（毫秒），默认 `3000`。
- `vim.g.inkstone_ai_auto_max_lines`（`number`）：自动 L1 后续轮次的代码窗口上限（最小 `120`），默认 `600`。自动首轮与聚焦重试最多 `120` 行。
- `vim.g.inkstone_ai_max_turns`（`number`）：分析会话轮次上限（到达后自动轮换），默认 `8`。
- `vim.g.inkstone_ai_model`（`string`）：默认 `gemini-pro-orchestrator-neon`，供新聊天、分析、审查和反馈诊断使用；空字符串或后端未提供时跟随后端。
- `vim.g.inkstone_ai_chat_default_mode`（`string`）：新 AI Chat 会话默认模式（`ask`/`agent`/`auto`），默认 `ask`。
- `vim.g.inkstone_ai_usage_cmd`（`string[] | string`）：自定义配额查询命令，优先于内置后端适配器。
- `vim.g.inkstone_ai_quota_timeout_ms`（`number`）：AI 配额查询单次超时（毫秒，钳制 `100..60000`），默认 `12000`；用量命令超时或失败自动重试一次。
- `vim.g.inkstone_ai_context_budget`（`number`）：AI 上下文 Bundle 总字符预算，默认 `200000`（范围 `4000..800000`）。
- `vim.g.inkstone_ai_refactor_budget`（`number`）：重构 `build_bundle` 字符预算，默认 `16000`。
- `vim.g.inkstone_ai_refactor_patch_min_lines`（`number`）：重构启用行号区间 JSON patch 协议的最小行数，默认 `25`。
- `vim.g.inkstone_ai_session_token_limit`（`number`）：AI Chat 会话总上下文警戒上限（tokens），默认 `200000`。
- `vim.g.inkstone_ai_auto_compact_pct`（`number | false`）：AI Chat 自动压缩阈值百分比，默认 `90`（钳制 `50..100`，`0`/`false` 禁用）。
- `vim.g.inkstone_ai_rules_max_chars`（`number`）：项目规则/设计文档自动注入上限（字符数），默认 `10000`。
- `vim.g.inkstone_ai_org_context`（`boolean`）：是否自动向 AI 注入当前工程与白名单 Org 上下文，默认 `true`。
- `vim.g.inkstone_ai_org_max_chars`（`number`）：Org 上下文自动注入上限（字符数），默认 `3000`（L2 不超过预算 `15%` 与 `6000`）。
- `vim.g.inkstone_ai_org_tags`（`string | string[]`）：额外匹配 `org_dir` 笔记的项目别名标签（默认匹配归一化仓库目录名 `:<repo>:` 与 `:INKSTONE-AI:`）。
- `vim.g.inkstone_ai_headless`（`boolean`）：仅用于无头测试，允许在无 UI 环境下触发自动分析。

#### 体验遥测与反馈

- `vim.g.inkstone_telemetry_enabled`（`boolean`）：是否启用本地体验遥测与异常采集，默认 `true`。
- `vim.g.inkstone_telemetry_auto_analyze`（`boolean`）：达到阈值时是否在空闲后台自动调用 AI 自我诊断并更新 `FEEDBACK.md`，默认 `true`。
- `vim.g.inkstone_telemetry_idle_ms`（`number`）：后台自动诊断前的空闲防抖延迟（毫秒），默认 `45000`。
- `vim.g.inkstone_telemetry_poll_ms`（`number`）：运行期 `:messages` / `v:errmsg` 增量轮询间隔（毫秒），默认 `5000`。
- `vim.g.inkstone_telemetry_cooldown_sec`（`number`）：自动诊断冷却时间（秒），默认 `1800`。
- `vim.g.inkstone_telemetry_error_threshold` / `vim.g.inkstone_telemetry_friction_threshold` / `vim.g.inkstone_telemetry_note_threshold` / `vim.g.inkstone_telemetry_session_threshold`（`number`）：自动分析触发阈值，默认分别为 `3` / `8` / `2` / `5`。
- `vim.g.inkstone_feedback_path`（`string`）：自定义导出 Markdown 路径，默认 `<inkstone_root>/FEEDBACK.md`（即 `nvim/FEEDBACK.md`）。
- `vim.g.inkstone_feedback_archive_roll_limit`（`number`）：归档条目滚动阈值（最小 `20`），默认 `500`。
- `vim.g.inkstone_telemetry_headless`（`boolean`）：仅用于无头测试，允许在无 UI 环境下采集与自动分析。

#### Org 工作流

- `vim.g.inkstone_org_dir`（`string`）：全局 Org-flavored Markdown 笔记与任务根目录，默认 `~/notes`。
- `vim.g.inkstone_org_include_repo`（`boolean`）：是否自动将当前仓库的 `TODO.md` / `NOTES.md` 纳入 Agenda 聚合，默认 `true`。
- `vim.g.inkstone_org_enforce_dependencies`（`boolean`）：子任务未完成时阻止父任务进入 DONE，默认 `true`。
- `vim.g.inkstone_org_agenda_days`（`number`）：Agenda `Upcoming` 窗口天数，默认 `7`。
- `vim.g.inkstone_org_cursor_hint`（`boolean`）：Normal 模式下是否在行内动态提示当前行类型的 Org 可用按键，默认 `true`。
- `vim.g.inkstone_org_auto_sync`（`boolean`）：保存 `org_dir` 内文件后是否自动防抖执行 Git 双向同步，默认 `false`。
- `vim.g.inkstone_org_auto_sync_ms`（`number`）：自动同步防抖延迟（毫秒），默认 `5000`。
- `vim.g.inkstone_org_agenda_views`（`table[]`）：自定义 Agenda 视图预设（`{ name, view, scope, filter, group_by, show_done_days }`）。
- `vim.g.inkstone_org_capture_templates`（`table`）：自定义或覆写多行 Capture 模板（仅支持安全静态占位符，禁止任意代码执行）。

#### Dev 抽屉与 Kaiju

- `vim.g.inkstone_dev_cmd`（`string[] | string`）：auto 模式下固定 `:AI dev` 命令，未设置时按 `agy`、`codex`、`dsh-tui` 自动选择。
- `vim.g.inkstone_dev_cwd`（`string`）：`:AI dev` 工作目录覆盖。
- `vim.g.inkstone_dev_width`（`number`）：`:AI dev` 右侧抽屉初始列宽。
- `vim.g.inkstone_dev_submit_delay_ms`（`number`）：向运行中 Dev TUI 补发 `\r` 的延迟（毫秒），默认 `250`。
- `vim.g.inkstone_dev_notify_idle_ms`（`number`）：Dev 后台输出空闲判定提醒延迟（毫秒），默认 `1200`。
- `vim.g.inkstone_dev_ready_settle_ms`（`number`）：Dev TUI 就绪后发送排队消息的稳定等待（毫秒），默认 `200`。
- `vim.g.inkstone_dev_ready_fallback_ms`（`number`）：Dev TUI 就绪探测兜底超时（毫秒），默认 `1500`。
- `vim.g.inkstone_dev_turn_start_timeout_ms`（`number`）：向支持 OSC 7501 的 Dev 会话派发提示后等待进入 `working` 的兜底超时（毫秒），默认 `15000`。
- `vim.g.inkstone_kaiju_embedded`（`boolean`）：嵌入 Kaiju 工作区标记（由 `KAIJU_EMBEDDED=1` 自动置 `true`）。
- `vim.g.inkstone_kaiju_auto_sync`（`boolean`）：嵌入模式下是否每日自动检查本地 Kaiju 源码更新，默认启用（设 `false` 禁用）。
- `vim.g.inkstone_kaiju_source_dir`（`string`）：自定义本地 Kaiju 源码仓库路径覆盖。

> 后续扩展建议：如需在 `nvim/init.lua` 中做精细化开关/配置，可优先向 `require("inkstone").setup({ plugins = { <name> = false | { ... } } })` 传参，尽量减少新增 `vim.g.*`。

---

## 3. 系统分层与模块职责

```text
nvim/
├── init.lua                        # 极简入口：require("inkstone").setup()
├── install.sh / install.ps1        # 跨平台幂等安装/卸载与环境检测脚本
├── VISUAL.md                       # 视觉设计参考基准（对比度、层级、字形、动效与退化清单）
├── colors/inkstone.lua             # 原生 nvim_set_hl 主题（TrueColor + 256/16/8 色自适应）
├── ftplugin/{c,cpp,dart,go,php}.lua# 语言专属行为（缩进、保存格式化、Go 运行）
├── kaiju/                          # Kaiju 原生 Go 编辑器工作区插件（嵌入 Neovim 0.13 + IBus/CJK/DPI/MCP 同步）
├── syntax/ indent/                 # 仅内嵌 Neovim 未自带的 templ / kage / glsl / hlsl
└── lua/inkstone/
    ├── init.lua                    # 统一编排器：版本检查、core、主题、plugins（pcall 隔离）
    ├── core/
    │   ├── platform.lua            # 跨平台抽象层（OS/路径/命令包装/终端能力/Git 探测）
    │   ├── file.lua                # 原子写盘、符号链接拒绝、独占锁与版本校验
    │   ├── options.lua             # 基础选项、Leader（<Space>）、自适应 TrueColor
    │   ├── filetypes.lua           # vim.filetype.add 自定义后缀映射
    │   ├── keymaps.lua             # 保留 jk 等习惯、窗口/Buffer 键位与未匹配 <Space> 保护
    │   └── autocmds.lua            # Yank 高亮、光标恢复、q 关闭面板、自动 Treesitter
    └── plugins/
        ├── telemetry.lua           # 体验遥测、异常收集、空闲 AI 自我诊断与 FEEDBACK.md 自动沉淀
        ├── ui.lua                  # 浮窗构建器、自动右边框滚动条、头部翻页提示、vim.ui、速查表
        ├── editing.lua             # 轻量智能括号配对与 smart_cr()
        ├── statusline.lua          # 全局状态栏（laststatus=3），零渲染期子进程 + 统一上下文快捷键提示引擎
        ├── picker.lua              # 浮窗模糊查找 + 预览（fd/rg/git/grep/纯 Lua 多级回退）
        ├── explorer.lua            # 左侧文件树（默认不抢焦点）+ 异步 Git 状态徽标
        ├── outline.lua             # 右侧 LSP 符号大纲（默认不抢焦点）+ ctags 回退
        ├── git.lua                 # vim.text.diff 行内 Diff 槽、Hunk 操作、Blame、:Git 面板
        ├── lsp.lua                 # 声明式原生 vim.lsp 多语言管理与诊断 UI
        ├── completion.lua          # 异步原生 PUM 补全 + 文档预览 + 自动导入 + Snippet
        ├── session.lua             # stdpath("state")/sessions 会话管理
        ├── agent_term.lua          # 内嵌 agy/codex/dsh 开发抽屉、跨热重载保活 PTY、贴底跟随与续聊
        ├── kaiju.lua               # Kaiju 工程校验、编辑器操作、ACP 的 MCP 服务发现
        ├── acp.lua                 # 标准 ACP NDJSON JSON-RPC 2.0 双向客户端（会话级权限策略、路径边界与请求队列）
        ├── ai_app_server.lua       # App Server 短连接、握手与分页查询，供配额与 Dev 续聊共用
        ├── ai_quota.lua            # 各后端的配额查询、窗口解析与模型适配
        ├── ai_context.lua          # 上下文引擎（语义块、文件头、Repo Map、规则注入、@引用、Tray、LSP 关联）
        ├── ai_chat.lua             # 持久多轮 AI 对话面板（双窗格、Bash Readline、path:line 跳转）
        ├── dsh-acp.yml            # 内置 dsh ACP 的模型目录请求超时补丁
        ├── ai_backend.lua          # ACP 与 Dev 的命令选择、可执行文件缓存及故障冷却
        ├── ai_store.lua            # 工作区分析结果持久化（单文件建议、已应用回退快照、L2 审查进度、忽略指纹）
        ├── ai.lua                  # AI 编排入口（L1 分析、L2 深度/Diff 审查、重构、多文件四窗格建议弹窗）
        ├── org_parser.lua          # 纯 Lua Org-flavored Markdown 解析、日期/周期/自然周、折叠与子树操纵
        ├── org_store.lua           # 索引、文件读写、跨文件事务与撤销
        ├── org_table.lua           # Markdown 表格管理（行列增删移、对齐、多类型排序、CSV/TSV、安全公式求值）
        ├── org_calendar.lua        # 单焦点输入 + 纯 ASCII 月历网格联动日期选择器
        ├── org_sync.lua            # 异步 Git 私有仓库双向同步引擎（add/commit/pull --rebase/push）
        ├── org_agenda.lua          # 多视图 Agenda（List/Week/Day/Archived）、预设筛选与跨文件 Refile
        ├── org_capture.lua         # 多行模板 Capture（Visual 选区、L2 日期/目标/标签、草稿防丢）
        └── org.lua                 # 工作流编排、缓冲区装饰、Clock、双链、AI
```

### 关键架构不变量

1. **状态栏渲染期零子进程**：`statusline.render()` 只能读取内存缓存（Git 分支异步更新、AI 徽标读取 `buf_state`），严禁同步执行外部命令。
2. **懒启动原则**：`lsp.lua` 按 `FileType` 且可执行文件存在时启动；`acp.lua` 仅在首次请求时启动子进程，保证冷启动 `< 100ms`。
3. **无孤儿浮窗**：所有辅助浮窗（补全文档、滚动条）必须使用 `close_win_safe` 并在父窗口销毁或状态切换时清理。
4. **可撤销修改**：AI 修复与重构必须先经 `vim.text.diff` 预览确认，并通过 `nvim_buf_set_lines` 写入缓冲区（支持 `u` 单步撤销），绝不在后台直接改磁盘。重构块共享预览范围快照，应用或回退前校验整个范围，包括纯插入的锚点。批量操作构建完整替换区间并一次写入，成功后才更新块状态与后续偏移。
5. **非侵入式侧栏与安全 Leader**：`explorer.lua`（`<leader>e` / `<leader>E`，`inkstone_explorer`）与 `outline.lua` 默认仅展开不抢光标焦点（需交互时 `<C-h>` / `<C-l>` 切入），作为专门浏览当前工程/符号的工具栏；直接打开任意目录（`nvim <dir>` / `:e <dir>` / `:vsplit <dir>`）则会在**当前目标窗口内**就地打开独立目录树（`inkstone_dir`，支持展开子目录、`../`、`g<CR>` 进子目录、`<CR>` 在同窗打开文件），绝不强制抢占左侧分屏。`core/keymaps.lua` 在普通模式为 `<Space>` 注册未匹配兜底，经 `getchar(1)` + `getcharstr(0)` 吞掉误触的后续按键，避免回落成编辑或插入指令。
6. **状态栏上下文快捷键提示基线**：所有交互面板、侧栏、浮窗或特殊视图均须通过 `statusline.lua`（`vim.b[buf].inkstone_status_hints` 或 `statusline.register_context()`）在底部状态栏按当前模式展示相关快捷键（`InkstoneStatusKey` + `InkstoneStatusMuted`），随终端宽度自适应裁剪且保持纯内存零子进程；命令行输入 `:` 时亦通过 `CmdlineEnter`/`CmdlineChanged`/`CmdlineLeave` 实时展示子命令提示与简要说明（`statusline.register_command_hints()`）。
7. **功能与入口正交原则**：严控全局命令与 `<leader>` 快捷键数量；禁止为面板内已有操作或可由主命令子参数（Tab 补全）表达的行为新增碎片化命令或同义别名。
8. **命令元数据单一来源**：`statusline.lua` 的 `cmd_hints` + `cmd_order`（经 `statusline.get_command_hints()` 导出）同时驱动 `<leader>:` 命令面板、`:` 命令行子命令提示与 `<leader>?` 速查表的 Commands 标签页（`<Tab>` / `c` / `1` / `2` 切换，不新增全局入口）；每级子命令以 `default = true` 标记无参默认行为，排在首位并渲染为 `(默认)`，Keymaps 标签页仅收录快捷键不混入 Ex 指令。`statusline.audit_command_surfaces()`（在 `verify_nvim.lua` 中自动运行）统一校验 SSOT 与 Neovim Ex 命令、1/2 级 Tab 补全、Commands 标签页、命令面板、状态栏提示及 Keymaps 标签页的一致性。新增命令时只需补充该表并确保注册与补全对齐。
9. **终端分屏的宽度调整合并**：可见终端分屏（如 `:AI dev` 中的 `agy` TUI）每次 `vertical resize` 都会触发 `SIGWINCH` 与整屏重绘，连续 `<A-Left>/<A-Right>` 会严重卡顿。`core/keymaps.lua` 的 `resize_width()` 在检测到终端分屏时仅移动浮动竖线预览，空闲 `160ms`（`vim.g.inkstone_resize_debounce_ms`）后一次性 `nvim_win_set_width`；无终端时保持即时调整。`agent_term.lua` 的自动跟随以 `35ms` uv 定时器节流，`on_lines` 在已排队或未跟随时快速返回。
10. **修改与撤销操作二次确认**：所有触发修改（写入代码/文件、修改持久化状态、Git 暂存/提交、删除、清空）或撤销/回退/取消（回滚修改、撤回提问、重置 hunk、中止在途任务、恢复归档）的交互按钮与命令入口，均须经过 `ui.confirm` 二次确认（第 1 行默认取消；破坏性、不可逆、撤销/回退与在途任务取消须设 `danger = true`，禁止用 `#vim.api.nvim_list_uis() == 0` 跳过）。异步任务取消在回调中须校验任务身份以保证幂等。聊天按会话与轮次校验，`:AI cancel` 与 `:AI restart` 还核对 ACP 进程、切换任务和活动状态。例外：常规缓冲区 Vim 编辑/撤销键、只读导航/预览/筛选/刷新操作，以及仅打开 `vim.ui.input` 表单（`<CR>` 提交、`<Esc>` 取消）的按钮。

---

## 4. Neovim 0.13 原生能力架构

基线目标为 **Neovim 0.13.0+**，直接采用原生现代 API：

| 能力 | Neovim 0.13 原生实现 |
| --- | --- |
| LSP 生命周期 | `vim.lsp.config()` + `vim.lsp.enable()`（`root_dir` 回调兜底单文件附加，`exit_timeout = 1000`），配合 `client:supports_method` / `client:request_sync` / `client:exec_cmd` / `client:stop` |
| LSP 补全 | 原生 `vim.lsp.completion.enable(..., { autotrigger = true, convert = ... })` + `completeopt`（`fuzzy`/`popup`），保留路径与 buffer 词回退 |
| LSP 增强能力 | 按服务端支持自动启用 `inlay_hint`、`codelens`（含 `grx`）、`document_color`、`linked_editing_range` 与非 Markdown 文件的 `vim.lsp.foldexpr()` / `foldtext()` |
| 诊断跳转 | `vim.diagnostic.jump({ count = dir })` + `vim.diagnostic.config({ jump = { on_jump = ... } })` |
| 浮窗与菜单样式 | 全局 `winborder = "rounded"`、`pumborder = "rounded"`、`pummaxwidth = 60` 与 `diffopt`（`linematch:40`、`indent-heuristic`、`inline:char`）；无框浮窗（遮罩/滚动条）显式设置 `border = "none"` |
| 操作高亮与事件 | `TextYankPost` + `TextPutPost` 调用 `vim.hl.hl_op()`；外部变更依赖 0.13 原生文件监听 `autoread`（`FocusGained`/`TermLeave`） |
| 常用现代化 API | `vim.text.diff`、`vim.uri.to_fname` / `vim.uri.from_fname`、`vim.fs.mkdir(..., { parents = true, mode = 0x1ed })`、autocmd/keymap `buf =` 键、原生 `make_client_capabilities()`（无冗余 `build_capabilities()` 覆写）、`nvim_win_resize`、`vim.api.nvim_ui_send`、`jobstart(..., { term = true })`、统一 `ui.add_hl()` extmark 高亮（替代 `nvim_buf_add_highlight`）；内置 `:browse oldfiles`/`:recover`/`:tselect`/`z=` 自动委托 `vim.ui.select`，保留原生 `Q` 多光标与 `al`/`il` 文本对象 |
| 遥测错误采集 | `telemetry._extract_message_errors()` 同步兼容传统 `Error detected while processing` / `Error executing` 与 0.12/0.13 精简前缀 `Error in` / `Lua:` |
| 消息界面（可选） | `vim.g.inkstone_ui2 = true` 时按需启用实验性 `vim._core.ui2` |
| 主题高亮组 | 补齐 `PmenuBorder`、`ComplMatchIns`、`DiffTextAdd`、`SnippetTabstopActive`、`LspReferenceTarget`、`Dimmed`、`OkMsg`、`StderrMsg`、`StdoutMsg`、`CursorLineSign`、`CursorLineFold` |

**版本升级核查准则**：优先使用 Neovim 原生内置能力而非重复造轮子；每次升级 Neovim 基线版本时，必须核对运行时 `news.txt` 与 `deprecated.txt`，迁移废弃 API、清理已被内置覆盖的封装，并同步更新 `nvim/tests/verify_nvim.lua` 的废弃 API 静态守卫。

---

## 5. 跨平台工程设计（Linux / macOS / Windows）

全部平台差异集中封装在 `inkstone.core.platform`：

- **路径规范化与比较**：
  - `parent_dir(dir)`：左侧项目树与同窗目录视图共用 `../`、`-` 和 `g<CR>` 导航，在 POSIX 根、盘符根和 UNC 共享根停止。各视图独立维护浏览根目录，不改工作目录，普通子目录仍用回车展开或收起。
  - **目录接管时序**：Neovim 0.13 的 `plugin/dir.lua` 独立于 netrw，能先把目录变为 `nowrite`。Explorer 启用时设置 `vim.g.loaded_nvim_dir_plugin`，热重载清理 `nvim.dir` 自动命令并接管可见的未修改本地目录。延迟处理前核对原窗口和缓冲区。回归须等 `VimEnter` 后再检查，单靠 `-c` 启动阶段的断言会漏掉冲突。
  - `normalize(path)`：Windows 将 `\` 统一为 `/`；保留 POSIX 根 `/` 与盘符根 `C:/`。
  - `path_key(path)`：Windows NTFS 下统一转小写，用于 `git_status`、`fs/read_text_file`、`explorer.reveal` 等匹配。
  - `join(...)`：封装 `vim.fs.joinpath`，避免根目录拼接出现 `//`。
  - `relative_to(path, root)`：返回 Git 兼容的正斜杠相对路径。
- **Windows 命令包装**：
  - LSP 初始化时每个服务只调用一次 `exepath()`，启用判断和 Windows 包装器解析共用结果。
  - `resolve_cmd(cmd)`：通过 `vim.fn.exepath` 定位后，若为 `.cmd`/`.bat`（如 `dart.bat`、`pyright-langserver.cmd`、`typescript-language-server.cmd`），自动包装为 `{ "cmd.exe", "/c", exe, ... }`，防止 `libuv` 报 `ENOENT`。
- **终端 TrueColor 与斜体**：
  - 识别 `gui_running`、`COLORTERM=truecolor|24bit`、`WT_SESSION`（Windows Terminal）、iTerm2、WezTerm、Ghostty、Alacritty、VS Code 等。
  - macOS `Apple_Terminal` 默认返回 `false`（除非显式设置 `COLORTERM`）；`platform.term_colors()` 区分 `256`/`16`/`8` 色档位（支持 `vim.g.inkstone_term_colors` 覆盖），供 `inkstone.lua` 在非 GUI 下填充对应 `ctermfg`/`ctermbg`。
- **CRLF 兼容**：
  - `git.lua` 对 `git show :<rel>` 与 `vim.text.diff` 输入统一规范化 `\r\n -> \n`，防止 Windows 仓库整文件误报 diff。
- **搜索与文件遍历零依赖回退**：
  - `files`：`fd` → `rg --files` → `git ls-files` → 纯 Lua `vim.fs.dir`（上限 20,000）。
  - 复用的只读预览缓冲区仅设置 `syntax`，避免切换文件类型时 Markdown ftplugin 重复卸载 `[[` / `]]` 映射触发 E31。预览用独立的 `InkstonePickerPreview` namespace 标记目标行与行内范围，换项先清理。列为 1 起始、结束列不含，LSP 编码按客户端换算到字节。分屏、预览的状态栏提示与按键共用可用性判断。
  - `live_grep`：`rg --json` → `git grep` → `grep` → 纯 Lua `lua_live_grep`（跳过二进制与 `> 512KB` 文件，支持 Windows 盘符路径解析 `^(%a:[^:]+):(%d+):...`）。
- **安装脚本**：
  - `install.sh`（Linux / macOS，权限 `0755`）：设置 `umask 022` 与 `mkdir -p -m 0755`，使用可移植 `resolve_path()` 兼容 macOS Bash 3.2 与旧版 BSD `readlink`；支持 `--kaiju` 安装/更新本地 Kaiju 原生 Go 插件。
  - `install.ps1`（Windows PowerShell 5.1 / 7+）：使用 **Directory Junction**（免管理员/开发者模式），优先尊重 `XDG_CONFIG_HOME`，卸载时使用 `[System.IO.Directory]::Delete($Target, $false)` 确保绝不递归删除仓库源文件；支持 `-Kaiju` 安装/更新本地 Kaiju 插件（UTF-8 无 BOM）。

---

## 6. 关键子系统技术要点与已踩坑点

### 6.1 浮窗系统、滚动条、输入与 Picker（`ui.lua` / `picker.lua`）

- **坑点 1：`relative = "win"` 叠加浮窗在翻转锚点下偏移**
  - Neovim 在 `NE`/`SW`/`SE` 锚点翻转和屏幕边缘裁剪时，`relative = "win"` 相对另一个浮窗会产生明显偏移。
  - **方案**：改用 `relative = "editor"`，根据实际渲染后的 `nvim_win_get_position` / `width` / `height` 精确覆盖右边框列。
- **坑点 2：Neovim 两遍布局（2-pass layout）**
  - `NE`/`SW`/`SE` 浮窗在第一次 `redraw` 后仍可能停留在旧 `wpos`，第二次 `update_screen` 才落位。
  - **方案**：注册 `nvim_set_decoration_provider` 的 `on_end` 回调 + `checked_sig`（位置/尺寸/`w0`/`changedtick`）缓存，仅在签名变化时合并调度一次 `sync_all_scrollbars()`，无重绘死循环。
- **坑点 3：`nvim_win_set_config` 拒绝 `noautocmd = true`**
  - 传入已有窗口会报 `'noautocmd' cannot be used with existing windows`，被 `pcall` 吞掉后会导致重定位静默失效。
  - **方案**：`win_opts.noautocmd = true` 仅在 `nvim_open_win` 分支设置。
- **坑点 4：清空浮窗标题时不可同时传 `title_pos`**
  - 恢复无标题窗口时传 `{ title = "" }`（不带 `title_pos`），且须在 `M.close_scrollbar(win)` 清空 `title_state[win]` **之前** 调用 `update_scroll_hint(..., false)`。
- **坑点 5：短弹窗 `<C-f>` / `<C-b>` 误穿透滚动编辑区**
  - 只要存在被动预览浮窗（普通模式 `lsp.lua` 全局绑定）或补全文档浮窗/补全菜单（插入模式 `completion.lua`），即使内容无需滚动也**消费按键**返回 `true`。
- **Picker 横向滚动条**：复用预览窗原生 `footer`，按可见行显示宽度和 `leftcol` 计算滑块。换项、翻页、横移和窗口尺寸变化时更新，无溢出时仅传 `footer = ""` 清空。
- **提示约定**：聚焦浮窗默认 `<C-f>/<C-b>`，非聚焦被动浮窗（含 LSP `K` / `<leader>d` 悬停）仅在 `wrap = false` 或含代码块/Markdown 表格等结构化宽行时显示 `<M-h/j/k/l>`，纯文字说明浮窗保持 `wrap = true` 并默认显示 `<M-j>/<M-k>`；`ui.pan_float()` 自动设置 `virtualedit="all"` / `sidescrolloff=0` 并计入 `inline` `virt_text` 宽度（仅对结构化宽行自动解除折行，回左边缘自动恢复折行），`close_scrollbar_overlay()` 在仅横向溢出时保留 `title_state` 防重复拼接标题提示。补全文档浮窗显式设置 `<C-f>/<C-b>`。Picker 结果窗 `<C-n>/<C-p>`、预览窗标题和状态栏共用 `<M-h/j/k/l>`；Feedback / Agenda 详情、Follow-up 固定参考浮窗与 AI Chat 记录区统一支持 `<M-h/j/k/l>`；AI 建议弹窗列表 `<C-n>/<C-p>`、详情 `<Up>/<Down>`（与 `<leader>ar` 一致，`detail_win` 通过 `winbar` 固定标题与 `WinBar:NormalFloat` 背景、`%` 转义，`detail_win`/`reason_win` 启用 `smoothscroll = true` 并按视觉屏幕行 `<C-e>`/`<C-y>` 滚动、`ui.lua` `float_sig()`/`visual_line_metrics()`/`update_scrollbar()` 计入 `skipcol` 与 `winbar_h`，支持单行超长折行段落平滑滚动且切换建议重置 `skipcol = 0`）、预览与重构 `Diff 预览` 标题常驻 `<M-h/j/k/l>`（并设 `inkstone_scroll_hint = false` 防重复拼接）。可通过 `vim.w[win].inkstone_scroll_hint` 自定义或设为 `false` 禁用。
- **CJK 折行约束（`ui.apply_prose_wrap`）**：Neovim `linebreak = true` 仅按 ASCII `breakat` 断行，在中英混排（如中文句前含 `` `func_name` `` 或空格）时会造成大段提前换行。所有正文折行浮窗统一走 `ui.apply_prose_wrap(win, buf, opts)`（中文优先面板传 `buf = nil` 强制 `linebreak = false`，通用浮窗/诊断按内容自动检测宽字符，仅纯 ASCII 英文保留 `linebreak = true`）；`ai_chat.lua` 的 `wrap_display_line()` 仅在避免拆断 ASCII 单词时回退至空格（且前缀显示宽度 `>= 65%`）。`verify_feedback.lua` 静态断言插件源码中不再残留硬编码 `.linebreak = true`。
- **统一浮窗按键防护（`ui.lock_float_keys`）**：交互式浮窗在 Normal 模式下启用按键屏障，防止误触透传到编辑区或触发全局 `<Space>`/LSP/编辑命令：`strict` 模式（`Picker`、AI 建议弹窗）拦截全部可打印字符、`<Space>` 及窗口切换键；文本输入框（AI Chat、`vim.ui.input`、Org 日期输入与 Org Quick Capture）在 `strict` 基础上通过共享 `ui.input_edit_allow()` 放行常用 Normal 模式 Vim 移动/编辑键（`h/j/l/w/b/e/i/I/a/A/o/O/d/D/c/s/x/p/y/v` 等），继续屏蔽 `<Space>`/`:`/`<C-w>`/`<C-h/j/k/l>` 等逃逸键；`readonly` 模式（`ui.float_win` 系列）保留浏览/搜索/复制键并拦截切窗、Leader 与修改键。
- **统一 Bash/Readline 输入编辑（`ui.attach_readline`）**：所有单行与多行输入弹窗（`vim.ui.input`、`Picker`、AI 建议检索框、AI Chat 输入框、Org 日期与 Capture）统一接入 `ui.attach_readline(buf, { on_change = ... })`，提供 UTF-8/中文安全的完整 Bash 行编辑（`<C-a>/<C-e>/<C-b>/<C-f>/<M-b>/<M-f>/<C-h>/<BS>/<C-d>/<Del>/<C-w>/<M-BS>/<M-d>/<C-u>/<C-k>/<C-y>/<C-t>/<C-l>`，含多行空行 `<C-u>` 删除当前空行与多行 `<C-y>` kill ring），`vim.ui.input` 将 Readline 编辑转发至 `opts.on_change`。无冲突导航统一为 `<C-n>/<C-p>` 切列表、`<M-j>/<M-k>` 滚预览，同时禁用自动括号配对并以 buffer-local `jk` `nowait` 消除 400ms 输入停顿。
- **浮窗分层配色、信息模板与命令面板**：`colors/inkstone.lua` 采用单调 256 色表面阶梯（`233(Sidebar) -> 234(Base) -> 236(L1) -> 237(L2) -> 238(L3)`）与正向提亮的配套光标行（`InkstoneFloatCursorLine1/2/3` / `InkstoneFeedbackPreviewCursorLine`），定义 `InkstoneFloatLayer2/3`（L3 使用中性冰蓝并映射高对比语义前景，L1–L3 均自动映射 `FloatFooter`/`Comment`/`CursorLine`）、`InkstoneFloatBorderFocus`（`ui.float_win` 聚焦默认启用，多窗界面仅强调焦点窗）、`InkstoneFloatBorderDanger1/2/3`（高危确认，含 Explorer 递归删除）、`InkstoneModalBackdrop`（透明模式保持实底遮罩）、状态栏与浮窗 `winbar` 显式背景高亮（`InkstoneStatusDiag*`、`InkstoneFloatBar*1..3`）、宿主匹配滚动条、选中行匹配高亮 `InkstonePickerMatchSel` 及 `InkstoneTokenLow/Med/High/Crit`（含无背景 `InkstoneTokenCritFg`）。`ui.lua` 提供共享 `ui.divider()` 与 `ui.style_kv_buf()` 为信息浮窗统一着色。`<leader>:`（支持 `<C-S-p>`，需 CSI-u / tmux `extended-keys`）打开仅收录 Inkstone 自有命令的 Command Palette；`picker.open()`、`AI Chat` 与 AI 建议四窗格均按 `50 + layer * 10` 设置 `zindex` 并共用同一层级；`picker.select()` 在 `<= 12` 项时改用无输入区的单窗 Normal 菜单；`keymaps.lua` 为 `<Space>ng`、`<Space>nu`、`<Space>？` 等未匹配组合与全角标点提供引导提示。
- **统一 Modal 焦点锁与避让预览（`ui.push_modal` / `ui.place_preview_avoiding_cursor` / `ui.confirm` / `ui.page_scroll`）**：所有交互弹窗入栈 `modal_stack` 并自动开启全屏半透明遮罩（`zindex=40`，`winblend=78`，`mouse=true`，使用独立 `inkstone_no_scrollbar` 避免被滚动条清扫误杀）拦截浮窗外鼠标点击与滚轮；`sweep_orphaned_scrollbars()` 带重入保护与快照收集，避免 `WinClosed` 触发 `Invalid window id`。`ui.confirm()` 提供统一的紧凑单窗确认对话框（第 1 行默认取消、不关闭上层 fuzzy picker、确认与取消均在底部反馈）。`ui.attach_panel_scroll()` / `ui.page_scroll()` 为所有面板与浮窗（含 `:AI dev` / Feedback / Agenda / 速查表 / Explorer / Outline / Git / AI Chat 记录区）提供钳制底部 `max_top` 的翻页，避免 `<C-f>` 越过 EOF 留下大片空白；`ui.scroll_to_bottom()` 与 `ui.page_scroll()` 支持 `wrap + smoothscroll` 按 `skipcol` 视觉行锚底与平滑翻页（Feedback/Agenda `K` 详情浮窗默认启用），防止单行超长折行段落退化为仅显示最后一行。预览浮窗统一按光标屏幕行自动选择上方或下方弹出，严禁覆盖光标行。
- **Leader 超时与守卫（`options.lua` / `keymaps.lua`）**：`timeoutlen` 设为 `650`；`on_leader_unmatched()` 通过 `M._classify_leader_chord()` 区分已映射组合键（直接派发执行）、合法单键前缀（轻提示不记遥测）与真实未匹配键。半角分号误按时提示用 `<leader>:` 打开命令面板。
- **侧边栏宽度保护与热重载持久化（`ui.lua` / `outline.lua` / `explorer.lua` / `agent_term.lua`）**：`ui.lua` 提供 `snapshot_fixed_widths` / `restore_fixed_widths` / `register_sidebar_win` / `close_sidebar_win` 及 `WinClosed` 兜底，在开关侧边栏前后记录 `winfixwidth` 窗口宽度并按锚点顺序（左/右）恢复，跳过无变化 resize 以避免多余 PTY `SIGWINCH`，同时保留用户手动调整的宽度；`outline.lua` 与 `explorer.lua` 通过全局状态在 `:InkstoneReload` 间保活窗口/缓冲区句柄并重绑 buffer-local `q` 闭包，`agent_term.lua` 在打开与重载时重新断言 `winfixwidth`。
- **Picker 竞态防护与大文件窗口预览（`picker.lua`）**：`M.lsp_workspace_symbols()` 维护递增 `query_seq` 丢弃乱序返回的旧 LSP 响应，避免覆盖新查询结果；`read_preview()` 对大型未加载文件（`>350` 行）和大型已加载缓冲区（`>5000` 行）改为围绕目标 `lnum` 截取 `±200` 行窗口，防止跳转预览退回文件顶部。
- **Picker 入口**：命令统一使用 `<leader>:`，快捷键速查使用 `<leader>?`。Picker 关闭即释放查询和回调，不保留可重放的选择器快照。`<leader>fd` 聚合所有缓冲区的诊断，按命名空间排除 `InkstoneAi`，不修改诊断存储。`<leader>al` 管理 AI 建议，`<leader>d` 显示当前行全部来源。
- **条目导航与 `gg`/`G` 纪律**：任何支持光标自由移动的交互面板禁止占用裸 `g` / `G`，确保 `gg` / `G` 正常可用。`ui.attach_item_navigation` 在渲染后按稳定标识建立条目首行及明细行索引；Agenda、Feedback 和 Context Tray 的 `j/k` 与方向键共用索引，空节占位行有独立索引且不进入可操作表，刷新优先保留同一条目。`ui.attach_item_edges` 用于上述面板和 AI 建议列表，在原生 `G` 后、下一键前执行缓冲区局部尾项定位，监听在 `BufWipeout` 时移除。

#### 视觉设计基线

对比度红线、侧栏/浮窗/光标行表面阶梯、状态栏显式背景与 80 列响应式降级、信息浮窗统一模板（`ui.divider` / `ui.style_kv_buf`）、宿主匹配滚动条、Markdown 标题字重层级、模式感知光标与状态栏同源设计（含 Operator-Pending `o`/`O-PEND` 对齐）、四层动画与注意力预算、Kaiju Go 宿主原生渲染（粗体、`underline`/`undercurl`/`strikethrough`、双宽中文光标与 `hl_attr_define` 刷新）及跨终端（TrueColor / 256 / 16 / 8 / 透明背景）退化与验收清单统一维护在 **[VISUAL.md](VISUAL.md)**。

### 6.2 异步原生 PUM 补全与 `textlock`（`completion.lua`）

- **坑点 1：`CompleteDone` 后同 `changedtick` 延迟 `TextChangedI` 导致菜单重弹**
  - `<C-n>` 浏览后按 `<CR>`/`<C-y>`/`<C-e>`，Neovim 会先触发 `CompleteDone`，紧接着在相同 `b:changedtick` 触发 `TextChangedI`。
  - **方案**：`on_complete_done` 记录 `last_done_buf` / `last_done_tick`，`TextChangedI` 遇到相同 tick 直接跳过；自动触发严格要求 `mode(1) == "i"` 且 `pumvisible() == 0`。
- **坑点 2：`CompleteChanged` / `CompleteDonePre` 下 `textlock` 报 `E565`**
  - 直接调用 `nvim_win_close` 会失败，若随后将 `doc_win = nil` 会永久遗留孤儿文档浮窗。
  - **方案**：为文档 buffer 打标 `vim.b[doc_buf].inkstone_completion_doc = true`，统一经 `close_win_safe` 关闭（遇 `E565` 自动 `vim.schedule` 延迟关闭），并在 `close_doc()` 中扫描清扫所有带标浮窗。
- **坑点 3：异步回调竞态**
  - 使用递增 `req_id` 与 `doc_req_id` 丢弃过期响应；`completionItem/resolve` 的 `vim.schedule` 回调内二次校验 `doc_req_id` 与 `pumvisible() == 1`。

### 6.3 原生 LSP、诊断浮窗与语法（`lsp.lua`）

- LuaLS 默认尝试在安装目录写入日志、索引和元数据，只读安装会在初始化时退出。启动参数 `--logpath` 和 `--metapath` 指向 `stdpath("cache")/lua_ls/{log,meta}`，分别尊重 `LLS_LOG_PATH` 和 `LLS_META_PATH`。隔离测试清除两项覆盖，有可执行文件时验证真实挂载。

- 优先复用 Neovim 0.13 内置语法（`rust`/`zig`/`odin`/`go`/`dart`/`php`/`c`/`cpp`/`lua`），仅内嵌缺失的 `templ`/`kage`/`glsl`/`hlsl`。
- `LspAttach` 自动开启 Inlay Hints 与 `CursorHold` Document Highlight；多跳转结果自动接入 `picker.open`，单结果直接跳转。
- `gopls` 的 `textDocument/inlayHint` 缺少包元数据（`no package metadata`）错误按 `(client_id, root_dir)` 限频（冷却 300s）：首次给出检查 `go.work`/模块根目录/`//go:build` 的可操作 `WARN` 提示（标记 `inkstone_telemetry_recorded` 避免重复 `notify_warn`），完整原始事件持续写入遥测（`lsp_inlay_hint_no_metadata`），并调用 `vim.lsp.inlay_hint.on_inlayhint` 清理 `active_request` 以保证元数据恢复后可正常请求；其他错误与其他 LSP 客户端不受影响。
- **诊断浮窗精确高度自适应**：`<leader>d` 与 `]d`/`[d` 统一经 `lsp.open_diagnostic_float()` 按内容真实显示宽度扩宽，先经 `ui.apply_prose_wrap(fwin, fbuf)` 对含宽字符的中文诊断禁用 `linebreak`，再用 `vim.api.nvim_win_text_height()` 回测实际折行视觉行数重设高度（底/顶空间不足时自动翻转锚点），避免少显示最后一行；超长诊断按可用视口高度封顶以保留 `<M-j>/<M-k>` 滚动。
- **局部键并集与居中跳转**：LSP 局部键按缓冲区内客户端能力并集注册，整文件与选区格式化分开判断；挂载、退出和热重载时同步，仅删除回调仍归本模块的映射。诊断跳转沿用原生 `[d` / `]d` 保留次数前缀。`gd`/`gD`/`grt`/`gri`/`grr` 经 `smart_list_handler` 跳过同文件 `:edit`、写入 jumplist `m'` 并居中 `zz`；`<C-o>`/`<C-i>`/`<C-t>` 同样自动居中。
- 内置统一 `:Lsp [info|restart]` 命令（格式化/整理导入使用 `<leader>lf` / `<leader>lo`）；`PATH` 中存在对应二进制即自动挂载。

### 6.4 实时 Git Diff（`git.lua`）

- 异步 `git show :<rel>` 缓存 index 文本，编辑时在进程内用 `vim.text.diff(..., { result_type = "indices" })` 防抖计算 Hunk，通过 extmark `sign_text` 渲染边栏。
- 支持 `]h`/`[h` 跳转、`<leader>gp` 预览、`<leader>gs` 通过 `git apply --cached --unidiff-zero -` 暂存单块、`<leader>gr` 重置、`<leader>gb` 单行 Blame、`<leader>gd` 对比 Index、`:Git` 交互状态面板。面板确认后复核窗口与所选路径，暂存、取消暂存和查看差异均使用 `--literal-pathspecs`，防止方括号等文件名字符匹配到其他文件。暂存和重置单块时绑定原 Hunk，确认后核对文件名、缓冲区 changedtick 与缓存的索引内容，避免对新位置误操作。

### 6.5 标准 ACP 协议与实时 AI 助手（`acp.lua` / `ai.lua` / `ai_context.lua` / `ai_chat.lua` / `ai_store.lua` / `ai_quota.lua` / `ai_app_server.lua`）

- **协议与命名解耦**：AI 模块与测试文件按职责命名，文件名不含具体 Agent 或厂商名。标准对话通过 ACP，`vim.g.inkstone_acp_cmd` 选择后端。非标准能力由对应功能模块适配，主流程只消费统一结果。
- **后端选择**：`ai_backend.lua` 独立选择 ACP（`agy acp --stdio`、`codex-acp`、`dsh --profile acp --patch <dsh-acp.yml>`）和 Dev（`agy`、`codex`、`dsh-tui`）。自动模式下显式命令固定对应入口。可执行文件探测缓存 5 秒，PATH 变化即失效。启动失败只将该入口的候选暂避 60 秒；已识别的服务离线、认证和配额错误同时影响新开的抽屉。全部不可用时回到 agy，命令缺失仍报告不可用。
- **服务菜单**：`:AI switch` 用 picker 紧凑菜单原位更新各行。`active_index` 指定当前选择和初始光标，沿用 Chat 的独立光标与生效项标记，刷新延时与额度时不移动光标；标题与服务名高亮，握手成功但剩余额度为 0% 时标记已耗尽。各行按固定的状态、延时、额度显示列宽对齐并在尾部拼接诊断，异步文本超宽时自动放宽浮窗宽度并保持居中。仅打开菜单时并行启动独立 ACP 探测进程与可用配额适配器查询（`agy usage --json` / `codex app-server`，`dsh` 无独立配额适配器，显示 `额度 无适配`），复用切换检查，所有服务均在 initialize 后新建无 MCP 空会话。探测中的延时列与查询中的额度列分别以暗色显示 120ms 独立动画帧（Braille，非 TrueColor Windows 回退 ASCII），完成或失败后替换为结果，关闭菜单立即停止动画计时器。配额查询单次超时取 `inkstone_ai_quota_timeout_ms`（默认 12 秒），`agy` 与自定义用量命令超时或失败自动重试一次。各服务用单调时钟记录 `session/new` 请求至回复的耗时：当后端声明 `sessionCapabilities.close` 时，关闭首个冷会话后再发一次热 `session/new` 作为稳态 RTT，`dsh` 在行尾单列从启动探测进程至首个会话就绪的总耗时（不计热会话），延时列仍只计创建会话的 RTT，其他服务仅在首轮耗时 `>= 1s` 或 stderr 出现模型列表失败/超时时附带 `冷启动 ...` 诊断说明（仅提取已知错误类别，不回显原文）；未声明 `close` 或二次探测失败、超时则回退首轮结果，`dsh` 标明“延时为冷启动会话”。
- **dsh 目录等待**：新进程在 `initialize` 或首个 `session/new` 阶段可能等待账号或 API Key 的 `GET /models`，只按已知 stderr 标签区分超时来源，两个来源同时超时时均保留。独立探测不共享常驻 TUI 的缓存。Linux 下 dsh 的文件锁模块在首次建会话时通过 Node 诊断报告识别 libc，网络信息采集可能同步阻塞。仅为 dsh ACP 子进程在原 `NODE_OPTIONS` 后追加 `--report-exclude-network`，不影响模型目录请求和会话锁。首次加载失败时可用内置目录继续建会话，后续访问可复用目录，详见[账号提供方文档](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/llm/llm-deepseek-account/README.zh.md)。目录请求由 dsh 管理（内置 ACP 通过 dsh-acp.yml 覆盖单次超时为 20 秒，凭据隔离的进程内缓存默认 10 分钟刷新，ACP 无目录注入接口，客户端不以持久化目录代替实时验证），额度列不会发起查询。关闭菜单回收全部探测与配额进程和计时器，不改变自动避让记录或当前连接，选中后仍在后台复查。
- **手动切换**：`:AI switch [agy|codex|dsh|auto]` 同时切换 ACP 和 Dev，保留原配置。`auto` 恢复原配置。`acp.lua` 区分前台请求与 `background = true` 可抢占后台任务（自动 L1 代码分析与后台遥测自诊）：切换期间抑制新自动 L1 派发，若仅有后台任务则主动取消并让位（终止旧进程时将已取消后台回合归一为 `stopReason = "cancelled"`、不报错误）；若存在初始化、另一次切换或前台请求（Chat/审查/重构/手动分析）则拒绝并点名阻塞任务及 `:AI cancel` 提示。空闲或抢占后隔离启动候选，并行通过异步回调验证 `initialize`、无 MCP 的 `session/new`以及可用配额适配器（单次查询超时取 `inkstone_ai_quota_timeout_ms` 并按切换总期限为两次尝试分配预算，用量命令超时或失败自动重试一次；出错/超时不误拦截健康 ACP），不派发提示。若查得候选当前模型剩余额度为 `0%`：`auto` 模式标记避让并自动顺延下一候选，固定服务模式直接拒绝切换并提示恢复倒计时（保留原连接与已保存模式）。切换成功时写入预查配额缓存。手动切换的所有候选共享一个总期限，菜单每个并行探测各用同样的期限。dsh 探测和 dsh/auto 切换默认 45 秒，以容纳账号和 API Key 两次串行 20 秒查询。其他检查默认 30 秒。正数 `inkstone_acp_request_timeout_ms` 可缩短检查期限。超时按单调时钟报告当前候选、等待阶段和各阶段耗时，候选 stderr 仅提取已知错误类别，不回显原文。重复选择当前模式直接成功，不探测、不重建会话、不改写状态。状态栏用 `AI:switch` 动画与目标替代常规 AI 徽标，`:AI cancel`、重启或卸载回收候选及配额进程并忽略迟到回调。成功后直接接管候选进程并通知旧会话失效。失败、取消或等待期间出现前台请求则放弃候选。
- **服务选择持久化**：切换完成后由 `ai_backend.lua` 用 `core.file.replace` 原子替换 `stdpath("state")/inkstone_ai_backend.json`，只写 mode，跨项目共享，以最后一次成功写入为准。重启仅恢复已知服务，缺失或无效时使用 auto。探测、取消、失败和自动避让均不改写。保存失败提示仅本次生效。
- **切换边界**：ACP 初始化失败保留等待队列，每轮各候选最多尝试一次。首个会话未创建且无并发 RPC 时允许重试建会话。已派发的提示不跨服务重放，运行中的请求结束后才回收故障进程。Chat 快照记录后端，切换后使用本地摘要新建对话，Org 与反馈诊断按进程隔离会话 ID。Dev 启动早期异常退出仅在尚未投递提示时自动尝试下一项，指定 UUID 时不跨服务重试。
- **模型发现与缓存**：`acp.lua` 从 `session/new` 的 `models.availableModels`（或 `configOptions` 中 `category == "model"`）自动收集模型列表；**坑点**：`agy acp --stdio` 的 `session/new` 返回完整 23 个模型变体，而 `session/set_model` 后的 `config_option_update` 仅携带 8 个基础模型族，因此通过 `models_source == "available_models"` 防止 `config_option_update` 覆盖完整列表。同时按启动命令将模型列表持久化缓存至 `stdpath("cache")/inkstone_ai_models.json`（目录权限 `0755`）：首次按 `M` 有缓存则瞬开并后台刷新、无缓存则立即以 `loading = true` 打开（可随时 `<Esc>` 取消），进入交互式对话面板时在后台静默预热 `acp.ensure_ready()`。`ai.lua` 仅在指定了模型时通过 `session/set_model`（不支持 `-32601` 时回退 `session/set_config_option`）切到 `vim.g.inkstone_ai_model`（未匹配时保留后端默认模型）。`:AI model [query]` / `<leader>am` 与聊天面板的模型选择器均保留后端顺序，以 `*` 标记当前模型，不按名称推断性能分档。
- **工作状态动画与状态栏通道**：后台长任务通过 `statusline.lua` 的 `InkstoneDevBusy`/`InkstoneChatBusy`/`InkstoneAnalyseBusy`/`InkstoneFeedbackBusy`/`InkstoneOrgSyncBusy`/`InkstoneKaijuSyncBusy`/`InkstoneKaijuRebuildBusy` 七通道错相动画（Braille 动画，非 TrueColor Windows 终端回退 ASCII `|/-\`）与 `InkstoneAiNotify`/`InkstoneAiNotifyDim` 未读闪烁角标展示；代码分析/审查/重构与 Org AI 周报/拆解统一归入 `Analyse`，遥测自诊归入 `Feedback` 并跨 `:InkstoneReload` 保活；轻量控制 RPC 不触发动画，空闲立即停止定时器零开销。
- **配额适配、`:AI status` 与恢复倒计时**：`ai_quota.lua` 优先异步调用 `vim.g.inkstone_ai_usage_cmd`，否则按后端选择 `codex app-server` 或 `agy usage --json`，返回统一配额组和窗口并声明查询能否反映 ACP 健康状态（切换来源取消在途任务并清旧缓存，无适配器不影响 ACP）。用量命令单次超时由 `vim.g.inkstone_ai_quota_timeout_ms` 控制（默认 12 秒），超时或失败自动重试一次，取消时同时终止在途进程与重试计时器。带 60s 缓存与进度条渲染，面板内按 `R` 强制刷新并显示当前 ACP 会话 Turn / Token 统计。`ai_quota.active_quota_info()` 始终返回限制性桶（最小 `remaining_pct`）的 `(min_rem, reset_at)`：并列 `0%` 取最晚恢复时间，并列 `>0%` 取最早重置时间。状态栏在线时渲染 `AI(<backend>[:<model>][:<pct>%[:<countdown>]])[:<counts>]`（5 档绿到红渐变 `InkstoneAiQuota100/70/50/30/Low`，跳过 `disabled` 桶；DSh 的 `["provider","model"]` JSON 元组经 `short_model_label()` 提取简洁模型名）；纯内存定时器在存在 `reset_at` 时按 `30s`/`1s` 自适应刷新倒计时并在到期后节流重拉。离线时渲染 `AI:offline`（`InkstoneAiOffline`），过滤 Go `I/W` 日志噪声、屏蔽过期 `quota_job` 回调、需连续 2 次 30s 超时才判定离线并每 30s 自动探测恢复。**坑点**：`statusline.lua` 须在拼接 `%#<hl>#` 片段前经 `escape_stl` 将字面 `%` 转义为 `%%`，防止如 `46%` 破坏高亮。
- **Codex 配额**：`codex-acp` 后端独立启动 `codex app-server`，按 `initialize` → `initialized` → `account/rateLimits/read` 查询，收到响应才关闭 stdin，不创建对话。按 limit ID 去重，面板展示各组及本地重置时间，状态栏只取 `codex` 组最低剩余比例。独立查询错误和超时不改变 ACP 健康状态，强刷、重载和退出清理在途任务。
- **坑点：退出时 `agy acp --stdio` 阻塞 `KILL_TIMEOUT_MS`（~2s）**：`session/new` 之后 `agy` 对 `SIGTERM` 清理较慢，普通 `jobstop()` 会让 Neovim 退出期卡满 2s 才升级 `SIGKILL`。因此在 `VimLeavePre` 中调用 `acp.stop({ force = true })`（先 `chanclose(stdin)` 再 `vim.uv.kill(pid, "sigkill")`），并同步停止所有定时器、强杀在途 `quota_job`（实测退出开销 `2050ms -> ~43ms`）。
- **`<C-z>` 挂起 / `fg` 恢复韧性**：`acp.lua` 在 Unix 上为常驻子进程设置 `detach = true` 隔离终端 `SIGTSTP`，Windows 常驻进程和临时探测均使用非分离的标准流通道；`ai.lua` 维护 `has_seen_ui` 与 `is_suspended`，避免 `UILeave`（`#nvim_list_uis() == 0`）丢弃自动分析与完成通知，延迟队列在 `VimResume`/`UIEnter` 立即冲刷（含 `:AI refactor` Diff 浮窗）；`changedtick` 变化时按内容哈希二次校验避免误丢结果；挂起期间发生 ACP 错误或退出则标记 `retry_on_resume` 在恢复时自动重跑。
- **坑点：`bufnr == 0` 在 Lua 中为 truthy**：`bufnr = bufnr or vim.api.nvim_get_current_buf()` 不会把 `0` 转成当前真实 buffer ID，导致 `:AI analyze` / `<leader>aa` 传 `0` 时诊断挂在真实 bufnr 上、而 `buf_state[0]` 与 `buf_state[real]` 错位。所有接收 `bufnr` 的模块入口须显式处理 `not bufnr or bufnr == 0`（已统一修复 `ai.lua`、`statusline.lua`、`lsp.lua`）。
- **双形状兼容**：同时解析 `params.update`（`sessionUpdate` 字段）与 `params.sessionUpdate`（`type` 字段）通知结构。
- **安全与权限边界**：`acp.lua` 按会话记录 `session_cwds` 与 `session_policies`。
  - **读取边界**：`fs/read_text_file` 要求有效 `sessionId`，路径按所属会话根目录解析并经 `vim.uv.fs_realpath` 核验（拒绝越界、目录、NUL 字节及未知会话），优先返回内存中未保存缓冲区内容，无 `limit` 时截断至 `2000` 行 / `2 MiB`。
  - **工具策略**：L1 实时分析保持单轮无工具；L2 审查（`:AI review` / `:AI diff`）与遥测自诊仅开启 `allow_read_tools = true`，只放行 `toolCall.kind` 为 `"read"`/`"search"` 且所有 `locations` 均可核验的只读工具（缺失 `toolCall` 或任何写盘/删除/执行请求一律拒绝）。
  - **AI Chat 三档模式**：Normal 模式按 `<C-a>`（保留 Insert `<C-a>` 回行首）在 `Ask` → `Agent` → `Auto` 间循环并随会话持久化 `mode`。`Ask` 拒绝写盘与执行并回传 `metrics.rejected_tools`；`Agent` 对工程内写文件与命令逐次经 `ui.choose()` FIFO 队列审批（暂停请求超时计时，`1. 拒绝 / 2. 允许一次 / 3. 切换为 Auto 模式`）；`Auto` 自动放行工程内常规读写与本地构建/测试命令，同时经 `acp._classify_tool_risk` 拦截越界路径、`BypassSandbox`、删除/强删、提权、远程管道执行、`git push/reset --hard/clean/checkout .`、`publish`、系统/权限命令与敏感凭证路径并降级为 2 选项风险审批。所有自动放行一律仅向后端返回 `allow_once` 以便每次继续审查，完成后自动 `:checktime` 刷新未修改缓冲区。
- **分层上下文与模块化拆分**：
  - **职责拆分**：上下文构建在 `ai_context.lua`，持久多轮对话在 `ai_chat.lua`，分析结果与处理状态持久化在 `ai_store.lua`，`ai.lua` 聚焦编排、L1/L2 审查与多文件四窗格建议弹窗。
  - **L1 vs L2**：L1 实时分析（`<leader>aa`）无工具调用（仅附加文件头导入与新会话紧凑规则）；L2 深度审查（`:AI review` / `<leader>aA`）与 Diff 审查（`:AI diff` / `<leader>aD`）使用独立 `review_session` 并启用只读工具。
  - **语义块与关联上下文**：未选中范围时，`<leader>ar` / `<leader>ac` 经 `ai_context.semantic_range()` 按 **Treesitter → LSP `documentSymbol` → `±30` 行** 展开至完整函数/类型，并补充顶部 `import`/`#include` 声明与有界异步 LSP 定义/引用/工作区诊断（600ms 超时兜底）。
  - **Repo Map 与规则发现**：按 `root` 缓存 60s（优先 `git ls-files`，回退纯 Lua `vim.fs.dir` + 常见清单文件片段），并按优先级自动发现 `.inkstone-ai.md` / `AGENTS.md` / `CLAUDE.md` / `.cursorrules` / `DESIGN.md`（最多 2 个文件、受预算上限裁剪）。
  - **`@` 引用与权重预算**：支持 `@file:<path>`、`@<rel-path>`、`@buffers`、`@diff`、`@staged`、`@refs`、`@diagnostics`、`@tree`、`@org`（忽略 `foo@bar.com` 等邮箱形式）；`build_bundle()` 按 **规则 25% → Org 15% → 显式引用/Tray 45% → LSP 20% → 文件头 10% → Repo Map 15%** 优先级受 `vim.g.inkstone_ai_context_budget` 约束裁剪。
  - **Org 计划与偏好上下文注入（`ai_context.org_context()`）**：L1 自动按会话哈希去重注入（首轮注入、内容变更自动重注，并过滤 `DONE`/`CANCEL`）；自动首轮 Org 仅用作改动背景。L2 审查、Diff 审查、重构与 Chat 自动携带并支持 `category: "design"` 前瞻性建议。数据源涵盖当前计时任务、仓库 `TODO.md`/`NOTES.md`，以及 `org_dir` 中标记 `:INKSTONE-AI:`（含 `journal/`）的全局偏好与标记 `:<repo>:`（排除 `journal/`）的工程设计笔记；始终跳过 `archive/` 与 `reports/`。`:AI status` 与 Chat 底部栏实时展示 `Org(...)` 命中摘要。
- **持久多会话对话面板（`ai_chat.lua` / `:AI chat` / `<leader>ac`）**：
  - **双窗格与左右气泡**：上为 Markdown 历史区（提问右对齐 `InkstoneChatUserBg`/`Header`，回答左对齐 `InkstoneChatAssistantBg`/`Header`，中文安全按窗口比例限制最大宽度换行并保护 fenced code block 可读性与复制；`M.send()`/`M.cancel()` 补齐 `telemetry.record_ai_call("chat"/"cancel", ...)`）；下为接入 `ui.attach_readline` 与 `ui.input_edit_allow()` 的输入框，默认以 **Normal** 模式打开（`i`/`a`/`/` 进入输入）。
  - **输入框编辑完整性**：Insert 模式完整保留 Readline 快捷键（含 `<C-u>` 删至行首且在多行空行上删除当前空行、`<C-d>` 向右删除、`<C-a>` 回行首、`<C-y>` 支持多行 kill ring）；撤回提问与 `@dir` 分别保留在 Normal `u` 与 Normal `<C-d>`。多行 `k` 仅在第 1 行跳至转录区。
  - **模式色调与弹窗堆叠**：窗口与气泡背景保持统一沉稳暗色（`NormalFloat` / `FloatBorder` / `InkstoneChatUserBg` / `InkstoneChatAssistantBg`），仅通过标题与 AI 名称前景色区分三档模式（`Ask` 蓝 `#7aa2f7` → `Agent` 琥珀 `#e5c07b` → `Auto` 珊瑚红 `#ff6b7d`，对应 `InkstoneChat{Ask,Agent,Auto}*`）。从对话面板唤出子弹窗（`S`/`F`/`C`/`M`/`<C-x>`/`<C-d>`）统一以 `zindex` 层级 2+ 与 `ui.push_modal` 堆叠显示，不关闭原对话窗口，关闭子弹窗后焦点回到原输入框；`<C-x>` 呼出支持多选的 `picker.files({ multi = true, start_insert = true })`（`<Tab>`/`<S-Tab>` 勾选并移动、Normal `<Space>` 勾选、`<CR>` 批量插入去重后的 `@file`）。
  - **底部特殊上下文栏**：`input_win` 通过 Neovim `footer` 实时展示当前会话已注入（及 Tray 中待注入）的**非 file 特殊上下文**（`Rules(...)` / `RepoMap` / `LSP` / `Imports` / `OpenBuffers` / `@diff` / `@buffers` / `@tree` 等），对话消息头仅保留代码/文件标签避免重复。
  - **Token 计数与自动压缩**：会话总上限未显式设置 `vim.g.inkstone_ai_session_token_limit` 时优先采用 ACP `usage_update.size`（需 `>= 4000`），已用 token 优先显示 ACP `usage_update.used`（不带 `~`），否则回退 CJK 感知本地估算 `estimate_text_tokens()`。`acp.lua` 按会话记录 `available_commands_update`；`ai_chat.lua` 在回合结束后、发送前、及上下文超限错误（排除配额/限流错误）时按 `vim.g.inkstone_ai_auto_compact_pct` 执行三段式自动压缩：优先复用原生 `/compact`，不可用或失败时摘要并轮转至新 ACP 会话，压缩元数据（`compacted_upto`/`compact_summary`/`compact_count`）随会话持久化并在转录区渲染 `system` 分隔提示。
  - **多会话管理与独立模型（面板内 `S`）**：每个会话独立维护 `history`、`draft`（未发送草稿）、`acp_sid`、`acp_attached`、`model_id`/`model_custom`、`rules_injected`、`injected_special`、`injected_files` 与 `context_tray`；`M` 切模型通过 `session_only = true` 仅作用于当前会话，选完或按 `<Esc>` 后始终回到对话面板并保留草稿；`N` 新建会话保留旧会话及草稿与模型，`f` 分叉会话（优先 `session/fork`），`L` 从 `session/list` 导入远端会话（`session/load` 回放历史），`d`/`D` 经 `ui.confirm` 确认删除（在线会话同步 `session/close`）；`q`/`<Esc>` 隐藏保留全部会话。管理面板按 `strdisplaywidth` 动态对齐各列，超 30 字符标题以纯 ASCII `...` 截断，弹窗宽度自适应（`68..132`），顶部使用 `token使用量:` 图例。
  - **混合持久化与跨重启续聊**：按项目 `cwd` 将会话快照保存至 `stdpath("state")/inkstone_ai_chats/<sha256_16>.json`（目录权限 `0755`，每项目上限 30 个会话、每会话 100 条历史），重开 Neovim 后 0ms 恢复历史、草稿、模型与上下文列表；继续发消息时按 **`session/resume` → `session/load` → `session/new`（附最近 6 条本地对话摘要）** 三级策略接续服务端上下文，退出时 `VimLeavePre` 调用 `ai_chat.flush()` 落盘。
  - **已注入文件列表（面板内 `F`）**：集中展示当前会话注入过的活动代码片段与 `@file` 文件（含范围、来源、轮次、预估 token），支持 `<CR>` 居中跳转、`d`/`<Del>` 手动移除（同步清理 `context_tray` 同路径文件）、`q`/`<Esc>` 返回对话且保留草稿；撤回提问（Normal `u`）、会话加载或打开 `F` 面板时自动裁剪已失效轮次对应的文件记录。
  - **历史区跳转**：按 `<CR>` / `gf` 解析 `path:line`（含 Windows 盘符路径）或 `L<line>` 直接居中跳转。
  - **会话级 Context Tray（面板内 `C`）**：固定高度直接勾选清单（支持 `buffers`/`diff`/`staged`/`refs`/`diagnostics`/`tree`/`org` 7 项，不含 `@file`，`<Space>`/`<CR>`/`x` 或快捷键勾选/取消，`A` 全选，`C` 清空，按会话独立隔离并随会话落盘/分叉）。
- **多文件四窗格建议弹窗（`<leader>al`）**：
  - **诊断恢复与跨缓冲区发现**：打开前先从 `InkstoneAi` 命名空间恢复实时诊断（覆盖热重载/未落盘场景），并按缓冲区根目录判断 `review_findings` 归属；当前缓冲区有建议时优先展示当前缓冲区，当前缓冲区为空时自动回退至同工作区其他已加载缓冲区、已持久化文件（`ai_store.get_all_file_records`）及其他已打开缓冲区的建议（跨工作区仅作兜底展示）。
  - **交互与检索**：默认以 Normal 模式打开；按 `/` 进入 Insert 模式进行完整 Bash/Readline 检索（多词空格 AND 匹配 + 单关键词 `matchfuzzypos` 模糊回退），`<Esc>` 返回 Normal 操作态。兼容 L1 单文件 `buf_state` 与 L2 工作区 `review_findings`（按 `S` 在 `Buffer` / `Workspace` 范围间切换）。
  - **列对齐与预览**：跨文件列表两遍计算列宽，优先保留文件名省略前缀并在 `[category]` 括号**外**填充空格对齐；搜索覆盖文件名，右侧预览按目标文件自身内容与 `filetype` 动态高亮，使用 `virt_text_pos = "inline"` + `line_hl_group` extmark：有 `suggestion` 时用 `vim.text.diff(..., { result_type = "indices" })` 渲染上下文 Diff（`DiffDelete`/`DiffAdd`），无 `suggestion` 时按严重度高亮目标行范围（`InkstoneAiTarget*`）。
  - **应用、回退与删除**：有可执行 diff 且未应用时响应 `y`/`Y`（经 `ui.confirm` 确认后应用）；已应用且保留快照时响应 `u`/`U`（经 `ui.confirm(..., { danger = true })` 确认后回退，校验目标行未被外部改动）；`d`/`D` 删除始终经 `ui.confirm(..., { danger = true })` 确认。确认后复核当前记录身份，筛选或刷新改变选择时不执行操作。确认弹窗默认选中取消，不退出底层建议弹窗或透传到编辑区。操作通过 `bufadd` + `bufload` 在后台缓冲区就地修改并同步偏移同文件后续行号，全程保持弹窗焦点；已应用建议保持在列表中标绿（`InkstoneAiAccepted*`、`✓ ... [APPLIED]`）并清除对应诊断；状态栏在存在其他文件待处理建议时显示 `AI(model):本地/总数`。
- **分析结果与建议状态持久化（`ai_store.lua`）**：
  - 按项目 `root` 将快照落盘至 `stdpath("state")/inkstone_ai_findings/<sha256_16>.json`（目录权限 `0755`，上限 `MAX_FILES = 80`、`MAX_DISMISSED = 200`）。
  - 持久化三类状态：① 单文件 L1 分析结果（`suggestions` + `lines_hash`）及 `Y`/`y` 应用快照（`accepted` / `orig_lines` / `applied_lines`），支持跨重启 0ms 恢复并保留 `U`/`u` 回退能力；② 工作区 L2 审查进度（`:AI review` / `:AI diff` 的 `review_findings`）；③ `D`/`d` 忽略指纹（`rel + category + title + snippet_hash`），同一代码未实质改动前自动屏蔽重复建议，目标行改动后指纹自动失效。
  - 打开或切入文件时自动校验哈希：整文件未改则直接恢复 `suggestions` 与 `last_hash`（跳过重复自动分析）；文件已改则仅保留 `snippet_hash`（未应用）或 `applied_lines`（已应用）仍匹配的行。手动 `<leader>aa` / `<leader>aA` / `<leader>aD` 始终强制重跑并刷新快照；`:AI clear`（`<leader>ax`）清当前文件建议但保留忽略指纹，`:AI clear!`（`<leader>aX`，命令面板与 Tab 独立提示）同时清空所有建议与忽略指纹；两者交互入口均经 `ui.confirm`（`danger = true`，默认取消，无待清理项时仅提示不弹窗）；`:AI status`（`<leader>as`）显示当前工作区 `Dismissed` 指纹计数。
- **分析防抖、去重与长输出光标提示**：`TextChanged`/`InsertLeave` 默认 3s 防抖，保存时无在途请求且未退避则立即触发，基于 `sha256` 哈希去重、合并同 buffer 待分析版本、写入诊断前校验 `changedtick`。`CursorMoved`（60ms 防抖）、`BufEnter`/`WinEnter` 与自动分析完成后检测当前行 AI 诊断是否会被截断（不设 `avail` 下限）、超 50 列、含换行、同行多诊断或含修复建议，通过 `nvim_echo(..., false, {})` 自适应截断提示 `<Space>d` / `<Space>af` / `<Space>al`（不污染 `:messages`），进入插入/命令行模式自动清除。
- **ACP 队列与容错解析（`acp.lua` / `ai.lua`）**：`acp.lua` 为每个 session 维护 turn token、`cancelling_sessions` 与 `pending_prompts` 队列（消除 cancel/prompt 竞态与旧回调误清状态）；`M.request()` 为 RPC 强制施加超时（控制请求 `30s`、`session/prompt` `180s`，错误码 `-32001`），`initialize` 失败时主动回收卡死进程；**坑点**：`M.stop()` / `fail_all_pending()` 必须先快照并清空 `pending`、`ready_queue`、`pending_prompts`、`cancelling_sessions` 与 `active_turns`，再逐一触发失败回调，避免回调在停止过程中把排队 prompt 重新派发到已停止的进程上。`ai.lua` 自动分析使用 `replace_queued = true` 并收紧至默认 600 行窗口以压低尾延迟，`ai_chat.lua` 使用 FIFO 排队与 `turn_seq`/`in_flight_turns` 确保连发均获回复。`M._parse_findings()` 在 JSON 字符串内转义裸 `\n`/`\r`/`\t`、清洗尾逗号、兼容单行代码围栏与 `issues`/`results` 包装键，并按 fenced → 原文 → 最后一个合法 `[...]` 数组 → 单个 `{...}` 对象顺序解析；回调检查 `res.stopReason == "cancelled"` 并附脱敏解析失败元数据（含 `obj=`）。
- **会话隔离与轮次上限**：分析会话、深度审查、重构与问答会话相互分离；分析会话每 8 轮自动轮换（可经 `vim.g.inkstone_ai_max_turns` 调整，轮换时自动重注 `project_rules` 与 `org_context`），并启用 `skip_mcp = true` 跳过 Kaiju MCP 探测与握手；重构会话（`refactor_session`）每 6 轮轮换、`skip_mcp = true`、与 `build_bundle`（预算 `16K`、`lsp_timeout_ms = 350`、默认不注入 `org`、按 session 去重规则）并行建连，超过 25 行时采用行号区间 JSON patch 协议（失败自动回退代码块）并记录 `record_ai_call("refactor", ...)` 遥测与生成进度。`acp.lua` 对 `session/prompt` 使用流式活跃重置的无响应超时（收到 chunk/thought/tool_call/usage 更新即顺延），超时后自动发送 `session/cancel` 并轮换对应会话槽位，不再误判为全局 `AI:offline`（控制类 RPC 超时与真实网络/鉴权故障仍会触发 `AI:offline`）。

#### L1 自动分析与计时

- **L1 额度暂停**：按 ACP 可执行文件在内存中隔离，明确耗尽时阻止自动分析及排队中的自动请求，保留手动重试。优先取服务端重置时间或剩余额度为零的当前模型重置时间，否则退避 300 秒。同一暂停期提示一次，成功解析后解除。独立事件 `ai_quota` 以 backend/session/turn 对应 L1 的 quota 样本，不计入解析、超时或 ACP 错误。
- **L1 自动聚焦**：自动首轮和聚焦重试以最近修改标记 `.` 为中心（缺失时回退到当前光标或首行），代码窗口最多 120 行，另保留规则、Org、导入和诊断上下文。仅要求高置信度错误和安全风险，窗口外结果丢弃，最多 3 条，标题与解释分别限 40、100 字符。替换前后最多各 8 行，新代码最多 400 字符，超限移除完整替换。可见输出超过 4096 字符仅请求取消一次，丢弃超限结果并保留已有诊断；不累计思考块，不硬限隐藏推理 token。仅当会话公布可恢复的低推理选项时，自动聚焦轮通过 session/set_config_option 临时选择 low，完成后恢复再放行队列。恢复失败则丢弃该分析会话。自诊按后端、强度、输入规模和缓存命中比较延时与采纳。手动、常规后续轮次和 L2 不受影响。
- **L1 自动调度与分轮统计**：每个缓冲区只保留最近编辑时间，在途请求结束后按剩余等待时间提交最新版本。编辑导致过期后防抖倍数为 2、4（封顶），成功后复原。连续至少两次 edited 后，若距最近编辑不足 8 倍基础防抖，自动重试沿用首轮聚焦策略，否则直接用常规范围。聚焦重试成功且窗口确有缩小时，再等待 4 倍基础防抖，当前缓冲区、版本和会话轮次保持不变才补查一次常规范围，补查不触发轮换。新编辑替换补查计时器。记录 `stale_reason`、`stale_streak`、`debounce_ms` 与 `edit_to_result_ms`，手动请求不等防抖。`stats.ai.l1_turn_latency` 保留最近 30 次已派发请求的会话摘要（SHA-256 前 16 位）、轮次、结果和耗时；队列中被替换的请求不占轮次。按派发后端、手动或自动、聚焦原因 `focus_reason`（first_turn 或 edited_retry）、补查标记 `settled`、提示字符数及实际无响应超时（0 表示禁用）区分样本。可见响应字符数与后端上报输出 token 分开，`timed_out` 标记超时，`output_limit` 标记超限。记录过滤后的建议与可修复条数，通过会话摘要和轮次关联内存中建议的采纳、回退和忽略，不将正文写入分轮样本。用量按会话当前请求合并流式快照，最终响应逐字段优先，缺失字段省略、真实零值保留。
- **L1 首响应计时**：`ms` 包含上下文准备、会话准备 `session_prepare_ms`（`session_reused` 区分复用）、ACP 排队 `queue_ms`、派发准备 `dispatch_prepare_ms`（含推理档位切换）、请求与恢复。请求开始至最终响应为 `request_ms`，由 `first_response_ms` 与后续 `generation_ms` 组成。前者再分为本地编码并写入通道的 `send_ms` 与写入后等待首条非空白消息、思考或工具调用的 `backend_wait_ms`（含传输）。`first_response_kind` 记录类型，未收到有效分片时省略对应耗时。按相同后端、推理档位、提示长度、近似输入和缓存读取量比较成功的自动聚焦首轮，缺失数据不计作零。

### 6.6 体验遥测与自我改进闭环（`telemetry.lua`）

- **建议操作链**：自诊从保留事件中按 finding_id 逆序配对回退与前一次应用，缺失配对显式标识。独立 ai_actions 最多 24 条、8192 字节，仅带操作与来源轮次等元数据，不重复附加路径和标题。
- **静默本地采集与隐私边界**：数据存放于 `stdpath("state")/inkstone_telemetry/`（`events.jsonl` 上限 400 条 + `state.json`，新建目录权限 `0755`）。自动捕获模块加载/setup 异常、`vim.notify`（`ERROR` 计入 `module_errors` / `new_errors_since`，`WARN` 分流为 `notify_warn` friction，带防重入守卫）、运行期 `:messages` 与 `v:errmsg` 增量轮询（支持多行 `stack traceback:` 聚合、`inkstone/` 帧路径与 `[Org]`/`[Org Sync]` 等模块前缀识别，按签名去重并在第 5/20/100/500 次重复时升级记录）、ACP 异常退出（排除主动 `M.stop`）、LSP 异常退出、孤儿补全文档浮窗、未匹配 `<Space>` 快捷键、启动耗时、AI 耗时/取消/解析失败及建议采纳/回退/忽略反馈（按 `category`/`filetype` 聚合）。诊断保留原始路径、错误文本（最多 4096 字节）、调用栈（最多 2048 字节）、来源与建议标题。按消息、来源和栈区分故障，AI 自诊最多取 30 组近期事件（合计不超过 32 KiB）。不会主动附加整个源文件或对话，但诊断文本可能含敏感片段。
- **异常传播与建议反馈**：5 秒内将命令面板、`:messages`、`v:errmsg` 对同一根消息的转述记入原事件的 `meta.propagation`，保留包装消息和栈；仅原事件增加模块错误和自动分析计数。应用、回退、忽略用同一建议 ID 关联（ID 和应用时间随建议持久化），回退记录耗时及方式（面板、撤销、原文恢复）。
- **随手体验笔记**：`:InkstoneNote [text]` 一键记录使用痛点，自动附带当前 `filetype`、ACP 模型、挂载 LSP 与最近 3 条事件上下文。
- **阈值驱动的空闲后台自我诊断**：当 `errors >= 3`、`frictions >= 8`、`notes >= 2` 或 `sessions >= 5`（有活动）且超过冷却时间（默认 30 分钟）时，在 Normal 模式、无 PUM 且 ACP 空闲时防抖触发一次只读 AI 分析（`cwd` 指向 `nvim/`，启用 `allow_read_tools = true` 并拒绝任何编辑/写盘权限），对照 `DESIGN.md`、`runtime_config`（含 `l1_max_turns` 与 `chat_session_token_limit`）与 Inkstone 源码定位根因并输出结构化 Bug/改进建议。
- **自动沉淀与待确认闭环（`FEEDBACK.md` 唯一真相源）**：所有 Bug、改进建议与随手笔记均以 `<inkstone_root>/FEEDBACK.md` 为唯一真相源（`state.json` 仅保存本地统计指标与冷却元数据）。`roll_archived_entries()` 在已解决/归档条目超过 `ARCHIVE_ROLL_LIMIT`（默认 `500`，可通过 `vim.g.inkstone_feedback_archive_roll_limit` 调整）时，将最旧归档按 ID 去重滚动追加至仓库内 `FEEDBACK_ARCHIVE.md`（绝不驱逐 `open`/`review`）；`state.json`、`events.jsonl`、`FEEDBACK.md` 与 `FEEDBACK_ARCHIVE.md` 均采用 `tmp + vim.uv.fs_rename` 原子落盘。支持三态：`open`（`[ ]`）、`review`（`[?]` 待确认验收，附 `- **处理说明**：...`）、`done`（`[x]`）；追问回复规范为四格缩进（笔记 `    - **处理** [ts]：...`、洞察 `    - 处理 [ts]：...`），解析器按缩进深度同时兼容更深缩进的 `**处理说明**` / `处理说明` 并在新条目/新章节重置 `last_followup`，防止覆盖父级说明或跨条串写。无需保留的问题直接按 `D` 删除，已归档条目按 `x` 重开/退回。AI 完成修复后置为 `[?]` 并附说明，用户确认后经 `x`/`<CR>` 归档为 `[x]`；自诊先按同模块的 `related_insight_id` 和可选 `related_followup_id` 定位原问题。缺少父编号时，仅当依据中的追问编号和引文在模块内唯一匹配才关联。只对开放项追加新依据，保留原始描述、处理记录和验收状态；未关联时按 `kind + module + title` 去重。自诊提示附带 `handled_notes` 防止重复生成。关联笔记与洞察独立计数、显示和验收。显式关联与依据推断仅提供引用，任何一方进入待确认、归档或恢复时均不得改变另一方状态，加载、同步和 AI 合并也不得代替确认；手写无 `#id` 列表项或直接勾选后，打开面板、保存文件、`FocusGained`、`R` 及 `uv.fs_event` 文件监听均会实时同步。
- **交互面板与命令（无全局快捷键）**：`:InkstoneFeedback [analyze|clear]`（默认视图隐藏已归档，按 `a`/`<Tab>` 切换；`A` 分析期间原地更新 extmark spinner，`<C-d>` 经 `ui.confirm` 二次确认后在后台启动 `:AI dev` 统一分析解决全部待处理遗留问题，`<C-n>` 记笔记以释放小写 `n` 供 `/` 搜索跳转，`E` 编辑原始记录或在含 `followup` 的 `open` 条目上置顶固定参考浮窗编辑补充意见，`x`/`<CR>` 切状态/确认归档，`f` 仅限 `[?]` 待确认条目置顶固定可滚动参考浮窗并提出修改意见退回 `open`，`K` 详情或长行自动预览，主面板仅由当前条目统一高亮选中范围，详情与追问参考浮窗使用深青底和低饱和青色边框，内部以近似亮度的暗青、靛蓝整行底色交替区分各轮追问（TrueColor 底色不亮于主面板，正文对比度至少 7:1，辅助标签至少 4.5:1），同轮回复及续行沿用相同底色，`D` 走统一 `ui.confirm` 默认取消，`R` 强制同步，`q` 关闭）。归档视图（`<Tab>`）将已归档的 `insight` 与 `note` 合并后统一按归档时间（`updated_at`）倒序排列；导出 `FEEDBACK.md` 的排序与结构维持不变。`_is_benign_vim_errmsg()` 过滤 `man.lua: no manual entry for ...` 与标签栈边界错误（`E73`/`E426`/`E433`/`E555`/`E556`）；指标汇总统一使用纯 ASCII ` (xN)`；`FEEDBACK.md` 通过常驻 `uv.fs_event` 实时监听，存在待处理 Bug/改进时在状态栏以 `! Bug:N 改进:M`（`InkstoneFeedbackOpenNotify`/`InkstoneFeedbackOpenNotifyDim`）闪烁提醒，存在 `[?]` 待确认项时以 `? 待确认:N`（`InkstoneFeedbackReviewNotify`/`InkstoneFeedbackReviewNotifyDim`）闪烁提醒直至全部确认。

### 6.7 Org-flavored Markdown 工作流与 Git 同步（`org*.lua`）

- **模块依赖与共享底座**：热重载顺序为 `org_parser -> org_store -> org_table -> org_calendar -> org_sync -> org_agenda -> org_capture -> org`。解析器提供日期顺序校验和 Markdown 语法，调用方直接使用表格模块。Agenda 与 Capture 通过注入的上下文访问工作流。月历、Agenda、目标选择器共用 `org_store` 索引，按 `mtime + size` 或缓冲区 `changedtick` 失效，最多 500 项。部分纯 Lua 算法参考自 `xheisenbugx/org.nvim`（MIT License，无 `.org` 语法或 `load`/`loadstring` 引入）。
- **格式与双范围聚合**：100% 兼容标准 Markdown，支持标题任务（`TODO`/`DOING`/`WAIT`/`DONE`/`CANCEL`）、复选框（`[ ]`/`[/]`/`[x]`/`[-]`，含空复选框 `- [ ]`）、优先级（`[#A/#B/#C]`）、中英文标签（`:tag:` / `:工作:后端:`，拒绝中文全角标点误判）、扩展日期（`@due`/`@sched` 支持 `YYYY-MM-DD [HH:MM] [+|.+|++<N><d|w|m|y>]` 周期语法与 `@effort(...)` 预估工时）、完成时间戳（`@done`）与进度计数（`[x/y]`、`[p%]`，含复选框及同行多计数）。统一免疫 YAML Frontmatter（仅闭合 `---`/`...` 视为 Frontmatter，未闭合 `---` 视为水平线）、CommonMark 围栏代码块（行首单行多反引号 span 不再误开围栏）与字节偏移保持的行内反引号代码遮罩（`mask_inline_code()`，确保代码内 `` `@due(...)` ``、`[[...]]`、`[0/3]`、`path:line` 不被解析、高亮或改写）。`parse_lines()` 单遍合并多行续行任务的末行元数据并输出 `parsed.spans`（0-based 精确字节区间），`apply_buf_highlights()` 直接消费 `parsed.spans`（单一真相源）。周期任务转为 `DONE`（含 `<leader>nt`、Agenda `t`、`clock_out` 及手改 `[x]`/`DONE`）时按 Emacs Org 语义（`+` 原基准顺延、`.+` 按完成日顺延、`++` 追赶至未来）自动推进日期并回到 `TODO`（不附加 `@done`）。缩进统一经 `line_indent_cols()`（`\t` 按 4 列展开）供解析、联动、折叠与子树操作共享。`org_parser.update_cookies(lines, opts)` 单遍构建标题与复选框任务树并逆序自底向上联动父任务状态；`renumber_ordered_lists()` 自动修复受影响的编号列表序号；`skip_lnum` 保护直接修改的父行状态不被回滚；`update_cookies_in_buf` 经 `undojoin` 并入前一次用户编辑撤销块并保持光标列。默认同时聚合全局 `vim.g.inkstone_org_dir`（`~/notes`）与当前工程根目录的 `TODO.md` / `NOTES.md`。
- **日期选择器（`org_calendar.lua`）**：单焦点 1 行输入框 + 下方非聚焦纯 ASCII 5 字符列宽月历网格（零 EAW=A 错位，含 ISO 周号、今日/选中/任务负载标记、鼠标滚轮切月与点击选日）。支持自然输入（`yesterday`/`mon`/`next fri`/`sep 15`/`w39`/`2027-w05`/`+1m`/`+1y`、可选 `HH:MM` 与周期），Insert 模式 `<M-h/j/k/l>`/`<M-[>/<M-]>`/`<M-r>`/`<M-t>` 与 Normal 模式 `h/j/k/l`/`[/]`/`{/}`/`t`/`r`/`T`/`c` 导览均保留既有时间与周期，实时执行 `@sched <= @due`（含同日时间）联合校验。
- **表格管理与安全公式（`org_table.lua`）**：提供 `insert_row`/`delete_row`/`move_row`/`insert_col`/`delete_col`/`move_col`/`cycle_col_align`/`create_table`、`sort_table`（`auto`/`alpha`/`alpha_case`/`num`/`date`/`duration`，剥离 Markdown 强调并自动保护 `@last` 汇总行）、CSV/TSV 双向转换（引号内换行映射为 `<br>`）与纯 Lua 递归下降公式求值器（读表格下方 `<!-- calc: ... -->`，支持 `$c`/`@r$c`/`@last$c`/`@-$c`、`SUM`/`AVG`/`MIN`/`MAX`/`COUNT`/`ROUND`/`ABS` 与 `%.2f` 格式化，零 `load`/`loadstring`，除零或语法错误输出 `#ERR`）。表内 `<M-h/l/j/k>` 自动映射为移列/移行；`<leader>nT` 与 `:Org table [menu|create|align|sort|calc|csv]` 提供统一入口。
- **多视图 Agenda 与 Refile（`org_agenda.lua`）**：`:Org agenda [list|week|day|archived]`（`<leader>na`）支持 `v` / `1..4` / `<Tab>` 切换 4 视图（List 含摘要条与 `S` 分组，Week 7 天时间轴，Day 2 小时时间网格与 `NOW` 线，Archived 还原/删除），`[`/`]`/`. ` 翻期，`V` 切换内置及 `vim.g.inkstone_org_agenda_views` 预设。`/` 过滤保留空格 OR / 逗号 AND / `:tag`，新增 `-:tag`/`-word`/`prio=`/`state=`/`effort<=`/`due=none`/`sched=none`/`has:repeater`。`R`（Agenda）与 `<leader>nR` / `:Org refile`（Markdown）经 `picker.open` + `ui.confirm` + `_move_subtree_tx()` 跨文件移动子树并自动调整标题层级与支持双文件撤销。严禁绑定裸 `g`/`G`。
- **多行模板 Capture（`org_capture.lua`）**：`:Org capture [task|heading|journal|meeting|code|<text>]`（Normal/Visual `<leader>nc`）支持静态安全占位符（`%?`、`%i` 去缩进、`%f`/`%F`/`%l`/`%L`/`%t`/`%T`/`%H:%M`，禁止任意代码执行）；**`<C-s>` 确认保存、`<CR>` 正常换行**，内置 `<C-x>` 切模板、`<C-t>`/`<C-f>` 选目标文件与标题、`<C-d>`/`<C-g>` L2 日历、`<C-p>` 优先级、`<C-k>` 标签、`<C-o>` 引用开关；有未保存编辑关闭时经 `ui.confirm` 确认并暂存 `last_draft` 供 `<C-r>` 恢复。
- **创建与同步**：新建日志和双链笔记先确认，已有文件只跳转。`core.file.create_lines` 在同目录写完临时文件，再以硬链接独占发布，目标已存在或文件系统不支持时停止。初始化与同步共享活动状态，防抖计时器与远端查询回调都校验身份，重载使尚未启动同步的回调失效。
- **大纲、双链、计时、AI 与 Git 同步**：折叠统一使用 `za`/`zA`/`<Right>` 与 `<S-Tab>`；`gd` 居中跳 `[[双链]]` 或 `file:line`；`<leader>fn` 支持 `:tag` 筛选及带确认归档/删除；`outline.lua` 无 LSP 时展示标题树；计时持久化于 `stdpath("state")/inkstone_org/clock.json`（目录权限 `0755`）；`:Org report [daily|weekly]` 与 `<leader>nB` 联动 AI；`org_sync.lua` 异步执行 `add → commit → pull --rebase --autostash → push`（状态栏 `ORG:sync`/`ORG:conflict`/`ORG:err`）。

### 6.8 内嵌 AI 开发抽屉与热重载（`agent_term.lua` / `:InkstoneReload`）

- **纯命令入口**：`:Inkstone*` 系列属于非常规/元工具命令，统一不绑定全局 `<leader>` 快捷键，保留 `<leader>at` 专用于 AI 自动分析开关。
- **保活右侧抽屉与后台状态感知**：`agent_term.lua` 通过 `_G._inkstone_agent_term_state` 跨热重载保存 PTY。统一用 `:AI dev[!] [new|send|<UUID>]`，`new` 新建，`dev!` 确认后强制重启，`send` 支持选区/行号。抽屉内 `<C-h>` 回代码窗，`<M-q>` / Normal `q` 仅隐藏，`VimLeavePre` 在 Unix 上用进程组 `SIGKILL` 快速退出，Windows 由 Neovim 的 `jobstop()` 关闭 ConPTY，强制停止时等旧任务退出后再异步释放其缓冲区。启动 `agy` 时默认注入 `AGY_CLI_OSC7501=on` 并监听 `TermRequest` OSC 7501 状态（`working`/`idle`/`blocked`/`done`/`error`），使 `agy` 等待后台任务或子代理期间（前台无输出）状态栏 `Dev` 动画持续在线且不误报未读回复；向 `agy` 派发后台提示（冷启动 `-c -i` 或热会话 `send_text`）时先清除旧未读并置 `awaiting_osc_turn`，不再启动 `1200ms` 非 OSC 空闲通知计时器，忽略进入 `working` 前的启动/输入栏 `idle`，等待 `working` 超时（`vim.g.inkstone_dev_turn_start_timeout_ms`）仅收起动画不误报未读；未发出 OSC 7501 的后端（如 `codex`/shell）继续沿用 `on_lines` + 静默超时回退，并在补发 `\r` 时刷新 `hidden_sig` 基线避免回显自身输入触发未读通知。
- **Dev 跟随手动切换**：ACP 验证通过后、提交选择前，已有 Dev 按目标模式解析命令。正在查询、异步处理或排队发送时不替换终端。目标缺失或 jobstart 失败保留原选择。同命令复用原 PTY，其他命令在原窗口启动独立会话，隐藏状态不变。旧终端按 job ID 保存在进程内，按 cwd 和完整命令匹配恢复，不跨服务复用会话 ID。有可交接内容时默认本地整理，选「不交接工作」只切换服务，沿用来源和目标校验，跳过总结、预览及填入。取消菜单不切换。仅原 ACP 就绪、空闲且与 Dev 服务匹配时提供原服务总结。选择总结即向原服务发送本地整理后的摘录，临时会话禁用 MCP、工作区读取注册和自动故障转发，状态栏显示 Dev 交接，`:AI cancel` 中止。失败或空摘要沿用本地摘录。切换后摘要仍须审阅。内置 TUI 之间手动换进程时，经 `sanitize_handoff_lines()` 清理旧终端末尾最多 160 行中的 ANSI/控制符、箱线边框、块字符 Logo、Braille 旋转符及超宽对齐填充，按提示符与短标题分段并按整行边界截断至 6000 字符（纯装饰画面不弹窗），以约 80% 宽 x 75% 高的大尺寸弹窗在 **Normal/Visual 专用审阅模式**（`allow_insert = false`，拦截所有进入 Insert/Replace 模式的按键及 `InsertEnter` 守卫，光标置于第 1 行，支持 `dd`/`v+d` 删选中内容、`u` 撤销、`/` 搜索及 `<C-f>/<C-b>/<C-d>/<C-u>` 翻页，Visual `<Esc>` 仅退出选区、`q`/`<Esc>` 跳过）中预览。仅确认后将编辑结果去控制符、折为单行，经 `no_newline` 插入目标输入区，不自动提交。用 job ID 和 attach_gen 拦截迟到回调，已确认的排队内容禁止故障转发。退出清理所有 PTY，自动避让不替换存活 Dev。
- **PTY 输入与验证**：Windows 非 TUI 按行提交时将 LF / CRLF 转为回车（CR），原样发送及 TUI 粘贴保留正文。Windows 交接测试的模拟 TUI 在自己的控制台设置 UTF-8 代码页，避免 `CONOUT$` 按本地代码页解码中文。就绪标记只证明启动成功，交接前还要核对中文正文。ConPTY 可能消费翻页转义序列，翻页映射测试核对真实 PTY 通道成功写入的字节和顺序。终端回显不能证明子进程已读到命令，滚动与 OSC 测试先核对模拟进程输出，再检查视口或 `TermRequest`。流式重绘测试按帧标记握手，避免按固定时间采到上一帧。每个测试任务单独设置 `NVIM_LOG_FILE` 并清除父进程日志打开失败留下的 `__NVIM_LOG_FILE_WANT`，避免嵌套终端被日志提示打断。
- **Dev 视口与提交防丢**：直接按目标宽度挂载 PTY，避免中间宽度使输入区重排。终端窗口局部关闭折叠、换行和滚动边距。`effective_bottom()` 在末尾出现 `>= 2` 行连续空白（如 `/btw` 或 `<C-o>` 展开详情重绘后）时取最后非空行，`snap_to_bottom()` 将 `target_lnum` 钳制在 `[max_top, bottom]`，`TermEnter` 遇尾部空白时通过纯高度分屏抖动（`compact_trailing_blanks()`，不改列宽）裁掉 `libvterm` 残留空行；同时注册 `InkstoneAgentTermClamp` `nvim_set_decoration_provider`（`on_win`），在 `t`-mode 绘制前零 `SIGWINCH`、零 hit-enter 地将 `topline` 钉死在 `effective_bottom`（解决 `terminal.c` 在流式输出期间重置 `w_topline` 导致输入栏上浮），并在 Normal/未聚焦 `follow` 模式下防止节流窗口期闪现尾部空白而不影响手动回看（`gg`/`<C-u>`/`<C-y>`）。`moved_up()` 与 `CursorMoved`/`WinScrolled`/`on_lines`/`TermEnter`/`TermLeave`/`WinResized`/`VimResized` 均围绕 `max_top` 钳制。原生 `G` 或重新输入恢复跟随。冷启动 `agy` 发送提示时直接通过 `-c -i <prompt>`（`--prompt-interactive`）传入避免 TUI 启动竞态丢消息；热重载时归一 `ready_for_input`/`tui_mode` 防止旧会话卡死 `pending_sends`；已在运行的 TUI 会话将换行折叠为空格并延迟 `250ms` 补发 `\r`。若显式切换为 `codex`，交互命令附加 `--no-alt-screen` 保留回滚历史。
- **跨重启续聊**：`inkstone_dev_sessions.json`（目录权限 `0755`）按 `cwd` 分别持久化 `agy`（`conv_id`）与 `dsh`（`dsh_conv_id`），互不覆盖。默认 `agy` 在未显式传入 `--settings` 时注入会话级 `--settings` 的 `title` 命令，经 `TermRequest` OSC 0/2（及重载时 `b:term_title`）捕获 `inkstone-dev:<UUID>`；`dsh` 按 `$DSH_HOME/sessions/<projectKey>` 扫描启动后新建的 UUID 会话目录（经 `acp.known_session_ids()` 排除 ACP 自建会话，优先带 `session.lock` 或 `.jsonl`/`.jsonl.zstd` 且 `mtime` 最新者）并在 `on_lines`（节流 1.5s）、`hide()`、`stop()` 与 `switch_service()` 时落盘。冷启动、`:AI dev!` 或冷启动后台派发均优先以 `agy -r <conv_id>` / `dsh-tui --resume <dsh_conv_id>` 精确续聊自身 Dev 会话（避免 `VimLeavePre` `SIGKILL` 未刷缓存及 ACP 同工作区会话干扰），无记录才新建或回退 `-c`；`new` 清除对应后端已存 UUID；若自动恢复的未确认 UUID 在启动初期异常非零退出，则自动清除过期记录并回退一次。`:AI dev!` 重启旧 PTY 前最多等待 `800ms` 再升级 `SIGKILL`。使用 `codex` 时，冷启动与 `!` 通过 `ai_app_server.lua` 异步分页查询 `thread/list`，按更新时间降序选择当前账号、Dev 工作目录下 `originator=codex-tui` 的未归档主会话并用 `codex resume <UUID>` 恢复，无匹配才新建、查询失败保留原 PTY。后台启动用 `nvim_buf_call` 绑定终端缓冲区。全屏 dsh 使用备用屏幕，普通模式下缓冲区不超过一屏时向 PTY 转发翻页键，有回滚区时保留本地滚动。`dsh-tui` 自身默认只渲染最近 120 行历史（上游 `RENDERED_ROW_CAP`，按 `Ctrl+E` 展开全部；会话日志完整），自动恢复 `dsh` 时会提示 `Ctrl+E` 并在 Dev 状态栏提供 `<C-e> dsh展开历史` 提示；`agent_term` 在首次 PTY 输出前通过 `is_starting()` 让状态栏显示 `Dev` 启动动画。`ai_chat.lua` 将 `session_writers` 保存在全局热重载状态表并在早返回分支兜底重建，确保 `:InkstoneReload` 后聊天记录继续可靠落盘。
- **自动重载与热更新**：`options.lua` 启用 `autoread`，`autocmds.lua` 在 `FocusGained`/`TermLeave` 执行 `checktime`；`:InkstoneReload` 不接受参数，统一重载核心模块、已启用的插件及主题，保留 Dev 抽屉和聊天会话。先取消 ACP 候选切换；若仍有在途 RPC，整次重载延至空闲。重复请求共享一个空闲订阅，回调再次核对模块身份和忙闲状态。重载时停止旧 ACP 子进程并置 `acp_attached = false`，保留 `acp_sid` 和 `mode` 供下一回合恢复。补全模块在重载前取消计时器并关闭文档浮窗。
- **跨机器开发上下文**：仓库根目录维护 `AGENTS.md`（AI 入口指令与硬性约束），`nvim/tests/` 收纳 **14 套**隔离 `XDG_*` 纯 Lua 回归测试（零 Python 依赖，`mock_acp.lua` + `test_helpers.lua` 经 `nvim -l` 跨平台运行；核心并发调度器 `nvim -l nvim/tests/run.lua` 配套 `run.sh` / `run.ps1` 与三平台 CI `.github/workflows/test.yml`，支持 `-j`/`--jobs`、`--only`、`--soak`、`--bench`、`--save-baseline`、`--compare-baseline`，其中 `verify_perf.lua` 在独占安静阶段执行）。`core/platform.lua` 提供 `platform.canonical()`（带界目录 realpath 缓存，统一 macOS `/var` <-> `/private/var` 符号链接与 Windows 8.3 短路径）；`acp.is_available()` 缓存 `executable()` 探测结果（5s TTL，`stop()` 时失效），确保状态栏渲染严格 O(1)。换机 `git pull` 即可完整接续 Inkstone 开发上下文。

### 6.9 文件写入与异步操作安全边界（`core/file.lua` 等）

- **清理建议**：`:AI clear` 和 `:AI clear!` 确认前固定工作区集合和各自的内存版本。单文件操作还绑定缓冲区、路径、changedtick 和建议计数，先生成保留其他文件和忽略指纹的快照。确认后 `ai_store.prepare_clear` 返回的操作通过 `core.file.update_snapshots` 复核所有参与文件，拒绝已加载的快照。每个原件都先创建并验证独占的 `.clear-pending` 副本。替换、删除与逆序恢复共用版本检查和锁，全部验证成功后更新内存。补偿遇到冲突时保留副本并报告路径。进程崩溃可能留下部分原件和副本，手动备份后逐个比较，不自动覆盖。成功清空属于永久删除。
- **整篇笔记补偿**：原始字节用于发布，`readfile()` 普通文本模式用于与缓冲区比较，二者分开处理 UTF-8 BOM。源移除后发现目标被改写，先恢复源文件，再检查原缓冲区身份、修改状态和 changedtick，改回原名并复核。任一步失败都提示核对两端。
- **文件树创建与重命名**：只接受无上级目录段的相对路径。父目录按需创建，末级目录用 `fs_mkdir` 独占创建。目标缓冲区按 `platform.path_key` 精确比较。普通文件先独占创建硬链接，再核验设备和文件编号后移除源，失败时仅回收仍指向同一文件的链接。崩溃可能留下两个名称。目录和符号链接仍用系统 rename，检查后到调用前存在竞争窗口。

- **多文件一致性与撤销**：跨文件操作和撤销都要使用同一个事务机制。确认后重新校验快照，目标写入并验证成功后才删除源内容。失败时逆序补偿，回滚也须检查当前版本和执行结果。发现冲突就停止，保留可恢复副本和撤销记录，报告受影响的路径。测试须注入写入及回滚失败，覆盖并发编辑和未保存缓冲区。
- Org 的 Refile、归档和恢复共用 `org_store.transfer`，拒绝符号链接、未保存内容和磁盘与缓冲区不一致的操作。Refile 保存前后内容快照，Agenda 撤销栈跨面板保留最近 30 条，重载时清空。两个路径之间没有文件系统级原子提交。中途崩溃可能留下两份任务，重启后需核对两边再去重。
- `core/file.lua` 在同目录用 `fs_mkstemp` 写完再替换，拒绝符号链接目标；新建文件赋予 POSIX 权限 `0644`，替换已有普通文件时保留原有权限位。未加载笔记保留 CRLF 和末行换行习惯。已加载且原本干净的笔记写回磁盘，已修改的缓冲区保留给用户保存。
- 整篇笔记归档和撤销通过 `org_store.move_note` 向同一事务传递字节及权限快照，以独占创建保留原始换行和 BOM。已加载的干净缓冲区随文件改名，移除源之前复核两端；失败优先恢复缓冲区名称，再检查是否可以移除新副本。整篇和子树共用 20 条内存撤销记录。Agenda 编辑、归档删除与笔记 Picker 确认后校验原选择和快照，删除归档记录复核磁盘及已加载缓冲区。
- 对话、分析、Dev 和计时 JSON 共用 `core.file.snapshot`。读取时验证版本及主要字段结构，对话与分析另检工作区。元数据不足以区分短时间内等长改写，因此同时比对内容摘要。写入用独占 `.lock`，发布前重检版本，读回与写入字节一致才更新写入器。未知版本、过期、原件不可读或解析失败时拒绝覆盖。可再生成的模型缓存允许替换。异常退出遗留锁需确认没有写入者后手动清理。
- 会话命令和 Kaiju 使用同一套保存与恢复逻辑。会话脚本先由 `:mksession!` 在同目录生成，复核目标后发布，恢复 `sessionoptions` 和正确的 `v:this_session`。脚本执行错误会返回失败；执行到一半产生的窗口变化不会自动回滚。交互确认还绑定原 cwd 与脚本版本。
- 文件树两种视图都以最后一次请求为准显示 Git 状态。重命名、删除时复核窗口、所选路径、文件类型、版本及未保存缓冲区。普通文件至多 1 MiB 时附加内容摘要，更大的文件和目录只核对元数据。普通文件禁止递归删除。目录复核不涵盖每个后代，文件系统也不保证校验到操作之间无并发写入。
- **计时持久化**：改动任务前先核对快照版本，写入时在独占锁内复查。干净重载只读。失败时保留脏状态及原版本写入器，重试不会重复记账。退出仍失败时尝试写独立的 `clock.pending.*.json`，不自动合并。
- 工作区建议在解析、恢复和应用时校验项目范围。AI 上下文按完整 UTF-8 字符截取字节预算。项目规则和活动计时按目录边界筛选。LSP 请求按源窗口及客户端编码生成位置，逐客户端、逐方法统计完成次数。
- Git 单块操作核验索引、文件身份和 `changedtick`，保留索引行尾，状态路径按 NUL 分隔。Org 同步共享在途状态，分支或冲突查询失败即中止，单条 Git 命令超时 30 秒。
- 输入面板的被动辅助窗禁用鼠标聚焦，滚轮由主窗转发。反馈导出失败保留原文件，关联验收笔记保留 `[?]` 标记，面板按主问题计数。

---

## 7. 持续改进与回归验证指南

### 仓库开发流程

系统审核通过 [审核流程](../.agents/skills/inkstone-dev/playbooks/audit.md) 区分只读调查和实施。`verify_skills.lua` 从仓库研发入口检查技能名、文档可达性、相对链接、测试夹具与附属 Lua 脚本语法。技能行为对照需另外使用独立案例验证。

Feedback 单项与批量派发共用仓库相对路径 `.agents/skills/inkstone-dev/SKILL.md`，以类型、编号和最新开放追问定位任务。Dev 按需读取流程，写回前复核 `FEEDBACK.md`。技能由开发代理读取，Neovim 不加载或执行这些文件。后台 ACP 自诊断仍只读。每条反馈在回归通过后单独本地 commit（标题关联 `#编号`），在 `FEEDBACK.md` 的 `**处理说明**` 中先给简明结论并附短 commit 号，仍不自动推送。

### 常见扩展方式

- **新增自研模块**：在 `nvim/lua/inkstone/plugins/` 新建 `<name>.lua` 暴露 `M.setup(opts)`，并加入 `nvim/lua/inkstone/init.lua` 的 `plugin_modules`。
- **新增 LSP 语言**：在 `nvim/lua/inkstone/plugins/lsp.lua` 的 `M.servers` 表追加条目；如 Neovim 未自带后缀或语法，补充 `core/filetypes.lua` 与 `syntax/`。
- **切换其他 ACP Agent**：在 auto 模式设置 `vim.g.inkstone_acp_cmd = { "<agent>", "acp", "--stdio" }`。

### 推荐回归验证清单（每次重大修改后）

Kaiju Go 测试与基准共用启动时的 Go 构建缓存。若已有目录只读，任务改用本轮临时目录中的新缓存，结束时清理。可显式指定可写的 `GOCACHE` 避免重复冷编译。

每个 Neovim 任务拥有临时 HOME、独立 Git 用户配置与 256 色终端基线。配置加载前指定不可用的默认 ACP，自动发现测试在模拟 CLI 环境中显式恢复探测。嵌套 PTY 在启动前关闭自动分析。Go 测试沿用本机工具链及可用的构建缓存。以上隔离不构成网络沙箱。

统一运行 `nvim -l nvim/tests/run.lua`（或 `./nvim/tests/run.sh` / `nvim/tests/run.ps1`，全套件零 Python 依赖；Phase 1 使用异步 `vim.system()` 任务池并发跑 13 套功能、Fuzz 与技能检查套件及 Go 套件且每任务独立 `XDG_{STATE,DATA,CACHE}_HOME`，Phase 2 独占安静运行 `verify_perf.lua` 避免 CPU 争用；支持 `-j|--jobs <N>`、`--only <suite|install|kaiju_go>`、`--soak`、`--bench`、`--save-baseline <path>`、`--compare-baseline <path>`）：

1. **命名空间与权限**：无残留 `require("core.*")` / `require("plugins.*")`；`nvim/` 下所有目录权限均为 `0755`。
2. **冷启动检查**：`nvim --headless -c 'qa'` 零报错/零 `v:errmsg`。
3. **核心与跨平台回归**：主题/高亮、15 种后缀 filetype、4 套内嵌 syntax、`picker`/`explorer`/`outline`/`git`/`session`（含目录 `0755`）/真实 `clangd` 挂载、Windows 路径与 CRLF 单测。
4. **浮窗与补全回归**：四象限（`NW`/`NE`/`SW`/`SE`）滚动条对齐、无重绘循环、短弹窗 `<C-f>`/`<C-b>` 不穿透、头部提示显示与恢复、`textlock` 下文档浮窗及滚动条同步销毁、实时 `clangd` `<C-n>` + `<CR>`/`<C-e>` 不重弹。
5. **ACP 回归**：真实 `agy acp --stdio` `initialize` 握手 + Mock ACP 端到端链路（双向读未保存内存、权限拒绝、诊断渲染、Diff 预览应用与 `u` 撤销、流式问答、状态栏徽标、进程退出清理）。
6. **安装脚本**：`bash -n nvim/install.sh`、`./nvim/install.sh --dry-run`、临时目录安装/幂等/卸载往返及 `install.ps1` 语法校验。
7. **模拟人工交互、Fuzz 与性能守卫**：`verify_fuzz.lua` 使用内置跨平台 PTY 驱动真实 UI 嵌套 Neovim（覆盖 Picker、命令面板、速查表、侧栏及 Org 缓冲区交互编辑）及固定种子（`INKSTONE_FUZZ_SEED` / `INKSTONE_FUZZ_STEPS`）随机交互 fuzz（含 Org 缓冲区编辑、AI Chat `S`/`F`/`C` 堆叠弹窗、Org Agenda 与 Feedback 面板）；`verify_perf.lua` 覆盖冷启动 `--startuptime`、状态栏零子进程热路径、大文件/表格/上下文算法耗时与 5 轮重载+20 轮弹窗资源泄漏守卫，并支持 `--save-baseline` / `--compare-baseline` 对比中位数；`nvim/kaiju/` 提供 `Benchmark*`（`--bench`）。
8. **测试卫生与 `DESIGN.md` 同步自检**：测试用例只保留当前契约、不变量与真实回归，重构/移除功能时同步清理已废弃的一次性断言，禁止硬编码本机路径或未门控的 POSIX 权限检查（跨平台夹具复用 `test_helpers.lua`）；修改架构/不变量/边界后须原位更新 `nvim/DESIGN.md`，核对无旧描述冲突、无重复条目、章节归属正确，且模块树、`vim.g.inkstone_*` 清单与测试套件数与源码一致。

### Kaiju 编辑器集成

`kaiju.enable_embedded()` 仅在嵌入进程中补全桌面启动缺失的 Node CLI 路径，保留宿主 PATH 优先级，按 nvm 默认版本选择单一 bin，重复加载去重。只查绝对安装目录，不执行 shell 配置或搜索工程。ACP、配额查询与 Dev 子进程共享该环境。

- `:Kaiju` 使用 `statusline.lua` 的 `cmd_order` 与 `cmd_hints`，共享命令面板、速查表、状态栏及 Tab 补全的子命令顺序。首项 `info` 为默认，且禁止对第二个参数继续补全子命令。
- `kaiju.lua` 使用异步 CLI 检查当前工程和已附加编辑器的真实根路径，校验失败时 ACP 仍可工作，省略 Kaiju 服务；`prepare_session` 通过 `pcall` 和 `job_id`/`state` 快照隔离故障并防止 `acp.stop()` 后迟到回调创建会话。
- 状态栏只读最近一次异步 inspect session 的结果（经 `escape_stl` 与 `strdisplaywidth` 处理）。仅对已配置工程定时检查（后台探测默认 4s 超时并自动替换旧探测进程，动作命令 15s 超时），按请求序号丢弃过期响应；`WinEnter` 仅在 `:lcd` 切换工程根时刷新，`teardown()` 终止所有在途进程、关闭结果浮窗并将挂起的 `servers()` 回调安全收敛为 `{}`。
- `info` 在校验会话后读取 `kaiju.editor.state()` 的 `renderer` 与 `rendererPreference`，后台探测仍只检查会话。查询结果（`info`/`selection`/`validate`）使用 `ui.float_win` 展示并支持 `r` 刷新，写入与重启确认统一走 `ui.confirm`；构建与插件重编译命令（`build`/`play`/`playtest [1..600]`/`rebuild`）使用 `return actions.run(...)`，优先解析 Kaiju 队列化命令提交返回的 `action.data.jobId`（同时兼容 `value`/`taskId`）并检查 `action.ok` 与提示工程内未保存缓冲区。`:Kaiju rebuild` 调用 `editor.rebuildPlugins`（需 `pluginRebuild`、`build`、`launch` 权限），始终经 `ui.confirm` 二次确认；嵌入模式下插件在 `kaiju_host` 中保留 `channel` 并提供请求型 RPC `inkstone_yield_input`（带 `5s` TTL 自动兜底），`:Kaiju rebuild` 仅在 `actions.can_run` 与确认后的 `actions.run` 派发期间短时让渡输入焦点并在回调/`on_abort` 立即恢复，编译完成准备重启时由 `Workspace.PrepareForClose()`（原子计数 `closingDepth`）配合 `armPluginRestart` 放行焦点检查（若运行在尚未同步的旧版插件二进制下被拦截，则提示先执行 `./nvim/install.sh --kaiju` 并重编译或切至 Stage/Settings 标签页）；确认后即激活 `is_rebuilding()`/`rebuild_stage()` 在状态栏展示 `InkstoneKaijuRebuildBusy` 动画胶囊（`KaijuRebuild` / `KaijuRebuild:restart` / `KaijuRebuild:recover`），并以 `95s` 单次超时轮询 `return actions.status("<jobId>")` 配合 Kaiju CLI 的 `resumePluginStatus` 跨重启接续，防重入、失败/超时与 `teardown()` 自动收尾。`:Kaiju reboot` 仅在嵌入模式下可用（不依赖 MCP），经 `ui.confirm`（`danger = true`）确认后通过 RPC `inkstone_reboot` 校验磁盘编辑器路径（Linux 剥离 ` (deleted)` 后缀）与 `nvim` 可执行文件、置位 `rebootPending` 并调起宿主 `OnCloseRequest`（复用原生未保存检查，取消关闭时在 `PrepareForClose()` 返回的 `resume` 闭包清除标记并附 `2s` `Update()` 兜底）；进入 `Host.OnClose` 后先完成 `shutdownClient()` 会话保存与 `ai_chat` 刷新，再启动脱离进程组的纯 Lua `nvim -l` 等待脚本轮询旧 PID 退出后以 `-openproject=<root>` 拉起编辑器并自动删除临时脚本。
- 全部错误与结果文本均按明文替换脱敏 `KAIJU_MCP_TOKEN`，日志统一 `[Kaiju]` 前缀；`telemetry.lua` 仅按 `[kaiju]` 标签归因，避免将工程路径 `/kaiju/` 下的 `gopls` 等错误误判为 `kaiju`。
- **Linux 键盘**：Wayland 和 X11 的 XKB 文本可能没有对应的物理键。工作区打开时用 `AddTextKeyCallback` 按序收集提交字符及 Ctrl 组合键、特殊键、脚本按键，仅在回调期间判断 `NativeText()`。可打印字符含空格只走文本通道，逐帧送入 IBus 与 Neovim。失焦丢弃队列，关闭或子进程退出时解绑。其他平台沿用 `KeyPresses()`。
- **宿主版本**：MCP 客户端从磁盘启动，重编译由运行中的 Kaiju 执行。Linux 嵌入模式仅在父进程 /proc/<ppid>/exe 指向已删除的同路径编辑器且磁盘新文件存在时拦截 rebuild。其他情况照常请求，VCS 状态读取失败时保留原错并提示重启宿主。Lua 重载不更新宿主。
- **原生 Go 插件与安装同步**：工作区插件统一收拢于 `nvim/kaiju/`（模块 `github.com/jack-ji/dotfiles/nvim/kaiju`），含 `plugin.go` / `grid.go` / `fonts.go` / `cursor.go` / `desktop.go` / `ime*.go` / `reboot*.go`。Go 子目录模块发布标签约定为 `nvim/kaiju/vX.Y.Z`；本地 `go.work` 由 `nvim/kaiju/.gitignore` 忽略，`./nvim/tests/run.sh` 在 `go` 与 `go.work` 指向的目录均存在且可读时自动执行 Go 测试，否则跳过。`install.sh --kaiju` / `install.ps1 -Kaiju` 将非测试 `.go`、`go.mod`、`go.sum` 和启用后的 `plugin.json`（UTF-8 无 BOM）以真实目录同步到 Kaiju 插件目录（因 Kaiju `os.ReadDir()` 跳过符号链接/Junction），仅覆盖内容变化文件以保留未变更 mtime（配合 `StalePlugins()`），写入 `.inkstone-managed` 供 `--uninstall` 校验归属，并自动清理旧的冲突 Git 插件条目。
- **跨平台重编译**：`.agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.lua` 由 `nvim -l` 执行。`-dry-run` 仅用 Neovim 检查路径和插件，实际构建通过 `vim.system` 调用 Go，设置 `GOWORK=off`。复制源码跳过符号链接、`.git` 和根级 `.cache`/`src.zip`，本地模块路径用正斜杠和引号，Windows 替换失败时回滚原文件。外部构建和内置插件重编译均对临时源码使用 `-buildvcs=false`。仅在暂存副本中调整 `compilePlugins` 的构建参数，再打包进编辑器，确保后续重编译保留设置。若上游命令结构不匹配，停止构建并保留原二进制。
- **嵌入关闭保护与未保存检测**：嵌入工作区通过 `KAIJU_EMBEDDED=1` / `vim.g.inkstone_kaiju_embedded = true` 启用末窗保护（`:q`/`:wq`/`:x`/`:qa`/`:wqa`/`:cq`、`ZZ`/`ZQ`、`<C-w>q/c` 在最后一个编辑窗上只关闭缓冲区与文件、保留窗口）。`nvim/kaiju/plugin.go` 仅统计 `buflisted && bufmodified && buftype == ""` 的真实文件缓冲区并上报文件名（忽略终端、scratch 与帮助浮窗），`UnsavedChanges()` 精确显示未保存文件名并在保存后提示仍未保存的匿名缓冲区。由于 Kaiju 编辑器退出与插件重编译重启触发 `Host.OnClose` 而非 `Workspace.Shutdown()`，`plugin.go` 在 `Initialize()` 注册 `Host.OnClose` 回调，在关闭前调用 `kaiju.prepare_host_shutdown(root)` 静默保存按工程隔离的 `kaiju-<cwd_hash>.vim` 会话并刷新 `ai_chat`，再 `qa!` 触发全部 `VimLeavePre` 钩子；下次进入工作区时先尝试 `kaiju.restore_embedded_session(root)`，无会话才回退打开 `src/game.go`。
- **鼠标输入与上游同步**：`handleMouse()` 对齐独立 Neovim：转发左/中/右键及 `S`/`C`/`A`/`D` 修饰符，按单元格变化发送 `drag` 并在移出网格时补发 clamped `release`，同时消费 `win.Mouse.ScrollX/Y` 与 Kaiju `win.Navigation.Take()` 的触控板/滚轮平移（含亚格累计与反向清零）；`Close()` 与 `Blur()` 调用 `resetMouse()` 释放残留按下状态。嵌入模式下还会每日（`86400s`，状态存于 `stdpath("state")/inkstone_kaiju_sync.json`，失败退避 `3600s`）异步检查本地 Kaiju 源码仓库（`KAIJU_SOURCE_DIR` / `KAIJU_EDITOR` 向上探测 / `~/dev/kaiju`）：先执行无强制超时的流式 `git fetch --progress`（避免大改动拉取被误杀，保留 Git 真实报错；`statusline.lua` `KaijuSync` 胶囊满 5s 附带已耗时），仅在已追踪文件干净（`--untracked-files=no`）且无分叉时执行无强制超时的 `git merge --ff-only`；本地元数据命令（`rev-parse`/`rev-list`/`status`/`diff`/`log`）保留 `15s` 超时，并设 `GIT_TERMINAL_PROMPT=0`。`:Kaiju sync`（空闲时确认后同步并弹窗，运行中仅聚焦详情）与 `:Kaiju sync status`（打开/聚焦实时详情窗）共享 `inkstone_kaiju_sync` 浮窗，展示阶段、命令、耗时、实时 `\r` 进度与日志，`c` 经 `ui.confirm`（`danger = true`）二次确认后手动取消当前子进程（回调校验序号幂等，不写 `fetch_error` 退避），`q`/`<Esc>` 转后台继续运行，`r` 空闲时确认后重同步。若差异涉及 MCP/Actions 或 Go 插件/工作区/输入接口（忽略 `*_test.go`），通过 `telemetry.upsert_insight()` 在 `FEEDBACK.md` 原位维护一条待适配条目，并配合 `.agents/skills/kaiju-upstream-sync/SKILL.md` 执行适配与验收。
