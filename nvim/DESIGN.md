# Inkstone Neovim 工具集技术设计文档

本文档记录 **Inkstone**（本仓库 `nvim/` 下整套纯内置、零外部插件下载的现代 Neovim 工具集）的架构决策、命名空间规范、跨平台工程设计、Neovim 0.13 原生能力架构及已踩坑点，作为后续持续改进与重构的核心依据。

---

## 1. 设计定位与核心约束

| 原则 | 说明 |
| --- | --- |
| **零二次下载 / 100% 离线** | 不依赖 `lazy.nvim`、`vim-plug`、`coc.nvim`、Node.js 或任何 GitHub 插件拉取；clone 后软链即可使用。 |
| **尽可能依托 Neovim 原生能力** | 使用内置 Lua、`vim.lsp`、`vim.diagnostic`、`vim.snippet`、`vim.diff`、`vim.system`、`vim.fs`、`vim.ui` 与 Treesitter。 |
| **无强制外部 CLI / 字体依赖** | 不强制要求 `rg`、`fd`、`fzf` 或 Nerd Font；UI 使用通用 Unicode 符号（`▸` `▾` `▎` `┃` `│` `●`），搜索有则优先加速、无则自动回退。 |
| **跨平台一致体验** | 同时支持 Linux、macOS（含 Bash 3.2 与 `Apple_Terminal`）及 Windows（PowerShell 5.1/7+、NTFS、CRLF、`.cmd`/`.bat` 包装器）。 |
| **默认目录权限 `0755`** | 仓库内及代码运行时新建目录均显式保证 `0755`（`umask 022` / `mkdir -m 0755` / `vim.fn.mkdir(..., "p", 0x1ed)`）。 |
| **高可维护、故障隔离** | 全部自研代码统一收敛在 `inkstone` 命名空间，模块独立且通过 `pcall` 隔离加载，单点故障不阻塞启动。 |
| **个人专用 / 无历史包袱** | 面向单人自用，不保留向后兼容层或旧名称别名；重构时直接清理到位，保持实现简洁。 |
| **功能与入口正交** | 严控命令、快捷键与功能入口数量，避免同义别名和碎片化指令引发功能爆炸；同类操作优先收敛为单一主命令（子命令补全）或面板内局部按键。 |

---

## 2. `inkstone` 统一命名空间规范

整套自研 Neovim 工具集统称为 **Inkstone**，所有对外/全局标识符必须遵循下表：

| 类别 | 规范 | 示例 |
| --- | --- | --- |
| **Lua 根模块** | `require("inkstone")` | `nvim/lua/inkstone/init.lua` |
| **核心模块** | `inkstone.core.*` | `inkstone.core.platform` / `options` / `filetypes` / `keymaps` / `autocmds` |
| **插件模块** | `inkstone.plugins.*` | `inkstone.plugins.ui` / `picker` / `lsp` / `completion` / `acp` / `ai` ... |
| **高亮组** | `Inkstone*` | `InkstoneStatusNormal`, `InkstoneGitAdd`, `InkstoneFloatSbar`, `InkstoneAiBadge` |
| **Augroup** | `Inkstone*` | `InkstoneCore`, `InkstoneLsp`, `InkstoneCompletion`, `InkstoneFloatScrollbar`, `InkstoneAi` |
| **Namespace** | `Inkstone*` | `InkstonePicker`, `InkstoneExplorer`, `InkstoneOutline`, `InkstoneGitGutter`, `InkstoneAi` |
| **自定义 Filetype** | `inkstone_*` | `inkstone_explorer`, `inkstone_outline`, `inkstone_git`, `inkstone_blame`, `inkstone_help` |
| **Buffer/Window 变量** | `inkstone_*` | `vim.b.inkstone_completion_doc`, `vim.b.inkstone_scrollbar`, `vim.w.inkstone_scroll_hint` |
| **全局配置项** | `vim.g.inkstone_*` | 见下方清单 |

### 全局配置项（`vim.g.inkstone_*`）

- `vim.g.inkstone_transparent`（`boolean`）：透明背景开关（需在加载主题前设置）。
- `vim.g.inkstone_ui2`（`boolean`）：是否启用 Neovim 0.12+/0.13 实验性 `vim._core.ui2` 消息与命令行浮层，默认 `false`。
- `vim.g.inkstone_acp_cmd`（`string[] | string`）：ACP 启动命令，默认 `{ "agy", "acp", "--stdio" }`。
- `vim.g.inkstone_ai_auto`（`boolean`）：是否默认开启实时 AI 代码分析，默认 `true`。
- `vim.g.inkstone_ai_debounce_ms`（`number`）：编辑停顿防抖延迟（毫秒），默认 `3000`。
- `vim.g.inkstone_ai_model`（`string`）：默认 `gemini-pro-orchestrator-neon`（Orchestrator：Neon High + Helium Medium），供新聊天、分析、审查和反馈诊断使用。设为空字符串或后端未提供该模型时跟随后端。运行中可通过 `:AI model` / `<leader>am` 随时切换。
- `vim.g.inkstone_ai_context_budget`（`number`）：AI 上下文 Bundle 总字符预算，默认 `200000`（范围 `4000..800000`）。
- `vim.g.inkstone_ai_session_token_limit`（`number`）：AI Chat 会话总上下文警戒上限（tokens），默认 `200000`；未显式设置时优先采用 ACP `usage_update.size`（需 `>= 4000`），已用 token 优先显示 ACP `usage_update.used`（不带 `~`），否则回退 CJK 感知本地估算 `estimate_text_tokens()`。
- `vim.g.inkstone_ai_auto_compact_pct`（`number|false`）：AI Chat 自动压缩阈值百分比，默认 `90`（钳制 `50..100`，`0`/`false` 禁用）。`acp.lua` 按会话记录 `available_commands_update`；`ai_chat.lua` 在回合结束后、发送前等待/触发、及上下文超限错误（排除配额/限流错误）时三段式自动压缩：优先复用原生 `/compact`，不可用或未压缩成功时摘要并轮转至新 ACP 会话，压缩元数据（`compacted_upto`/`compact_summary`/`compact_count`）随会话持久化并在转录区渲染 `system` 分隔提示。
- `vim.g.inkstone_ai_rules_max_chars`（`number`）：项目规则/设计文档自动注入上限（字符数），默认 `10000`。
- `vim.g.inkstone_ai_org_context`（`boolean`）：是否自动向 AI 注入当前工程与白名单 Org 上下文，默认 `true`。
- `vim.g.inkstone_ai_org_max_chars`（`number`）：Org 上下文自动注入上限（字符数），默认 `3000`（L2 最高不超过预算 15% 与 `6000`）。
- `vim.g.inkstone_ai_org_tags`（`string | string[]`）：额外匹配 `org_dir` 笔记的项目别名标签（默认匹配归一化仓库目录名 `:<repo>:` 与全局 `:INKSTONE-AI:`）。
- `vim.g.inkstone_ai_headless`（`boolean`）：仅用于无头测试，允许在无 UI 环境下触发自动分析。
- `vim.g.inkstone_telemetry_enabled`（`boolean`）：是否启用本地体验遥测与异常采集，默认 `true`。
- `vim.g.inkstone_telemetry_auto_analyze`（`boolean`）：达到阈值时是否在空闲后台自动调用 AI 自我诊断并更新 `FEEDBACK.md`，默认 `true`。
- `vim.g.inkstone_telemetry_idle_ms`（`number`）：后台自动诊断前的空闲防抖延迟（毫秒），默认 `45000`。
- `vim.g.inkstone_telemetry_poll_ms`（`number`）：运行期 `:messages` / `v:errmsg` 增量轮询间隔（毫秒），默认 `5000`。
- `vim.g.inkstone_telemetry_cooldown_sec`（`number`）：自动诊断冷却时间（秒），默认 `1800`。
- `vim.g.inkstone_telemetry_error_threshold` / `friction_threshold` / `note_threshold` / `session_threshold`（`number`）：自动分析触发阈值，默认分别为 `3` / `8` / `2` / `5`。
- `vim.g.inkstone_feedback_path`（`string`）：自定义导出 Markdown 路径，默认 `<inkstone_root>/FEEDBACK.md`（即 `nvim/FEEDBACK.md`）。
- `vim.g.inkstone_telemetry_headless`（`boolean`）：仅用于无头测试，允许在无 UI 环境下采集与自动分析。
- `vim.g.inkstone_org_dir`（`string`）：全局 Org-flavored Markdown 笔记与任务根目录，默认 `~/notes`。
- `vim.g.inkstone_org_include_repo`（`boolean`）：是否自动将当前仓库的 `TODO.md` / `NOTES.md` 纳入 Agenda 聚合，默认 `true`。
- `vim.g.inkstone_org_agenda_days`（`number`）：Agenda `Upcoming` 窗口天数，默认 `7`。
- `vim.g.inkstone_org_auto_sync`（`boolean`）：保存 `org_dir` 内文件后是否自动防抖执行 Git 双向同步，默认 `false`。
- `vim.g.inkstone_org_auto_sync_ms`（`number`）：自动同步防抖延迟（毫秒），默认 `5000`。

> 后续扩展建议：如需在 `nvim/init.lua` 中做精细化开关/配置，可优先向 `require("inkstone").setup({ plugins = { <name> = false | { ... } } })` 传参，尽量减少新增 `vim.g.*`。

---

## 3. 系统分层与模块职责

