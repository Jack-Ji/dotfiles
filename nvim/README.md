# Inkstone Neovim 工具集

**Inkstone** 是一套基于 Neovim 原生 Lua 与 `vim.lsp` 构建的**零二次下载、跨平台**个人开发工具集。
兼容 Neovim 0.13+，支持 Linux / macOS / Windows。

- 所有自研模块统一收拢于 `inkstone` 命名空间（`nvim/lua/inkstone/`）。
- 完整架构决策、技术要点与踩坑记录请参阅 **[DESIGN.md](DESIGN.md)**。
- 视觉设计基准、对比度标准与跨终端清单请参阅 **[VISUAL.md](VISUAL.md)**。
- Org 工作流与写作实验教程请参阅 **[ORG.md](ORG.md)**。
- Kaiju 编辑器插件与集成指南请参阅 **[KAIJU.md](KAIJU.md)**。

## 核心特性

- **零外部插件管理器**：不依赖 `lazy.nvim` / `coc.nvim` / Node.js，clone 后连接即可离线使用。
- **开箱即用且不挑环境**：不强依赖 `fd` / `rg` / `fzf` / Nerd Font；有 `fd` / `rg` 时自动加速。
- **原生现代 LSP 与补全**：声明式多语言挂载、Inlay Hints、异步原生 PUM 补全、浮窗文档与 Snippet。
- **统一浮窗交互体验**：圆角浮窗、自动右边框滚动条、头部翻页提示与智能防误滚。
- **集成效率面板**：模糊查找（`Picker`）、Git 状态文件树（`Explorer`）、符号大纲（`Outline`）、行内 Diff 与会话管理。
- **标准 ACP AI 助手**（按 `agy`、`codex`、`dsh` 的顺序自动选择可用服务）：
  - `:AI status`（`<leader>as`）按后端查询账户配额和本地重置时间。按 `R` 跳过 60 秒缓存刷新。可用 `vim.g.inkstone_ai_usage_cmd` 指定输出用量 JSON 的命令。
  - 默认后端 `agy` 使用 `usage --json`，`codex-acp` 使用已登录 ChatGPT 的 `codex` 查询主额度。状态栏显示 `AI(后端:模型:剩余%:倒计时)`（缺失字段自动省略）。未适配配额的后端仍可使用 ACP。
  - 上下文引擎：语义块扩展、轻量 Repo Map、项目规则自动注入、显式 `@` 引用与 Context Tray。
  - 多层次审查：单文件实时分析（L1）、只读工具深度审查（`:AI review` / `:AI diff`）与语义块重构。
  - 多会话持久对话：独立草稿/模型、多选 `@file`、在线恢复与本地快照双保险。
  - 跨文件建议弹窗：支持 Diff 预览、`y` 应用、`u` 回退、`d` 忽略（均经 `ui.confirm` 确认）与范围切换（`S`）。
  - 分析结果持久化：单文件建议、回退快照、L2 审查进度与忽略指纹跨重启保留。
- **自我改进反馈闭环**：
  - 静默采集异常、交互摩擦、AI 采纳/回退率及 `:InkstoneNote` 随手笔记。
  - **诊断数据不脱敏**。本地记录错误原文、绝对路径、调用栈及建议标题。AI 自诊会发送近期样本，错误文本可能含敏感片段。
  - 建议应用、回退和忽略通过同一 ID 关联，跨重启保留应用时间。回退记录耗时及方式。
  - 达阈值后在空闲时段自动只读分析 Inkstone 源码，并自动更新 `nvim/FEEDBACK.md`。
  - 自诊识别到已有问题或追问时，将新证据补到原条目，保留处理记录和验收状态。
- **Org-flavored Markdown 工作流**（纯 `.md`，双范围聚合 `~/notes` 与仓库 `TODO.md`）：
  - 任务与进度：`TODO/DOING/WAIT/DONE/CANCEL`、优先级、标签、`@due/@sched` 与 `[x/y]` 自动计数。
  - 写作增强：Markdown 插入模式 `<C-a>` 回行首、大纲折叠、子树升降移动、中文安全表格对齐、`[[双链]]` 与反链、原生标题 Outline。
  - 跟进与总结：多色 Agenda 仪表盘、带 `file:line` 溯源 Capture、每日日志、归档、计时与 AI 周报/拆解。
  - 远程同步：异步 Git 私有仓库双向同步（`:Org sync` / `:Org sync init` / `:Org sync status`）。
