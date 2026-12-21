# Inkstone Neovim 配置

纯内置、零二次下载的现代 Neovim（0.10+，兼容 0.11+）配置方案。参考原有 `vim/` 环境（`vim/.vimrc`、`coc.nvim`、`inkstone.vim`），完全去除 Node.js / `coc.nvim` / `lazy.nvim` / 外部包管理器依赖，仅依赖 Neovim 原生 Lua 与 `vim.lsp`，clone 后软链即可离线开箱使用。

## 特性概览

- **零外部插件下载**：不依赖 `lazy.nvim` / `vim-plug` / GitHub 拉取，也不强制要求 `rg`、`fd`、`fzf` 或 Nerd Font。
- **自动优先利用本机工具**：若系统已安装 `fd`/`rg`，模糊查找与全文搜索会自动加速；未安装时自动回退到 `git ls-files` / `git grep` / 纯 Lua 遍历与 `grep`。
- **完整迁移并升级 `inkstone` 主题**：原生 Lua `nvim_set_hl`，保留 TrueColor + 256/16/8 色 ANSI 终端兼容，补齐 Diagnostics、LSP Semantic Tokens、Treesitter 与插件 UI 高亮。
- **现代原生 LSP 体系**：声明式管理 Go / Templ / Rust / C / C++ / PHP / Zig / Odin / Dart / Goose（以及按需自动挂载 Lua / Python / TS），支持 Inlay Hints、Document Highlight、Code Action、Organize Imports、Code Lens、语义补全与 `vim.snippet` 展开。
- **简洁模块化**：每个插件模块独立放在 `lua/plugins/`，通过 `pcall` 隔离加载，单个模块异常不会阻塞启动。

## 快速安装

### Linux / macOS

```bash
./nvim/install.sh --dry-run   # 预览安装操作与本机 LSP 检测结果
./nvim/install.sh             # 软链到 ~/.config/nvim（自动备份旧配置）
./nvim/install.sh --uninstall # 仅移除指向本仓库的软链
```

安装脚本兼容 Linux 与 macOS（含 Bash 3.2，不依赖 GNU `readlink -f`），默认使用 `umask 022` 并以 `0755` 权限创建缺失目录。

### Windows（PowerShell 5.1 / 7+）

```powershell
.\nvim\install.ps1 -DryRun    # 预览安装操作与本机 LSP 检测结果
.\nvim\install.ps1            # 以 Directory Junction 连接到 %LOCALAPPDATA%\nvim
.\nvim\install.ps1 -Uninstall # 安全移除 Junction（不删除仓库源文件）
```

若设置了 `XDG_CONFIG_HOME`，Windows 安装脚本会优先使用 `$env:XDG_CONFIG_HOME\nvim`。采用 Directory Junction，无需管理员权限或开发者模式。

## 跨平台兼容性说明

- **路径与大小写**：[platform.lua](lua/core/platform.lua) 统一处理 `/`、`\`、盘符根（`C:/`）、POSIX 根（`/`）及 Windows NTFS 大小写不敏感路径比较。
- **终端配色与斜体**：自动识别 Linux/macOS/Windows 现代终端（`WT_SESSION`、iTerm2、WezTerm、Ghostty、Alacritty、VS Code 等）开启 TrueColor 与斜体；macOS 自带 `Apple_Terminal` 自动回退 `inkstone` 256 色方案。
- **Windows LSP 包装脚本**：自动将 `.cmd`/`.bat`（如 `dart.bat`、`pyright-langserver.cmd`、`typescript-language-server.cmd`）通过 `cmd.exe /c` 启动，避免 `libuv` 报 `ENOENT`。
- **CRLF 行尾**：Git 行内 Diff（`vim.diff`）自动规范化 CRLF，避免 Windows 仓库出现整文件误报。
- **无外部命令可用**：在未安装 `fd`/`rg`/`git`/`grep` 的纯净 Windows 环境下，文件查找与 `<leader>fg` 搜索自动回退至纯 Lua 实现。
- **目录权限**：所有新建目录默认权限显式指定为 `0755`。

## 目录结构

```text
nvim/
├── init.lua                # 入口：加载 core、主题与插件编排
├── install.sh              # Linux/macOS 幂等软链安装/卸载脚本（0755）
├── install.ps1             # Windows PowerShell 安装/卸载脚本（Junction，免管理员）
├── colors/inkstone.lua     # 原生 Lua 主题（含 LSP/Treesitter/Diagnostics）
├── ftplugin/               # 语言专属设定（c/cpp/dart/go/php）
├── syntax/ indent/         # 内置缺失的 4 种语法/缩进（templ/kage/glsl/hlsl）
└── lua/
    ├── core/
    │   ├── platform.lua    # 跨平台路径/命令/终端能力检测（Linux/macOS/Windows）
    │   ├── options.lua     # 编辑器基础选项、自适应 TrueColor、Leader
    │   ├── filetypes.lua   # vim.filetype.add 注册自定义后缀
    │   ├── keymaps.lua     # 通用键位（保留 jk、窗口/Buffer/Quickfix）
    │   └── autocmds.lua    # 复制高亮、光标恢复、q 关闭面板、自动 Treesitter
    └── plugins/
        ├── init.lua        # 模块编排（pcall 隔离）
        ├── ui.lua          # 浮窗工具、vim.ui.input/select、键位速查表
        ├── editing.lua     # 轻量智能括号配对
        ├── statusline.lua  # 原生 Lua 状态栏（异步缓存 git 分支）
        ├── picker.lua      # 浮窗模糊查找（文件/搜索/符号/诊断/Buffer）
        ├── explorer.lua    # 左侧文件树（异步 git 状态标记）
        ├── outline.lua     # 右侧 LSP 符号大纲（无 LSP 时回退 ctags）
        ├── git.lua         # vim.diff 行内 Diff 槽、Hunk 操作、Blame、:Git 面板
        ├── lsp.lua         # 原生 vim.lsp 多语言管理与诊断 UI
        ├── completion.lua  # 异步原生 PUM 补全（LSP + 路径 + Buffer）
        └── session.lua     # 会话管理（保存在 stdpath('state')/sessions）
