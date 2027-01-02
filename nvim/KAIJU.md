# Inkstone Kaiju 集成与工作区插件指南

本文档统一记录 Inkstone 与 **Kaiju Engine** 编辑器集成的所有内容，包括原生 Go 工作区插件（`nvim/kaiju/`）与 Neovim 侧 `:Kaiju` / MCP 协同模块。

- 架构与安全边界请参阅 **[DESIGN.md](DESIGN.md)**
- 整体配置与键位总览请参阅 **[README.md](README.md)**

---

## 1. 组件概览

| 组件 | 位置 | 职责 |
| --- | --- | --- |
| **原生 Go 插件** | `nvim/kaiju/`（`github.com/jack-ji/dotfiles/nvim/kaiju`） | 嵌入 Neovim 0.13 RPC、打开 `src/game.go`、行网格渲染、切页保活与保存提示 |
| **Neovim 协同模块** | `nvim/lua/inkstone/plugins/kaiju.lua` | 提供 `:Kaiju` 命令、状态栏 `Kaiju:<state>` 徽标以及 ACP 的 Kaiju MCP 服务发现 |

两者共同纳入 Inkstone 工具集管理体系（`AGENTS.md`、`nvim/DESIGN.md`、`nvim/FEEDBACK.md` 与 `./nvim/tests/run.sh`）。

---

## 2. 安装与更新

### 环境要求

- Go `1.27+`
- Git
- Neovim `0.13+`
- `gopls`（需位于 `PATH` 或 `GOBIN` / `GOPATH/bin` 中）
- 支持原生工作区的 Kaiju 编辑器（macOS 需安装 MoltenVK）

### 本地安装 / 更新（推荐）

在 `dotfiles` 仓库根目录运行带 `--kaiju`（Windows 为 `-Kaiju`）的统一安装脚本：

```bash
./nvim/install.sh --kaiju             # Linux / macOS 安装或更新 Neovim 配置与 Kaiju 插件
./nvim/install.sh --dry-run --kaiju   # 预览操作
./nvim/install.sh --uninstall --kaiju # 同时卸载软链与受管 Kaiju 插件
```

```powershell
.\nvim\install.ps1 -Kaiju             # Windows PowerShell 5.1 / 7+ 安装或更新
.\nvim\install.ps1 -DryRun -Kaiju     # 预览操作
.\nvim\install.ps1 -Uninstall -Kaiju  # 同时卸载 Junction 与受管 Kaiju 插件
```

脚本行为说明：
- 以**真实目录**同步非测试 `*.go`、`go.mod`、`go.sum` 到 Kaiju 插件目录（因 Kaiju `os.ReadDir()` 跳过符号链接/Junction）。
- 按内容比对覆盖，保留未变更文件的 mtime，避免 Kaiju 误报需要重编译。
- 生成并写入 `"Enabled": true` 的 `plugin.json`（UTF-8 无 BOM），并写入 `.inkstone-managed` 标记供卸载校验。
- 自动清理旧的冲突 Git 插件条目（`github.com/jack-ji/kaiju-inkstone` / `dotfiles/nvim/kaiju`）。

安装或更新后重启 Kaiju 编辑器，确认弹窗中的 **Recompile now**（或进入 **Settings -> Plugins -> Recompile editor**）。

### 从 Git 安装

1. 在 **Settings -> Plugins -> Add a native Go plugin from Git** 中填入 `github.com/jack-ji/dotfiles/nvim/kaiju@main`（发布 `nvim/kaiju/vX.Y.Z` 标签后可用 `@vX.Y.Z` 或 `@latest`）。
2. 点击 **Add plugin**，Kaiju 会自动重编译并重启，随后打开工程。
3. 若未显示标签页，请在 **Settings -> Workspaces** 中启用 **Inkstone**。
4. 升级前先禁用旧版本 Git 条目，同一时间仅保留一个版本。

> macOS 下当 Neovim 未占用对应映射时，工作区默认提供 `Cmd+S`（保存）和 `Cmd+V`（粘贴），`Ctrl` 仍保留给 Vim 命令。

---

## 3. Neovim 环境探测

`nvim/kaiju/desktop.go` 在启动嵌入工作区时优先读取 `KAIJU_NVIM`（需为 `nvim` 或 `nvim.exe` 可执行路径），未设置时先查找 `PATH`，再按平台回退探测已知安装目录：

| 平台 | Neovim 回退路径（`PATH` 之后） |
| --- | --- |
| Windows x64 | Program Files、LocalAppData Programs、Scoop |
| Linux x64 | `~/.local/bin`、本地 Neovim 目录、`/usr/local/bin`、`/usr/bin` |
| macOS (arm64 / x64) | `/opt/homebrew/bin`、`/usr/local/bin` |