- **Inkstone 主题**：原生 Lua 高亮，支持 TrueColor 及 `256`/`16`/`8` 色自适应回退与 `vim.g.inkstone_reduced_motion` 减少动态效果开关（详见 [VISUAL.md](VISUAL.md)）。

## 快速安装

### Linux / macOS

```bash
./nvim/install.sh --dry-run           # 预览安装操作与本机 LSP / agy 检测结果
./nvim/install.sh                     # 软链到 ~/.config/nvim（自动备份旧配置）
./nvim/install.sh --kaiju             # 同时安装/更新 Kaiju 原生 Go 工作区插件
./nvim/install.sh --uninstall         # 仅移除指向本仓库的软链（加 --kaiju 同时移除插件）
```

### Windows（PowerShell 5.1 / 7+）

```powershell
.\nvim\install.ps1 -DryRun            # 预览安装操作与本机 LSP / agy 检测结果
.\nvim\install.ps1                    # 以 Directory Junction 连接到 %LOCALAPPDATA%\nvim（免管理员）
.\nvim\install.ps1 -Kaiju             # 同时安装/更新 Kaiju 原生 Go 工作区插件
.\nvim\install.ps1 -Uninstall         # 安全移除 Junction（加 -Kaiju 同时移除插件）
```

## 常用键位与命令（Leader：`<Space>`）

随时按 `<leader>?` 查看双列快捷键速查表，表内 `<Tab>` / `c` 切换到命令速查表（列出全部命令与子命令，`(默认)` 标出无参默认行为）。
输入 `:` 命令时底部状态栏实时提示子命令，默认候选项排在首位并标注 `(默认)`。
状态栏未读回复和反馈提醒默认闪烁 3 轮后常亮。可用 `vim.g.inkstone_notify_blink_cycles` 调整轮数，设为 `0` 则直接常亮。

修改和撤销操作会先弹出确认窗。默认选中第 1 行，直接按回车、`q` 或 `<Esc>` 可取消，按 `2` 确认。危险操作使用红色边框。
聊天中按 `u` 撤回提问、流式回复时按 `<C-c>` 中止，以及执行 `:AI cancel` 或 `:AI restart` 都需确认。任务已变更时，旧确认不会中断新任务。

### AI（ACP）与自我改进

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `<leader>aa`（n/v） | L1 分析当前文件或选区（强制重跑） |
| `<leader>aA` / `:AI review` | 深度代码审查（只读工具跨文件探索） |
| `<leader>aD` / `:AI diff` | 审查当前未提交的 Git Diff |
| `<leader>af` | 预览并应用光标处的 AI 修复 |
| `<leader>al` | 多文件四窗格 AI 建议，打开时定位到当前行的建议（`y` 应用 · `u` 回退 · `d` 忽略，均需确认 · `S` 切换范围 · `/` 检索） |
| `<leader>ar`（n/v） | 语义块或选区重构（批量应用和撤销各写入一次，预览范围变化时需重新生成） |
| `<leader>ac`（n/v） | 多会话持久对话（`<C-a>` 模式 · `S` 会话 · `N` 新建 · `F` 文件（`d` 移除） · `C` Tray · `M` 模型 · `<C-x>` 多选 `@file`） |
| `:AI switch [服务]` | 省略参数打开服务列表，查看可用性、往返延时与剩余额度，选中后在后台复查 |
| `<leader>am` / `:AI model` | 切换模型（按 ACP 后端顺序列出，`*` 标记当前模型） |
| `<leader>at` / `<leader>ax` | 开关自动分析 / 清当前文件诊断（需确认，保留忽略指纹） |
| `<leader>aX` / `:AI clear!` | 清空全部 AI 建议和忽略指纹（需确认） |
| `<leader>as` / `:AI` | 查看 ACP 状态、Token、配额与忽略指纹计数（子命令补全） |
| `:InkstoneFeedback [sub]` | 反馈面板（`analyze`/`clear`；`<C-d>` 后台 Dev 解决全部 · `<C-n>` 笔记 · `a/<Tab>` 归档 · `x` 确认 `[?]` · `f` 退回意见 · `R` 同步） |
| `:InkstoneNote [text]` | 随手记录体验笔记（8 行宽框支持 `<C-n>/<C-p>` 换行，自动同步 `FEEDBACK.md`） |
| `:AI dev[!] [sub\|UUID]` | 开关 AI 开发抽屉，`dev!` 确认后强制重启，`new` 新建，`send` 发送，指定 UUID 恢复会话 |
| `:InkstoneReload` | 全量重载模块与主题，保留 Dev 抽屉。取消候选切换，若有在途请求则等 ACP 空闲后自动重载 |