```text
nvim/
├── init.lua                        # 极简入口：require("inkstone").setup()
├── install.sh / install.ps1        # 跨平台幂等安装/卸载与环境检测脚本
├── colors/inkstone.lua             # 原生 nvim_set_hl 主题（TrueColor + 256/16/8 色回退）
├── ftplugin/{c,cpp,dart,go,php}.lua# 语言专属行为（缩进、保存格式化、Go 运行）
├── kaiju/                          # Kaiju 原生 Go 编辑器工作区插件（嵌入 Neovim 0.13 + IBus/CJK/DPI/MCP 同步）
├── syntax/ indent/                 # 仅内嵌 Neovim 未自带的 templ / kage / glsl / hlsl
└── lua/inkstone/
    ├── init.lua                    # 统一编排器：版本检查、core、主题、plugins（pcall 隔离）
    ├── core/
    │   ├── platform.lua            # 跨平台抽象层（OS/路径/命令包装/终端能力/Git 探测）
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
        ├── git.lua                 # vim.diff 行内 Diff 槽、Hunk 操作、Blame、:Git 面板
        ├── lsp.lua                 # 声明式原生 vim.lsp 多语言管理与诊断 UI
        ├── completion.lua          # 异步原生 PUM 补全 + 文档预览 + 自动导入 + Snippet
        ├── session.lua             # stdpath("state")/sessions 会话管理
        ├── kaiju.lua               # Kaiju 工程校验、编辑器操作、ACP 的 MCP 服务发现
        ├── acp.lua                 # 标准 ACP NDJSON JSON-RPC 2.0 双向客户端（按会话只读工具策略）
        ├── ai_app_server.lua       # App Server 短连接、握手与分页查询，供配额与 Dev 续聊共用
        ├── ai_quota.lua            # 各后端的配额查询、窗口解析与模型适配
        ├── ai_context.lua          # 上下文引擎（语义块、文件头、Repo Map、规则注入、@引用、Tray、LSP 关联）
        ├── ai_chat.lua             # 持久多轮 AI 对话面板（双窗格、Bash Readline、path:line 跳转）
        ├── ai_store.lua            # 工作区分析结果持久化（单文件建议、已应用回退快照、L2 审查进度、忽略指纹）
        ├── ai.lua                  # AI 编排入口（L1 分析、L2 深度/Diff 审查、重构、多文件四窗格建议弹窗）
        ├── org_parser.lua          # 纯 Lua Org-flavored Markdown 解析、折叠、子树操纵与 CJK 表格对齐
        ├── org_sync.lua            # 异步 Git 私有仓库双向同步引擎（add/commit/pull --rebase/push）
        └── org.lua                 # 工作跟进与写作编排（Agenda、Capture、日记、双链、计时、AI 周报/拆解）
```

### 关键架构不变量

1. **状态栏渲染期零子进程**：`statusline.render()` 只能读取内存缓存（Git 分支异步更新、AI 徽标读取 `buf_state`），严禁同步执行外部命令。
2. **懒启动原则**：`lsp.lua` 按 `FileType` 且可执行文件存在时启动；`acp.lua` 仅在首次请求时启动子进程，保证冷启动 `< 100ms`。
3. **无孤儿浮窗**：所有辅助浮窗（补全文档、滚动条）必须使用 `close_win_safe` 并在父窗口销毁或状态切换时清理。
4. **可撤销修改**：AI 修复与重构必须先经 `vim.diff` 预览确认，并通过 `nvim_buf_set_lines` 写入缓冲区（支持 `u` 单步撤销），绝不在后台直接改磁盘。
5. **非侵入式侧栏与安全 Leader**：`explorer.lua`（`<leader>e` / `<leader>E`，`inkstone_explorer`）与 `outline.lua` 默认仅展开不抢光标焦点（需交互时 `<C-h>` / `<C-l>` 切入），作为专门浏览当前工程/符号的工具栏；直接打开任意目录（`nvim <dir>` / `:e <dir>` / `:vsplit <dir>`）则会在**当前目标窗口内**就地打开独立目录树（`inkstone_dir`，支持展开子目录、`../`、`g<CR>` 进子目录、`<CR>` 在同窗打开文件），绝不强制抢占左侧分屏。`core/keymaps.lua` 在普通模式为 `<Space>` 注册未匹配兜底，经 `getchar(1)` + `getcharstr(0)` 吞掉误触的后续按键，避免回落成编辑或插入指令。
6. **状态栏上下文快捷键提示基线**：所有交互面板、侧栏、浮窗或特殊视图均须通过 `statusline.lua`（`vim.b[buf].inkstone_status_hints` 或 `statusline.register_context()`）在底部状态栏按当前模式展示相关快捷键（`InkstoneStatusKey` + `InkstoneStatusMuted`），随终端宽度自适应裁剪且保持纯内存零子进程；命令行输入 `:` 时亦通过 `CmdlineEnter`/`CmdlineChanged`/`CmdlineLeave` 实时展示子命令提示与简要说明（`statusline.register_command_hints()`）。
7. **功能与入口正交原则**：严控全局命令与 `<leader>` 快捷键数量；禁止为面板内已有操作或可由主命令子参数（Tab 补全）表达的行为新增碎片化命令或同义别名。
8. **命令元数据单一来源**：`statusline.lua` 的 `cmd_hints` + `cmd_order`（经 `statusline.get_command_hints()` 导出）同时驱动 `<leader>:` 命令面板、`:` 命令行子命令提示与 `<leader>?` 速查表的 Commands 标签页（`<Tab>` / `c` / `1` / `2` 切换，不新增全局入口）；每级子命令以 `default = true` 标记无参默认行为，排在首位并渲染为 `(默认)`。新增命令时只需补充该表。
9. **终端分屏的宽度调整合并**：可见终端分屏（如 `:InkstoneDev` 中的 `agy` TUI）每次 `vertical resize` 都会触发 `SIGWINCH` 与整屏重绘，连续 `<A-Left>/<A-Right>` 会严重卡顿。`core/keymaps.lua` 的 `resize_width()` 在检测到终端分屏时仅移动浮动竖线预览，空闲 160ms（`vim.g.inkstone_resize_debounce_ms`）后一次性 `nvim_win_set_width`；无终端时保持即时调整。`agent_term.lua` 的自动跟随以 35ms uv 定时器节流，`on_lines` 在已排队或未跟随时快速返回。

---

## 4. Neovim 0.13 原生能力架构

基线目标为 **Neovim 0.13.0+**，全面移除旧版 0.10/0.11/0.12 兼容层并直接采用原生现代 API：

| 能力 | Neovim 0.13 原生实现 |
| --- | --- |
| LSP 生命周期 | `vim.lsp.config()` + `vim.lsp.enable()`（`root_dir` 回调兜底单文件附加，`exit_timeout = 1000`），配合 `client:supports_method` / `client:request_sync` / `client:exec_cmd` / `client:stop` |
| LSP 补全 | 原生 `vim.lsp.completion.enable(..., { autotrigger = true, convert = ... })` + `completeopt`（`fuzzy`/`popup`），保留路径与 buffer 词回退 |
| LSP 增强能力 | 按服务端支持自动启用 `inlay_hint`、`codelens`（含 `grx`）、`document_color`、`linked_editing_range` 与非 Markdown 文件的 `vim.lsp.foldexpr()` / `foldtext()` |
| 诊断跳转 | `vim.diagnostic.jump({ count = dir })` + `vim.diagnostic.config({ jump = { on_jump = ... } })` |
| 浮窗与菜单样式 | 全局 `winborder = "rounded"`、`pumborder = "rounded"`、`pummaxwidth = 60` 与 `diffopt`（`linematch:40`、`indent-heuristic`、`inline:char`）；无框浮窗（遮罩/滚动条/光标残影）显式设置 `border = "none"` |
| 操作高亮与事件 | `TextYankPost` + `TextPutPost` 调用 `vim.hl.hl_op()`；外部变更依赖 0.13 原生文件监听 `autoread`（精简为 `FocusGained`/`TermLeave`） |
| 常用现代化 API | `vim.text.diff`、`vim.uri.to_fname`、`vim.api.nvim_win_resize`、`vim.api.nvim_ui_send`、`jobstart(..., { term = true })`、统一 `ui.add_hl()` extmark 高亮（替代 `nvim_buf_add_highlight`） |
| 遥测错误采集 | `telemetry._extract_message_errors()` 同步兼容传统 `Error detected while processing` / `Error executing` 与 0.12/0.13 精简前缀 `Error in` / `Lua:` |
| 消息界面（可选） | `vim.g.inkstone_ui2 = true` 时按需启用实验性 `vim._core.ui2` |
| 主题高亮组 | 补齐 `PmenuBorder`、`ComplMatchIns`、`DiffTextAdd`、`SnippetTabstopActive`、`LspReferenceTarget`、`Dimmed`、`OkMsg`、`StderrMsg`、`StdoutMsg`、`CursorLineSign`、`CursorLineFold` |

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
  - `resolve_cmd(cmd)`：通过 `vim.fn.exepath` 定位后，若为 `.cmd`/`.bat`（如 `dart.bat`、`pyright-langserver.cmd`、`typescript-language-server.cmd`），自动包装为 `{ "cmd.exe", "/c", exe, ... }`，防止 `libuv` 报 `ENOENT`。
- **终端 TrueColor 与斜体**：
  - 识别 `gui_running`、`COLORTERM=truecolor|24bit`、`WT_SESSION`（Windows Terminal）、iTerm2、WezTerm、Ghostty、Alacritty、VS Code 等。
  - macOS `Apple_Terminal` 默认返回 `false`（除非显式设置 `COLORTERM`），并确保 `inkstone.lua` 在非 GUI 下始终填充 256 色 `ctermfg`/`ctermbg`。
- **CRLF 兼容**：
  - `git.lua` 对 `git show :<rel>` 与 `vim.diff` 输入统一规范化 `\r\n -> \n`，防止 Windows 仓库整文件误报 diff。
