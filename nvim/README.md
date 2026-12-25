# Inkstone Neovim 工具集

**Inkstone** 是一套基于 Neovim 原生 Lua 与 `vim.lsp` 构建的**零二次下载、跨平台**个人开发工具集。
兼容 Neovim 0.13+，支持 Linux / macOS / Windows。

- 所有自研模块统一收拢于 `inkstone` 命名空间（`nvim/lua/inkstone/`）。
- 完整架构决策、技术要点与踩坑记录请参阅 **[DESIGN.md](DESIGN.md)**。
- Org 工作流与写作实验教程请参阅 **[ORG.md](ORG.md)**。

## 核心特性

- **零外部插件管理器**：不依赖 `lazy.nvim` / `coc.nvim` / Node.js，clone 后连接即可离线使用。
- **开箱即用且不挑环境**：不强依赖 `fd` / `rg` / `fzf` / Nerd Font；有 `fd` / `rg` 时自动加速。
- **原生现代 LSP 与补全**：声明式多语言挂载、Inlay Hints、异步原生 PUM 补全、浮窗文档与 Snippet。
- **统一浮窗交互体验**：圆角浮窗、自动右边框滚动条、头部翻页提示与智能防误滚。
- **集成效率面板**：模糊查找（`Picker`）、Git 状态文件树（`Explorer`）、符号大纲（`Outline`）、行内 Diff 与会话管理。
- **标准 ACP AI 助手**（默认 `agy acp --stdio`，后端解耦）：
  - 上下文引擎：语义块扩展、轻量 Repo Map、项目规则自动注入、显式 `@` 引用与 Context Tray。
  - 多层次审查：单文件实时分析（L1）、只读工具深度审查（`:AiReview` / `:AiReviewDiff`）与语义块重构。
  - 多会话持久对话：独立草稿/模型、多选 `@file`、在线恢复与本地快照双保险。
  - 跨文件建议弹窗：支持 Diff 预览、`Y/y` 应用、`U/u` 回退、`D/d` 忽略与范围切换（`S`）。
  - 分析结果持久化：单文件建议、回退快照、L2 审查进度与忽略指纹跨重启保留。
- **自我改进反馈闭环**：
  - 静默采集异常、交互摩擦、AI 采纳/回退率及 `:InkstoneNote` 随手笔记。
  - 严格隐私边界：仅记录脱敏元数据，**不采集业务源码正文或 AI 对话内容**。
  - 达阈值后在空闲时段自动只读分析 Inkstone 源码，并自动更新 `nvim/FEEDBACK.md`。
- **Org-flavored Markdown 工作流**（纯 `.md`，双范围聚合 `~/notes` 与仓库 `TODO.md`）：
  - 任务与进度：`TODO/DOING/WAIT/DONE/CANCEL`、优先级、标签、`@due/@sched` 与 `[x/y]` 自动计数。
  - 写作增强：大纲折叠、子树升降移动、中文安全表格对齐、`[[双链]]` 与反链、原生标题 Outline。
  - 跟进与总结：多色 Agenda 仪表盘、带 `file:line` 溯源 Capture、每日日志、归档、计时与 AI 周报/拆解。
  - 远程同步：异步 Git 私有仓库双向同步（`:OrgSync` / `:OrgSyncInit` / `:OrgSyncStatus`）。
- **Inkstone 主题**：原生 Lua 高亮，自适应 TrueColor 与 256 / 16 / 8 色终端。

## 快速安装

### Linux / macOS

```bash
./nvim/install.sh --dry-run   # 预览安装操作与本机 LSP / agy 检测结果
./nvim/install.sh             # 软链到 ~/.config/nvim（自动备份旧配置）
./nvim/install.sh --uninstall # 仅移除指向本仓库的软链
```

### Windows（PowerShell 5.1 / 7+）

```powershell
.\nvim\install.ps1 -DryRun    # 预览安装操作与本机 LSP / agy 检测结果
.\nvim\install.ps1            # 以 Directory Junction 连接到 %LOCALAPPDATA%\nvim（免管理员）
.\nvim\install.ps1 -Uninstall # 安全移除 Junction（不删除仓库源文件）
```

## 常用键位与命令（Leader：`<Space>`）

随时按 `<leader>?` 查看双列快捷键速查表，表内 `<Tab>` / `c` 切换到命令速查表（列出全部命令与子命令，`(默认)` 标出无参默认行为）。
输入 `:` 命令时底部状态栏实时提示子命令，默认候选项排在首位并标注 `(默认)`。