嵌入模式保留原 `PATH` 优先级。Unix 补查 `NVM_BIN`、`~/.local/bin`、nvm 默认 Node 版本的 bin 和常见系统目录，Windows 补查 `NVM_SYMLINK` 与 `%APPDATA%\npm`。
nvm 支持 `node`、数字版本前缀及 `lts/*`，其他别名可显式设置 `NVM_BIN`。在 `:AI switch` 中检查服务，Codex 需要 `codex-acp` 和 `codex`，DSh 需要 `dsh` 和 `dsh-tui`。

---

## 4. `:Kaiju` 命令、状态栏与 ACP MCP 集成

### 发现与子命令

- 用 `<leader>:` 搜索 `kaiju`，按空格展开子命令。
- 用 `<leader>?` 打开速查表，按 `c` 切到 Commands 标签页。
- 输入 `:Kaiju ` 时底部状态栏实时提示子命令，支持 Tab 补全。

| 命令 | 说明 |
| --- | --- |
| `:Kaiju` / `:Kaiju info` | 默认子命令，查看编辑器会话、当前渲染器和重启后生效的渲染器偏好 |
| `:Kaiju selection` | 查看编辑器视口当前选中内容 |
| `:Kaiju validate` | 校验当前 Kaiju 工程 |
| `:Kaiju build [debug|release]` | 触发编辑器构建（默认 `debug`，先确认保存，返回任务 ID） |
| `:Kaiju play [debug|release]` | 构建并运行（默认 `debug`） |
| `:Kaiju playtest [1..600]` | 以 `default` profile 运行 Playtest，可选指定 1–600 秒超时上限 |
| `:Kaiju rebuild` | 通过 MCP 重编译已启用 Go 插件并重启编辑器（经 `ui.confirm` 确认） |
| `:Kaiju reboot` | 仅嵌入模式：经 `ui.confirm` 确认后触发宿主未保存检查、保存会话并重启重开工程 |
| `:Kaiju sync [status]` | 确认后拉取 Kaiju 源码并检查接口，打开实时详情窗（无强制超时，`c` 确认取消 / `r` 重试 / `q` 后台运行） |

### 状态栏显示

在 Kaiju 工程内，状态栏显示精简标识 **`Kaiju:<state>`**：
- `online`：编辑器可达且工程路径匹配。
- `checking`：异步检查中。
- `off`：未配置 `KAIJU_EDITOR` 或令牌。
- `error`：连接失败或 `KAIJU_MCP_PORT` 非法。
- `mismatch`：编辑器打开的工程与当前目录不一致。

后台每 15 秒复查一次，切换目录、标签页或回到窗口时自动刷新；也可执行 `:Kaiju info` 立即核对。

执行 `:Kaiju sync` 或 `:Kaiju rebuild` 期间，状态栏会显示实时动画胶囊（`KaijuSync` 耗时满 5 秒后带秒数、`KaijuRebuild` / `KaijuRebuild:restart`），完成或失败后自动收起。

### 连接参数与安全说明

- **嵌入工作区模式**：插件通过内嵌 RPC 通道传入 MCP 端口与令牌（切回标签页且禁用 MCP 时自动清空），令牌不写入 Git 也不暴露给 LSP 等子进程环境变量。
- **末窗保护与会话保活**：嵌入模式下最后一个编辑窗执行 `:q`/`:wq`/`:x`/`:qa`/`:wqa`、`ZZ`/`ZQ`、`<C-w>q/c` 仅关闭缓冲区并保留窗口；Kaiju 退出或重编译重启时自动保存与恢复工程会话及对话状态。
  会话保存失败时保留上次的脚本。脚本执行出错会报告恢复失败，已执行的窗口操作可能保留。
- **上游同步与接口追踪**：嵌入模式下每日（24h 节流）自动检查本地 Kaiju 源码（`KAIJU_SOURCE_DIR` 或 `~/dev/kaiju`）。
  - 执行 `git fetch --progress`（无强制超时，透传 Git 自身网络报错并支持手动取消）；仅在已追踪文件干净且不领先上游时执行 `git merge --ff-only`（未追踪产物不阻塞合并）。
  - 空闲时 `:Kaiju sync` 确认后启动，`:Kaiju sync status` 只显示阶段、命令、耗时、进度与输出；按 `c` 经二次确认后取消当前拉取，按 `q`/`<Esc>` 转后台运行，完成后按 `r` 确认重试。
  - 若新增提交涉及 MCP/Actions 或 Go 插件/工作区/输入接口，自动在 `FEEDBACK.md` 原位更新待适配条目；可用 `.agents/skills/kaiju-upstream-sync/SKILL.md` 技能执行适配与验证。