- **搜索与文件遍历零依赖回退**：
  - `files`：`fd` → `rg --files` → `git ls-files` → 纯 Lua `vim.fs.dir`（上限 20,000）。
  - 预览用独立的 `InkstonePickerPreview` namespace 标记目标行与行内范围，换项先清理。列为 1 起始、结束列不含，LSP 编码按客户端换算到字节。分屏、预览的状态栏提示与按键共用可用性判断。
  - `live_grep`：`rg --json` → `git grep` → `grep` → 纯 Lua `lua_live_grep`（跳过二进制与 `> 512KB` 文件，支持 Windows 盘符路径解析 `^(%a:[^:]+):(%d+):...`）。
- **安装脚本**：
  - `install.sh`（Linux / macOS，权限 `0755`）：设置 `umask 022` 与 `mkdir -p -m 0755`，使用可移植 `resolve_path()` 兼容 macOS Bash 3.2 与旧版 BSD `readlink`；支持 `--kaiju` 安装/更新本地 Kaiju 原生 Go 插件。
  - `install.ps1`（Windows PowerShell 5.1 / 7+）：使用 **Directory Junction**（免管理员/开发者模式），优先尊重 `XDG_CONFIG_HOME`，卸载时使用 `[System.IO.Directory]::Delete($Target, $false)` 确保绝不递归删除仓库源文件；支持 `-Kaiju` 安装/更新本地 Kaiju 插件（UTF-8 无 BOM）。

---

## 6. 关键子系统技术要点与已踩坑点

### 6.1 浮窗滚动条与头部翻页提示（`ui.lua` / `lsp.lua` / `picker.lua`）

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
- **统一浮窗按键防护（`ui.lock_float_keys`）**：所有交互式浮窗在 Normal 模式下启用按键屏障，避免误触透传到编辑区或触发全局 `<Space>`/LSP/编辑命令：`strict` 模式（`Picker`、`vim.ui.input`、AI 建议弹窗）拦截全部可打印字符、`<Space>` 及窗口切换键；`readonly` 模式（`ui.float_win` 系列）保留浏览/搜索/复制键并拦截切窗、Leader 与修改键。
- **统一 Modal 焦点锁与避让预览（`ui.push_modal` / `ui.place_preview_avoiding_cursor` / `ui.confirm` / `ui.page_scroll`）**：所有交互弹窗入栈 `modal_stack` 并自动开启全屏半透明遮罩（`zindex=40`，`winblend=78`，`mouse=true`，使用独立 `inkstone_no_scrollbar` 避免被滚动条清扫误杀）拦截浮窗外鼠标点击与滚轮；`sweep_orphaned_scrollbars()` 带重入保护与快照收集，避免 `WinClosed` 触发 `Invalid window id`。`ui.confirm()` 提供统一的紧凑单窗确认对话框（第 1 行默认取消、不关闭上层 fuzzy picker、确认与取消均在底部反馈）。`ui.attach_panel_scroll()` / `ui.page_scroll()` 为所有面板与浮窗（含 `:InkstoneDev` / Feedback / Agenda / 速查表 / Explorer / Outline / Git / AI Chat 记录区）提供钳制底部 `max_top` 的翻页，避免 `<C-f>` 越过 EOF 留下大片空白。预览浮窗统一按光标屏幕行自动选择上方或下方弹出，严禁覆盖光标行。
- **Leader 超时与守卫（`options.lua` / `keymaps.lua`）**：`timeoutlen` 设为 `650`；`on_leader_unmatched()` 通过 `M._classify_leader_chord()` 区分已映射组合键（直接派发执行）、合法单键前缀（轻提示不记遥测）与真实未匹配键。
- **统一 Bash/Readline 输入编辑（`ui.attach_readline`）**：所有单行输入弹窗（`vim.ui.input`、`Picker` 含 `<C-p>` / `:AI model`、以及 AI 建议检索框）均统一强制接入 `ui.attach_readline(buf, { on_change = ... })`，提供 UTF-8/中文安全的完整 Bash 行编辑（`<C-a>/<C-e>/<C-b>/<C-f>/<M-b>/<M-f>/<C-h>/<BS>/<C-d>/<Del>/<C-w>/<M-BS>/<M-d>/<C-u>/<C-k>/<C-y>/<C-t>/<C-l>`），无冲突导航统一为 `<C-n>/<C-p>` 切列表、`<M-j>/<M-k>` 滚预览，同时禁用自动括号配对并以 buffer-local `jk` `nowait` 消除 400ms 输入停顿。
- **侧边栏宽度保护与热重载持久化（`ui.lua` / `outline.lua` / `explorer.lua` / `agent_term.lua`）**：`ui.lua` 提供 `snapshot_fixed_widths` / `restore_fixed_widths` / `register_sidebar_win` / `close_sidebar_win` 及 `WinClosed` 兜底，在开关侧边栏前后记录 `winfixwidth` 窗口宽度并按锚点顺序（左/右）恢复，跳过无变化 resize 以避免多余 PTY `SIGWINCH`，同时保留用户手动调整的宽度；`outline.lua` 与 `explorer.lua` 通过全局状态在 `:InkstoneReload` 间保活窗口/缓冲区句柄并重绑 buffer-local `q` 闭包，`agent_term.lua` 在打开与重载时重新断言 `winfixwidth`。
- **Picker 竞态防护与大文件窗口预览（`picker.lua`）**：`M.lsp_workspace_symbols()` 维护递增 `query_seq` 丢弃乱序返回的旧 LSP 响应，避免覆盖新查询结果；`read_preview()` 对大型未加载文件（`>350` 行）和大型已加载缓冲区（`>5000` 行）改为围绕目标 `lnum` 截取 `±200` 行窗口，防止跳转预览退回文件顶部。

- **Picker 入口**：命令统一使用 `<leader>:`，快捷键速查使用 `<leader>?`。Picker 关闭即释放查询和回调，不保留可重放的选择器快照。`<leader>fd` 聚合所有缓冲区的诊断，按命名空间排除 `InkstoneAi`，不修改诊断存储。`<leader>al` 管理 AI 建议，`<leader>d` 显示当前行全部来源。
- **条目导航**：`ui.attach_item_navigation` 在渲染后按稳定标识建立条目首行及明细行索引。Agenda、Feedback 和 Context Tray 的 `j/k` 与方向键共用索引，空节占位行有独立索引，不进入可操作的任务或反馈表。刷新优先保留同一条目，否则就近选择。
- `ui.attach_item_edges` 同时用于上述面板和 AI 建议列表，Normal 模式 `gg` / `G` 对齐当前列表首尾条目。保留裸 `g` / `G` 不绑定，原生 `G` 后在下一键前执行缓冲区局部定位，监听在 `BufWipeout` 时移除。

### 6.2 异步原生 PUM 补全与 `textlock`（`completion.lua`）

- **坑点 1：`CompleteDone` 后同 `changedtick` 延迟 `TextChangedI` 导致菜单重弹**
  - `<C-n>` 浏览后按 `<CR>`/`<C-y>`/`<C-e>`，Neovim 会先触发 `CompleteDone`，紧接着在相同 `b:changedtick` 触发 `TextChangedI`。
  - **方案**：`on_complete_done` 记录 `last_done_buf` / `last_done_tick`，`TextChangedI` 遇到相同 tick 直接跳过；自动触发严格要求 `mode(1) == "i"` 且 `pumvisible() == 0`。
- **坑点 2：`CompleteChanged` / `CompleteDonePre` 下 `textlock` 报 `E565`**
  - 直接调用 `nvim_win_close` 会失败，若随后将 `doc_win = nil` 会永久遗留孤儿文档浮窗。
  - **方案**：为文档 buffer 打标 `vim.b[doc_buf].inkstone_completion_doc = true`，统一经 `close_win_safe` 关闭（遇 `E565` 自动 `vim.schedule` 延迟关闭），并在 `close_doc()` 中扫描清扫所有带标浮窗。
- **坑点 3：异步回调竞态**
  - 使用递增 `req_id` 与 `doc_req_id` 丢弃过期响应；`completionItem/resolve` 的 `vim.schedule` 回调内二次校验 `doc_req_id` 与 `pumvisible() == 1`。

### 6.3 原生 LSP 与语法（`lsp.lua`）

- 优先复用 Neovim 0.13 内置语法（`rust`/`zig`/`odin`/`go`/`dart`/`php`/`c`/`cpp`/`lua`），仅内嵌缺失的 `templ`/`kage`/`glsl`/`hlsl`。
- `LspAttach` 自动开启 Inlay Hints 与 `CursorHold` Document Highlight；多跳转结果自动接入 `picker.open`，单结果直接跳转。
- `gopls` 的 `textDocument/inlayHint` 缺少包元数据（`no package metadata`）错误按 `(client_id, root_dir)` 限频（冷却 300s）：首次给出检查 `go.work`/模块根目录/`//go:build` 的可操作 `WARN` 提示（标记 `inkstone_telemetry_recorded` 避免重复 `notify_warn`），完整原始事件持续写入遥测（`lsp_inlay_hint_no_metadata`），并调用 `vim.lsp.inlay_hint.on_inlayhint` 清理 `active_request` 以保证元数据恢复后可正常请求；其他错误与其他 LSP 客户端不受影响。
- 内置统一 `:Lsp [info|restart]` 命令（格式化/整理导入使用 `<leader>lf` / `<leader>lo`）；`PATH` 中存在对应二进制即自动挂载。

### 6.4 实时 Git Diff（`git.lua`）

- 异步 `git show :<rel>` 缓存 index 文本，编辑时在进程内用 `vim.diff(..., { result_type = "indices" })` 防抖计算 Hunk，通过 extmark `sign_text` 渲染边栏。
- 支持 `]h`/`[h` 跳转、`<leader>gp` 预览、`<leader>gs` 通过 `git apply --cached --unidiff-zero -` 暂存单块、`<leader>gr` 重置、`<leader>gb` 单行 Blame、`<leader>gd` 对比 Index、`:Git` 交互状态面板。

### 6.5 标准 ACP 协议与实时 AI 助手（`acp.lua` / `ai.lua`）

