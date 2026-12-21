# Inkstone Neovim 工具集

**Inkstone** 是一套基于 Neovim 原生 Lua 与 `vim.lsp` 构建的**零二次下载、跨平台**个人开发工具集（兼容 Neovim 0.10+ / 0.11+，支持 Linux / macOS / Windows）。

- 所有自研模块统一收拢于 `inkstone` 命名空间（`nvim/lua/inkstone/`）。
- 完整架构决策、技术要点与踩坑记录请参阅 **[DESIGN.md](DESIGN.md)**。

## 核心特性

- **零外部插件管理器**：不依赖 `lazy.nvim` / `coc.nvim` / Node.js，clone 后连接即可离线使用。
- **开箱即用且不挑环境**：不强依赖 `fd` / `rg` / `fzf` / Nerd Font（本机装有 `fd`/`rg` 时自动加速，否则优雅回退）。
- **原生现代 LSP 与补全**：多语言声明式挂载、Inlay Hints、异步原生 PUM 补全、浮窗文档预览、自动导入与 Snippet 展开。
- **统一浮窗交互体验**：圆角浮窗、自动右边框滚动条、头部翻页快捷键提示（自动随内容显示/隐藏）、智能防误滚。
- **集成效率面板**：模糊查找（`Picker`）、带 Git 状态标记的文件树（`Explorer`）、LSP/ctags 符号大纲（`Outline`）、实时行内 Git Diff 与 `:Git` 面板、会话管理。
- **标准 ACP AI 助手**：内置与后端解耦的标准 ACP 客户端（默认使用 `agy acp --stdio`），支持语义块扩展、轻量 Repo Map / 项目规则自动注入、显式 `@` 上下文与 Context Tray、只读工具深度审查（`:AiReview` / `:AiReviewDiff`）、持久多轮对话面板与跨文件四窗格建议处理。
- **Inkstone 主题**：原生 Lua 高亮，自适应 TrueColor 与 256/16/8 色终端。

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

## 常用键位（Leader：`<Space>`）

随时按 `<leader>?` 或执行 `:KeymapsHelp` 查看完整速查表。

| 分类 | 快捷键 |
| --- | --- |
| **基础 / 窗口** | `jk`（退出插入） · `<Esc>`（清高亮） · `<C-h/j/k/l>`（切分屏） · `<A-方向键>`（调大小） · `<leader>bn/bp/bd`（Buffer） · `<leader>q`（Quickfix） · `gcc`/`gc`（注释） |
| **查找 / 面板** | `<C-p>` / `<leader>ff`（文件） · `<leader>fg`（全文） · `<leader>fb`（Buffer） · `<leader>fd`（诊断） · `<leader>fs/fS`（符号） · `<leader>fp`（恢复） · `<leader>e/E`（文件树） · `<leader>o`（大纲） |
| **LSP / 补全** | `gd/gD/gy/gi/gr/K` · `<C-o>/<C-i>`（居中跳转） · `[d/ ]d` & `[g/ ]g` · `<leader>d`（行诊断） · `<leader>rn`（重命名） · `<leader>ca`（代码动作） · `<leader>lf`（格式化） · `<leader>lo`（整理导入） · `<leader>th`（Inlay Hints） · `<C-Space>`（补全） · `<C-f>/<C-b>`（滚浮窗） |
| **Git** | `]h/ [h`（跳 Hunk） · `<leader>gp`（预览） · `<leader>gs`（暂存） · `<leader>gr`（重置） · `<leader>gb`（Blame） · `<leader>gd`（Diff） · `<leader>gg` / `:Git`（状态面板） |
| **AI（ACP）** | `<leader>aa`（L1 分析） · `<leader>aA`（深度审查） · `<leader>aD`（Diff 审查） · `<leader>aC`（Context Tray） · `<leader>af`（应用修复） · `<leader>al`（多文件四窗格建议：`Y/y`/`U/u`/`D/d`/`S`/`/`） · `<leader>ar`（语义块重构） · `<leader>ac`（多会话持久对话，默认 Normal） · `<leader>aN`（新会话） · `<leader>aS`（会话管理：切换/分叉/导入远端） · `<leader>am`（切换模型） · `<leader>at`（自动分析） · `<leader>ax`（清诊断） · `<leader>as`（状态/配额） · 命令 `:Ai*` |
| **会话 / 语言** | `<leader>ss/sl/sr/sd`（会话保存/加载/恢复/删除） · Go `<leader>r`（底部终端运行） · Dart（LSP 保存自动格式化） |

## 支持语言

- **LSP 自动挂载**（`PATH` 中存在即可用 `:LspInfo` 查看）：Go（`gopls`）、Templ（`templ`）、Rust（`rust-analyzer`）、C/C++/ObjC（`clangd`）、PHP（`phpactor`）、Zig/Zon（`zls`）、Odin（`ols`）、Dart（`dart`）、Goose（`goose`），以及可选 Lua（`lua-language-server`）、Python（`pyright-langserver`）、JS/TS（`typescript-language-server`）。
- **语法高亮**：内置 `rust`/`zig`/`odin`/`go`/`dart`/`php`/`c`/`cpp`/`lua` + 随仓库内嵌 `templ`/`kage`/`glsl`/`hlsl`。

## 常用配置项

在 `nvim/init.lua` 调用 `require("inkstone").setup()` **之前** 设置：

```lua
vim.g.inkstone_transparent = true                  -- 透明背景
vim.g.inkstone_ai_auto = true                      -- 默认开启实时 AI 分析
vim.g.inkstone_ai_debounce_ms = 3000               -- 编辑停顿防抖毫秒数
vim.g.inkstone_ai_model = "gemini-helium-high"     -- 默认快速分析模型（可随时 <leader>am 切换）
vim.g.inkstone_ai_context_budget = 100000          -- AI 上下文预算（字符数，默认 100000）
vim.g.inkstone_ai_rules_max_chars = 10000          -- 自动注入项目规则上限（字符数，默认 10000）
vim.g.inkstone_acp_cmd = { "agy", "acp", "--stdio" } -- 可替换为其他支持标准 ACP 的 Agent
```

也可以直接传入插件开关：

```lua
require("inkstone").setup({
  plugins = {
    ai = false, -- 按需禁用单个模块
  },
})
```

更多实现细节、跨平台设计与排坑经验见 **[DESIGN.md](DESIGN.md)**。