- **独立运行模式**：设置 `KAIJU_EDITOR`、`KAIJU_MCP_TOKEN` 和可选的 `KAIJU_MCP_PORT`（默认 `39393`）。
- 启用编辑器 MCP 后，匹配工程的新建、恢复、加载与派生 ACP 会话会自动获得 Kaiju MCP 服务配置；请仅使用可信的 Neovim 配置与 ACP 后端。
- 构建读取磁盘源码，执行前请先保存 Go 文件；若编辑器有待保存内容，按确认弹窗操作。组件 schema 变更需通过成功的桌面 debug 构建刷新。
- 外部替换编辑器后，请保存工作、完全退出并重新启动 Kaiju，再执行 `:Kaiju rebuild`。`:InkstoneReload` 只重载 Neovim 配置，运行中的宿主仍使用旧编译逻辑。
- 在下方命令末尾加 `-dry-run` 可预览源码路径、插件和构建参数，无需安装 Go。实际编译 Kaiju 仍需 Go。
- 若旧编辑器重编译报 `error obtaining VCS status`，在 dotfiles 根目录执行 `nvim -l .agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.lua`，重启编辑器后再试。
- `:Kaiju rebuild` 需开启 Kaiju **Settings -> MCP** 的 **Allow plugin rebuilds and editor restarts**、**Allow builds** 与 **Allow launching**。
  - 嵌入 Inkstone 标签页可直接触发：预检时自动短时让渡输入焦点，编译完成后通过 `PrepareForClose()` 配合重启与会话恢复。
  - 若使用尚未重编译的旧版插件二进制被焦点检查拦截，请先执行 `./nvim/install.sh --kaiju` 并重编译编辑器，或先切至 Stage/Settings 标签页。
- `:Kaiju reboot` 仅在嵌入模式下可用（不依赖 MCP）：确认后触发宿主未保存检查、保存会话并重开当前工程（默认落回首标签页，切回 Inkstone 自动恢复）；首次生效需同步插件并重编译编辑器。

---

## 5. 字体、缩放与中文输入

### 字体与网格缩放

默认代码字体使用 Go Mono，缺失的中文字符自动回退到系统已安装字体：
- Windows：Microsoft YaHei / SimHei / SimSun
- macOS：PingFang / Heiti / Songti
- Linux：Noto Sans CJK 及本地字体（可用 fontconfig 检索）

可通过环境变量调整（支持 TTF / OTF / TTC，TTC 优先选择简体中文常规体，修改后需重启编辑器）：

| 环境变量 | 说明 |
| --- | --- |
| `KAIJU_NVIM_FONT` | 主代码字体文件路径 |
| `KAIJU_NVIM_CJK_FONT` | 中文回退字体文件路径 |
| `KAIJU_NVIM_SYMBOL_FONT` | 符号回退字体文件路径（默认自动加载 DejaVu / Noto Sans Symbols 2 / Segoe UI Symbol / Menlo） |
| `KAIJU_NVIM_FONT_SIZE` | 逻辑字号，默认 `13`（范围 `8..36`，100% 缩放对应 8x17 逻辑像素网格） |

```bash
KAIJU_NVIM_CJK_FONT=/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc kaijuengine.com
```

```powershell
$env:KAIJU_NVIM_CJK_FONT = "$env:WINDIR\Fonts\msyh.ttc"
kaijuengine.com.exe
```

网格与指针坐标跟随 Kaiju UI DPI 缩放，光标遵循 Neovim `guicursor` 形状与闪烁周期。

### Linux 中文输入（IBus）

- Wayland 和 X11 下，可打印字符跟随系统当前键盘布局，支持组合重音。Ctrl 快捷键和方向键仍按物理按键处理。
- 选择中文输入法（如 SunPinyin）后，进入 Insert、Replace、命令行（`/`、`?`、`:`）或 Terminal 模式（含 `:AI dev` 与 `:terminal`）即可直接拼音输入，Normal 模式保持 Vim 命令。
- 预编辑与候选窗由 IBus 自身绘制；连接使用 `IBUS_ADDRESS` 或 `ibus address` 输出，单次超时仅回退当前按键不断开，断开或 IBus 重启后会在进入输入时自动节流重连（2s 冷却）。
- 可设置 `KAIJU_NVIM_IME=ibus` 强制启用或 `KAIJU_NVIM_IME=off` 禁用。
- 桌面端可使用 `Ctrl+Shift+V` 粘贴剪贴板文本（暂未实现 Fcitx、Windows 与 macOS 原生 IME 预编辑）。

---

## 6. 开发与测试

本地 `go.work` 已被 `nvim/kaiju/.gitignore` 忽略，首次开发时在 `nvim/kaiju/` 下创建：

```bash
cd nvim/kaiju
go work init . /path/to/kaiju/src
go test -tags=editor,debug,rawsrc,filedrop ./...
```

可选环境变量：
- `KAIJU_NVIM`：指定用于嵌入式 UI 测试的 Neovim 可执行文件路径。
- `INKSTONE_TEST_CONFIG=1`：额外加载本地已安装的 Inkstone 配置进行测试。
- `KAIJU_TEST_IBUS=1`：运行 IBus 中文输入集成测试（需启用 SunPinyin 且 `zhongwen` 映射为 `中文`）。

在 `dotfiles` 仓库根目录执行 `./nvim/tests/run.sh`，会在跑完 8 组 Neovim 回归测试后，检测到 `go` 与可读的 `nvim/kaiju/go.work` 时自动执行上述 Go 测试（同时保留 `GOCACHE` 避免冷编译 Kaiju）。