- **协议与命名解耦**：AI 模块与测试文件按职责命名，文件名不含具体 Agent 或厂商名。标准对话通过 ACP，`vim.g.inkstone_acp_cmd` 选择后端。非标准能力由对应功能模块适配，主流程只消费统一结果。
- **配额适配**：`ai_quota.lua` 优先使用 `vim.g.inkstone_ai_usage_cmd`，否则按后端选择查询方式。适配器返回统一的配额组和窗口，并声明查询能否反映 ACP 健康状态。切换来源时取消在途任务、清除旧缓存。无适配器时仍可使用 ACP。
- **模型发现与快速默认切换**：`acp.lua` 从 `session/new` 的 `models.availableModels`（或 `configOptions` 中 `category == "model"`）自动收集模型列表；**坑点**：`agy acp --stdio` 的 `session/new` 返回完整 23 个模型变体，而 `session/set_model` 后的 `config_option_update` 仅携带 8 个基础模型族，因此通过 `models_source == "available_models"` 防止 `config_option_update` 覆盖完整列表。同时按启动命令将模型列表持久化缓存至 `stdpath("cache")/inkstone_ai_models.json`（目录权限 `0755`）：首次按 `M` 有缓存则瞬开并后台刷新、无缓存则立即以 `loading = true` 打开（可随时 `<Esc>` 取消），进入交互式对话面板时在后台静默预热 `acp.ensure_ready()`。`ai.lua` 仅在指定了模型时通过 `session/set_model`（不支持 `-32601` 时回退 `session/set_config_option`）切到 `vim.g.inkstone_ai_model`（未匹配时保留后端默认模型）。`:AI model [query]` / `<leader>am` 与聊天面板的模型选择器均保留后端顺序，以 `*` 标记当前模型，不按名称推断性能分档。
- **工作状态动画**：`acp.lua` 通过 `M.is_busy()` / `M.on_busy_change()` 广播活跃状态；`ai.lua` 仅在工作期间启动 `120ms` 定时器驱动状态栏 Spinner（Braille 动画，非 TrueColor Windows 终端回退 ASCII `|/-\`），空闲立即停止零开销。
- **长输出光标提示**：`CursorMoved`（60ms 防抖）、`BufEnter`/`WinEnter` 与自动分析完成后检测当前行 AI 诊断是否会被截断（不设 `avail` 下限）、超 50 列、含换行、同行多诊断或含修复建议，通过 `nvim_echo(..., false, {})` 按终端宽度自适应截断后提示 `<Space>d` / `<Space>af` / `<Space>al`（不污染 `:messages`），进入插入/命令行模式自动清除。
- **四窗格 AI 建议弹窗（`<leader>al`）**：
  - 默认以 Normal 模式打开，方便直接处理建议；按 `/` 进入 Insert 模式进行完整 Bash/Readline 检索（多词空格 AND 匹配 + 单关键词 `matchfuzzypos` 模糊回退），`<Esc>` 返回 Normal 操作态。
  - 上下文感知快捷键：有可执行 diff 且未应用时显示并响应 `Y`（直接同意应用）与 `y`（二次确认后应用）；已应用且保留原始快照时显示并响应 `U`（直接回退）与 `u`（二次确认后回退，校验目标行未被外部改动后恢复原代码、诊断与 `Diff Preview`）；无 diff 时隐藏并忽略 `Y`/`y`/`U`/`u`。`D`（直接清理删除）与 `d`（二次确认后删除）始终可用。二次确认期间按任意其他键（包括 `<Esc>`/`q`）仅取消确认，绝不退出弹窗或透传到编辑区。同意的建议保持在列表中并标绿（`InkstoneAiAccepted*`、`✓ ... [APPLIED]`），同时清除编辑器对应诊断并更新右侧预览为 `Applied Preview`。
  - 右侧预览使用 `virt_text_pos = "inline"` + `line_hl_group` extmark：有 `suggestion` 时用 `vim.diff(..., { result_type = "indices" })` 渲染上下文 Diff（`DiffDelete`/`DiffAdd`）；无 `suggestion` 时按严重度高亮目标行范围（`InkstoneAiTarget*`）。
- **`:AI status`（`<leader>as`）异步配额与 Token 用量**：优先异步调用自定义 `vim.g.inkstone_ai_usage_cmd`，否则按后端选择 `codex app-server` 或 `agy usage --json`，带 60s 缓存与进度条渲染；面板内按 `R` 强制刷新配额，同时累计显示当前 ACP 会话的 Turn / Token 统计。状态栏在线时渲染 `AI(<model>:<pct>%)`，百分比按 5 档绿到红渐变（`InkstoneAiQuota100/70/50/30/Low`，跳过 `disabled` 桶）；离线时渲染 `AI:offline`（`InkstoneAiOffline`），过滤 Go `I/W` 日志噪声、屏蔽被强杀的过期 `quota_job` 回调、需连续 2 次 30s 超时才判定离线并每 30s 自动探测恢复。**坑点**：`statusline.lua` 须在拼接 `%#<hl>#` 片段前经 `escape_stl` 将字面 `%` 转义为 `%%`，防止如 `46%` 与后续 `%#InkstoneAiQuota50#` 碰撞破坏高亮。
- **Codex 配额**：`codex-acp` 后端独立启动 `codex app-server`，按 `initialize` → `initialized` → `account/rateLimits/read` 查询，收到响应才关闭 stdin，不创建对话。按 limit ID 去重，面板展示各组及本地重置时间，状态栏只取 `codex` 组最低剩余比例。独立查询错误和超时不改变 ACP 健康状态，强刷、重载和退出清理在途任务。
- **坑点：退出时 `agy acp --stdio` 阻塞 `KILL_TIMEOUT_MS`（~2s）**：`session/new` 之后 `agy` 对 `SIGTERM` 清理较慢，普通 `jobstop()` 会让 Neovim 退出期卡满 2s 才升级 `SIGKILL`。因此在 `VimLeavePre` 中调用 `acp.stop({ force = true })`（先 `chanclose(stdin)` 再 `vim.uv.kill(pid, "sigkill")`），并同步停止所有定时器、强杀在途 `quota_job`（实测退出开销 `2050ms -> ~43ms`）。
- **`<C-z>` 挂起 / `fg` 恢复韧性**：`acp.lua` 启动子进程显式 `detach = true` 隔离终端 `SIGTSTP`；`ai.lua` 维护 `has_seen_ui` 与 `is_suspended`，避免 `UILeave`（`#nvim_list_uis() == 0`）丢弃自动分析与完成通知，延迟队列在 `VimResume`/`UIEnter` 立即冲刷（含 `:AiRefactor` Diff 浮窗）；`changedtick` 变化时按内容哈希二次校验避免误丢结果；挂起期间发生 ACP 错误或退出则标记 `retry_on_resume` 在恢复时自动重跑。
- **坑点：`bufnr == 0` 在 Lua 中为 truthy**：`bufnr = bufnr or vim.api.nvim_get_current_buf()` 不会把 `0` 转成当前真实 buffer ID，导致 `:AiAnalyze` / `<leader>aa` 传 `0` 时诊断挂在真实 bufnr 上、而 `buf_state[0]` 与 `buf_state[real]` 错位。所有接收 `bufnr` 的模块入口须显式处理 `not bufnr or bufnr == 0`（已统一修复 `ai.lua`、`statusline.lua`、`lsp.lua`）。
- **双形状兼容**：同时解析 `params.update`（`sessionUpdate` 字段）与 `params.sessionUpdate`（`type` 字段）通知结构。
- **安全边界**：`acp.lua` 按会话记录 `session_cwds`，`fs/read_text_file` 经 `vim.uv.fs_realpath` 规范化路径后严格限制在所属会话根目录下（拒绝越界路径、目录、NUL 字节及未知会话），仍优先返回内存中未保存缓冲区内容；`session/request_permission` 在后台分析/重构模式下自动拒绝写盘/危险工具调用。
- **分层上下文与只读工具策略（P0 / P1）**：
  - **模块化拆分**：上下文构建下沉至 `ai_context.lua`，持久多轮对话下沉至 `ai_chat.lua`，分析结果与处理状态持久化下沉至 `ai_store.lua`，`ai.lua` 聚焦编排、L1/L2 审查与多文件四窗格建议弹窗。
  - **L1 vs L2**：L1 实时自动分析（`<leader>aa`）保持单轮无工具调用（仅附加文件头导入与新会话紧凑规则）；L2 深度审查（`:AI review` / `<leader>aA`）与 Diff 审查（`:AI diff` / `<leader>aD`）使用独立 `review_session` 并开启 `acp.set_session_policy(sid, { allow_read_tools = true })`。
  - **严格权限边界**：`acp.lua` 仅在会话显式允许只读探索 **且** `toolCall.kind` 为 `"read"`/`"search"` 时放行；缺失 `toolCall` 或任何 `edit`/`write`/`delete`/`execute` 请求一律拒绝，`fs/read_text_file` 基于 `session_cwds` 与 `vim.uv.fs_realpath` 严格限制在会话根目录内，优先返回内存中未保存缓冲区并对无 `limit` 的超大文件截断至 2000 行。
  - **语义块与关联上下文**：未选中范围时，`<leader>ar` / `<leader>ac` 经 `ai_context.semantic_range()` 按 **Treesitter → LSP `documentSymbol` → `±30` 行** 展开至完整函数/类型，并补充顶部 `import`/`#include` 声明与有界异步 LSP 定义/引用/工作区诊断（600ms 超时兜底）。
  - **Repo Map 与规则发现**：按 `root` 缓存 60s（优先 `git ls-files`，回退纯 Lua `vim.fs.dir` + 常见清单文件片段），并按优先级自动发现 `.inkstone-ai.md` / `AGENTS.md` / `CLAUDE.md` / `.cursorrules` / `DESIGN.md`（最多 2 个文件、受预算上限裁剪）。
  - **`@` 引用与会话级 Context Tray（Chat 内 `C`）**：支持 `@file:<path>`、`@<rel-path>`、`@buffers`、`@diff`、`@staged`、`@refs`、`@diagnostics`、`@tree`、`@org`（忽略 `foo@bar.com` 等邮箱形式）；`build_bundle()` 按 **规则 25% → Org 15% → 显式引用/Tray 45% → LSP 20% → 文件头 10% → Repo Map 15%** 优先级受 `vim.g.inkstone_ai_context_budget` 约束裁剪。已移除全局 `:AI context`，改为各 Chat 会话独立持久化/分叉 `context_tray`。
  - **Org 计划与偏好上下文注入（`ai_context.org_context()`）**：L1 自动按会话哈希去重注入（首轮注入、内容变更自动重注，并过滤 `DONE`/`CANCEL`）；L2 审查、Diff 审查、重构与 Chat 自动携带并支持 `category: "design"` 前瞻性建议。数据源涵盖当前计时任务、仓库 `TODO.md`/`NOTES.md`，以及 `org_dir` 中标记 `:INKSTONE-AI:`（含 `journal/`）的全局偏好与标记 `:<repo>:`（排除 `journal/`）的工程设计笔记；始终跳过 `archive/` 与 `reports/`。`:AI status` 与 Chat 底部栏实时展示 `Org(...)` 命中摘要。