工作区建议仅可作用于当前项目内的文件。预览后原文有变动时，请核对刷新后的内容再确认。

Agenda、Feedback 和 Context Tray 中，`j` / `k` 或上下方向键按条目移动，跳过标题和说明，首尾不循环。空节可停在 `(none)` 行。
这三个面板和 AI 建议列表都支持在 Normal 模式按 `gg` / `G` 跳到首条 / 末条。AI 建议列表按当前筛选结果跳转。

在反馈面板按 `<C-d>` 确认后，Dev 会收到[开发流程](../.agents/skills/inkstone-dev/SKILL.md)路径和任务清单，按编号复核追问。修复后由你按 `x` 验收。关联笔记与问题各自确认，归档只影响选中项。
在支持仓库技能的 Agent 中也可直接输入 `$inkstone-dev 调查反馈 #152`。其他后端可要求其读取仓库根目录下的 `.agents/skills/inkstone-dev/SKILL.md`。

自动 L1 新会话首轮围绕最近修改取最多 120 行，优先报告最多 3 个高置信度错误或安全风险。支持低推理强度的后端会临时使用 low。
连续两次因编辑过期后，自动重试也会聚焦。若已停顿 8 倍防抖时间，则直接按常规范围分析。
聚焦重试缩小范围并成功后，若继续停顿 4 倍防抖时间且会话无需轮换，会按常规范围补查一次。手动 `<leader>aa` 不受影响。
额度耗尽时，仅暂停该后端的自动分析至额度重置，时间未知时暂停 5 分钟。可用 `:AI switch` 切换服务，或用 `<leader>aa` 手动重试，成功即恢复。
聚焦时替换前后各限 8 行，新代码限 400 字符。超限只保留问题说明。可见回复超过 4096 字符时请求取消，保留已有诊断。

### AI 服务选择

| 优先级 | Chat、分析、Org 和反馈诊断 | `:AI dev` 开发抽屉 |
| --- | --- | --- |
| 1. Antigravity | `agy acp --stdio` | `agy` |
| 2. Codex | `codex-acp` | `codex` |
| 3. DeepSeek Harness | `dsh --profile acp --patch <dsh-acp.yml>` | `dsh-tui` |