```

## 与旧版 Vim 配置对照

| 能力 | 旧版 Vim | 现代 Neovim |
| --- | --- | --- |
| 状态栏 | `vim-airline` | `lua/plugins/statusline.lua`（全局状态栏 `laststatus=3` + 异步 Git 分支 + 诊断/LSP） |
| 模糊查找 | `ctrlp.vim` / `CocList` | `lua/plugins/picker.lua`（`<C-p>` 文件、`<leader>fg` 全文、预览窗口） |
| 文件树 | `nerdtree` | `lua/plugins/explorer.lua`（`<leader>e`，异步 Git 状态标记） |
| 符号大纲 | `tagbar` | `lua/plugins/outline.lua`（`<leader>o`，LSP `documentSymbol` + `ctags` 回退） |
| Git | `vim-fugitive` | `lua/plugins/git.lua`（实时 `vim.diff` 边栏、Hunk 预览/暂存/回退、Blame、`:Git` 面板） |
| 会话 | `vsession` | `lua/plugins/session.lua`（`:SessionSave/Load/Restore/Delete`） |
| LSP 与补全 | `coc.nvim`（依赖 Node.js） | 原生 `vim.lsp` + `completion.lua`（零 Node.js，支持 Inlay Hint / Snippet / 自动导入） |
| 注释 | 无 | Neovim 0.10 内置 `gc` / `gcc` |
| 语法文件 | 多个独立插件仓库 | `rust/zig/odin/go/dart/php/c/cpp/lua` 用内置；仅内嵌 `templ/kage/glsl/hlsl` |

## 常用键位（Leader：`<Space>`）

随时按 `<leader>?` 或执行 `:KeymapsHelp` 查看完整浮窗速查表。

- **保留习惯**：`jk`（插入模式退出）、`<C-p>`（找文件）、`gd`/`gD`/`gy`/`gi`/`gr`/`K`/`[d`/`]d`/`[g`/`]g`
- **窗口与编辑**：`<C-h/j/k/l>` 切分屏、`<A-方向键>` 调大小、`<Esc>` 清除搜索高亮、`<leader>bn/bp/bd` 管理 Buffer、`<leader>q` 开关 Quickfix、`gcc`/`gc` 注释
- **查找与面板**：`<leader>ff` 文件、`<leader>fg` 搜索、`<leader>fb` Buffer、`<leader>fd` 诊断、`<leader>fs`/`fS` 符号、`<leader>fp` 恢复上次查找、`<leader>e`/`E` 文件树、`<leader>o` 大纲
- **LSP**：`<leader>rn` 重命名、`<leader>ca` 代码动作、`<leader>lf` 格式化、`<leader>lo` 整理导入、`<leader>cl` Code Lens、`<leader>d` 行诊断、`<leader>th` 开关 Inlay Hints、`<C-k>`（插入）签名帮助、`<C-Space>` 触发补全、`<Tab>/<S-Tab>` 选择或跳转 Snippet
- **Git**：`]h`/`[h` 跳转 Hunk、`<leader>gp` 预览、`<leader>gs` 暂存、`<leader>gr` 重置、`<leader>gb` 单行 Blame、`<leader>gd` 对比 Index、`<leader>gg` / `:Git` 状态面板
- **会话与语言**：`<leader>ss/sl/sr/sd` 会话管理；Go 中 `<leader>r` 底部终端运行当前文件；Dart 保存时自动通过 LSP 格式化

## 支持的语言与 LSP

只要对应可执行文件在 `PATH` 中就会自动挂载（运行 `:LspInfo` 可查看当前状态）：

- 必需/既有列表：`gopls`（Go）、`templ`（Templ）、`rust-analyzer`（Rust）、`clangd`（C/C++/ObjC）、`phpactor`（PHP）、`zls`（Zig/Zon）、`ols`（Odin）、`dart`（Dart）、`goose`（Goose）
- 可选扩展：`lua-language-server`（Lua）、`pyright-langserver`（Python）、`typescript-language-server`（JS/TS）

## 个性化定制

- **透明背景**：在 `init.lua` 调用 `colorscheme inkstone` 前设置 `vim.g.inkstone_transparent = true`。
- **新增 LSP**：直接在 `nvim/lua/plugins/lsp.lua` 的 `M.servers` 表中添加条目（`cmd`、`filetypes`、`root_markers`、`settings`）。
- **新增/禁用模块**：编辑 `nvim/lua/plugins/init.lua` 的 `modules` 列表即可。