- **持久多会话对话面板（`ai_chat.lua` / `:AI chat` / `<leader>ac`）**：
  - 双窗格浮窗（上：Markdown 历史区，下：统一 `ui.attach_readline` + `ui.lock_float_keys("strict")` 输入框），默认以 **Normal** 模式打开（`i`/`a`/`/` 进入输入）；`<C-x>` 先以 `skip_stopinsert = true` 关闭对话，再经 `vim.schedule` 打开支持多选的 `picker.files({ multi = true, start_insert = true })`（`<Tab>`/`<S-Tab>` 勾选并移动、Normal `<Space>` 勾选、`<CR>` 批量插入去重后的 `@file`），确保文件检索框可靠进入 Insert 模式。
  - **多会话管理与独立模型（面板内 `S`）**：每个会话独立维护 `history`、`draft`（未发送草稿）、`acp_sid`、`acp_attached`、`model_id`/`model_custom`、`rules_injected`、`injected_special` 与 `injected_files`；`M` 切模型通过 `session_only = true` 仅作用于当前会话（不污染全局 `:AI model` 与其他会话），选完或按 `<Esc>` 后始终回到对话面板并保留草稿；`N` 新建会话保留全部旧会话及各自草稿与模型，`f` 分叉会话（优先 `session/fork`），`L` 从 `session/list` 导入远端会话（`session/load` 回放历史），`d`/`D` 经统一 `ui.confirm` 确认删除（在线会话同步 `session/close`）；`q`/`<Esc>` 隐藏保留全部会话。管理面板按 `strdisplaywidth` 动态对齐各列，超 30 字符标题以纯 ASCII `...` 截断，弹窗宽度随最长行自适应（`68..132`），顶部使用 `token使用量:` 图例；隐藏态运行与未读回复通过状态栏 `InkstoneDevBusy`/`InkstoneChatBusy`/`InkstoneAnalyseBusy`/`InkstoneFeedbackBusy`/`InkstoneOrgSyncBusy`/`InkstoneKaijuSyncBusy` 六通道错相动画与 `InkstoneAiNotify`/`InkstoneAiNotifyDim` 闪烁角标提示；已移除笼统的 `ACP:working`/`ACP:starting` 兜底（所有业务层 AI 含代码分析/审查/重构与 Org AI 周报/拆解统一归入 `Analyse`，遥测自诊统一归入 `Feedback` 并跨 `:InkstoneReload` 保活，轻量控制 RPC 不产生噪音）。
  - **混合持久化与跨重启续聊**：按项目 `cwd` 将会话快照保存至 `stdpath("state")/inkstone_ai_chats/<sha256_16>.json`（目录权限 `0755`，每项目上限 30 个会话、每会话 100 条历史），重开 Neovim 后 0ms 恢复历史、草稿、模型与上下文列表；继续发消息时按 **`session/resume` → `session/load` → `session/new`（附最近 6 条本地对话摘要）** 三级策略自动接续服务端上下文，退出时 `VimLeavePre` 调用 `ai_chat.flush()` 落盘。
  - **已注入文件列表（面板内 `F`）**：集中展示当前会话注入过的活动代码片段与 `@file` 文件（含范围、来源、轮次、预估 token），支持 `<CR>` 居中跳转、`q`/`<Esc>` 返回对话且保留草稿。
  - **底部特殊上下文栏**：`input_win` 通过 Neovim `footer` 实时展示当前会话已注入（及 Tray 中待注入）的**非 file 特殊上下文**（`Rules(...)` / `RepoMap` / `LSP` / `Imports` / `OpenBuffers` / `@diff` / `@buffers` / `@tree` 等），对话消息头仅保留代码/文件标签避免重复。
  - 历史区按 `<CR>` / `gf` 解析 `path:line`（含 Windows 盘符路径）或 `L<line>` 直接居中跳转。
  - Context Tray（仅面板内 `C` 入口）为**固定高度直接勾选清单**（支持 `buffers`/`diff`/`staged`/`refs`/`diagnostics`/`tree`/`org` 7 项，不含 `@file`，`<Space>`/`<CR>`/`x` 或快捷键直接勾选/取消，`A` 全选，`C` 清空，按会话独立隔离并随会话落盘/分叉）。
- **多文件四窗格建议弹窗（`<leader>al`）**：
  - 兼容 L1 单文件 `buf_state` 与 L2 工作区 `review_findings`（按 `S` 在 `Buffer` / `Workspace` 范围间切换）；跨文件场景显示相对 `file:line`，搜索覆盖文件名，右侧预览按目标文件自身内容与 `filetype` 动态高亮。
  - `Y`/`y`（应用）、`U`/`u`（回退）、`D`/`d`（删除）通过 `bufadd` + `bufload` 在后台缓冲区就地修改并同步偏移同文件后续行号，全程保持弹窗焦点不丢失；状态栏在存在其他文件待处理建议时显示 `AI(model):本地/总数`。
- **分析结果与建议状态持久化（`ai_store.lua`）**：
  - 按项目 `root` 将快照落盘至 `stdpath("state")/inkstone_ai_findings/<sha256_16>.json`（目录权限 `0755`，上限 `MAX_FILES = 80`、`MAX_DISMISSED = 200`）。
  - 持久化三类状态：① 单文件 L1 分析结果（`suggestions` + `lines_hash`）及 `Y`/`y` 应用快照（`accepted` / `orig_lines` / `applied_lines`），支持跨重启 0ms 恢复并保留 `U`/`u` 回退能力；② 工作区 L2 审查进度（`:AI review` / `:AI diff` 的 `review_findings`）；③ `D`/`d` 忽略指纹（`rel + category + title + snippet_hash`），同一代码未实质改动前自动屏蔽重复建议，目标行代码改动后指纹自动失效。
  - 打开或切入文件时自动校验哈希：整文件未改则直接恢复 `suggestions` 与 `last_hash`（跳过重复自动分析）；文件已改则仅保留 `snippet_hash`（未应用）或 `applied_lines`（已应用）仍匹配的行。手动 `<leader>aa` / `<leader>aA` / `<leader>aD` 始终强制重跑并刷新快照；`:AI clear`（`<leader>ax`）清当前文件建议但保留忽略指纹，`:AI! clear` 同时清空所有建议与忽略指纹。`:AI status`（`<leader>as`）显示当前工作区 `Dismissed` 指纹计数。
- **分析防抖与去重**：`TextChanged`/`InsertLeave` 默认 3s 防抖，保存时无在途请求且未退避则立即触发，基于 `sha256` 哈希去重、合并同 buffer 待分析版本、写入诊断前校验 `changedtick`。
- **ACP 队列与容错解析（`acp.lua` / `ai.lua`）**：`acp.lua` 为每个 session 维护 turn token、`cancelling_sessions` 与 `pending_prompts` 队列（消除 cancel/prompt 竞态与旧回调误清状态）；`M.request()` 为 RPC 强制施加超时（控制请求 `30s`、`session/prompt` `180s`，错误码 `-32001`），`initialize` 失败时主动回收卡死进程；**坑点**：`M.stop()` / `fail_all_pending()` 必须先快照并清空 `pending`、`ready_queue`、`pending_prompts`、`cancelling_sessions` 与 `active_turns`，再逐一触发失败回调，避免回调在停止过程中把排队 prompt 重新派发到已停止的进程上。`ai.lua` 自动分析使用 `replace_queued = true` 并收紧至默认 600 行窗口以压低尾延迟，`ai_chat.lua` 使用 FIFO 排队与 `turn_seq`/`in_flight_turns` 确保连发均获回复。`M._parse_findings()` 在 JSON 字符串内转义裸 `\n`/`\r`/`\t`、清洗尾逗号、兼容单行代码围栏与 `issues`/`results` 包装键，并按 fenced → 原文 → 最后一个合法 `[...]` 数组 → 单个 `{...}` 对象顺序解析；回调检查 `res.stopReason == "cancelled"` 并附脱敏解析失败元数据（含 `obj=`）。
- **AI Chat 左右气泡视图（`ai_chat.lua` / `colors/inkstone.lua`）**：提问右对齐（`InkstoneChatUserBg`/`Header`）、回答左对齐（`InkstoneChatAssistantBg`/`Header`），中文安全按窗口比例限制最大宽度换行并保护 fenced code block 可读性与复制；`M.send()`/`M.cancel()` 补齐 `telemetry.record_ai_call("chat"/"cancel", ...)`。
- **会话隔离与轮次上限**：分析会话、深度审查、重构与问答会话相互分离；分析会话每 8 轮自动轮换（可经 `vim.g.inkstone_ai_max_turns` 调整，轮换时自动重注 `project_rules` 与 `org_context`），并启用 `skip_mcp = true` 跳过 Kaiju MCP 探测与握手；重构会话（`refactor_session`）每 6 轮轮换、`skip_mcp = true`、与 `build_bundle`（预算 `16K`、`lsp_timeout_ms = 350`、默认不注入 `org`、按 session 去重规则）并行建连，超过 25 行时采用行号区间 JSON patch 协议（失败自动回退代码块）并记录 `record_ai_call("refactor", ...)` 遥测与生成进度。`acp.lua` 对 `session/prompt` 使用流式活跃重置的无响应超时（收到 chunk/thought/tool_call/usage 更新即顺延），超时后自动发送 `session/cancel` 并轮换对应会话槽位，不再将其误判为全局 `AI:offline`（控制类 RPC 超时与真实网络/鉴权故障仍会触发 `AI:offline`）。
- LSP 局部键按缓冲区内客户端能力并集注册，整文件与选区格式化分开判断。挂载、退出和热重载时同步，仅删除回调仍归本模块的映射。诊断跳转沿用原生 `[d` / `]d` 保留次数前缀。
- **居中跳转**：`gd`/`gD`/`grt`/`gri`/`grr` 经 `smart_list_handler` 跳过同文件 `:edit`、写入 jumplist `m'` 并居中 `zz`；`<C-o>`/`<C-i>`/`<C-t>` 同样自动居中。