DeepSeek 的 Dev 只识别 `dsh-tui`，只安装 `dsh` 时仅可使用 ACP。
两种入口独立查找 PATH，缺少 `codex-acp` 时仍可在抽屉使用 `codex`。全部不可用时回到 `agy`，缺少命令则提示不可用。
启动失败自动尝试下一项。服务离线、认证失败或额度耗尽后，下一次请求可切换后端。已发送的任务不会自动转发。
失败项暂避 60 秒，新连接按优先级重新选择。自动故障切换不影响运行中的抽屉。用 `:AI status` 查看 ACP 命令，需固定服务时设置下方对应命令。
`:AI switch` 并行检查三项服务的 ACP 连接与可用剩余额度（无配额适配器显示 `额度 无适配`），打开时定位到当前选择。`▸` 跟随光标，`●` 标记生效的服务或自动模式。
额度为 0% 的已连接服务显示“已耗尽”。探测延时与额度查询期间分别显示暗色行内动画并保持各列对齐；`agy` 配额查询默认单次 12 秒超时，超时或失败自动重试一次，可用 `vim.g.inkstone_ai_quota_timeout_ms` 调整。
所有服务均验证握手和空会话。延时为创建会话的往返时间，不含进程启动。支持关闭会话时优先显示热会话延时，慢冷启动另列。
dsh 行尾的冷启动从启动探测进程计至首个空会话就绪，包含初始化等待。只测得首轮时，延时列会标明来自冷启动会话。
Linux 上 dsh 首次建会话时需要加载文件锁。Inkstone 仅为 dsh ACP 进程关闭 Node 诊断报告中的网络信息采集，以减少等待。
每次打开菜单都会新建探测进程。账号或 API Key 的模型目录请求超时后，面板标明来源。已运行的 dsh-tui 可复用缓存，`/model` 响应快也可能使用了内置目录。
按数字或回车选择，按 `q` 或 `Esc` 取消。关闭菜单即停止剩余检查，不改变当前连接。
`:AI switch agy`、`:AI switch codex` 或 `:AI switch dsh` 同时切换 ACP 和 Dev。用 `:AI switch auto` 恢复原配置和自动选择。
成功选择的模式保存在 `stdpath("state")/inkstone_ai_backend.json`，所有项目共享，重启后恢复。缺失或无效时默认 `auto`。
已打开的 Dev 在原窗口切换，隐藏的抽屉保持隐藏。首次切到新服务会新建终端，本次运行内切回同一目录和命令可恢复保留的终端和输入。
Dev 忙、有待发送内容或目标命令缺失时，会中止切换。不同服务不共享会话 ID。
切换 Dev 时默认本地整理。选「不交接工作」直接切换，不生成摘要、不预览或填入草稿。取消选择则保留原服务。
原服务已连接、空闲且与 Dev 匹配时，还可请原服务总结。选择总结即把本地摘录发给原服务，不再单独确认脱敏。`:AI cancel` 取消总结和切换。
总结失败保留本地摘录。切换成功后预览摘要或本地摘录，跳过则不填草稿。
交接弹窗过滤边框、Logo 与控制符后以大尺寸 Normal/Visual 审阅模式打开（`dd`/`v+d` 删选中内容、`<C-f>/<C-b>` 翻页、`q`/`Esc` 跳过，禁用插入）。
按回车将审核后的内容作为单行参考记录插入目标终端，切回已有会话时请留意原草稿。补充下一步要求后，在终端按回车发送。
重复选择当前模式立即成功，保留原会话。自动模式和手动固定服务是不同选择，即使当前使用同一服务。
切换期间状态栏用旋转动画和目标服务名（如 `AI:switch codex`）替代常规 AI 状态，可继续编辑、滚动，或用 `:AI cancel` 取消切换。
内置 dsh ACP 的两条模型目录请求各限 20 秒。dsh 建会话、探测和 dsh/auto 切换默认等 45 秒，其他服务检查默认等 30 秒，可用 `vim.g.inkstone_acp_request_timeout_ms` 设置更短的正数期限。
超时显示服务、等待阶段、各阶段耗时和可识别的错误类别。切换会并行检查可用配额，剩余 `0%` 时自动模式顺延下一服务、手动指定则拒绝切换并保留原服务。
切换服务后，新请求可能携带当前工程上下文与本地对话摘要。需要限定数据接收方时请固定后端。

使用 `agy` 或 `dsh` 时按工程自动分别记录并恢复各自会话（无记录时 `agy` 回退 `-c`）；`:AI dev new` 新建，`:AI dev <UUID>` 指定会话恢复。
全屏 dsh 在终端模式用 PgUp/PgDn 翻页。普通模式只有一屏时，Ctrl+U/Ctrl+D 也转发给 dsh；有回滚记录时仍由 Neovim 滚动。
`dsh` 恢复后默认只展示最近 120 行历史，按 `Ctrl+E` 展开全部；启动期间状态栏显示 `Dev` 动画。
在 Dev 中按 `<C-\><C-n>` 进入普通模式，用 `<C-u>/<C-d>` 翻半页，`<C-b>/<C-f>` 翻整页。上翻暂停跟随，`G` 回到最新输出，`i` 继续输入。
隐藏再打开时，屏幕列数不变就沿用上次的分屏宽度。使用 `codex` 时，自动附带 `--no-alt-screen` 并按工作目录查询主会话。
`:AI dev send [文本]` 支持行范围。发送、新建、恢复和重启均需确认，默认取消。
自动故障切换后，可在任务结束后用 `:AI dev!` 重启切换到当前默认后端。