### AI（ACP）与自我改进

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `<leader>aa`（n/v） | L1 分析当前文件或选区（强制重跑） |
| `<leader>aA` / `:AI review` | 深度代码审查（只读工具跨文件探索） |
| `<leader>aD` / `:AI diff` | 审查当前未提交的 Git Diff |
| `<leader>af` | 预览并应用光标处的 AI 修复 |
| `<leader>al` | 多文件四窗格建议（`Y/y` 应用 · `U/u` 回退 · `D/d` 忽略 · `S` 切换范围 · `/` 检索） |
| `<leader>ar`（n/v） | 语义块或选区重构（Diff 预览后应用） |
| `<leader>ac`（n/v） | 多会话持久对话（`S` 会话 · `N` 新建 · `F` 文件 · `C` Tray · `M` 模型 · `<C-x>` 多选 `@file`） |
| `<leader>am` / `:AI model` | 切换模型（默认 `gemini-pro-orchestrator-neon`） |
| `<leader>at` / `<leader>ax` | 开关自动分析 / 清当前文件诊断（保留忽略指纹；`:AI! clear` 全清） |
| `<leader>as` / `:AI` | 查看 ACP 状态、Token、配额与忽略指纹计数（子命令补全） |
| `:InkstoneFeedback [sub]` | 反馈面板（`analyze`/`clear`；`<C-n>` 笔记 · `a/<Tab>` 归档 · `x` 确认 `[?]` · `f` 退回意见（`<M-j/k>` 滚参考） · `R` 同步） |
| `:InkstoneNote [text]` | 随手记录体验笔记（8 行宽框支持 `<C-n>/<C-p>` 换行，自动同步 `FEEDBACK.md`） |
| `:InkstoneDev [sub\|id]` | 右侧保活 `agy` 抽屉（子命令 `new` / `send` 或会话 ID） |
| `:InkstoneReload [mod]` | 热重载 Inkstone 模块与主题（保留运行中的 `agy` 抽屉） |

### Org 与写作（`:Org`，完整教程见 [ORG.md](ORG.md)）

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `<leader>na` / `:Org agenda` | 多色 Agenda 仪表盘（`I/O` 计时 · `d` 截止 · `s` 计划 · `<C-s>` 同步 · `u` 撤销 · `K` 详情 · `<Tab>` 已归档 · `/` 过滤） |
| `<leader>nc` / `:Org capture` | 快速捕获待办（纯插入模式，自动附带 `file:line`，`<C-t>` 切目标，`<C-p>` 切优先级） |
| `<leader>nj` / `<leader>n?` | 打开今日工作日志 / 打开 Org 专属速查卡片（兼容 `<leader>n？`） |
| `<leader>fn` | 搜索笔记与标题（`:tag` 按标签 · `<C-a>` 归档 · `<C-d>` 删除） |
| `<leader>nS` / `:Org sync status` | 异步 Git 双向同步（状态栏动画与 diff 统计）/ 查看同步状态（初始化用 `:Org sync init [remote]`） |
| `<leader>nw` / `:Org report` | AI 生成周报 / 日报（`daily` / `weekly`，汇总任务、计时与 `git log`） |
| `md`: `za` / `zA` / `<Right>` / `<S-Tab>` | 折叠/展开当前节（展开定位首行） / 循环全局层级 |
| `md`: 表格 `<Tab>` / `<S-Tab>` | 自动格式化并前后切换单元格（末列自动新增列；`:tag` 按 `<Tab>` 补全） |
| `md`: `<M-h/l/j/k>` | 子树升降级 / 同级上下移动（自动保持空行间隔） |
| `md`: `<leader>nt/np/nd/ns/nA/nU` | 切状态 / 优先级 / 截止或计划（实时校验） / 归档 / 撤销归档 |
| `md`: `<leader>ni` · 全局 `<leader>no` | 开始计时（仅 TODO 行） / 停止计时（可选取消继续计时） |
| `md`: `gd` / `<leader>nb` / `<leader>nB` | 跳双链或源码 / 查反链 / AI 拆解子任务 |

### 基础、窗口与面板

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `jk` / `<Esc>` | 退出插入模式 / 清除搜索高亮 |
| `<C-h/j/k/l>` / `<A-方向键>` | 切换分屏 / 调整分屏大小 |
| `<leader>bn` / `bp` / `bd` | 下一个 / 上一个 / 删除 Buffer |
| `<leader>q` / `gcc` / `gc` | 开关 Quickfix / 注释当前行或选区 |
| `<leader>:`（需 CSI-u/tmux `extended-keys`: `<C-S-p>`） | 命令面板（仅收录 Inkstone 自有命令） |
| `<C-p>` / `<leader>ff` | 查找文件（含当前文件目录；支持 `~/`、`/`、`C:/` 绝对路径动态浏览） |
| `<leader>fg` / `fb` / `fr` | 全文搜索 / Buffer / 最近文件 |
| `<leader>fd` / `fs` / `fS` | 诊断 / 当前文件符号 / 工作区符号 |
| `<leader>fc` / `fk` / `fh` / `fp` | 命令 / 键位 / 帮助 / 恢复上次查找 |
| `<leader>e` / `<leader>E` / `<leader>o` | 开关文件树 / 定位文件 / 开关符号大纲 |