### 6.6 体验遥测与自我改进闭环（`telemetry.lua`）

- **L1 自动调度**：每个缓冲区只保留最近编辑时间，在途请求结束后按剩余等待时间提交最新版本。编辑导致过期后防抖倍数为 2、4（封顶），成功后复原。记录 `stale_reason`、`stale_streak`、`debounce_ms` 与 `edit_to_result_ms`，手动请求不等防抖。
- **L1 分轮统计**：`stats.ai.l1_turn_latency` 保留最近 30 次已派发请求的会话摘要、轮次、结果和耗时。会话 ID 只写入 SHA-256 前 16 位十六进制摘要。队列中被替换的请求不占轮次。默认仍为 8 轮。
- `ms` 包含上下文准备和建连，`queue_ms` 只计 ACP 内部排队。派发至最终响应为 `request_ms`，以首条消息、思考或工具调用分成 `first_response_ms` 和 `generation_ms`。未收到这类事件时省略两段耗时。
- 用量按会话当前请求合并流式快照，最终响应逐字段优先，窗口容量与已用量不能代替本轮输入。缺失字段省略，真实零值保留，旧样本无法判明的零值按未知处理。评估轮换策略需完整周期和有效缓存数据。

- **静默本地采集与隐私边界**：数据存放于 `stdpath("state")/inkstone_telemetry/`（`events.jsonl` 上限 400 条 + `state.json`，新建目录权限 `0755`）。自动捕获模块加载/setup 异常、`vim.notify`（`ERROR` 计入 `module_errors` / `new_errors_since`，`WARN` 分流为 `notify_warn` friction，带防重入守卫）、运行期 `:messages` 与 `v:errmsg` 增量轮询（支持多行 `stack traceback:` 聚合、`inkstone/` 帧路径与 `[Org]`/`[Org Sync]` 等模块前缀识别，按签名去重并在第 5/20/100/500 次重复时升级记录）、ACP 异常退出（排除主动 `M.stop`）、LSP 异常退出、孤儿补全文档浮窗、未匹配 `<Space>` 快捷键、启动耗时、AI 耗时/取消/解析失败及建议采纳/回退/忽略反馈（按 `category`/`filetype` 聚合）。诊断保留原始路径、错误文本、调用栈、来源与建议标题，错误文本最多 4096 字节，补充栈最多 2048 字节。按消息、来源和栈区分故障，AI 自诊最多取 30 组近期事件，事件样本合计不超过 32 KiB。不会主动附加整个源文件或对话，但诊断文本可能含敏感片段。
- **异常传播**：5 秒内将命令面板、`:messages`、`v:errmsg` 对同一根消息的转述记入原事件的 `meta.propagation`，保留包装消息和栈。仅原事件增加模块错误和自动分析计数。
- **建议反馈**：应用、回退、忽略用同一建议 ID 关联，ID 和应用时间随建议持久化。回退记录耗时及方式（面板、撤销、原文恢复），仅反映操作，不推断回退动机。
- **随手体验笔记**：`:InkstoneNote [text]` 一键记录使用痛点，自动附带当前 `filetype`、ACP 模型、挂载 LSP 与最近 3 条事件上下文。
- **阈值驱动的空闲后台自我诊断**：当 `errors >= 3`、`frictions >= 8`、`notes >= 2` 或 `sessions >= 5`（有活动）且超过冷却时间（默认 30 分钟）时，在 Normal 模式、无 PUM 且 ACP 空闲时防抖触发一次只读 AI 分析（`cwd` 指向 `nvim/`，启用 `allow_read_tools = true` 并拒绝任何编辑/写盘权限），对照 `DESIGN.md`、`runtime_config`（含 `l1_max_turns` 与 `chat_session_token_limit`）与 Inkstone 源码定位根因并输出结构化 Bug/改进建议（含 L1 轮次上限与 Chat 上下文窗口调优评估）。
- **自动沉淀与待确认闭环（`FEEDBACK.md` 唯一真相源）**：所有 Bug、改进建议与随手笔记均以 `<inkstone_root>/FEEDBACK.md` 为唯一真相源（`state.json` 仅保存本地统计指标与冷却元数据）。已移除硬上限 `100`/`120` 静默裁剪：`roll_archived_entries()` 仅在已解决/归档条目（`done`/`dismissed`/`archived`）超过 `ARCHIVE_ROLL_LIMIT`（默认 `500`，可通过 `vim.g.inkstone_feedback_archive_roll_limit` 调整）时，将最旧归档按 ID 去重滚动追加至仓库内 `FEEDBACK_ARCHIVE.md`（与 `FEEDBACK.md` 同目录，绝不驱逐 `open`/`review`）；`state.json`、`events.jsonl`、`FEEDBACK.md` 与 `FEEDBACK_ARCHIVE.md` 均采用 `tmp + vim.uv.fs_rename` 原子落盘。支持三态：`open`（`[ ]`）、`review`（`[?]` 待确认验收，附 `- **处理说明**：...`）、`done`（`[x]`）；已移除 `wontfix`（`[-]`），无需保留的问题直接按 `D` 删除，已归档条目按 `x` 直接重开/退回。AI 完成修复后置为 `[?]` 并附说明，用户确认后经 `x`/`<CR>` 归档为 `[x]`；按 `kind + module + title` 去重合并，手写无 `#id` 列表项或直接勾选后，打开面板、保存文件、`FocusGained`、`R` 及 `uv.fs_event` 文件监听均会实时同步。
- **交互面板与命令（无全局快捷键）**：`:InkstoneFeedback [analyze|clear]`（默认视图隐藏已归档，按 `a`/`<Tab>` 切换；`A` 分析期间原地更新 extmark spinner，`<C-d>` 经 `ui.confirm` 二次确认后在后台启动 `InkstoneDev`（无分屏弹窗，状态栏 `Dev` 动画指示）统一分析解决全部待处理遗留问题，`<C-n>` 记笔记以释放小写 `n` 供 `/` 搜索跳转，`E` 编辑原始记录或在含 `followup` 的 `open` 条目上置顶固定参考浮窗编辑补充意见，`x`/`<CR>` 切状态/确认归档，`f` 仅限 `[?]` 待确认条目置顶固定可滚动参考浮窗（完整多轮 `history` 时间线，`<M-j>/<M-k>` 滚动）并提出修改意见退回 `open`，`K` 详情或长行自动预览（不再复用 `inkstone_scrollbar`），`D` 走统一 `ui.confirm` 默认取消，`R` 强制同步，`q` 关闭；不占用 `g`/`G`）。归档视图（`<Tab>`）将已归档的 `insight` 与 `note` 合并后统一按归档时间（`updated_at`）倒序排列，确保刚归档的笔记始终位于顶部；导出 `FEEDBACK.md` 的排序与结构维持不变。`_is_benign_vim_errmsg()` 同步过滤 `man.lua: no manual entry for ...` 与标签栈边界错误（`E73`/`E426`/`E433`/`E555`/`E556`）；指标汇总统一使用纯 ASCII ` (xN)`（避免 `EAW=A` `×` 挤压）；`FEEDBACK.md` 通过常驻 `uv.fs_event` 实时监听，存在待处理 Bug/改进时在状态栏以 `! Bug:N 改进:M`（`InkstoneFeedbackOpenNotify`/`InkstoneFeedbackOpenNotifyDim`）闪烁提醒，存在 `[?]` 待确认项时以 `? 待确认:N`（`InkstoneFeedbackReviewNotify`/`InkstoneFeedbackReviewNotifyDim`）闪烁提醒直至全部确认。
- **浮窗分层配色、命令面板与 AI 会话增强**：`colors/inkstone.lua` 定义 `InkstoneFloatLayer2/3`（含边框/标题）供多层叠加浮窗按 `ui.float_depth()` 自动区分层级，并新增 `InkstoneTokenLow/Med/High/Crit` 及无背景 `InkstoneTokenCritFg`；`<leader>:`（需 CSI-u / tmux `extended-keys` 时支持 `<C-S-p>`）打开仅收录 Inkstone 自有命令的 Command Palette；`picker.open()` 统一按 `50 + layer * 10` 设置 `zindex`，`picker.select()` 在 `<= 12` 项时改用无输入区的单窗 Normal 菜单；`keymaps.lua` 为 `<Space>ng`、`<Space>nu`、`<Space>？` 等未匹配组合与全角标点提供引导提示。
- **原生普通光标**：已按体验反馈移除 `cursor.lua` 呼吸闪烁、easing 动画与残影浮窗特效，热重载时自动清理残留定时器并发送 `\x1b]112\x07` 恢复原生光标。
- **面板按键纪律**：任何支持光标自由移动的交互面板禁止占用裸 `g` / `G`，确保 `gg` / `G` 等高频跳转正常可用。
- **跨平台 Kaiju 重编译与 Dev 后台提交**：`.agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.go` 为纯 Go 标准库跨平台脚本（Linux/macOS/Windows，`go.mod` `replace` 使用 `strconv.Quote` 兼容空格与盘符，Windows 支持 `.exe` 运行中重命名替换）。`agent_term.lua` 在冷启动 `agy` 发送提示时直接通过 `-c -i <prompt>`（`--prompt-interactive`）传入，避免 TUI 启动竞态丢消息；热重载时归一 `ready_for_input`/`tui_mode` 防止旧会话卡死 `pending_sends`；已在运行的 TUI 会话将换行折叠为空格并延迟 `250ms` 补发 `\r`。