### Org 与写作（`:Org`，完整教程见 [ORG.md](ORG.md)）

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `<leader>na` / `:Org agenda` | 多视图 Agenda 仪表盘（List/Week/Day/Archived · `v`/`1..4` · `S` 分组 · `V` 预设 · `R` Refile · `d/s` 日历 · `I/O` 计时 · `/` 过滤） |
| `<leader>nc` / `:Org capture` | 多行模板捕获（Normal/Visual，`<C-s>` 确认保存、`<CR>` 换行，`<C-x>` 模板，`<C-d/g>` 日历，`<C-f>` 选标题，`<C-r>` 恢复草稿） |
| `<leader>nT` / `:Org table` | 表格管理与安全公式（行列增删移、对齐、多类型排序、CSV 互转、`<!-- calc: -->` 重算） |
| `<leader>nR` / `:Org refile` | 跨文件移动当前标题/列表子树（先保存两边，失败时尝试回滚，Agenda 按 `u` 撤销） |
| `<leader>nj` / `<leader>n?` | 打开今日工作日志（首次创建需确认） / 打开 Org 专属速查卡片（兼容 `<leader>n？`） |
| `<leader>fn` | 搜索笔记与标题（`:tag` 按标签 · `<C-a>` 归档 · `<C-d>` 删除） |
| `<leader>nS` / `:Org sync status` | 异步 Git 双向同步（状态栏动画与 diff 统计）/ 查看同步状态（初始化用 `:Org sync init [remote]`） |
| `<leader>nw` / `:Org report` | AI 生成周报 / 日报（`daily` / `weekly`，汇总任务、计时与 `git log`） |
| `md`: `za` / `zA` / `<Right>` / `<S-Tab>` | 折叠/展开当前节（展开定位首行） / 循环全局层级 |
| `md`: 表格 `<Tab>` / `<S-Tab>` | 自动格式化并前后切换单元格（末列自动新增列；`:tag` 按 `<Tab>` 补全） |
| `md`: `<M-h/l/j/k>` | 子树升降级 / 同级上下移动（自动保持空行间隔） |
| `md`: `<leader>nt/np/nd/ns/nA/nU` | 切状态 / 优先级 / 截止或计划（实时校验） / 归档 / 撤销归档 |
| `md`: `<leader>ni` · 全局 `<leader>no` | 开始计时（仅 TODO 行） / 停止计时（可选取消继续计时） |
| `md`: `gd` / `<leader>nb` / `<leader>nB` | 跳双链或源码 / 查反链 / AI 拆解子任务 |

状态栏出现 `! 计时未保存` 时，检查计时目录的写入权限和其他实例的改动，再执行 `:InkstoneReload` 重试。详见 [计时恢复](ORG.md)。

### 基础、窗口与面板

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `jk` / `<Esc>` | 退出插入模式 / 清除搜索高亮 |
| `<C-h/j/k/l>` / `<A-方向键>` | 切换分屏 / 调整分屏大小 |
| `]b` / `[b` / `<leader>bd` | 下一个 / 上一个 / 删除 Buffer |
| `<leader>q` / `gcc` / `gc` | 开关 Quickfix / 注释当前行或选区 |
| `<leader>:`（需 CSI-u/tmux `extended-keys`: `<C-S-p>`） | 命令面板（仅收录 Inkstone 自有命令） |
| `<C-p>` / `<leader>ff` | 查找文件（含当前文件目录，支持 `./`、`../`、`~/`、`/` 和 `C:/` 路径浏览） |
| `<leader>fg` / `fb` / `fr` | 全文搜索 / Buffer / 最近文件 |
| `<leader>fd` / `fs` / `fS` | 所有缓冲区的非 AI 诊断（含 LSP） / 当前文件符号 / 工作区符号 |
| `<leader>e` / `<leader>E` / `<leader>o` | 开关文件树 / 定位文件 / 开关符号大纲 |

Picker 预览标题和状态栏中的 `<M-h/j/k/l>` 表示按住 Alt，用 `j/k` 向下或向上滚动，用 `h/l` 向左或向右滚动 8 列。普通和插入模式均可用。切换候选后回到预览行首。
可见代码超宽时，预览窗底边显示横向滚动条。滑块表示当前可见范围，右侧滚动条表示纵向位置。

左侧项目树和用 `nvim <dir>`、`:e <dir>`、`:vsplit <dir>` 打开的目录页都在路径下方显示 `../  返回上级目录  [-]`（文件系统根目录除外）。
选中 `../` 按回车或在任意行按 `-` 返回上级。在子目录上按回车展开或收起，按 `g<CR>` 进入该目录。
切换目录只影响当前文件树，不改变其他目录视图或 Neovim 的工作目录。
按 `a` 新建（目录名以 `/` 结尾）、`r` 重命名、`d` 永久删除。提交名称后按 `2` 确认，回车取消。删除目录会递归删除内容。
如有未保存修改，先保存再重命名或删除。目标发生变化时按 `R` 刷新后重新选择。
新建和重命名使用相对路径，不能含 `..` 路径段。普通文件重命名依赖同一文件系统的硬链接，不支持时会停止。若中断后出现两个名称，请先核对再清理。