### LSP 与补全

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `gd` / `gD` / `gy` / `gi` / `gr` / `K` | 定义 / 声明 / 类型 / 实现 / 引用 / 文档 |
| `<C-o>` / `<C-i>` / `<C-t>` | 跳回 / 前进 / 弹出标签栈（自动居中） |
| `[d` / `]d` · `[g` / `]g` · `<leader>d` | 上/下一个诊断 · 行诊断浮窗 |
| `<leader>rn` / `ca` / `lf` / `lo` / `th` | 重命名 / 代码动作 / 格式化 / 整理导入 / 开关 Inlay Hints |
| `<C-Space>` / `<C-k>` | 触发补全 / 函数签名帮助 |
| `<Tab>` / `<S-Tab>` · `<C-f>` / `<C-b>` | 候选或 Snippet 跳转 · 滚动悬浮预览窗口 |

### Git、会话与语言

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `]h` / `[h` | 跳转下 / 上一个 Git Hunk |
| `<leader>gp` / `gs` / `gr` / `gb` / `gd` | 预览 / 暂存 / 重置 Hunk / Blame / 对比 Index |
| `<leader>gg` / `:Git` | 交互式 Git 状态面板 |
| `<leader>ss` / `sl` / `sr` / `sd` | 会话保存 / 加载 / 恢复 cwd / 删除 |
| Go `<leader>r` / Dart 保存 | 底部终端运行 Go 文件 / LSP 自动格式化 Dart |

## 支持语言

- **主力 LSP**（`PATH` 中存在自动挂载，`:LspInfo` 查看）：
  Go（`gopls`）、Templ（`templ`）、Rust（`rust-analyzer`）、C/C++/ObjC（`clangd`）、
  PHP（`phpactor`）、Zig/Zon（`zls`）、Odin（`ols`）、Dart（`dart`）、Goose（`goose`）。
- **可选扩展 LSP**：
  Lua（`lua-language-server`）、Python（`pyright-langserver`）、JS/TS（`typescript-language-server`）。
- **语法高亮**：内置 `rust` / `zig` / `odin` / `go` / `dart` / `php` / `c` / `cpp` / `lua`，
  并随仓库内嵌 `templ` / `kage` / `glsl` / `hlsl`。

## 常用配置项

在 `nvim/init.lua` 调用 `require("inkstone").setup()` **之前** 设置：

```lua
vim.g.inkstone_transparent = true                    -- 透明背景
vim.g.inkstone_ai_auto = true                        -- 默认开启实时 AI 分析
vim.g.inkstone_ai_debounce_ms = 3000                 -- 编辑停顿防抖毫秒数
vim.g.inkstone_ai_model = "gemini-pro-orchestrator-neon" -- 默认 AI 模型（可随时 <leader>am 切换）
vim.g.inkstone_ai_context_budget = 100000            -- AI 上下文预算（字符数）
vim.g.inkstone_ai_rules_max_chars = 10000            -- 自动注入项目规则上限（字符数）
vim.g.inkstone_ai_org_context = true                 -- 自动注入工程 Org 与 :INKSTONE-AI: 偏好
vim.g.inkstone_ai_org_max_chars = 3000               -- Org 上下文上限（字符数）
vim.g.inkstone_acp_cmd = { "agy", "acp", "--stdio" } -- 可替换为其他支持标准 ACP 的 Agent
vim.g.inkstone_telemetry_enabled = true              -- 启用本地体验遥测与异常采集
vim.g.inkstone_telemetry_auto_analyze = true         -- 达阈值后空闲自动分析并更新 FEEDBACK.md
vim.g.inkstone_org_dir = "~/notes"                   -- 全局 Org Markdown 笔记目录
vim.g.inkstone_org_include_repo = true               -- 同时聚合当前仓库 TODO.md / NOTES.md
vim.g.inkstone_org_auto_sync = false                 -- 保存笔记后是否自动 Git 同步
```

也可以直接向 `setup()` 传入模块开关：

```lua
require("inkstone").setup({
  plugins = {
    ai = false,        -- 按需禁用单个模块
    telemetry = false, -- 按需禁用遥测与自我诊断
  },
})
```

更多实现细节、跨平台设计与排坑经验见 **[DESIGN.md](DESIGN.md)**。