### 6.8 内嵌 `agy` 开发抽屉与热重载（`agent_term.lua` / `:InkstoneReload`）

- **纯命令入口**：`:Inkstone*` 系列属于非常规/元工具命令，统一不绑定全局 `<leader>` 快捷键，保留 `<leader>at` 专用于 AI 自动分析开关。
- **保活右侧抽屉**：`agent_term.lua` 通过 `_G._inkstone_agent_term_state` 跨热重载保存 PTY。统一用 `:InkstoneDev[!] [new|send|<UUID>]`，`new` 新建，`!` 强制重启，`send` 支持选区/行号。抽屉内 `<C-h>` 回代码窗，`<M-q>` / Normal `q` 仅隐藏，`VimLeavePre` 用进程组 `SIGKILL` 快速退出。
- **Dev 视口**：直接按目标宽度挂载 PTY，避免中间宽度使输入区重排。终端窗口局部关闭折叠、换行和滚动边距。`effective_bottom()` 在末尾出现 `>= 2` 行连续空白（如 `/btw` 清除覆层后）时取最后非空行，`snap_to_bottom()` 将 `target_lnum` 钳制在 `[max_top, bottom]`，`TermEnter` 遇尾部空白时通过纯高度分屏抖动（`compact_trailing_blanks()`，不改列宽）裁掉 `libvterm` 残留空行以保持 `t`-mode 输入栏贴底；`moved_up()` 与 `CursorMoved`/`WinScrolled`/`on_lines`/`TermEnter`/`WinResized`/`VimResized` 均围绕 `max_top` 钳制。原生 `G` 或重新输入恢复跟随。若显式切换为 `codex`，交互命令附加 `--no-alt-screen` 保留回滚历史。
- **AI 配额耗尽倒计时与建议列表对齐**：`ai_quota` 解析 `reset_at` 时间戳并在活跃模型配额为 `0%` 时由状态栏显示 `0%(<countdown>)`（纯内存定时器按 `30s`/`1s` 刷新，到期自动节流重拉）。`<leader>al` 多文件列表两遍计算列宽，优先保留文件名省略前缀并在 `[category]` 括号**外**填充空格对齐。
- **Kaiju 关闭未保存检测**：`nvim/kaiju/plugin.go` 仅统计 `buflisted && bufmodified && buftype == ""` 的真实文件缓冲区并上报文件名（忽略终端、scratch 与帮助浮窗），`UnsavedChanges()` 精确显示未保存文件名并在保存后提示仍未保存的匿名缓冲区。
- **`<leader>al` 诊断恢复与跨缓冲区发现**：打开前先从 `InkstoneAi` 命名空间恢复实时诊断（覆盖热重载/未落盘场景），并按缓冲区根目录判断 `review_findings` 归属；当前缓冲区有建议时优先展示当前缓冲区，当前缓冲区为空时自动回退至同工作区其他已加载缓冲区、已持久化文件（`ai_store.get_all_file_records`）及其他已打开缓冲区的建议（跨工作区仅作兜底展示，不会阻止当前缓冲区弹出）。
- **跨重启续聊**：默认 `agy` 使用 `-c` 续聊最近会话、`new` 启动新会话、`-r <UUID>` 恢复指定会话。若通过 `vim.g.inkstone_dev_cmd` 显式切为 `codex`，冷启动与 `!` 通过 `ai_app_server.lua` 异步分页查询 `thread/list`，按更新时间降序选择当前账号、Dev 工作目录下 `originator=codex-tui` 的未归档主会话并用 `codex resume <UUID>` 恢复，无匹配才新建、查询失败保留原 PTY。后台启动用 `nvim_buf_call` 绑定终端缓冲区。
- **自动重载与热更新**：`options.lua` 启用 `autoread`，`autocmds.lua` 在 `FocusGained`/`BufEnter`/`TermLeave`/`CursorHold` 执行 `checktime`；`:InkstoneReload [mod]` 安全重载核心 UI/工具模块与主题并保持 `agy` 抽屉存活。
- **跨机器开发上下文**：仓库根目录维护 `AGENTS.md`（AI 入口指令与硬性约束），`nvim/tests/` 收纳 7 套隔离 `XDG_*` 回归测试（`./nvim/tests/run.sh`），换机 `git pull` 即可完整接续 Inkstone 开发上下文。

#### 文件写入与异步操作边界

- `core/file.lua` 在同目录用 `fs_mkstemp` 写完再替换，拒绝符号链接目标，保留已有普通文件的 POSIX 权限位。未加载笔记保留 CRLF 和末行换行习惯。已加载且原本干净的笔记写回磁盘，已修改的缓冲区保留给用户保存。
- 对话、分析和计时 JSON 写入用独占 `.lock` 和文件版本检查。版本过期、原件不可读或解析失败时拒绝覆盖。可再生成的模型缓存允许替换。异常退出遗留锁需确认没有写入者后手动清理。
- **计时持久化**：改动任务前先核对快照版本，写入时在独占锁内复查。干净重载只读。失败时保留脏状态及原版本写入器，重试不会重复记账。退出仍失败时尝试写独立的 `clock.pending.*.json`，不自动合并。
- ACP 读取要求有效 sessionId，路径按对应根目录解析并核验真实路径，限制 2000 行和 2 MiB。只读工具自动授权要求所有 locations 均可核验，仅选 allow_once。工作区建议在解析、恢复和应用时校验项目范围。
- AI 上下文按完整 UTF-8 字符截取字节预算。项目规则和活动计时按目录边界筛选。LSP 请求按源窗口及客户端编码生成位置，逐客户端、逐方法统计完成次数。
- Git 单块操作核验索引、文件身份和 changedtick，保留索引行尾，状态路径按 NUL 分隔。Org 同步共享在途状态，分支或冲突查询失败即中止，单条 Git 命令超时 30 秒。
- 输入面板的被动辅助窗禁用鼠标聚焦，滚轮由主窗转发。反馈导出失败保留原文件，关联验收笔记保留 `[?]` 标记，面板按主问题计数。

### 6.7 Org-flavored Markdown 工作流与 Git 同步（`org.lua` / `org_parser.lua` / `org_sync.lua`）

- **格式与双范围聚合**：100% 兼容标准 Markdown，支持标题任务（`TODO`/`DOING`/`WAIT`/`DONE`/`CANCEL`）、复选框（`[ ]`/`[/]`/`[x]`/`[-]`）、优先级（`[#A/#B/#C]`）、标签（`:tag:`）、日期（`@due`/`@sched`/`@done`）与进度计数（`[x/y]`、`[p%]`），自动忽略 fenced code block。默认同时聚合全局 `vim.g.inkstone_org_dir`（`~/notes`）与当前工程根目录的 `TODO.md` / `NOTES.md`。
- **大纲、表格、模板与双链**：`markdown` buffer 下 Normal `<Tab>` 仅在表格行内自动格式化并切换单元格（仅 Insert 模式末列自动加列），非表格行执行 `<C-i>zz` 以保留前进跳转；折叠统一使用 `za`/`zA`/`<Right>`（`<Right>` 从行末展开并定位首行 col 0，`<Left>` 保持折叠，`BufWinEnter` 自动补绑 `foldexpr`），`<S-Tab>` 循环全局层级；`o`/`O`/Insert `<CR>` 在任务标题下生成 `- [ ] `、在表头下跳过分隔行插入数据区；`<M-h/l/j/k>` 子树升降级与兄弟移动；`<leader>nd`/`ns` 实时校验日期合法性；Insert `:prefix` 与 Agenda `/` 均支持 `<Tab>` 补全标签库；`<leader>no` 为全局按键，编辑器与 Agenda 均渲染 `⏱ 计时中` 徽章；`clock_out()` 选择框前置支持取消续计；`outline.lua` 无 LSP 时展示标题树；`gd` 居中跳 `[[双链]]` 或 `file:line`；`<leader>fn` 支持 `:tag` 筛选及带二次确认的 `<C-a>` 归档 / `<C-d>` 删除笔记。
- **三层上下文提示与状态语义**：① 行尾 `virt_text` 为复选框标出 `进行中` / `已取消` / `已完成`；② `vim.g.inkstone_org_cursor_hint`（默认 `true`）在 Normal 模式下按光标行类型（复选框/标题/表格/链接）动态提示可用按键与当前状态（`InkstoneOrgHint*` 仅前景色加粗、无背景块）；③ `<leader>n?`（兼容 `<leader>n？`）打开 Org 专属速查卡片（准确区分全局与 buffer-local）。
- **Agenda、Capture、归档与计时**：`org.lua` 的 `write_file_lines()` 采用 `tmp + vim.uv.fs_rename` 原子写入并返回 `ok, err`；`archive_block_from_file()`、`M.archive_subtree()`、`M.unarchive_last()` 及 Agenda `a`/`u` 均校验写入结果并在失败时回滚，防止源任务丢失或双文件重复。`:Org agenda`（`<leader>na`）按 `Overdue` / `Active` / `Today` / `Upcoming` / `Backlog` 多色聚合（`DOING` 且仅 `@sched` 过期归入 `Active`）；支持 `<Tab>` 切已归档、`u` 撤销编辑/恢复归档、`I`/`O` 计时（`I` 自动切 `DOING`，`<60s` 退出自动回退，否则累计 `@clock(...)` 并询问 `DONE`）、`K`/长行自动 Layer 2 详情浮窗、`X` 清筛选、原地 `t`/`p`/`d`/`a`、范围 `f` 与关键词/`:tag` 过滤 `/`；`<leader>nU`/`ni` 为 markdown buffer-local；`:Org capture`（`<leader>nc`）纯插入模式（Insert `<Esc>` 直关），自动附带 `file:line`；计时持久化于 `stdpath("state")/inkstone_org/clock.json`（目录权限 `0755`）。
- **AI 联动**：`:Org report [daily|weekly]` 汇总 `DONE`/`DOING` 任务、计时与 `git log` 生成周报/日报（自动中文对齐表格，可存至 `reports/`）；`<leader>nB` 经 `vim.diff` 预览确认后将 `- [ ]` 子任务插入当前标题并自动刷新 `[x/y]` 计数。
- **异步 Git 双向同步**：`org_sync.lua` 仅使用原生 `vim.system` + `git` 执行 `add → commit → pull --rebase --autostash → push`，在 `git add -A` 前通过 `check_unresolved_conflicts()` 检查未解决冲突（`rebase-merge`/`rebase-apply`/`MERGE_HEAD`/`CHERRY_PICK_HEAD` 与 `git ls-files -u`），校验 `init_repo()` 的 `add`/`commit` 返回码，并用 `is_nothing_to_commit()` 区分无变更与真实提交失败（hook/配置错误等），自动检测冲突文件并在状态栏提示 `ORG:sync` / `ORG:conflict` / `ORG:err`；统一入口为 `:Org sync [init [remote]|status]`。