### LSP 与补全

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `gd` / `gD` / `grt` / `gri` / `grr` / `K` | 定义 / 声明 / 类型 / 实现 / 引用 / 文档 |
| `grr` / `<leader>fd` / `<leader>fg` 的预览 | 高亮目标行，有精确范围时突出行内片段 |
| `<C-o>` / `<C-i>` / `<C-t>` | 跳回 / 前进 / 弹出标签栈（自动居中） |
| `[d` / `]d` · `<leader>d` | 上/下一个诊断（支持次数，如 `2]d`） · 当前行全部诊断（含 AI） |
| `grn` / `gra` / `grx` | 重命名 / 代码动作 / 执行 CodeLens |
| `<leader>lf` / `lo` / `th` | 格式化文件或选区 / 整理导入 / 开关 Inlay Hints |
| `<C-Space>` / `<C-s>` | 触发补全 / 函数签名帮助 |
| `<Tab>` / `<S-Tab>` · `<C-f>` / `<C-b>` | 候选或 Snippet 跳转 · 滚动悬浮预览窗口 |

### Git、会话与语言

| 快捷键 / 命令 | 说明 |
| --- | --- |
| `]h` / `[h` | 跳转下 / 上一个 Git Hunk |
| `<leader>gp` / `gs` / `gr` / `gb` / `gd` | 预览 / 确认暂存 / 确认重置 Hunk / Blame / 对比 Index |
| `:Kaiju` | [Kaiju 工程、MCP 与工作区插件](KAIJU.md) |
| `<leader>gg` / `:Git` | 交互式 Git 状态面板（`s` 暂存、`u` 取消暂存、`d` 查看差异，按所选路径操作） |
| `<leader>ss` / `sl` / `sr` / `sd` | 会话保存 / 加载 / 恢复 cwd / 删除（均需确认，默认名含目录摘要，加载前请保存修改） |
| Go `<leader>r` / Dart 保存 | 底部终端运行 Go 文件 / LSP 自动格式化 Dart |

会话确认期间若工作目录或会话脚本发生变化，操作会中止。保存失败时原脚本保留。会话脚本只接受普通文件。
AI 对话、建议或 Dev 快照版本不受支持时会保留原件。先备份，再核对文件内容与工作区，避免丢失尚未保存的对话。
`:AI clear` 只清理当前文件的建议，保留忽略指纹。确认期间文件或建议发生变化时请重新操作。
`:AI clear` 和 `:AI clear!` 都先创建恢复副本。若提示遗留 `.clear-pending`，先关闭相关实例并备份两份文件。原件缺失时可移除副本后缀恢复，原件存在时请先比较。

## 支持语言

LuaLS 默认将日志、索引和元数据写入 `stdpath("cache")/lua_ls/`，支持只读安装目录。可用环境变量 `LLS_LOG_PATH` 和 `LLS_META_PATH` 分别指定路径。

- **主力 LSP**（`PATH` 中存在自动挂载，`:Lsp info` 查看）：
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
vim.g.inkstone_ai_debounce_ms = 3000                 -- 自动分析基础等待时间。编辑使结果过期后延长至 2 倍、4 倍，成功后恢复
-- vim.g.inkstone_ai_model = "gemini-pro-orchestrator-neon" -- 默认模型（Orchestrator），设为 "" 跟随后端，可用 <leader>am 切换
vim.g.inkstone_ai_context_budget = 200000            -- AI 上下文预算（字符数）
-- vim.g.inkstone_ai_quota_timeout_ms = 12000         -- AI 配额查询单次超时（毫秒，超时或失败自动重试一次）
-- vim.g.inkstone_ai_session_token_limit = 200000    -- Chat 会话 token 警戒上限（未设时跟随 ACP 上报窗口）
-- vim.g.inkstone_ai_auto_compact_pct = 90           -- Chat 达上下文占比阈值时自动压缩（0/false 关闭）
-- vim.g.inkstone_ai_chat_default_mode = "ask"       -- AI Chat 新会话默认模式：ask（只读）/ agent（审批读写）/ auto（自动放行常规操作）
vim.g.inkstone_ai_rules_max_chars = 10000            -- 自动注入项目规则上限（字符数）
vim.g.inkstone_ai_org_context = true                 -- 自动注入工程 Org 与 :INKSTONE-AI: 偏好
vim.g.inkstone_ai_org_max_chars = 3000               -- Org 上下文上限（字符数）
-- vim.g.inkstone_acp_cmd = { "agy", "acp", "--stdio" } -- auto 模式下固定 ACP 后端
-- vim.g.inkstone_dev_cmd = { "codex" } -- auto 模式下单独固定开发抽屉后端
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