---

## 7. 持续改进与回归验证指南

### 仓库开发流程

Feedback 单项与批量派发共用仓库相对路径 `.agents/skills/inkstone-dev/SKILL.md`，以类型、编号和最新开放追问定位任务。Dev 按需读取流程，写回前复核 FEEDBACK.md。技能由开发代理读取，Neovim 不加载或执行这些文件。后台 ACP 自诊断仍只读。

### 常见扩展方式

- **新增自研模块**：在 `nvim/lua/inkstone/plugins/` 新建 `<name>.lua` 暴露 `M.setup(opts)`，并加入 `nvim/lua/inkstone/init.lua` 的 `plugin_modules`。
- **新增 LSP 语言**：在 `nvim/lua/inkstone/plugins/lsp.lua` 的 `M.servers` 表追加条目；如 Neovim 未自带后缀或语法，补充 `core/filetypes.lua` 与 `syntax/`。
- **切换其他 ACP Agent**：设置 `vim.g.inkstone_acp_cmd = { "<agent>", "acp", "--stdio" }`。

### 推荐回归验证清单（每次重大修改后）

在隔离的 `XDG_{CONFIG,STATE,DATA,CACHE}_HOME` 临时目录下运行无头测试：

1. **命名空间与权限**：无残留 `require("core.*")` / `require("plugins.*")`；`nvim/` 下所有目录权限均为 `0755`。
2. **冷启动检查**：`nvim --headless -c 'qa'` 零报错/零 `v:errmsg`。
3. **核心与跨平台回归**：主题/高亮、15 种后缀 filetype、4 套内嵌 syntax、`picker`/`explorer`/`outline`/`git`/`session`（含目录 `0755`）/真实 `clangd` 挂载、Windows 路径与 CRLF 单测。
4. **浮窗与补全回归**：四象限（`NW`/`NE`/`SW`/`SE`）滚动条对齐、无重绘循环、短弹窗 `<C-f>`/`<C-b>` 不穿透、头部提示显示与恢复、`textlock` 下文档浮窗及滚动条同步销毁、实时 `clangd` `<C-n>` + `<CR>`/`<C-e>` 不重弹。
5. **ACP 回归**：真实 `agy acp --stdio` `initialize` 握手 + Mock ACP 端到端链路（双向读未保存内存、权限拒绝、诊断渲染、Diff 预览应用与 `u` 撤销、流式问答、状态栏徽标、进程退出清理）。
6. **安装脚本**：`bash -n nvim/install.sh`、`./nvim/install.sh --dry-run`、临时目录安装/幂等/卸载往返及 `install.ps1` 语法校验。

### Kaiju 编辑器集成

`:Kaiju` 使用 statusline 的 cmd_order 与 cmd_hints，共享命令面板、速查表、状态栏及 Tab 补全的子命令顺序。首项 info 为默认，且禁止对第二个参数继续补全子命令。
`kaiju.lua` 使用异步 CLI 检查当前工程和已附加编辑器的真实根路径，校验失败时 ACP 仍可工作，省略 Kaiju 服务；`prepare_session` 通过 `pcall` 和 `job_id`/`state` 快照隔离故障并防止 `acp.stop()` 后迟到回调创建会话。
状态栏只读最近一次异步 inspect session 的结果（经 `escape_stl` 与 `strdisplaywidth` 处理）。仅对已配置工程定时检查（后台探测默认 4s 超时并自动替换旧探测进程，动作命令 15s 超时），按请求序号丢弃过期响应；`WinEnter` 仅在 `:lcd` 切换工程根时刷新，`teardown()` 终止所有在途进程、关闭结果浮窗并将挂起的 `servers()` 回调安全收敛为 `{}`。
查询结果（`info`/`selection`/`validate`）使用 `ui.float_win` 展示并支持 `r` 刷新，写入确认统一走 `ui.confirm`，构建类命令使用 `return actions.run(...)` 返回任务 ID 并提示工程内未保存缓冲区。
全部错误与结果文本均按明文替换脱敏 `KAIJU_MCP_TOKEN`，日志统一 `[Kaiju]` 前缀；`telemetry.lua` 仅按 `[kaiju]` 标签归因，避免将工程路径 `/kaiju/` 下的 `gopls` 等错误误判为 `kaiju`。

原生 Go 编辑器工作区插件统一收拢于 `nvim/kaiju/`（模块 `github.com/jack-ji/dotfiles/nvim/kaiju`），含 `plugin.go` / `grid.go` / `fonts.go` / `cursor.go` / `desktop.go` / `ime*.go`，与 `nvim/lua/inkstone/plugins/kaiju.lua` 共享 `AGENTS.md`、`nvim/DESIGN.md` 与 `nvim/FEEDBACK.md` 管理。Go 子目录模块发布标签约定为 `nvim/kaiju/vX.Y.Z`；本地 `go.work` 由 `nvim/kaiju/.gitignore` 忽略，`./nvim/tests/run.sh` 在 `go` 与 `go.work` 指向的目录均存在且可读时自动执行 Go 测试，否则跳过。
`install.sh --kaiju` / `install.ps1 -Kaiju` 将非测试 `.go`、`go.mod`、`go.sum` 和启用后的 `plugin.json`（UTF-8 无 BOM）以真实目录同步到 Kaiju 插件目录（因 Kaiju `os.ReadDir()` 跳过符号链接/Junction），仅覆盖内容变化文件以保留未变更 mtime（配合 `StalePlugins()`），写入 `.inkstone-managed` 供 `--uninstall` 校验归属，并自动清理旧的冲突 Git 插件条目。
嵌入工作区通过 `KAIJU_EMBEDDED=1` / `vim.g.inkstone_kaiju_embedded = true` 启用末窗保护（`:q`/`:wq`/`:x`/`:qa`/`:wqa`/`:cq`、`ZZ`/`ZQ`、`<C-w>q/c` 在最后一个编辑窗上只关闭缓冲区与文件、保留窗口）。由于 Kaiju 编辑器退出与插件重编译重启触发 `Host.OnClose` 而非 `Workspace.Shutdown()`，`plugin.go` 在 `Initialize()` 注册 `Host.OnClose` 回调，在关闭前调用 `kaiju.prepare_host_shutdown(root)` 静默保存按工程隔离的 `kaiju-<cwd_hash>.vim` 会话并刷新 `ai_chat`，再 `qa!` 触发全部 `VimLeavePre` 钩子；下次进入工作区时先尝试 `kaiju.restore_embedded_session(root)`，无会话才回退打开 `src/game.go`。鼠标输入在 `handleMouse()` 中对齐独立 Neovim：转发左/中/右键及 `S`/`C`/`A`/`D` 修饰符，按单元格变化发送 `drag` 并在移出网格时补发 clamped `release`，同时消费 `win.Mouse.ScrollX/Y` 与 Kaiju `win.Navigation.Take()` 的触控板/滚轮平移（含亚格累计与反向清零）；`Close()` 与 `Blur()` 调用 `resetMouse()` 释放残留按下状态。嵌入模式下还会每日（`86400s`，状态存于 `stdpath("state")/inkstone_kaiju_sync.json`，失败退避 `3600s`）异步检查本地 Kaiju 源码仓库（`KAIJU_SOURCE_DIR` / `KAIJU_EDITOR` 向上探测 / `~/dev/kaiju`）：仅在已追踪文件干净（`--untracked-files=no`）且无分叉时执行 `git pull --ff-only`，若差异涉及 MCP/Actions 或 Go 插件/工作区/输入接口（忽略 `*_test.go`），通过 `telemetry.upsert_insight()` 在 `FEEDBACK.md` 原位维护一条待适配条目，并配合 `.agents/skills/kaiju-upstream-sync/SKILL.md` 执行适配与验收；也可随时手动运行 `:Kaiju sync`。
