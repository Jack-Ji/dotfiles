# Inkstone 体验反馈与改进清单

> 由 `inkstone.plugins.telemetry` 自动收集与分析生成（诊断事件保留原始路径、错误、调用栈和建议标题，近期样本用于 AI 自诊）。

- **更新时间**：2027-01-02 14:04:56
- **累计会话**：249 次（上次 AI 分析：2027-01-02 14:04:56）
- **修复进度**：待处理 0（Bug 0 · 改进 0 · 笔记 0）｜待确认 0｜已修复 311
- **自动分析阈值**：errors ≥ 3 · frictions ≥ 8 · notes ≥ 2 · sessions ≥ 5（冷却 1800s）

## 待处理 Bug

_暂无待处理 Bug。_

## 体验改进建议

_暂无待处理改进建议。_

## 随手体验笔记

_暂无待处理笔记（使用 `:InkstoneNote <一句话>` 记录）。_

## 关键使用指标摘要

- **启动耗时**：平均 `66ms` / 峰值 `113ms`（采样 20 次）
- **AI 调用**：analyze=107 · review=4 · chat=50 · cancel=7 · parse_fail=9 · acp_err=7 · quota=1（平均耗时 `62530ms` / 峰值 `334165ms`）
- **AI 建议采纳**：采纳 13 (54%) · 回退 9 (38%) · 忽略 2 (8%)
- **LSP**：attach=190 · 异常退出=0
- **高频未匹配 `<Space>` 组合**：`<Space>ng` (x10)、`<Space>;` (x6)、`<Space><C-P>` (x4)、`<Space>ao` (x4)、`<Space>no` (x4)、`<Space>a` (x3)、`<Space>ad` (x3)、`<Space>ai` (x3)、`<Space>f:` (x3)、`<Space>j` (x3)
- **模块错误分布**：`core` (x60)、`ui` (x35)、`ai` (x11)、`lsp` (x10)、`org` (x9)、`cursor` (x4)、`git` (x3)、`acp` (x2)、`telemetry` (x1)
- **高频功能使用**：`ai_list` (x163)、`ai_chat` (x140)、`ai_refactor` (x19)

## 已处理归档

### [x] #147 [P1] `kaiju` Kaiju 上游接口/MCP 更新待适配 (ed1a1ff..6a000ba)
- **依据**：已自动快进更新 (ff-only)（+45 commits，ed1a1ff..6a000ba）；Plugin/API: src/engine/ui/panel.go, src/engine/ui/scroll_nodes.go, src/engine/ui/ui.go, src/platform/windowing/backend_linux.go, src/platform/windowing/clipboard_linux.go, src/platform/windowing/drag_data.go, ...(+21)；Commits: 6a000bab7 Merge pull request #1039 from Jsewill/test/embedded-shaders, 9ce5dd5f6 Merge pull request #1040 from Jsewill/fix/cinematic-motion-descriptors, f9f703c97 Merge Kaiju master into the particle motion descriptor fix, 68f3e2630 Merge pull request #1030 from Jsewill/fix/temporal-upscale-stability, c4b0bf2cf Match cinematic particle motion descriptors to color draws, ...(+7)
- **原因分析**：本地 Kaiju 源码已快进更新，上游改动涉及 MCP 或 Go 插件/输入接口，请复核 Inkstone 适配。
- **建议方案**：使用 kaiju-upstream-sync 技能核对变更并适配 nvim/kaiju/ 与 nvim/lua/inkstone/plugins/kaiju.lua，跑完 Go/Lua 回归后执行 ./nvim/install.sh --kaiju 并在 Kaiju 编辑器中重编译。
  - **处理说明**：已适配 Linux Wayland/X11 的 XKB 文本输入，保留快捷键顺序并避免重复上屏，MCP 无需调整（commit 775cf8f）。已同步插件并重编译 kaijuengine.com。嵌入式 Neovim 输入回归及全套 14 项通过，真实 IBus 测试跳过。请重启 Kaiju 编辑器，验收组合重音、中文输入和 Ctrl 快捷键。
- **历史记录**：
  - [2027-01-02 11:33:22] 提出: Kaiju 上游接口/MCP 更新待适配 (ed1a1ff..6a000ba)
  - [2027-01-02 11:33:22] 修复: 已适配 Linux Wayland/X11 的 XKB 文本输入，保留快捷键顺序并避免重复上屏，MCP 无需调整（commit 775cf8f）。已同步插件并重编译 kaijuengine.com。嵌入式 Neovim 输入回归及全套 14 项通过，真实 IBus 测试跳过。请重启 Kaiju 编辑器，验收组合重音、中文输入和 Ctrl 快捷键。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-02 11:45:09

### [x] #148 [P2] `ai` L1 聚焦首轮等待首响应耗时偏高
- **依据**：codex-acp 自动聚焦首轮中，4 次 low 推理、6055 字符提示、输入 10126–10535 tokens、缓存读取 6144 tokens 的成功请求，首响应耗时 6289–9982 ms，生成仅 50–694 ms，排队均为 0，编辑至结果耗时 12672–16965 ms。对应其中 3 个会话的第二轮首...
- **原因分析**：这些首轮请求的主要耗时集中在首响应之前，继续压缩生成内容的收益有限。第二轮输入规模和缓存条件不同，目前无法区分会话初始化、提示处理与后端等待各自的影响。
- **建议方案**：细分记录 ACP 会话准备、请求发送及首个有效响应的耗时，按相同后端、推理档位、输入规模和缓存条件比较首轮表现。确认初始化开销后再评估会话预热或复用，暂时保持现有轮换和上下文上限。
  - **处理说明**：已分开记录会话准备与复用、排队、派发准备、发送和首个有效响应，忽略空分片（commit 7e46398）。4 条同条件历史样本首响应中位数 8927 ms，排队均为 0。模拟 ACP 与完整回归 14/14 通过。保留轮换和上下文上限，待新样本确认耗时分布。
- **历史记录**：
  - [2027-01-02 11:42:20] 提出: L1 聚焦首轮等待首响应耗时偏高
  - [2027-01-02 11:42:20] 修复: 已分开记录会话准备与复用、排队、派发准备、发送和首个有效响应，忽略空分片（commit 7e46398）。4 条同条件历史样本首响应中位数 8927 ms，排队均为 0。模拟 ACP 与完整回归 14/14 通过。保留轮换和上下文上限，待新样本确认耗时分布。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-02 11:45:06

### [x] #144 [P1] `kaiju` Kaiju 上游接口/MCP 更新待适配 (5165cfe..ed1a1ff)
- **依据**：已自动快进更新 (ff-only)（+21 commits，5165cfe..ed1a1ff）；MCP/Actions: src/editor/automation/extension_api.go, src/editor/automation/operation_schema.go, src/editor/automation/operations.go, src/editor/automation/preview.go, src/editor/automation/production.go, src/editor/automation/workspace.go, ...(+3)；Plugin/API: src/editor/editor.go, src/editor/editor_game_interface.go, src/editor/editor_plugin_validation.go, src/editor/editor_workspace/animation_workspace/assets.go, src/editor/editor_workspace/animation_workspace/checks.go, src/editor/editor_workspace/animation_workspace/cue_trace.go, ...(+223)；Commits: ed1a1ff30 Fix localized editor layouts across all built-in workspaces, 19d5ecfe9 Localize editor tooltips, preset metadata, diagnostics and generated reports, b3b2794c0 Localize Stage, shared dialogs and all built-in editor workspaces for EPHIGS, cc6f74bbe Add shared localization, EPHIGS editor pilot and desktop text input, 528145978 Open assets in their workspaces from the Content and Stage context menus, ...(+7)；#F1（合并 #145，2027-01-01 22:43:09）：1798814489 的 rebuild failed 事件显示源码打包成功，随后 embed_src 报 error obtaining VCS status: exit status 128。25 秒后，上游适配条目 (5165cfe..ed1a1ff) 新增未处理追问 #F1「:kaiju rebuild失败」。
- **原因分析**：本地 Kaiju 源码已快进更新，上游改动涉及 MCP 或 Go 插件/输入接口，请复核 Inkstone 适配。
- **建议方案**：使用 kaiju-upstream-sync 技能核对变更并适配 nvim/kaiju/ 与 nvim/lua/inkstone/plugins/kaiju.lua，跑完 Go/Lua 回归后执行 ./nvim/install.sh --kaiju 并在 Kaiju 编辑器中重编译。
  - **处理说明**：`:Kaiju info` 显示实际渲染器及重启偏好（commit 0033869）。现有 Go 工作区与按键接口可用。Go 插件测试及全量回归 14/14 通过，已同步插件并以 `-buildvcs=false` 重编译编辑器。请重启 Kaiju 后核对显示。
- **追问记录**：
  - [x] #F1 [2027-01-01 22:41:54] :kaiju rebuild失败
    - 处理 [2027-01-01 22:48:53]：外部构建和编辑器内插件重编译均对临时源码传入 `-buildvcs=false`，避免 Git 版本戳读取失败（commit b259e92）。已同步插件并重编译，提取内置源码后二次构建通过，Go 专项及全量回归 14/14 通过。请重启 Kaiju 后验收 `:Kaiju rebuild` 的自动重启流程。 自诊重复项 #145 已合并，新增父问题和追问关联校验（commit 6a96f26）。已验证重复证据、歧义及验收状态保护，全量回归 14/14 通过。
  - [x] #F2 [2027-01-02 00:55:54] 经过KinstoneReload，rebuild仍然失败
    - 处理 [2027-01-02 01:01:55]：Linux 嵌入模式检测到宿主已被替换时会拦截重编译，其他环境遇到 VCS 状态错误也会提示重启（commit bd50b79）。已核实运行中的旧宿主缺少 `-buildvcs=false`，Lua 重载无法更新宿主。插件已同步，编辑器已重编译并核验内置参数。Go 专项及全量回归 14/14 通过。请保存工作、完全退出并重启 Kaiju，再验收 `:Kaiju rebuild` 自动重启。
- **状态**：`done` · 类型 `improvement` · 出现 2 次 · 更新于 2027-01-02 01:04:56

### [x] #146 [P2] `ai` L1 首轮聚焦后续分析恢复全量生成，编辑期间结果仍频繁过期
- **依据**：具备完整分类字段的自动 L1 中，聚焦首轮成功 4 次、额度耗尽 1 次，无 edited 过期；非聚焦后续轮次 10 次中 4 次因编辑过期。会话 3bbfc305b6909c24 第 2、3、5、8 轮成功生成耗时分别为 15871、14612、16026、16221 ms，缓存读取从 16554 增...
- **原因分析**：后续轮次在缓存持续增长时仍需约 15 至 16 秒生成，连续过期后的防抖进一步增加反馈等待。现有首轮聚焦优化尚未覆盖这一场景。仅有一次完整轮换，缺乏调整会话轮数的依据。
- **建议方案**：对连续 edited 过期后的自动重试尝试局部聚焦，稳定停顿后再恢复全量分析。按相近输入规模、后端、推理强度及缓存状态对照过期率、编辑至结果耗时和建议实际操作，保留手动分析策略及现有 l1_max_turns=8。
  - **处理说明**：连续两次因编辑过期后，自动 L1 重试聚焦最近修改的 120 行，停稳后按常规范围补查，手动分析及 8 轮上限不变（commit 10618a5）。全量回归 ./nvim/tests/run.sh 14/14 通过，500 行样本验证输入缩小、范围恢复及新编辑替换补查。已区分聚焦重试和补查样本，真实过期率、编辑至结果耗时及建议采纳效果待同条件样本验证。
- **历史记录**：
  - [2027-01-01 23:14:14] 提出: L1 首轮聚焦后续分析恢复全量生成，编辑期间结果仍频繁过期
  - [2027-01-01 23:14:14] 修复: 连续两次因编辑过期后，自动 L1 重试聚焦最近修改的 120 行，停稳后按常规范围补查，手动分析及 8 轮上限不变（commit 10618a5）。全量回归 ./nvim/tests/run.sh 14/14 通过，500 行样本验证输入缩小、范围恢复及新编辑替换补查。已区分聚焦重试和补查样本，真实过期率、编辑至结果耗时及建议采纳效果待同条件样本验证。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-02 00:53:22

### [x] #143 [P2] `agent_term` 将 Dev 终端入口统一收敛至 :AI dev
- **依据**：笔记 #196 明确要求将 :InkstoneDev 调整为 :AI dev。agent_term.lua:2621 独立注册现有命令，ai.lua:6557 已提供统一 AI 命令分派入口。
- **原因分析**：Dev 终端与其他 AI 功能采用不同的顶层命令，参数解析、补全及状态栏提示也分别维护。
- **建议方案**：将 Dev 参数处理提取为 agent_term 模块接口，由 :AI dev 分派，保留切换、强制重启、new、send、UUID 恢复及选区引用能力。移除旧命令，统一更新嵌套补全、状态栏提示、命令面板、速查表、文档和回归测试。
  - **处理说明**：开发抽屉已统一至 :AI dev，保留 new、send、选区、UUID 恢复及 dev! 重启，同步补全、命令面板与速查表（commit 74495f3）。真实 PTY 收发、取消发送、会话恢复、热重载和命令一致性验证通过，全量回归 14/14 通过。
- **关联笔记**：#196
- **历史记录**：
  - [2027-01-01 17:16:00] 提出: 将 Dev 终端入口统一收敛至 :AI dev
  - [2027-01-01 17:16:00] 修复: 已合并至笔记 #196
  - [2027-01-01 17:20:09] 修复: 已撤销自动归档，等待单独验收。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 17:21:12

### [x] #142 [P1] `kaiju` Kaiju 嵌入式环境无法识别已安装的 Codex 和 DSh
- **依据**：笔记 #197 反馈两个服务均显示未安装。近期另有一次「找不到 codex-acp」错误，但事件未标明是否处于嵌入式环境。
- **原因分析**：desktop.go 的 childEnv 继承宿主 PATH 并追加 Neovim 所在目录。kaiju.lua 的 extend_embedded_path 虽已补充部分安装目录，但 NVM 默认版本仅支持 node 和数字版本前缀，无法解析 lts/* 等别名。ai_backend.lua 通过 vim.fn.executable 检测命令，ai.lua 将检测失败统一显示为未安装。实际缺失的路径仍需核实。
- **建议方案**：对比普通终端与嵌入式 Neovim 的 PATH、codex-acp、dsh 和 node 解析结果，核实路径补全时机及 NVM 别名解析。补齐受信任的安装目录发现逻辑，在 switch 面板区分命令不可见与握手失败，并增加精简 PATH 下的跨平台回归测试。
  - **处理说明**：已补齐 Kaiju 嵌入进程缺失的 nvm 路径，保留宿主 PATH 优先级，切换面板提示缺失的命令（commit d037600）。本机精简 PATH 下验证 Codex、DSh 的 ACP 和 Dev 四个入口均由不可见变为可见，全量回归 14/14 通过。请在 Kaiju 内用 :AI switch 验收实际连接。
- **关联笔记**：#197
- **历史记录**：
  - [2027-01-01 17:16:00] 提出: Kaiju 嵌入式环境无法识别已安装的 Codex 和 DSh
  - [2027-01-01 17:16:00] 修复: 已合并至笔记 #197
  - [2027-01-01 17:20:09] 修复: 已撤销自动归档，等待单独验收。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2027-01-01 17:21:06

### [x] #141 [P2] `ui` 统一 Inkstone 视觉层级并改善弱对比文字与窗口边界
- **依据**：笔记 #191 要求整体审视视觉设计。colors/inkstone.lua:145–148 中浮窗正文与背景对比度约 10.73:1，边框仅 1.96:1，页脚约 4.01:1。第 485–490 行的一级和二级浮窗在 256 色模式下共用背景色 236。
- **原因分析**：深色背景与浅色正文已有良好可读性，但辅助文字、窗口边界和叠层背景的区分度不足。部分终端会进一步丢失浮窗层级，影响密集面板及多窗口场景中的焦点辨识。
- **建议方案**：系统盘点编辑区、侧栏、状态栏、弹窗及遮罩的背景、字体样式、线条和动画。统一正文、辅助信息、选中态与告警的颜色语义，优先将辅助文字对比度提升至 4.5:1、关键边界提升至 3:1。区分各层终端背景色，统一标题、留白和焦点提示，评估闪烁频率及减少动态效果的选项，并在真彩、256 色、16 色、透明背景及中英文混排下复核。
  - **处理说明**：已按 #191 建议完成 P1/P2/P3 视觉优化、模式感知光标与四层动画体系并建立 `nvim/VISUAL.md`（commit a718cac, 883a73c）：(1) 对比度与层级：提升弱文字、选中行匹配（`InkstonePickerMatchSel`）、`FloatBorder`/`PmenuThumb` 对比度，补齐 256/16/8 色回退与单调表面阶梯（`234->236->237->238`）、中性冰蓝 L3、`danger` 高危确认、宿主匹配滚动条及单焦点边框；(2) 光标设计：`guicursor` 绑定 Normal/Visual/Command/Insert/Replace/Terminal 语义色彩（与状态栏同源）并在 Kaiju Go 宿主实现 `mode_info_set.attr_id` 渲染与重载重绘；(3) 动画体系：统一 `platform.spinner_frames()`/`spinner_frame()` 单列转帧、落实单任务单主运动位（Feedback 诊断标签静态化 + extmark 改低对比 `InkstoneFeedbackDetail`）、未读有限脉冲（默认 3 周期后常亮）及 `vim.g.inkstone_reduced_motion` 全量静音（含 Yank/Put 高亮）。验证：`./nvim/tests/run.sh` 全量 14/14 通过（含 `kaiju_go`），文档行宽 `<= 200` 校验通过。尚需人工验收：执行 `:InkstoneReload`（Kaiju 宿主需同步插件并重编译编辑器）后在真实终端与 Kaiju 宿主复核观感、各模式光标色与减少动态效果体验。
- **关联笔记**：#191
- **历史记录**：
  - [2027-01-01 13:41:30] 提出: 统一 Inkstone 视觉层级并改善弱对比文字与窗口边界
  - [2027-01-01 13:41:30] 修复: 已按 #191 建议完成 P1/P2/P3 视觉优化并建立设计基准文档 `nvim/VISUAL.md`（commit a718cac）：(1) P1 提升辅助文字、选中行匹配（`InkstonePickerMatchSel`）、`LspInlayHint`/`CodeLens`、取消任务及忙碌文字对比度至 `>= 4.5:1`；(2) P2 统一 `FloatBorder`/`PmenuThumb`（`>= 3:1`）、256 色单调表面阶梯（`234->236->237->238`）、中性冰蓝 L3、`danger` 高危确认（L1/L2/L3）、宿主匹配滚动条及多窗单焦点强调；(3) P3 分化 Markdown H1–H3 粗体 / H4–H6 常规字重，统一 120ms/240ms 动效节奏、未读有限脉冲（默认 3 周期后常亮）并新增 `vim.g.inkstone_reduced_motion` 与 `vim.g.inkstone_term_colors`（16/8 色可正常回退）。验证：`./nvim/tests/run.sh` 全量 14/14 通过，文档行宽 `<= 200` 校验通过。尚需人工验收：执行 `:InkstoneReload` 后在真实终端（TrueColor / 256 色 / 透明背景及 80/140 列中文长文）复核观感、叠窗层级与减少动态效果体验。
  - [2027-01-01 13:50:45] 提出: 补齐模式感知光标设计（含 Kaiju 宿主 `attr_id` 渲染与重绘）、共享单列转帧、单任务单主运动位降噪、`reduced_motion` 跳过 Yank/Put 高亮及 `VISUAL.md` 第 5/6 节（commit 883a73c）。`./nvim/tests/run.sh` 全量 14/14 通过。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 14:08:22

### [x] #138 [P2] `ai` 后端额度耗尽后暂停自动分析并提示恢复方式
- **依据**：近期记录到 2 次明确的 usage limit 分析错误。codex-acp 的自动 L1 样本中另有两条 outcome=error、visible_chars=185 的记录，均未触发超时，缺少关联标识，无法确认是否对应同一批事件。
- **原因分析**：额度耗尽属于后端可用性问题。额度恢复前重复派发自动分析可能持续产生错误，增加无效请求和通知干扰。
- **建议方案**：识别明确的额度耗尽错误，为对应后端设置自动分析冷却状态，优先采用可靠的恢复时间，否则使用有限退避。合并重复通知并提示切换服务或手动重试，成功后清除冷却状态。独立记录额度错误，避免混入解析失败或超时统计。
  - **处理说明**：额度耗尽时按后端暂停自动分析并合并提示，优先按重置时间恢复，未知时退避 5 分钟。可用 `:AI switch` 切换或 `<leader>aa` 手动重试，成功即解除。额度事件独立关联分析轮次（commit 8b33439）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，已模拟排队、跨后端、到期和手动恢复，真实服务提示待验收。
- **历史记录**：
  - [2027-01-01 11:58:14] 提出: 后端额度耗尽后暂停自动分析并提示恢复方式
  - [2027-01-01 11:58:14] 修复: 额度耗尽时按后端暂停自动分析并合并提示，优先按重置时间恢复，未知时退避 5 分钟。可用 `:AI switch` 切换或 `<leader>aa` 手动重试，成功即解除。额度事件独立关联分析轮次（commit 8b33439）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，已模拟排队、跨后端、到期和手动恢复，真实服务提示待验收。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 12:00:21

### [x] #139 [P1] `telemetry` Feedback 主面板选中高亮受干扰，K 详情浮窗层次不清
- **依据**：Note #188 的追问 #F2（1798775378）指出，commit 0b14f0e 引入的问答交替底色破坏了主面板条目选择效果，K 详情浮窗与主面板颜色区分不足。
- **原因分析**：主面板和详情浮窗共用了问答分段背景规则，但主面板以条目选择为主，分段底色与选中高亮产生视觉冲突。二级浮窗也缺少独立的背景层次。
- **建议方案**：主面板取消问答交替底色，确保当前条目选中高亮完整可见。K 详情浮窗采用独立背景和边框高亮，保留内部一问一答的轻微交替底色。补充选中状态、详情浮窗及多轮历史的高亮回归测试。
  - **处理说明**：K 详情和追问参考浮窗改用独立蓝灰底与亮蓝边框，内部保留每轮问答交替底色（commit 5ba510e）。主面板选中修复见关联笔记。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，覆盖浮窗配色、多轮及多行历史，终端对比度待验收。
- **关联笔记**：#188
- **历史记录**：
  - [2027-01-01 11:58:14] 提出: Feedback 主面板选中高亮受干扰，K 详情浮窗层次不清
  - [2027-01-01 11:58:14] 修复: K 详情和追问参考浮窗改用独立蓝灰底与亮蓝边框，内部保留每轮问答交替底色（commit 5ba510e）。主面板选中修复见关联笔记。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，覆盖浮窗配色、多轮及多行历史，终端对比度待验收。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 11:59:45

### [x] #136 [P1] `ai` AI 服务切换支持不交接工作，明确处理在途请求
- **依据**：Note #189 明确要求增加不交接工作的选项。近期切换 dsh、auto、codex 共出现 5 次 ACP 正忙错误，涉及选择器和命令面板入口。
- **原因分析**：切换服务时需要区分工作交接与直接切换。在途请求还可能阻止切换，当前错误提示无法帮助用户完成选择。现有证据不足以认定交接本身导致 ACP 忙碌。
- **建议方案**：在现有服务切换流程中提供「交接工作」「不交接工作」「取消」选项。不交接时保留原会话历史，新后端使用独立会话，不注入旧工作上下文。若存在在途请求，明确提示并允许确认取消后切换，隔离旧请求的迟到回调。覆盖两个入口及切换失败后的状态恢复。
- **关联笔记**：#189
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 11:50:02

### [x] #135 [P2] `keymaps` 高频未匹配的半角分号缺少命令面板引导
- **依据**：<Space>; 累计未匹配 8 次，最近事件仍有出现。<Space>：累计 4 次，已有全角冒号纠偏提示。
- **原因分析**：core/keymaps.lua 的未匹配组合提示表覆盖全角冒号，但未覆盖与英文冒号共用物理按键的半角分号。
- **建议方案**：为 <Space>; 增加提示，引导使用 <leader>: 打开命令面板。沿用现有未匹配提示机制，保留原有快捷键入口。
  - **处理说明**：误按 <Space>; 时提示用 <leader>: 打开命令面板。已验证提示且未增加快捷键。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 0f6a024）。
- **历史记录**：
  - [2027-01-01 11:20:56] 提出: 高频未匹配的半角分号缺少命令面板引导
  - [2027-01-01 11:20:56] 修复: 误按 <Space>; 时提示用 <leader>: 打开命令面板。已验证提示且未增加快捷键。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 0f6a024）。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 11:37:21

### [x] #133 [P1] `ai` 聚焦分析仍存在高生成开销，需按后端控制推理成本
- **依据**：自动聚焦首轮、6117 字符提示、180000ms 空闲超时下，agy 两次成功生成耗时 57860/56776ms，输出 10477/10379 tokens，可见文本均仅 2 字符。codex-acp 成功样本生成耗时 647ms，输出 17 tokens。6791 字符提示下，agy 在生成 134315ms 后取消，已报告...
- **原因分析**：已有聚焦策略限制可见响应长度，但无法限制不可见的生成开销。不同后端输入用量和缓存命中存在差异，尚不能据此判断建议质量。dsh 的耗时主要集中在首响应阶段，也不宜直接比较生成耗时。
- **建议方案**：针对支持推理强度配置的后端，为自动聚焦分析试用低推理强度，手动分析保持原配置。按后端、输入规模和缓存命中分组验证编辑到结果耗时、超时率、输出限制触发率及实际采纳和回退情况。暂不调整轮换次数和 Chat 容量。
  - **处理说明**：自动聚焦首轮仅在 ACP 明确支持时临时选 low，完成后恢复原强度。模拟验证降档、拒绝降档、排队手动请求和恢复失败隔离。自诊按后端、输入规模、缓存和强度比较，实网耗时、用量与采纳率待积累样本。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 0112889）。
- **历史记录**：
  - [2027-01-01 11:20:56] 提出: 聚焦分析仍存在高生成开销，需按后端控制推理成本
  - [2027-01-01 11:20:56] 修复: 自动聚焦首轮仅在 ACP 明确支持时临时选 low，完成后恢复原强度。模拟验证降档、拒绝降档、排队手动请求和恢复失败隔离。自诊按后端、输入规模、缓存和强度比较，实网耗时、用量与采纳率待积累样本。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 0112889）。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 11:37:09

### [x] #134 [P1] `telemetry` 自诊事件窗口遗漏 AI 建议操作链，无法评估修复质量
- **依据**：Odin bug 累计应用 3 次、回退 3 次，另有 bug 和 security 各忽略 1 次。本次 recent_events 未包含任何 ai_applied、ai_reverted 或 ai_dismissed 事件，无法取得 finding_id、method 和 elapsed_sec。
- **原因分析**：telemetry.lua 已记录建议身份、回退方式和间隔，但自诊上下文统一截取最近 30 类去重事件，并共享 32768 字节预算。其他错误及长调用栈可能挤出建议操作记录，累计计数无法恢复对应关系。
- **建议方案**：为自诊摘要单独保留有界的 AI 操作记录，按 finding_id 配对应用和回退，保留文件类型、类别、操作方式、间隔及关联会话轮次。明确标记缺失配对，避免根据撤销次数推断用户意图。
  - **处理说明**：自诊单独保留最近 24 条、最多 8192 字节的建议操作链。按 finding_id 配对应用和回退，标注缺失配对，保留操作方式、间隔及来源轮次。长日志挤压、缺失配对和跨重启回归通过。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 303e5f0）。
- **历史记录**：
  - [2027-01-01 11:20:56] 提出: 自诊事件窗口遗漏 AI 建议操作链，无法评估修复质量
  - [2027-01-01 11:20:56] 修复: 自诊单独保留最近 24 条、最多 8192 字节的建议操作链。按 finding_id 配对应用和回退，标注缺失配对，保留操作方式、间隔及来源轮次。长日志挤压、缺失配对和跨重启回归通过。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 303e5f0）。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 11:36:29

### [x] #131 [P1] `acp` DSh 服务切换反复超时，握手检查共用过短期限
- **依据**：近期 3 组 DSh 服务切换超时事件累计 4 次，最新调用栈指向 acp.lua:1900。源码中普通 ACP 请求默认超时 30000ms，服务切换却限制在 10000ms 内。
- **原因分析**：M.switch() 为进程启动、initialize、session/new 及所有候选服务共用一个最多 10 秒的定时器。任一阶段耗时较长都会终止整个切换，现有错误信息无法区分具体阻塞阶段。
- **建议方案**：分别记录进程启动、初始化和会话创建耗时，允许切换检查使用已配置的 ACP 请求超时，保留整体期限与取消机制。超时提示注明服务、阶段和实际耗时，补充慢握手及失败后原连接仍可用的回归测试。
  - **处理说明**：ACP 忙时改为空闲后自动重载，避免继续使用旧超时逻辑（commit e894337）。此前菜单和切换默认等待 30 秒，超时显示服务、阶段、耗时及已识别的错误类别（commit 1e9e036）。本机 dsh 模拟两次模型列表超时后约 11 秒切换成功，隔离 PATH 全量回归 14 项通过，待实网验收。
- **追问记录**：
  - [x] #F1 [2026-12-31 22:05:22] 尝试切换仍然未成功
    - 处理 [2026-12-31 22:08:42]：最近失败栈仍指向旧版第 1900 行。用旧模块在途请求验证补载后，本机 dsh 模拟两次模型查询超时，10.9 秒切换成功。隔离 PATH 全量 14 项通过，实网待验收（commit e894337）。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2027-01-01 00:23:39

### [x] #132 [P1] `ai` L1 首轮生成耗时过长，需控制自动分析输出规模
- **依据**：19 次成功的 3000ms 防抖首轮分析中，16 次 edit_to_result_ms 超过 180 秒，最高 337166ms，输出最高 57858 tokens。另有 3 次请求在约 180 秒报错，近期 session/prompt 超时事件累计 6 次。会话 2fef59fbda26410d 三轮请求分别耗时 298830、21795、19222ms...
- **原因分析**：成功首轮排队均为 0ms，首响应约 4.6 至 7.5 秒，主要耗时集中在生成阶段。同一会话第二轮尚未命中缓存便已明显提速，输出规模值得优先排查。3000ms 防抖样本没有 edited 过期，两次 edited 均来自 40/80ms 短防抖会话，连续过期后 160ms 防抖即成功。当前没有完整轮换记录，Chat 高危及临界命中均为 0，无充分依据调整轮换次数或会话容量。
- **建议方案**：收紧自动 L1 首轮分析范围，优先检查变更区域及必要上下文，限制建议数量、解释长度和替换代码规模。区分记录可见响应长度、模型报告输出量及实际生效的超时配置，按相同后端和输入规模比较生成耗时、超时率及建议质量。暂时维持现有防抖策略、l1_max_turns=8 和 chat_session_token_limit=200000。
  - **处理说明**：自动 L1 首轮聚焦最近修改附近的 120 行，最多 3 条建议，超长替换整段舍弃，超过 4096 个可见字符请求取消并保留原诊断。分开记录可见字符、模型用量、超时配置和建议反馈（commit ed6f1a7）。同一 500 行样例、同一模拟后端各测 3 次，提示从 15516 降至 4603 字符，均保留除零修复且无超时。隔离 PATH 全量 14 项通过，真实生成耗时、超时率与质量待同后端同规模样本验收。
- **历史记录**：
  - [2026-12-31 22:14:07] 提出: L1 首轮生成耗时过长，需控制自动分析输出规模
  - [2026-12-31 22:14:07] 修复: 自动 L1 首轮聚焦最近修改附近的 120 行，最多 3 条建议，超长替换整段舍弃，超过 4096 个可见字符请求取消并保留原诊断。分开记录可见字符、模型用量、超时配置和建议反馈（commit ed6f1a7）。同一 500 行样例、同一模拟后端各测 3 次，提示从 15516 降至 4603 字符，均保留除零修复且无超时。隔离 PATH 全量 14 项通过，真实生成耗时、超时率与质量待同后端同规模样本验收。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-31 22:28:29

### [x] #130 [P1] `kaiju` Kaiju 上游接口/MCP 更新待适配 (dcb6573..5165cfe)
- **依据**：已自动 git pull --ff-only（+78 commits，dcb6573..5165cfe）；MCP/Actions: src/editor/automation/baked_gi.go, src/editor/automation/extension_api.go, src/editor/automation/lighting.go, src/editor/automation/material.go, src/editor/automation/operation_schema.go, src/editor/automation/operations.go, ...(+7)；Plugin/API: src/editor/editor_workspace/lighting_workspace/bake_probes.go, src/editor/editor_workspace/lighting_workspace/gi.go, src/editor/editor_workspace/lighting_workspace/lighting.go, src/editor/editor_workspace/lighting_workspace/probe_review.go, src/editor/editor_workspace/material_workspace/inspector.go, src/editor/editor_workspace/material_workspace/palette.go, ...(+37)；Commits: 5165cfe0f Reduce TAA sparkle and fix static surface flicker during animation (#956), 29f78ba05 Merge pull request #1014 from Jsewill/test/scroll-paint-lifetime, a268b5641 Run the Stage transform precision regression test in F64 CI, fbb7b644b Merge branch 'master' of https://github.com/KaijuEngine/kaiju, 21a7e2359 Merge pull request #1019 from Jsewill/fix/stage-color-precision, ...(+7)
- **原因分析**：本地 Kaiju 源码已快进更新，上游改动涉及 MCP 或 Go 插件/输入接口，请复核 Inkstone 适配。
- **建议方案**：使用 kaiju-upstream-sync 技能核对变更并适配 nvim/kaiju/ 与 nvim/lua/inkstone/plugins/kaiju.lua，跑完 Go/Lua 回归后执行 ./nvim/install.sh --kaiju 并在 Kaiju 编辑器中重编译。
  - **处理说明**：调整结论：代码无破坏性适配调整；流程已按 `#F2` 更新为「每条反馈独立本地 commit 并关联问题号与短哈希」（`commit 231bfea`），同步更新 `AGENTS.md`、`inkstone-dev/SKILL.md`、`feedback.md`、`kaiju-upstream-sync/SKILL.md` 与 `DESIGN.md`（仍不自动推送）。已执行：插件同步（`./nvim/install.sh --kaiju`）与 `/home/jack/dev/kaiju/kaijuengine.com` 重编译（Kaiju 仓库保持干净）。验证：Go 单测 15 PASS / 1 SKIP、`./nvim/tests/run.sh` 8 套 Lua 回归全通过。人工体验：重启 Kaiju 编辑器加载新二进制。
- **追问记录**：
  - [x] #F1 [2026-12-31 11:31:06] 适配结果总结输出不清晰，要明确说明做了哪些调整工作，而不是罗列一大堆细节出来；实际上，其它feedback问题的修复输出也有类似问题，缺少对工作的梳理，直接给出一大堆细节来
    - 处理 [2026-12-31 11:41:00]：已重写 #130 处理说明，明确突出调整结论、执行动作与验证结果，并更新 .agents/skills/kaiju-upstream-sync/SKILL.md 第 5 步约束后续上游同步输出简洁清晰。后续追问补充的「其它 feedback 问题修复输出同样需先梳理结论再给要点」已记录，若需统一约束到 `.agents/skills/inkstone-dev/playbooks/feedback.md` 可确认后一并沉淀。
  - [x] #F2 [2026-12-31 11:44:49] 后续feedback的处理，每条问题解决后都单独commit，commit编号与问题编号建立关联，如此可确保feedback中输出简介清晰，同时又可通过commit编号准确得知修改细节
    - 处理 [2026-12-31 11:52:00]：已建立单问题独立本地 commit 并关联问题号与短哈希的反馈流程（`commit 231bfea`），同步更新 `AGENTS.md`、`inkstone-dev/SKILL.md`、`feedback.md`、`kaiju-upstream-sync/SKILL.md` 与 `DESIGN.md`（仍不自动推送）。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-31 11:55:14

### [x] #129 [P1] `kaiju` Kaiju 上游接口/MCP 更新待适配 (373037f..dcb6573)
- **依据**：已自动 git pull --ff-only（+18 commits，373037f..dcb6573）；MCP/Actions: src/editor/automation/extension_api.go, src/editor/automation/workspace.go, src/editor/editor_actions_build.go, src/editor/editor_mcp.go；Plugin/API: src/editor/editor.go, src/editor/editor_game_interface.go, src/editor/editor_plugin_data.go, src/editor/editor_plugin_rebuild.go, src/editor/editor_plugin_trial.go, src/editor/editor_workspace/content_workspace/content_loader.go, ...(+10)；Commits: dcb6573a6 Merge renderer optimizations with reversed-Z and preserve Stage orbit performance, 3bd59869b Reduce project opening overhead and offer faster Stage previews on slow GPUs, b1ab96455 Reduce project opening overhead and offer faster Stage previews on slow GPUs, 68e2f387f Merge pull request #1002 from KaijuEngine/reversed-z, 75a4d1b6e Fix D3D12 selection outlines, WARP depth collisions and F64 camera tests, ...(+7)
- **原因分析**：本地 Kaiju 源码已快进更新，上游改动涉及 MCP 或 Go 插件/输入接口，请复核 Inkstone 适配。
- **建议方案**：使用 kaiju-upstream-sync 技能核对变更并适配 nvim/kaiju/ 与 nvim/lua/inkstone/plugins/kaiju.lua，跑完 Go/Lua 回归后执行 ./nvim/install.sh --kaiju 并在 Kaiju 编辑器中重编译。
  - **处理说明**：已核对 `373037f..dcb6573`（+18 commits）全部 MCP、Actions、插件与工作区接口改动：`nvim/kaiju/` 所用 Go 插件/工作区/`UnsavedWorkspace`/纹理/输入接口无破坏性变更。已适配新增 MCP 能力并补齐细节：(1) `kaiju.lua` 与 `statusline.lua` 新增 `:Kaiju rebuild`（对接 `3e978f733` 的 `editor.rebuildPlugins`，始终经 `ui.confirm` 二次确认并在嵌入标签页占用焦点被拦截时给出切换提示）及 `:Kaiju playtest [1..600]`（对接 `4375f9627` 的 `timeoutSeconds`）；(2) 修复 `extract_task_id()` 优先提取 Kaiju 实际返回的 `jobId`/`job_id`（兼容 `taskId`）；(3) `rebuild_kaiju_editor.go` 对齐上游 `editor_plugin_data.go` 跳过根级 `.cache` 与 `src.zip`；(4) 同步更新 `verify_kaiju.lua`、`DESIGN.md` 与 `KAIJU.md`（行宽 <= 200）。验证结果：`go -C nvim/kaiju test -v -tags=editor,debug,rawsrc,filedrop ./...`（14 PASS / 1 SKIP IBus）与 `go vet` 通过，`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过，已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重编译更新 `/home/jack/dev/kaiju/kaijuengine.com`。尚需人工体验：重启 Kaiju 编辑器并在 Settings -> MCP 开启 Allow plugin rebuilds and editor restarts 后实测 `:Kaiju rebuild` 重启流程。
- **历史记录**：
  - [2026-12-31 00:36:00] 提出: Kaiju 上游接口/MCP 更新待适配 (373037f..dcb6573)
  - [2026-12-31 00:36:00] 修复: 已核对 `373037f..dcb6573`（+18 commits）全部 MCP、Actions、插件与工作区接口改动：`nvim/kaiju/` 所用 Go 插件/工作区/`UnsavedWorkspace`/纹理/输入接口无破坏性变更。已适配新增 MCP 能力并补齐细节：(1) `kaiju.lua` 与 `statusline.lua` 新增 `:Kaiju rebuild`（对接 `3e978f733` 的 `editor.rebuildPlugins`，始终经 `ui.confirm` 二次确认并在嵌入标签页占用焦点被拦截时给出切换提示）及 `:Kaiju playtest [1..600]`（对接 `4375f9627` 的 `timeoutSeconds`）；(2) 修复 `extract_task_id()` 优先提取 Kaiju 实际返回的 `jobId`/`job_id`（兼容 `taskId`）；(3) `rebuild_kaiju_editor.go` 对齐上游 `editor_plugin_data.go` 跳过根级 `.cache` 与 `src.zip`；(4) 同步更新 `verify_kaiju.lua`、`DESIGN.md` 与 `KAIJU.md`（行宽 <= 200）。验证结果：`go -C nvim/kaiju test -v -tags=editor,debug,rawsrc,filedrop ./...`（14 PASS / 1 SKIP IBus）与 `go vet` 通过，`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过，已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重编译更新 `/home/jack/dev/kaiju/kaijuengine.com`。尚需人工体验：重启 Kaiju 编辑器并在 Settings -> MCP 开启 Allow plugin rebuilds and editor restarts 后实测 `:Kaiju rebuild` 重启流程。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-31 01:02:26

### [x] #128 [P1] `kaiju` Kaiju 上游接口/MCP 更新待适配 (868fe30..373037f)
- **依据**：已自动 git pull --ff-only（+49 commits，868fe30..373037f）；Plugin/API: src/editor/editor.go, src/editor/editor_workspace/common_workspace/tooltip.go, src/editor/editor_workspace/settings_workspace/inspector.go, src/editor/editor_workspace/settings_workspace/settings_workspace.go, src/editor/editor_workspace/settings_workspace/ui_scale.go, src/engine/ui/input.go, ...(+7)；Commits: 373037f66 Merge pull request #989 from Jsewill/fix/update-linked-poses, 5b20a9a55 Merge pull request #992 from Jsewill/feature/linux-rv64-dynlib, fe125280d Merge master into Linux RISC-V dynlib support, 75417afa7 Merge pull request #1000 from Jsewill/perf/spatial-resolve, 1eff63e26 Merge pull request #990 from Jsewill/fix/motion-image-alpha, ...(+7)
- **原因分析**：本地 Kaiju 源码已快进更新，上游改动涉及 MCP 或 Go 插件/输入接口，请复核 Inkstone 适配。
- **建议方案**：使用 kaiju-upstream-sync 技能核对变更并适配 nvim/kaiju/ 与 nvim/lua/inkstone/plugins/kaiju.lua，跑完 Go/Lua 回归后执行 ./nvim/install.sh --kaiju 并在 Kaiju 编辑器中重编译。
  - **处理说明**：已核对 `868fe30..373037f` 上游全部变更：无 MCP 或插件接口破坏性改动；已移除 POSIX 专属的 `rebuild_kaiju_editor.sh`，替换为跨平台纯 Go 工具 `.agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.go`（零 bash/python/cp 依赖，支持 Linux/macOS/Windows 插件目录与 `.exe` 运行中原子替换，`go.mod` `replace` 路径使用 `strconv.Quote` 兼容空格与盘符），已通过 `go vet` 及带空格插件路径 `-dry-run` 测试，并同步更新 `SKILL.md` 第 4 步。
- **追问记录**：
  - [x] #F1 [2026-12-30 09:06:49] 没有自动编译更新kaijuengine.com；后续将其作为同步处理工作的一部分
    - 处理 [2026-12-30 10:25:00]：新增重编译脚本自动将已启用原生 Go 插件打包编入 `kaijuengine.com`（保持 Kaiju 仓库干净），并写入 `kaiju-upstream-sync/SKILL.md` 标准流程；本次已重新编译更新 `/home/jack/dev/kaiju/kaijuengine.com`。
  - [x] #F2 [2026-12-30 10:47:28] 没有充分考虑跨平台，该sh脚本是否适用于非linux系统？
    - 处理 [2026-12-30 10:55:00]：已移除 POSIX 专属的 `rebuild_kaiju_editor.sh`，替换为跨平台纯 Go 工具 `.agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.go`，通过 `go vet` 与 `-dry-run` 校验。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-30 11:12:35

### [x] #127 [P2] `lsp` gopls 缺少包元数据时连续弹出 InlayHint 错误
- **依据**：53 秒内 Kaiju 工程的 build/editor.go、build/generator.go、main.ed.dbg.go、main.ed.sources.go 分别触发一次 getting file for InlayHint: no package metadata。gopls 累计附着 32 次，异常退出 0 次。
- **原因分析**：gopls 对缺少包元数据的文件无法提供内联提示，错误经 Neovim LSP handler 直接进入 vim.notify。连续浏览此类文件会重复打断操作。现有证据不足以区分构建标签排除、工作区配置异常或索引尚未完成。
- **建议方案**：针对 gopls 的该类 InlayHint 错误按客户端和工作区限频，首次保留可操作提示，引导检查 go.work、模块根目录及构建标签。保留完整遥测，允许元数据恢复后正常请求，并补充其他 LSP 错误不受影响的回归测试。
  - **处理说明**：在 `lsp.lua` 为 `gopls` 注册专属 `textDocument/inlayHint` 处理器，对 `no package metadata` 错误按 `(client_id, root_dir)` 限频（300s 冷却），首次提示检查 `go.work`、模块根目录或构建标签（`//go:build`）。全部原始错误以 `lsp_inlay_hint_no_metadata` 保留遥测且不重复产生 `notify_warn`，同时调用 `on_inlayhint` 清理 `active_request` 确保元数据恢复后可继续请求。已补充 `verify_feedback.lua` 回归覆盖限频、多客户端隔离、冷却到期、元数据恢复及其他 LSP 错误透传。
- **历史记录**：
  - [2026-12-29 12:32:58] 提出: gopls 缺少包元数据时连续弹出 InlayHint 错误
  - [2026-12-29 13:55:00] 修复: 为 gopls 的 textDocument/inlayHint 增加按客户端和工作区限频，保留完整遥测与元数据恢复，补充回归测试。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-29 14:06:19

### [x] #126 [P2] `kaiju` 命令面板和速查表缺少 Kaiju，状态栏未显示工程 MCP 连接状态
- **依据**：用户在 `<leader>:` 和 `<leader>?` 中找不到 Kaiju 命令，需要查看当前 MCP 状态。
- **原因分析**：仅注册了 Ex 命令，未接入共享的命令元数据，也没有异步检查编辑器会话。
  - **处理说明**：统一为 `:Kaiju`，接入命令搜索、速查表两页、提示和补全。状态栏显示异步工程匹配结果。八组隔离回归通过，并在 Linux 编辑器中核对了真实 MCP 在线显示。后续审核加固：修复 `return actions.run(...)` 返回任务 ID、`telemetry.lua` `/kaiju/` 路径误归因与 `acp.lua` `prepare_session` 异常/竞态防护；补齐令牌脱敏、在途进程回收、结果浮窗/`ui.confirm` 交互、未保存缓冲区提示、`WinEnter` `:lcd` 刷新及扩展回归测试。
- **历史记录**：
  - [2026-12-29 12:24:44] 提出: 命令面板和速查表缺少 Kaiju，状态栏未显示工程 MCP 连接状态
  - [2026-12-29 12:24:44] 修复: 统一为 `:Kaiju`，接入命令搜索、速查表两页、提示和补全。状态栏显示异步工程匹配结果。八组隔离回归通过，并在 Linux 编辑器中核对了真实 MCP 在线显示。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-29 13:52:37

### [x] #125 [P2] `telemetry` 同一次计时快照异常经命令面板和 v:errmsg 重复计数
- **依据**：1798458861 的 Org 原始通知、1798458862 的 Command Palette 包装异常及同秒 v:errmsg 均包含相同的 clock.json 快照错误，共计 3 条，占 Org 累计 9 条错误的三分之一。
- **原因分析**：同一异常沿 vim.notify、命令面板执行错误及 v:errmsg 三条采集路径传播，包装前缀不同导致重复记录，放大模块错误统计。
- **建议方案**：对短时间内跨采集来源的错误提取规范化根消息，关联命令包装异常与原始通知，仅累计一次模块错误，保留原始调用栈和各传播来源。补充相同异常跨来源去重及独立重复异常正常计数的测试。
  - **处理说明**：按根消息关联 5 秒内的命令面板包装、:messages 和 v:errmsg，保留原始通知、调用栈与各传播来源。按实际报错格式验证三条记录只增加一次错误计数，独立调用点和超时后的新异常仍单独计数。
- **历史记录**：
  - [2026-12-28 20:01:39] 提出: 同一次计时快照异常经命令面板和 v:errmsg 重复计数
  - [2026-12-28 20:01:39] 修复: 按根消息关联 5 秒内的命令面板包装、:messages 和 v:errmsg，保留原始通知、调用栈与各传播来源。按实际报错格式验证三条记录只增加一次错误计数，独立调用点和超时后的新异常仍单独计数。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-28 20:18:16

### [x] #124 [P1] `org` 热重载无条件写入计时快照，保存失败后仍可能报告计时成功
- **依据**：1798458861 至 1798458862 出现 3 条关联错误，调用链为 InkstoneReload → teardown → save_clock → Snapshot changed or unreadable。org.lua:4042、3257、3317 均未检查保存结果。
- **原因分析**：teardown 只要加载过计时状态就重新写入 clock.json，其他实例更新快照或原快照不可读时会触发版本保护。save_clock 未向调用方返回失败状态，开始和结束计时仍可能更新内存并提示成功，重载后存在未保存记录丢失的风险。
- **建议方案**：增加计时状态脏标记，未修改时跳过 teardown 写入。让 save_clock 返回明确结果，保存失败时保留待恢复状态并阻止虚假成功提示，区分快照冲突与读取失败，保留现有并发写入保护。补充双实例修改、损坏快照及保存失败后重载的回归测试。
  - **处理说明**：计时未改动时重载只读。任务回写前预检版本，持锁后复查，区分版本冲突和快照不可读。写入失败不再提示成功，状态栏标记未保存，热重载保留原版本并重试。已验证双实例、损坏快照、写入异常、锁占用、重试不重复记账及退出另存恢复副本。
- **历史记录**：
  - [2026-12-28 20:01:39] 提出: 热重载无条件写入计时快照，保存失败后仍可能报告计时成功
  - [2026-12-28 20:01:39] 修复: 计时未改动时重载只读。任务回写前预检版本，持锁后复查，区分版本冲突和快照不可读。写入失败不再提示成功，状态栏标记未保存，热重载保留原版本并重试。已验证双实例、损坏快照、写入异常、锁占用、重试不重复记账及退出另存恢复副本。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-28 20:17:50

### [x] #122 [P2] `ai` Odin 自动修复全部被回退，需补充质量诊断
- **依据**：Odin 文件累计应用 3 次、回退 3 次、忽略 2 次。bug 类建议应用 3 次、回退 3 次，security 类建议忽略 1 次。
- **原因分析**：现有汇总显示回退次数与应用次数相同，但缺少逐条关联及回退原因，无法区分错误修复、用户试用和主动撤销，样本量也不足以判定模型整体质量。
- **建议方案**：使用匿名建议 ID 关联应用、回退和忽略事件，记录应用至回退的时间及回退方式。优先复核 Odin 高频回退的建议类别，依据后续样本调整分析提示词和修复校验规则。
  - **处理说明**：用建议 ID 关联应用、回退和忽略，记录建议标题、类别、文件类型、回退耗时与方式。已验证 Odin 模拟事件以及跨重启面板回退。历史样本无法确认回退动机，暂不调整模型提示词。
- **历史记录**：
  - [2026-12-28 19:53:21] 提出: Odin 自动修复全部被回退，需补充质量诊断
  - [2026-12-28 19:53:21] 修复: 用建议 ID 关联应用、回退和忽略，记录建议标题、类别、文件类型、回退耗时与方式。已验证 Odin 模拟事件以及跨重启面板回退。历史样本无法确认回退动机，暂不调整模型提示词。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 19:55:02

### [x] #120 [P1] `ai` 连续编辑导致 L1 分析结果频繁过期
- **依据**：11 次带结果标记的 L1 请求中有 4 次 stale，占 36.4%。会话 4627a7f5a409e23d 前三轮连续过期，累计请求耗时 61.1 秒，第四轮才成功。前三轮排队仅 20 毫秒。
- **原因分析**：过期请求的主要耗时发生在模型响应和生成阶段。连续编辑期间重复发起分析，可能持续消耗推理资源并延迟有效结果。唯一具备连续成功轮次的会话中，第 1 至 2 轮请求耗时从 28063 降至 13953 毫秒，缓存读取从 11136 增至 22717。当前没有完整轮换证据支持调整轮次上限。
- **建议方案**：按缓冲区合并待分析版本，连续出现 stale 时自适应延长防抖，编辑稳定后仅提交最新版本，成功后恢复默认防抖。记录过期原因和连续次数，验证有效结果等待时间及 stale 比例。保持 l1_max_turns=8。
  - **处理说明**：按缓冲区合并编辑和保存，在途请求完成后仅分析最新版本。编辑导致过期后等待时间增至 2 倍、4 倍，成功复原，轮次上限仍为 8。模拟连续编辑、末尾追加和保存，验证过期原因、次数、等待时间与关闭自动分析。真实过期比例待后续样本验证。
- **历史记录**：
  - [2026-12-28 19:53:21] 提出: 连续编辑导致 L1 分析结果频繁过期
  - [2026-12-28 19:53:21] 修复: 按缓冲区合并编辑和保存，在途请求完成后仅分析最新版本。编辑导致过期后等待时间增至 2 倍、4 倍，成功复原，轮次上限仍为 8。模拟连续编辑、末尾追加和保存，验证过期原因、次数、等待时间与关闭自动分析。真实过期比例待后续样本验证。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 19:54:50

### [x] #123 [P1] `telemetry` 取消遥测数据脱敏，保留完整诊断上下文
- **依据**：笔记 #146 明确要求优先考虑修复和改进效果。近期 Org 的 6 次异常及 LSP 的 3 次异常均仅显示 runtime error，无法定位具体故障。
- **原因分析**：现有脱敏策略丢失了错误原文、源码位置和调用栈等关键诊断信息。此前开放的故障特征改进方案仍要求保留脱敏，与最新用户需求不符。
- **建议方案**：合并更新现有遥测故障特征改进项，取消采集、持久化及 AI 自诊摘要中的诊断信息脱敏，保留错误原文、调用栈、文件路径、行号、触发操作和 AI 建议标题。按实际异常特征聚合，保留代表性原始事件，采用数量及长度限制控制上下文规模，并验证采集到自诊的完整性。
  - **处理说明**：诊断事件保留错误原文、完整路径、调用栈、来源与建议标题。自诊按消息、来源和栈聚合，近期样本最多 30 组、合计 32 KiB。已验证不同调用点不合并，落盘、重载和自诊均保留诊断细节。旧记录中已丢失的原文无法还原。
- **关联笔记**：#146
- **历史记录**：
  - [2026-12-28 19:53:21] 提出: 取消遥测数据脱敏，保留完整诊断上下文
  - [2026-12-28 19:53:21] 修复: 诊断事件保留错误原文、完整路径、调用栈、来源与建议标题。自诊按消息、来源和栈聚合，近期样本最多 30 组、合计 32 KiB。已验证不同调用点不合并，落盘、重载和自诊均保留诊断细节。旧记录中已丢失的原文无法还原。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 19:54:32

### [x] #119 [P1] `agent_term` Dev 底部输入栏偶发错位，普通模式向上回看被拉回
- **依据**：用户反馈 Dev 输入区排版偶发异常、普通模式难以查看历史。隔离 PTY 实测向上滚动一行后，新输出将视口从第 99 行拉回第 101 行。
- **原因分析**：跟随逻辑可能漏掉视口单独上移。抽屉继承代码窗滚动边距，重开时的临时分屏宽度可能导致终端内容重排。
- **建议方案**：使用 Codex 内联终端模式保留历史，按目标宽度打开抽屉，用户回看时暂停跟随。
  - **处理说明**：交互命令启用 --no-alt-screen，局部隔离滚动边距与折叠，屏幕列数不变时恢复手动宽度。用真实 PTY 和模拟中文输入栏验证缩窄、重开、上翻后新增输出及 G 恢复跟随。实际 Codex 输入栏偶发错位仍需在会话中验收。
- **历史记录**：
  - [2026-12-28 11:11:40] 提出: Dev 底部输入栏偶发错位，普通模式向上回看被拉回
  - [2026-12-28 11:11:40] 修复: 交互命令启用 --no-alt-screen，局部隔离滚动边距与折叠，屏幕列数不变时恢复手动宽度。用真实 PTY 和模拟中文输入栏验证缩窄、重开、上翻后新增输出及 G 恢复跟随。实际 Codex 输入栏偶发错位仍需在会话中验收。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-28 11:27:43

### [x] #117 [P1] `picker` 代码预览浮窗应高亮当前选中条目对应的代码行
- **依据**：用户笔记 #143 明确指出 grr、<leader>fd、<leader>fg 的预览浮窗缺少当前选中条目对应的代码行高亮，并要求统一处理类似场景。
- **原因分析**：带源码位置的候选条目缺少清晰的预览定位标记，用户切换引用、诊断或搜索结果时，需要在上下文中再次辨认目标行。
- **建议方案**：在 Picker 公共源码预览路径统一处理目标位置，使用独立 namespace 和 extmark 添加整行背景高亮，有精确范围时额外突出匹配片段。切换候选时清除旧标记并确保目标行可见，正确换算截取上下文后的相对行号。覆盖引用、诊断、Live Grep、符号等带位置的预览，并补充连续切换、文件首尾及无位置条目的回归测试。
  - **处理说明**：引用、诊断、搜索和符号共用预览定位，整行高亮并标记精确的行内范围。验证首尾行、连续切换、无位置清理、UTF-16 转换和正则匹配。已按追问补充横向滚动，详见 #118。预览标题、状态栏与速查统一使用 <M-h/j/k/l>，已验证单行和多行预览。底边新增横向滚动条，随可见内容和窗口宽度更新。
- **追问记录**：
  - [x] #F1 [2026-12-28 10:15:48] 预览窗口宽度不够展示代码时，应允许<M-h>/<M-l>左右滚动
    - 处理 [2026-12-28 10:24:58]：已实现 <M-h> / <M-l> 横向滚动，验证焦点留在输入窗、目标行与匹配高亮保持不变。
  - [x] #F2 [2026-12-28 11:02:51] 窗口标题的按键移动说明没有更新，另外可以简化说明形式：<M-h/j/k/l>
    - 处理 [2026-12-28 11:04:06]：预览标题常驻 <M-h/j/k/l>，单行长代码也有提示。实测出现纵向滚动条时不会重复追加旧提示。
  - [x] #F3 [2026-12-28 11:07:49] 预览窗口底部没有滚动条提示
    - 处理 [2026-12-28 11:20:03]：可见代码超宽时，预览窗底边显示横向滑块。验证中文与制表符、左右边界、单行长代码、翻页、换项及加宽后自动隐藏。
- **关联笔记**：#143
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 11:27:42

### [x] #118 [P2] `picker` 代码预览浮窗支持横向滚动
- **依据**：关联笔记 #143 的新增追评 #1（1798424148）明确要求预览宽度不足时支持 <M-h>/<M-l> 左右滚动。
- **原因分析**：长代码行超出预览窗口宽度时，用户无法在保持候选列表焦点的同时查看被截断的内容。
- **建议方案**：在现有预览交互中增加局部 <M-h>/<M-l> 映射，按固定列数水平滚动预览窗口，保持列表焦点和目标行高亮。切换候选时重置水平偏移，补齐状态栏提示及长行、中文字符和滚动边界回归测试。
  - **处理说明**：Picker 有预览时，普通和插入模式均可用 <M-h> / <M-l> 左右滚动 8 列。按可见行显示宽度限位，换项回到行首。已同步状态栏、速查及 README，验证中文、制表符、短行和左右边界。
- **关联笔记**：#143
- **历史记录**：
  - [2026-12-28 10:24:58] 提出: 代码预览浮窗支持横向滚动
  - [2026-12-28 10:24:58] 修复: Picker 有预览时，普通和插入模式均可用 <M-h> / <M-l> 左右滚动 8 列。按可见行显示宽度限位，换项回到行首。已同步状态栏、速查及 README，验证中文、制表符、短行和左右边界。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 10:59:19

### [x] #116 [P2] `keymaps` 合并缓冲区切换和 Picker 的重复入口
- **依据**：core/keymaps.lua:170-172、picker.lua:1919-1924。实测原生 ]b / [b 已执行 bnext / bprevious，<C-S-p> 与 <C-S-P> 在 maparg 中归一化为同一键。
- **原因分析**：<leader>bn/bp 重复原生切换，<C-p> 和 <leader>ff 都调用同一文件选择器。命令面板的大小写两次注册相互覆盖。现有遥测不统计各按键成功使用次数，无法据此判定其它按键无人使用。
- **建议方案**：删除重复的 Ctrl-Shift-P 注册，保留 <leader>: 供不能区分扩展键的终端使用。建议用 ]b / [b 切换缓冲区，保留 <leader>bd。文件查找优先保留 <C-p>，移除 <leader>ff 前确认使用习惯。同步帮助并检查面板键锁。
  - **处理说明**：按用户确认保留 <C-p> 和 <leader>ff。切换缓冲区使用 ]b / [b，删除仍用 <leader>bd。命令面板只注册一次 <C-S-p>，保留 <leader>:。已核对键锁、速查和映射回归。
- **历史记录**：
  - [2026-12-28 10:10:20] 提出: 合并缓冲区切换和 Picker 的重复入口
  - [2026-12-28 10:10:20] 修复: 按用户确认保留 <C-p> 和 <leader>ff。切换缓冲区使用 ]b / [b，删除仍用 <leader>bd。命令面板只注册一次 <C-S-p>，保留 <leader>:。已核对键锁、速查和映射回归。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 10:17:11

### [x] #115 [P2] `lsp` 合并六组 LSP 同义键，消除 gr 与 Go 运行键的前缀等待
- **依据**：lsp.lua:385-410、ftplugin/go.lua:5、core/options.lua:58。实测 gr 与 grr/gri/grt/grn/gra/grx 同时存在，Go 中 <leader>r 与 <leader>rn 同时存在，timeoutlen 为 650ms。
- **原因分析**：类型、实现、引用、重命名、代码动作、CodeLens 各有两套键位。gr 和 Go 运行键需要等待后续输入，gi 还覆盖原生回到上次插入位置。插入模式 <C-k> 也与原生 <C-s> 签名帮助重复。
- **建议方案**：建议保留 gd、按能力启用的 gD，并把智能跳转集中在 grt/gri/grr。移除 gy/gi/gr 和 <leader>rn/ca/cl，重命名、代码动作、CodeLens、悬停和签名帮助复用原生 grn/gra/grx/K/<C-s>。保留格式化、整理导入及提示开关的独立功能。同步速查、文档并验证多结果 Picker。
  - **处理说明**：类型、实现、引用统一用 grt / gri / grr，保留 gd / gD。重命名、代码动作、CodeLens、悬停和签名帮助沿用原生 grn / gra / grx / K / <C-s>。已更新速查和 README，验证多引用选择及旧别名移除。
- **历史记录**：
  - [2026-12-28 10:10:20] 提出: 合并六组 LSP 同义键，消除 gr 与 Go 运行键的前缀等待
  - [2026-12-28 10:10:20] 修复: 类型、实现、引用统一用 grt / gri / grr，保留 gd / gD。重命名、代码动作、CodeLens、悬停和签名帮助沿用原生 grn / gra / grx / K / <C-s>。已更新速查和 README，验证多引用选择及旧别名移除。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 10:16:45

### [x] #114 [P2] `lsp` 未按服务端能力注册按键，最后一个客户端退出后仍覆盖编辑键
- **依据**：lsp.lua:333-411。本机 clangd 不提供 codeLens，gopls 不提供 declaration、rangeFormatting，仍可见对应局部映射。分别停止客户端后 gd 仍指向 LSP。
- **原因分析**：挂载时仅对增强功能检查能力，按键无条件注册。失去服务后 gd、gi、K 等仍可能拦截原编辑动作。
- **建议方案**：按当前缓冲区所有客户端的能力并集注册增强映射，分别判断整文件和选区格式化。LspDetach 后重新计算，仅回收 Inkstone 自己的映射并保护原有局部键。测试双客户端、退出、重启与热重载。
  - **处理说明**：按缓冲区内所有客户端的能力注册局部键，区分整文件和选区格式化。退出时只回收仍归 Inkstone 的键。双客户端及自定义映射回归通过，另用 clangd 和 gopls 验证热重载及退出。
- **历史记录**：
  - [2026-12-28 10:10:20] 提出: 未按服务端能力注册按键，最后一个客户端退出后仍覆盖编辑键
  - [2026-12-28 10:10:20] 修复: 按缓冲区内所有客户端的能力注册局部键，区分整文件和选区格式化。退出时只回收仍归 Inkstone 的键。双客户端及自定义映射回归通过，另用 clangd 和 gopls 验证热重载及退出。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-28 10:13:16

### [x] #113 [P2] `lsp` 诊断跳转丢失次数前缀，另有两套同义键
- **依据**：lsp.lua:97-99,309-312。隔离环境在第 2、3、4 行各放一条诊断，从第 1 行输入 2]d，原生 Neovim 到第 3 行，Inkstone 只到第 2 行。
- **原因分析**：自定义 [d / ]d 和 [g / ]g 都传固定的 -1 或 1，覆盖原生对 vim.v.count1 的处理。
- **建议方案**：移除四个映射及 diag_jump，沿用原生 [d / ]d，保留 diagnostic.config 的 on_jump 浮窗。验证 2]d、2[d 和单次跳转。
  - **处理说明**：恢复原生 [d / ]d，移除 [g / ]g，保留跳转浮窗。在三条连续诊断上验证 2]d、]d、2[d 均到达预期行。
- **历史记录**：
  - [2026-12-28 10:10:20] 提出: 诊断跳转丢失次数前缀，另有两套同义键
  - [2026-12-28 10:10:20] 修复: 恢复原生 [d / ]d，移除 [g / ]g，保留跳转浮窗。在三条连续诊断上验证 2]d、]d、2[d 均到达预期行。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-28 10:12:36

### [x] #111 [P1] `ui` Agenda、Feedback 和 Context Tray 统一按条目导航
- **依据**：开放反馈 #141 明确指出三个面板上下移动时可以停留在任意行。
- **原因分析**：面板的物理显示行与逻辑条目未统一关联，标题、分隔线、空行及多行描述均可能成为光标落点，增加浏览和操作成本。
- **建议方案**：提取共享的条目导航逻辑，渲染时维护可选条目起始行索引。将面板局部 j/k、<Up>/<Down> 映射为前后条目跳转，跳过非条目行，处理首尾边界及空列表，并在过滤、刷新和切换视图后恢复有效选中项。保留原生 gg/G，更新状态栏提示并补齐三个面板的回归测试。
  - **处理说明**：三个面板共用条目索引和 j/k、方向键映射，按追问将 gg/G 调整为首尾条目跳转，同步状态栏。已验证跳过明细、首尾不循环、空列表、清除过滤及切换归档后恢复选择。
- **追问记录**：
  - [x] #F1 [2026-12-27 20:29:28] gg/G应该分别移动到第一条和最后一条，否则体验不一致，ai建议列表也应同样支持；另外应允许移动到空节的(none)行
    - 处理 [2026-12-28 08:39:57]：Agenda、Feedback、Context Tray 和 AI 建议列表均支持 gg/G 跳到当前列表首尾。空节占位行可停留，不参与编辑和归档。回归覆盖连续 Gk、空节操作、搜索态输入及关闭后监听清理。
- **关联笔记**：#141
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-28 09:53:14

### [x] #112 [P1] `telemetry` 补齐 L1 分轮耗时与缓存用量遥测
- **依据**：6 条 L1 样本中 5 条耗时超过 275 秒，最高 421601ms，全部 input 和 cache_read 均为 0。第 1 轮耗时 320673ms，第 8 轮耗时 275932ms，l1_rotations 为 0。
- **原因分析**：首轮已经存在严重延迟，现有样本未呈现耗时随轮次递增的趋势。用量字段全零，无法区分后端未提供统计与实际缓存未命中，也无法判断会话复用收益。
- **建议方案**：检查 ACP 用量事件解析及请求归属，区分缺失值与真实零值，按会话和轮次记录排队、首响应、生成耗时及缓存用量。暂时保持 l1_max_turns=8，待获得完整轮换周期和有效缓存样本后再评估调整。
  - **处理说明**：按会话摘要和实际派发轮次记录排队、首响应、生成与总耗时，合并流式和最终用量，缺失与零值分开。Mock ACP 验证跨会话隔离、排队、重复快照、字段缺失及真实零值。保持 8 轮，实际延迟和缓存收益需待后端提供足量样本后评估。
- **历史记录**：
  - [2026-12-27 20:20:20] 提出: 补齐 L1 分轮耗时与缓存用量遥测
  - [2026-12-27 20:20:20] 修复: 按会话摘要和实际派发轮次记录排队、首响应、生成与总耗时，合并流式和最终用量，缺失与零值分开。Mock ACP 验证跨会话隔离、排队、重复快照、字段缺失及真实零值。保持 8 轮，实际延迟和缓存收益需待后端提供足量样本后评估。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 20:20:32

### [x] #93 [P2] `docs` 同步 Org 快捷键和命令说明，补齐回归测试盲区
- **依据**：ORG.md:122,223,233,246-252,285-287；README.md:31,84；DESIGN.md 第 6 节；verify_telemetry.lua:908
- **原因分析**：同步状态行被章节隔开，Tab 折叠与 FAQ 冲突，README 混用旧子命令和 sync 子命令。上一轮确认最后一项后停止闪烁的断言曾失败，随后重跑通过，原因待定位。
- **建议方案**：按实际映射核对表格对齐、折叠、反馈面板和 AI 命令。区分主动注入的错误与意外错误，增加重载前后消息计数和含重构思路的 Mock。隔离闪烁定时器测试并记录失败时的待确认数量。
  - **处理说明**：同步 Org 命令、表格、折叠和面板文档，隔离自动分析对闪烁测试的干扰。新增专项回归并检查 README、ORG 行宽。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 同步 Org 快捷键和命令说明，补齐回归测试盲区
  - [2026-12-27 19:15:47] 修复: 同步 Org 命令、表格、折叠和面板文档，隔离自动分析对闪烁测试的干扰。新增专项回归并检查 README、ORG 行宽。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 20:14:44

### [x] #92 [P2] `syntax` 修正语法与缩进脚本的加载守卫，清理重复初始化
- **依据**：syntax/templ.vim:12-55；syntax/kage.vim:1-7；indent/glsl.vim:4；ftplugin/c.lua 与 cpp.lua；acp.lua:1085-1089,1232
- **原因分析**：templ 设置 main_syntax 后未对称清理，kage 缺入口守卫并写有 bcross，GLSL 检查 did_indent 却未设置。C 和 C++ 配置相同，ACP 发送路径内重复定义测试辅助函数。
- **建议方案**：修正守卫和拼写，仅清除本脚本创建的变量。验证 templ 切换 HTML、重复加载、Kage 数字与标识符、C++ 选项实际值。移除 ACP 热路径内的重复定义，核查 LSP 和 Dart 自动命令生命周期。
  - **处理说明**：修正 templ、Kage 和 GLSL 加载守卫，复用 C 缩进配置并移除 ACP 重复定义。验证重复加载、数字与标识符区分、main_syntax 清理和 C++ 选项。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 修正语法与缩进脚本的加载守卫，清理重复初始化
  - [2026-12-27 19:15:47] 修复: 修正 templ、Kage 和 GLSL 加载守卫，复用 C 缩进配置并移除 ACP 重复定义。验证重复加载、数字与标识符区分、main_syntax 清理和 C++ 选项。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 20:14:33

### [x] #90 [P2] `ui` 按显示宽度截断路径并对齐中文文本
- **依据**：ai.lua:3522,4438；statusline.lua:619；ai_chat.lua 的会话列表与气泡
- **原因分析**：路径使用 sub(-21) 可能从 UTF-8 字符中间开始。省略号、间隔号以及字节宽度填充在不同 ambiwidth 设置下可能产生列偏差。
- **建议方案**：统一用字符边界截断和 strdisplaywidth 计宽，分隔符也按实测宽度预算。覆盖中英混排、制表符、长路径、窄窗和两种 ambiwidth。
  - **处理说明**：按字符边界和显示宽度缩短路径、对齐聊天及会话文本，替换易错分隔符。核对中文路径并运行界面回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 按显示宽度截断路径并对齐中文文本
  - [2026-12-27 19:15:47] 修复: 按字符边界和显示宽度缩短路径、对齐聊天及会话文本，替换易错分隔符。核对中文路径并运行界面回归。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 20:14:27

### [x] #89 [P2] `ui` 恢复面板 gg 和 G 跳转，补齐按键提示与统一确认流程
- **依据**：ai_context.lua:53；ui.lua:803 起；ai_chat.lua:1753,1899,2081；explorer.lua:337
- **原因分析**：Context Tray 把 g 分给 diff，严格键锁会屏蔽未放行的可打印键。Sessions 已有状态栏提示，不能按整块缺失统计。Explorer 删除仍用阻塞确认。
- **建议方案**：调整面板内冲突键并同步提示。逐项验证 Tray、Sessions、Files 的 gg/G，核对 Capture、日期输入、同步及 AI 状态、Git 预览与终端视图。删除统一用默认取消的确认框。
  - **处理说明**：Tray 的 diff 改用 d，严格键锁保留 gg/G，补充面板状态提示，删除用默认取消的统一确认。核对键位及状态栏回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 恢复面板 gg 和 G 跳转，补齐按键提示与统一确认流程
  - [2026-12-27 19:15:47] 修复: Tray 的 diff 改用 d，严格键锁保留 gg/G，补充面板状态提示，删除用默认取消的统一确认。核对键位及状态栏回归。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 20:11:50

### [x] #88 [P2] `agent_term` 验证 Codex 进程回收、显式范围发送和冷启动输入
- **依据**：agent_term.lua:619-639,747-804,895-910；acp.lua:604-665,1173 起
- **原因分析**：无附加文本的 send 仅传范围是否存在，丢失 line1 和 line2。冷启动直接写通道，尚未验证多行输入。包装命令下终止单个 PID 不能保证后代退出，未在 Windows 复现。
- **建议方案**：先验证显式行号与旧选区不同的情况，再测冷启动多行文本只提交一次。用本地子进程替身检查 Unix、Windows 下自身进程树回收，避免误杀共享进程组。
  - **处理说明**：显式范围优先于旧选区，验证冷启动多行送达和 Linux PTY 子进程强制停止。Windows 进程树行为尚未实机验证。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 验证 Codex 进程回收、显式范围发送和冷启动输入
  - [2026-12-27 19:15:47] 修复: 显式范围优先于旧选区，验证冷启动多行送达和 Linux PTY 子进程强制停止。Windows 进程树行为尚未实机验证。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 19:39:26

### [x] #91 [P1] `telemetry` 减少错误消息和建议标题进入遥测及自诊上下文
- **依据**：telemetry.lua:436-454,683,859-870,4861
- **原因分析**：清洗会替换主目录且限制长度，仍可保留命令参数、其他绝对路径和业务标题。撤回、忽略建议会把标题拼入事件。存在后续自诊引用风险，未发现足以断言已泄漏的证据。
- **建议方案**：优先记录错误码、模块、动作及类别。持久化和生成自诊上下文前分别脱敏。用虚构标识验证事件文件、自诊输入和导出反馈均不含原值，保留用户主动提交的笔记。
  - **处理说明**：事件记录和自诊输入按错误类别、模块与动作收敛，撤回和忽略不再传业务标题。核对持久化与自诊输入，运行遥测回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 减少错误消息和建议标题进入遥测及自诊上下文
  - [2026-12-27 19:15:47] 修复: 事件记录和自诊输入按错误类别、模块与动作收敛，撤回和忽略不再传业务标题。核对持久化与自诊输入，运行遥测回归。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 19:39:00

### [x] #87 [P1] `session` 会话保存和加载应保护脏缓冲区、抽屉及原有编辑器选项
- **依据**：session.lua:5-12,45-80
- **原因分析**：保存前关闭辅助窗，mksession 出错可能跳过 sessionoptions 恢复。加载使用 silent! %bdelete 后继续 source，部分删除失败也可能报告成功。当前选项未包含 terminal，不能据此认定必然保存终端。
- **建议方案**：加载前检查脏缓冲区并保留保活终端，失败时停止并报告。保证选项恢复。验证保存失败、隐藏抽屉、目录窗和未保存文件，检查加载前后 job_id。
  - **处理说明**：保存失败也恢复 sessionoptions，加载前拒绝未保存修改，移除批量强删缓冲区。验证脏缓冲区拒载、中文会话保存及抽屉保活。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 会话保存和加载应保护脏缓冲区、抽屉及原有编辑器选项
  - [2026-12-27 19:15:47] 修复: 保存失败也恢复 sessionoptions，加载前拒绝未保存修改，移除批量强删缓冲区。验证脏缓冲区拒载、中文会话保存及抽屉保活。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 19:38:08

### [x] #86 [P1] `ai_store` 为分析、对话、模型缓存和计时快照增加写入保护
- **依据**：ai_store.lua:344；ai_chat.lua:451；acp.lua:205,224；org.lua:3105
- **原因分析**：直接覆盖 JSON 时异常中断可能留下不完整文件。原子替换只能保证单次写入完整，多实例基于旧快照保存仍会互相覆盖。
- **建议方案**：使用同目录唯一临时文件并检查写入和替换结果，保留解析失败的原件。分别模拟中断和两实例交错保存，区分可重建缓存与不可丢失的历史。
  - **处理说明**：共用同目录原子替换，历史快照增加独占锁和版本检查，可重建缓存单独处理。模拟两个旧读者交错保存和损坏 JSON，均保留已有数据。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 为分析、对话、模型缓存和计时快照增加写入保护
  - [2026-12-27 19:15:47] 修复: 共用同目录原子替换，历史快照增加独占锁和版本检查，可重建缓存单独处理。模拟两个旧读者交错保存和损坏 JSON，均保留已有数据。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 19:38:02

### [x] #95 [P2] `ui` 鼠标滚轮到达面板末尾后仍可滚出大片空白
- **依据**：笔记 #134；ui.lua:962-1113；org.lua:2314；telemetry.lua:4274
- **原因分析**：统一的滚动边界只绑定翻页和半页按键。滚动条计算时限制滑块比例，不会校正鼠标滚动后的视口。现象来自用户笔记，未在图形界面复现。
- **建议方案**：以鼠标所在窗口为准，按实际显示行限制末页。验证帮助、Agenda 和 Feedback 的短列表、换行长条目、缩放后滚动和反向滚动，保留 gg 与 G。
  - **处理说明**：WinScrolled 校正末页顶行，保留原有翻页边界。用 30 行内容、10 行视口验证最大顶行为 21。
- **关联笔记**：#134
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 鼠标滚轮到达面板末尾后仍可滚出大片空白
  - [2026-12-27 19:15:47] 修复: WinScrolled 校正末页顶行，保留原有翻页边界。用 30 行内容、10 行视口验证最大顶行为 21。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:37:23

### [x] #84 [P2] `completion` 顶层绝对路径无候选，路径匹配和浮窗滚动范围过宽
- **依据**：completion.lua:73,123-151,188-194,276-285；无头实测
- **原因分析**：输入 /et 拆出空目录，expand 后 isdirectory 返回 0。Windows 模式可匹配除法样式文本，但只有目录存在且有匹配候选才提前返回。滚动遍历全部标签页窗口。
- **建议方案**：保留根分隔符和 Windows 盘符根，结合上下文判断除法与路径。优先当前标签页关联浮窗。测试 /et、盘符根、存在同名目录的表达式和双标签页。
  - **处理说明**：修正绝对路径根目录与操作符判断，滚动限定当前相关浮窗。核对路径分支并运行补全回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 顶层绝对路径无候选，路径匹配和浮窗滚动范围过宽
  - [2026-12-27 19:15:47] 修复: 修正绝对路径根目录与操作符判断，滚动限定当前相关浮窗。核对路径分支并运行补全回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:37:02

### [x] #94 [P1] `picker` 预览含 NUL 的文件可使选中或切换候选时报错
- **依据**：picker.lua:122-163,183-205；回归日志及最小无头样例
- **原因分析**：readfile 将行内 NUL 表示为换行，直接传入 nvim_buf_set_lines 会触发 'lines' item contains newlines。目录中出现二进制文件即可触发，与候选文件名无关。
- **建议方案**：默认预览先检查内容和读取预算，二进制显示占位。自定义预览也要校验每行，失败后恢复只读状态。验证切换、连续多选和退出。
  - **处理说明**：预览检测二进制与超大文件，异常时显示占位并恢复只读。验证含内嵌换行的二进制预览和大文件定位。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 预览含 NUL 的文件可使选中或切换候选时报错
  - [2026-12-27 19:15:47] 修复: 预览检测二进制与超大文件，异常时显示占位并恢复只读。验证含内嵌换行的二进制预览和大文件定位。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:36:48

### [x] #85 [P1] `statusline` 分支、LSP 名及计时标题中的百分号被解释为状态栏格式
- **依据**：statusline.lua:82-98,146-169,386,891-912；org.lua:3642-3652
- **原因分析**：动态内容直接拼入返回的状态栏格式串，可能改变显示。徽标已有 escape_stl，其他片段未统一使用。具体错误取决于百分号后内容。
- **建议方案**：只转义动态文本，保留插件的高亮指令。用含 50% 和 %l 的名称验证字面显示、高亮边界和窄窗口渲染。
  - **处理说明**：动态分支、客户端及计时文本统一转义百分号。核对状态栏拼接点并运行渲染回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 分支、LSP 名及计时标题中的百分号被解释为状态栏格式
  - [2026-12-27 19:15:47] 修复: 动态分支、客户端及计时文本统一转义百分号。核对状态栏拼接点并运行渲染回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:36:35

### [x] #83 [P1] `org` 非法日期自动进位，计时和 Agenda 回写缺少任务身份校验
- **依据**：org_parser.lua:43-57,1238-1254；org.lua:2265-2285,3149-3196；无头实测
- **原因分析**：2026-02-31 被转换成 3 月 3 日，DOING 转 DONE 只换标记，未补完成日期。按旧行号写回时任务可能已移动。实测 pcall 捕获 undojoin 失败后 v:errmsg 为空，撤回必然污染和截断重做的结论。
- **建议方案**：用日期往返校验并覆盖闰年。撤销与结束计时前比对原任务，冲突时停止写入。验证插行、同名任务、完成日期及按周筛选。
  - **处理说明**：日期按日历往返校验，完成自动加日期，Agenda 和计时核对任务原文，任务变动时仅保存计时。验证非法日期、闰日和 DONE 时间戳。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 非法日期自动进位，计时和 Agenda 回写缺少任务身份校验
  - [2026-12-27 19:15:47] 修复: 日期按日历往返校验，完成自动加日期，Agenda 和计时核对任务原文，任务变动时仅保存计时。验证非法日期、闰日和 DONE 时间戳。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:36:21

### [x] #82 [P1] `explorer` 重命名存在覆盖风险，目标窗口与路径判断可能选错
- **依据**：explorer.lua:204-216,326,522-524；outline.lua:222-251；ftplugin/go.lua:2-3,18-29
- **原因分析**：目标窗未过滤终端，路径只比前缀会混淆相邻目录。os.rename 在支持覆盖的平台可能替换已有目标。Outline 依赖旧源窗，Go 运行器关闭窗口前只检查窗口 ID。
- **建议方案**：优先防止同名覆盖，按路径分量归属并选择普通编辑窗。验证仅余抽屉、同前缀目录、多个符号提供者、源窗关闭以及 Go 运行窗改作代码窗后再次运行。
  - **处理说明**：重命名预检目标，文件跳转排除终端并校验路径边界，大纲和 Go 运行器核对窗口归属。运行目录及窗口回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 重命名存在覆盖风险，目标窗口与路径判断可能选错
  - [2026-12-27 19:15:47] 修复: 重命名预检目标，文件跳转排除终端并校验路径边界，大纲和 Go 运行器核对窗口归属。运行目录及窗口回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:35:40

### [x] #81 [P1] `git` 单块暂存不能保留索引换行语义，状态列表未解码特殊路径
- **依据**：git.lua:8-24,130,254-287,338-347,383；explorer.lua:57；临时 Git 仓库实测
- **原因分析**：按现有模板替换末行，索引为 CRLF 或末行无换行时 git apply 拒绝补丁。LF 样例将新行号从 3 偏移至 5 仍正确暂存，撤回多块必败判断。短格式状态文本还会引用或转义路径。
- **建议方案**：保留索引原始行尾及缺换行标记，以 git show :文件 比对结果。另测重复内容与纯增删块。状态用 -z 解析含中文、空格及重命名的路径，验证重复打开同名 index 预览和刷新顺序。
  - **处理说明**：按原始索引行尾生成补丁，状态用 NUL 分隔读取路径。临时 Git 仓库对中文含空格路径逐字节验证 CRLF 与末行无换行。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 单块暂存不能保留索引换行语义，状态列表未解码特殊路径
  - [2026-12-27 19:15:47] 修复: 按原始索引行尾生成补丁，状态用 NUL 分隔读取路径。临时 Git 仓库对中文含空格路径逐字节验证 CRLF 与末行无换行。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:35:17

### [x] #80 [P1] `lsp` 整理导入漏处理 Command 和延迟解析，客户端退出后 restart 无目标
- **依据**：lsp.lua:113-124,150-168,305,410-422；本机 Neovim 0.13 diagnostic/_float.lua 的 M.open
- **原因分析**：整理导入只执行表形 command，缺少直返 Command 和 resolve。restart 只枚举仍附着的客户端，已退出时列表为空。运行时明确接受旧双参签名，撤回 open_float 丢参判断。
- **建议方案**：按响应类型和能力执行或解析操作，按当前文件类型恢复已配置服务，避免重启影响其他工作区。补空客户端重启、单结果跳转后缓冲区可见性和异步退出测试。
  - **处理说明**：整理导入区分 Command 和 CodeAction，支持延迟解析，重启可从配置恢复。核对命令分派并运行 LSP 回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 整理导入漏处理 Command 和延迟解析，客户端退出后 restart 无目标
  - [2026-12-27 19:15:47] 修复: 整理导入区分 Command 和 CodeAction，支持延迟解析，重启可从配置恢复。核对命令分派并运行 LSP 回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:34:42

### [x] #79 [P1] `ai` 重构取消漏掉独立会话，特殊语言围栏可能把说明混入代码
- **依据**：ai.lua:840-848,1492-1543,2889-2915,4241 起,4416-4431；无头实测
- **原因分析**：带说明的 c++ 围栏返回整个原文。cancel 取消聊天、审查及分析，遗漏重构使用的 chat_session。光标建议只查 L1，撤销同步按行号降序，多步撤销错位仍需场景验证。
- **建议方案**：提取失败时禁止把说明作为替换文本，补 c++ 和 c# 用例。取消重构后禁止迟到预览。补 L2 行提示、应用前内容校验及先下后上跨行修改再 2u 的回归。
  - **处理说明**：取消操作覆盖重构会话并使旧轮次失效，代码提取兼容特殊语言标签。测试含中文说明的 c++ 围栏和 AI 撤销流程。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 重构取消漏掉独立会话，特殊语言围栏可能把说明混入代码
  - [2026-12-27 19:15:47] 修复: 取消操作覆盖重构会话并使旧轮次失效，代码提取兼容特殊语言标签。测试含中文说明的 c++ 围栏和 AI 撤销流程。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:34:08

### [x] #78 [P1] `ai_chat` 多行草稿插入引用时截断，异步取消和重发存在轮次竞态
- **依据**：ai_chat.lua:1102-1124,2212-2226,2301-2310,2364-2468,2993-2999；ai_context.lua:1016,1156-1186；acp.lua:321 起
- **原因分析**：文件和目录选择器只取首行。上下文生成后有取消检查，建连完成后仍需复查，旧回调按 reply_idx 写入可碰到新回复。finish_turn 已扣全局计数，不能在 cancel 再无条件扣减。另实测 @dir:. 解析为空，LSP 位置取窗口 0，计数按方法而非客户端。
- **建议方案**：保存整份草稿和光标。发送、回写及结束前核对会话与轮次，验证取消后立即重发、删会话及模型更新隔离。保留显式点路径，使用源窗口及各客户端编码，覆盖多客户端返回顺序。
  - **处理说明**：保留多行草稿和光标，按会话与轮次过滤过期回调并清算计数。LSP 使用源窗口和客户端编码，双客户端逆序回调验证仅汇总一次。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 多行草稿插入引用时截断，异步取消和重发存在轮次竞态
  - [2026-12-27 19:15:47] 修复: 保留多行草稿和光标，按会话与轮次过滤过期回调并清算计数。LSP 使用源窗口和客户端编码，双客户端逆序回调验证仅汇总一次。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:32:17

### [x] #77 [P1] `ui` Picker 和 AI 建议弹窗的辅助窗口可脱离主窗口键位控制
- **依据**：picker.lua:627-635；ai.lua:3835-3837；ui.lua:307-337
- **原因分析**：两处只登记 prompt_win，焦点回弹逻辑允许普通浮窗。辅助窗可获焦时不能依赖主窗的局部按键。重构预览另有多窗登记，不属于这个问题。
- **建议方案**：只读辅助窗禁止抢焦点，需交互的窗统一登记并绑定退出。实测鼠标点入、关闭任一窗、嵌套弹窗退出后焦点和遮罩均恢复。
  - **处理说明**：Picker 与 AI 建议的被动窗不接收焦点，主窗负责滚轮和退出。回归覆盖鼠标点击、强制切窗、Esc 和建议窗口确认取消。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: Picker 和 AI 建议弹窗的辅助窗口可脱离主窗口键位控制
  - [2026-12-27 19:15:47] 修复: Picker 与 AI 建议的被动窗不接收焦点，主窗负责滚轮和退出。回归覆盖鼠标点击、强制切窗、Esc 和建议窗口确认取消。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:31:33

### [x] #76 [P1] `picker` 多字节匹配高亮偏移，Live Grep 把短横线开头的查询当选项
- **依据**：picker.lua:269-273,311-331,1135-1137；无头实测
- **原因分析**：中文a 匹配 a 返回字符索引 2，实际起始字节是 6。渲染直接使用索引并固定加 1。rg 分支没有参数终止符，git grep 分支已有。
- **建议方案**：统一匹配位置单位，计算完整字符的首尾字节再加多选前缀。给 rg 查询前加 --，验证中文、组合字符、多选和 --stdio。
  - **处理说明**：匹配高亮从字符位置转换到完整字节范围，计入多选前缀，rg 查询前加 --。核对参数顺序并运行 Picker 回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 多字节匹配高亮偏移，Live Grep 把短横线开头的查询当选项
  - [2026-12-27 19:15:47] 修复: 匹配高亮从字符位置转换到完整字节范围，计入多选前缀，rg 查询前加 --。核对参数顺序并运行 Picker 回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:31:04

### [x] #75 [P1] `telemetry` 普通清理可能重新载入旧事件，重载会丢未刷盘指标并重扫消息
- **依据**：telemetry.lua:35,650-660,4599-4627,4912-4920,4970-4987
- **原因分析**：普通 clear 置空 events，flush 仅在有事件时写文件，旧文件仍在。重载清理函数没有刷盘，模块局部消息游标也重新初始化。带 ! 的清理已有删除逻辑。
- **建议方案**：让空列表也覆盖磁盘事件，卸载前刷盘并保留消息水位。分别验证 clear 后立即重启、未刷盘时重载、已有错误重载两次及消息列表缩短。
  - **处理说明**：清理时空事件列表也落盘，重载前刷盘并保留消息游标。运行遥测清理、同步和重载回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 普通清理可能重新载入旧事件，重载会丢未刷盘指标并重扫消息
  - [2026-12-27 19:15:47] 修复: 清理时空事件列表也落盘，重载前刷盘并保留消息游标。运行遥测清理、同步和重载回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:30:41

### [x] #74 [P1] `org` 重载期间计时与同步任务可能重复，Git 调用缺少超时
- **依据**：org.lua:3113-3125,3966 起；org_sync.lua:14-15,56,146,300-317,463-468
- **原因分析**：循环计时器和同步锁属于模块局部状态，替换模块时旧闭包可能继续运行，新实例无法观察旧锁。Git 子进程没有超时或禁交互设置。尚未复现旧徽章必然回跳。
- **建议方案**：重载前停止计时和防抖，保留在途同步互斥状态。设置非交互环境和超时，确保失败会释放锁。用延迟 Git 替身测试重载、停止计时和超时后的重试。
  - **处理说明**：卸载时停止旧计时器，共享同步在途状态，Git 禁用交互并设 30 秒超时。模拟预检失败验证超时选项和锁释放。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 重载期间计时与同步任务可能重复，Git 调用缺少超时
  - [2026-12-27 19:15:47] 修复: 卸载时停止旧计时器，共享同步在途状态，Git 禁用交互并设 30 秒超时。模拟预检失败验证超时选项和锁释放。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:30:27

### [x] #73 [P1] `ai` 重载累加 ACP 监听器，业务回调异常可中断队列推进
- **依据**：acp.lua:84-86,553-555,1110-1122,1169-1171；ai.lua:5168-5174
- **原因分析**：ACP 跨重载保活，两个注册函数只追加，AI 每次 setup 再次订阅。正常响应直接调用回调，on_done 抛错会跳过后面的出队逻辑。超时及部分清理分支已有 pcall。
- **建议方案**：按订阅者替换或注销，清理旧 AI 定时器及在途配额任务。隔离回调异常并保证队列继续。验证多次重载仅通知一次，首轮回调抛错后第二轮仍完成。
  - **处理说明**：ACP 监听支持取消订阅，重载替换旧监听，业务回调受保护。核对队列推进路径并运行 AI 队列和停止回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 重载累加 ACP 监听器，业务回调异常可中断队列推进
  - [2026-12-27 19:15:47] 修复: ACP 监听支持取消订阅，重载替换旧监听，业务回调受保护。核对队列推进路径并运行 AI 队列和停止回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:30:07

### [x] #72 [P1] `core` 热重载未复用启动配置，单独重载 AI 子模块可能断开调用关系
- **依据**：inkstone/init.lua:32-49,158-217,260-311；ai_chat.lua:3090；ui.lua:307-337,1976-1987
- **原因分析**：重载使用固定列表及空配置，未按启动时的禁用列表过滤。单独加载 ai_chat 会得到空 host，ai.lua 仍可持有旧模块。vim.ui.select 每次捕获先前的函数，形成逐层回退链，没有证据表明存在无限递归。
- **建议方案**：保留启动选项并按依赖顺序重建桥接。恢复原始 select，清理旧模态遮罩和搜索状态。连续重载三次，检查禁用项、单次回退、对话发送和打开浮窗时的焦点恢复。
  - **处理说明**：重载复用启动选项及禁用列表，按依赖重建 AI 和 Org，保留原生选择器回退，聊天卸载前保存草稿。运行热重载和对话恢复回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 热重载未复用启动配置，单独重载 AI 子模块可能断开调用关系
  - [2026-12-27 19:15:47] 修复: 重载复用启动选项及禁用列表，按依赖重建 AI 和 Org，保留原生选择器回退，聊天卸载前保存草稿。运行热重载和对话恢复回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:29:45

### [x] #71 [P1] `telemetry` 反馈投喂要求直接归档，缩进的处理说明无法回读
- **依据**：agent_term.lua:829；telemetry.lua:1864,2294,2344；无头实测
- **原因分析**：投喂要求直接标 [x]。按仓库规范给审查条目添加两空格缩进的处理说明后，解析结果为空。笔记另有缩进解析分支，不受同一问题影响。
- **建议方案**：提示词统一为移入待确认验收并标 [?]。兼容两种缩进，解析时跳过围栏内的伪标题。用真实格式验证导入、导出、再次导入保留说明、关联笔记和追问。
  - **处理说明**：投喂要求移至待确认验收，解析器兼容缩进说明并跳过围栏示例。验证缩进回读、追问及关联笔记导出。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 反馈投喂要求直接归档，缩进的处理说明无法回读
  - [2026-12-27 19:15:47] 修复: 投喂要求移至待确认验收，解析器兼容缩进说明并跳过围栏示例。验证缩进回读、追问及关联笔记导出。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:29:13

### [x] #68 [P1] `org_parser` 表格续行多算转义管道符，复选框规范化会改写 Markdown 链接
- **依据**：org_parser.lua:740-818,967-995,1334-1356,1392 起；无头实测
- **原因分析**：含一个转义管道符的两列表格生成三列模板，- [x](url) 被插入空格，# API 文档 被当成任务标题。完整的 - [X Window] 样例未被改写，撤回此前必然吞字的判断。
- **建议方案**：统一表格拆列、跳格和续行的转义规则，按任务状态白名单续行。跳过链接和围栏中的自动改写。补行内代码、连续反斜杠和逐字输入测试，区分模板错误与实际整表写入。
  - **处理说明**：表格解析和续行识别转义及行内代码，复选框规范化排除链接。测试转义管道、代码管道、普通标题和 Markdown 链接。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 表格续行多算转义管道符，复选框规范化会改写 Markdown 链接
  - [2026-12-27 19:15:47] 修复: 表格解析和续行识别转义及行内代码，复选框规范化排除链接。测试转义管道、代码管道、普通标题和 Markdown 链接。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:28:47

### [x] #66 [P1] `ai_context` 裸 @/ 和 @~ 会触发根目录或主目录枚举
- **依据**：ai_context.lua:146-156,896-932,993-1037；替换目录迭代器实测
- **原因分析**：两种裸标记都调用目录枚举，@.. 和 @. 的点被末尾标点清理移除。最多收集 50 个文件，但单目录先完整枚举排序，可能误附隐藏文件。
- **建议方案**：拦截裸根标记并限制遍历预算，默认排除隐藏项。保留显式文件、目录和跨工作区路径，分别覆盖 @dir:. 与正文标点。
  - **处理说明**：拦截裸根与主目录引用，目录遍历限制预算并跳过隐藏项。验证 @/、@~、@dir:/ 不展开，@dir:. 可用。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 裸 @/ 和 @~ 会触发根目录或主目录枚举
  - [2026-12-27 19:15:47] 修复: 拦截裸根与主目录引用，目录遍历限制预算并跳过隐藏项。验证 @/、@~、@dir:/ 不展开，@dir:. 可用。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:28:08

### [x] #69 [P0] `org` 笔记归档可能覆盖同名文件，已加载笔记的改动可能漏同步
- **依据**：org.lua:250-270,1332,2921-2934,3027-3043
- **原因分析**：归档直接按 basename 生成目标并 rename，未检查重名、项目来源或未保存修改。写入已加载缓冲区后直接返回，Git 只能看到磁盘版本。未加载时替换软链本身会改变链接关系。
- **建议方案**：归档前拒绝冲突并保护项目文件和脏缓冲区。区分原本干净与已修改的缓冲区，避免自动保存用户的其他修改。核验隐藏缓冲、同名归档、软链及写入失败时的提示和回滚。
  - **处理说明**：整篇归档校验全局笔记范围、修改状态与目标冲突，独占复制成功后移除源文件。干净缓冲区写回，脏缓冲区保留未保存状态。验证同名拒绝及正常归档。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 笔记归档可能覆盖同名文件，已加载笔记的改动可能漏同步
  - [2026-12-27 19:15:47] 修复: 整篇归档校验全局笔记范围、修改状态与目标冲突，独占复制成功后移除源文件。干净缓冲区写回，脏缓冲区保留未保存状态。验证同名拒绝及正常归档。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:27:29

### [x] #67 [P0] `acp` 缺少会话 ID 时可跨会话读文件，读工具授权可能选中永久允许
- **依据**：acp.lua:397-450,469-501；mock_acp.py:288-310
- **原因分析**：缺少 sessionId 时遍历全部会话根，已提供但未知的 ID 会被拒绝。读工具只检查策略和 kind，按顺序匹配含 allow 的选项。磁盘读取先读完整文件再切片。现有 Mock 还依赖无 ID 读取未保存内容。
- **建议方案**：同步修改客户端和 Mock，要求有效 ID，按会话根解析并规范化路径。只选 allow_once，无法验证目标时拒绝。分开测试只读工具策略和编辑器读文件权限，覆盖双根、软链、超大单行和未保存内容。
  - **处理说明**：ACP 文件读取绑定有效会话和真实根目录，限制行数、字节数；只对位置均可核验的只读请求选择 allow_once。验证缺失 ID、双根、相对路径、软链接及超大单行。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 缺少会话 ID 时可跨会话读文件，读工具授权可能选中永久允许
  - [2026-12-27 19:15:47] 修复: ACP 文件读取绑定有效会话和真实根目录，限制行数、字节数；只对位置均可核验的只读请求选择 allow_once。验证缺失 ID、双根、相对路径、软链接及超大单行。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:27:06

### [x] #109 [P2] `org` Capture 显式关闭来源引用后仍会附加路径
- **依据**：org.lua:1346-1369,1404-1406,1415,1469
- **原因分析**：从已命名的代码缓冲调用 capture 并传入 no_ref=true，实测收件箱仍写入含绝对路径和行号的 ref。条件为真后得到 nil，Lua 继续执行 or 右侧的引用生成函数。
- **建议方案**：仅在允许引用时计算 ref。分别测试直接传文本、交互提交及切换目标，确保关闭引用后不出现来源路径，默认行为不变。
  - **处理说明**：显式关闭来源时跳过引用生成。使用具名来源缓冲区捕获，逐行比对结果无附加路径。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: Capture 显式关闭来源引用后仍会附加路径
  - [2026-12-27 19:15:47] 修复: 显式关闭来源时跳过引用生成。使用具名来源缓冲区捕获，逐行比对结果无附加路径。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:26:44

### [x] #108 [P2] `lsp` 符号选择器和大纲将 LSP 字符位置当作字节列
- **依据**：outline.lua:66,246；picker.lua:99,117,1240-1251,1911-1924
- **原因分析**：静态核对发现符号起始 character 直接加一保存，跳转时减一交给 nvim_win_set_cursor。UTF-16 服务端在“中文foo”中给出的 foo 起点为 2，实际 UTF-8 字节列为 6。
- **建议方案**：保留响应客户端的 offset_encoding，按目标行转换字节位置。用中文和 emoji 前缀验证文档符号、工作区符号和大纲，覆盖 UTF-8 与 UTF-16。
  - **处理说明**：选择器与大纲保留客户端编码，跳转时按目标行换算字节列。核对编码传递路径并运行符号选择回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 符号选择器和大纲将 LSP 字符位置当作字节列
  - [2026-12-27 19:15:47] 修复: 选择器与大纲保留客户端编码，跳转时按目标行换算字节列。核对编码传递路径并运行符号选择回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:26:04

### [x] #107 [P1] `org` 归档文件被搜索与周报漏掉，整篇归档的笔记仍进入待办
- **依据**：org.lua:158-206,1562-1583,2859,2921-2928,2947,3403-3411；ORG.md:164,288-289
- **原因分析**：include_archive 为真时，Lua 的 and nil or 表达式仍返回排除表。临时目录只有 archive.md 时实测显式包含仍返回零个来源。反过来，整篇归档移入的 archive/ 目录仍被普通 Agenda 递归扫描。
- **建议方案**：为普通待办、检索和报告分别明确归档范围。用 archive.md 与 archive/ 中各一条任务验证检索、反链、待办和近期完成统计，避免重复。
  - **处理说明**：普通待办排除两种归档，检索与报告纳入归档，近期完成按日期筛选。用 archive.md 和 archive/ 样本验证收集范围。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 归档文件被搜索与周报漏掉，整篇归档的笔记仍进入待办
  - [2026-12-27 19:15:47] 修复: 普通待办排除两种归档，检索与报告纳入归档，近期完成按日期筛选。用 archive.md 和 archive/ 样本验证收集范围。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:25:41

### [x] #106 [P1] `telemetry` 反馈导出失败仍提示已保存，替换失败会直接覆写原件
- **依据**：telemetry.lua:233-244,1014-1047,2014-2037,2990-3022
- **原因分析**：将反馈路径指向临时目录模拟不可写目标，实测 export_markdown 返回 false，add_note 仍提示 note saved。临时文件改名失败会转为直接覆盖目标，中途写入失败可能破坏原清单。
- **建议方案**：把导出结果传回调用方，区分本地缓存与清单已保存。替换失败时保留原件和待重试内容，验证添加、编辑和验收时写入失败均不会误报。
  - **处理说明**：替换失败不再截断原文件，添加、编辑和确认流程检查导出结果后才提示成功。验证目标为目录时返回失败及正常导出回读。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 反馈导出失败仍提示已保存，替换失败会直接覆写原件
  - [2026-12-27 19:15:47] 修复: 替换失败不再截断原文件，添加、编辑和确认流程检查导出结果后才提示成功。验证目标为目录时返回失败及正常导出回读。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:25:10

### [x] #105 [P1] `ai_context` 按字节截断中文上下文会产生非法 UTF-8
- **依据**：ai_context.lua:82-105,1780,1889；ai_chat.lua:505-511
- **原因分析**：无头测试向 clamp_text 传入连续 100 个“中”，预算 50，输出经 iconv 校验在字节偏移 33 失败。长单行无换行可回退时会切开多字节字符，短预算分支同样直接截取。
- **建议方案**：明确预算单位并回退至完整字符边界，预留截断提示长度。覆盖中文、四字节字符、短预算及连续截断，校验最终请求可按 UTF-8 解码。
  - **处理说明**：按字节预留截断提示并回退至完整字符边界。连续验证 64 种预算下中文和四字节字符的长度及边界。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 按字节截断中文上下文会产生非法 UTF-8
  - [2026-12-27 19:15:47] 修复: 按字节预留截断提示并回退至完整字符边界。连续验证 64 种预算下中文和四字节字符的长度及边界。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:24:47

### [x] #104 [P1] `ai_context` 项目规则与计时上下文可能混入其他工程内容
- **依据**：ai_context.lua:625-663,678-690,1395-1404；ai.lua:2414,2515
- **原因分析**：无头实测根为 app、缓冲位于 app2 时，project_rules 收录了 app2 的 AGENTS.md。另模拟 app2 正在计时，app 的 org_context 包含该任务标题和绝对路径。只验证本地上下文构建，未发送请求。
- **建议方案**：按目录分量检查规则归属，明确跨项目计时的共享范围，默认仅带本工程或显式共享的内容。验证同前缀目录、切换项目和全局白名单。
  - **处理说明**：项目规则和计时按路径分量限定工程范围。核对同前缀路径判断并运行 AI 与 Org 上下文回归。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 项目规则与计时上下文可能混入其他工程内容
  - [2026-12-27 19:15:47] 修复: 项目规则和计时按路径分量限定工程范围。核对同前缀路径判断并运行 AI 与 Org 上下文回归。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:24:28

### [x] #103 [P1] `org` 替换未加载笔记时会放宽原文件权限并改变换行格式
- **依据**：org.lua:236-271,1330-1333
- **原因分析**：Linux 下 umask 022，实测向原权限 0600 的 inbox.md 捕获任务后变为 0644。临时文件按默认权限创建，替换时未继承原权限。普通 readfile 和 writefile 往返还会丢失原 CRLF 等行尾信息。
- **建议方案**：创建临时文件时限制访问，替换前保留原文件权限及行尾格式。分别验证 0600、0644、CRLF、末行无换行，保持目录权限 0755。
  - **处理说明**：未加载笔记通过同目录临时文件替换，保留权限、行尾和末行换行状态。实测 0600、CRLF、无末行换行组合。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 替换未加载笔记时会放宽原文件权限并改变换行格式
  - [2026-12-27 19:15:47] 修复: 未加载笔记通过同目录临时文件替换，保留权限、行尾和末行换行状态。实测 0600、CRLF、无末行换行组合。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:23:28

### [x] #102 [P1] `session` 不同中文工程可生成同一会话文件，后保存的会话覆盖前者
- **依据**：session.lua:21-32,56-65,69-94
- **原因分析**：无头实测 /tmp/甲 与 /tmp/乙 的默认名称均为 __tmp_____。目录分隔符和连续下划线也可能碰撞。保存使用 mksession!，加载、删除共用同一路径。
- **建议方案**：默认名称附加规范化完整路径的稳定摘要，显式名称采用可逆编码或拒绝冲突。验证中文同长度目录分别保存、加载和删除互不影响。
  - **处理说明**：默认名加入完整路径摘要，显式名称可逆编码。验证两个中文项目的默认名及显式中文会话分别保存、枚举。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 不同中文工程可生成同一会话文件，后保存的会话覆盖前者
  - [2026-12-27 19:15:47] 修复: 默认名加入完整路径摘要，显式名称可逆编码。验证两个中文项目的默认名及显式中文会话分别保存、枚举。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:22:58

### [x] #101 [P1] `org_sync` 冲突检查失败仍暂存，分离 HEAD 时可能推送错误分支
- **依据**：org_sync.lua:63-86,321-325,402-414,430-451
- **原因分析**：模拟 ls-files -u 失败且没有操作标记，仍进入 add 和 commit。模拟 symbolic-ref 失败，随后查询并推送 main，最终报告成功。此时刚创建的提交未必属于 main。仅记录模拟命令，未连接远端。
- **建议方案**：暂存前确认当前分支与冲突检查均成功，分离 HEAD 或检查异常时中止。模拟两种独立失败，断言无后续写操作，且 in_flight 正常释放。
  - **处理说明**：同步先确认当前分支和冲突查询结果。分别模拟 symbolic-ref 与 ls-files 失败，验证没有执行 add 且同步锁释放。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 冲突检查失败仍暂存，分离 HEAD 时可能推送错误分支
  - [2026-12-27 19:15:47] 修复: 同步先确认当前分支和冲突查询结果。分别模拟 symbolic-ref 与 ls-files 失败，验证没有执行 add 且同步锁释放。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:22:11

### [x] #100 [P1] `ai` 工作区审查可将项目之外的文件作为建议目标
- **依据**：ai.lua:826-840,894-922,2753-2781,2920-2955,3874-3888
- **原因分析**：在临时 app 根下解析指向相邻 app2 的相对路径，实测仍生成带绝对路径的建议。relative_to 失败后回退到绝对路径，预览可读该文件，用户确认应用时也未再校验项目归属。未发现自动保存。
- **建议方案**：工作区审查只接收真实路径属于本项目的目标，加载历史和应用时重验。单文件分析固定绑定原缓冲。测试同前缀目录、跨根绝对路径和软链。
  - **处理说明**：工作区建议在解析、恢复、预览和应用时校验真实路径，单文件分析绑定源缓冲区。测试跨根文件与指向外部的符号链接。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 工作区审查可将项目之外的文件作为建议目标
  - [2026-12-27 19:15:47] 修复: 工作区建议在解析、恢复、预览和应用时校验真实路径，单文件分析绑定源缓冲区。测试跨根文件与指向外部的符号链接。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:21:43

### [x] #99 [P1] `ai` 未加载文件的越界建议预览与实际写入位置不同
- **依据**：ai.lua:900-918,1371-1385,2959-2964,3263-3270,3874-3888
- **原因分析**：无头实测对未加载的两行文件解析第 99 行建议，保留了行号 99。预览把范围限制到第 2 行，应用时非严格索引却把新内容追加到第 3 行，仍标记已接受。预览缓存建立后也未核对目标原文。
- **建议方案**：加载后统一验证整数行号和完整范围，越界时禁止应用。确认前比对预览原文，发生变化时刷新并要求重新确认。覆盖文件缩短、前插行和过期缓存。
  - **处理说明**：预览标出无效范围，应用前核验行号及原文，变化时刷新并要求重新确认。已验证越界拒写、快速 Y、yy 和撤销。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 未加载文件的越界建议预览与实际写入位置不同
  - [2026-12-27 19:15:47] 修复: 预览标出无效范围，应用前核验行号及原文，变化时刷新并要求重新确认。已验证越界拒写、快速 Y、yy 和撤销。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:20:33

### [x] #98 [P1] `git` 索引失效或编辑后立即重置可能误删未暂存内容
- **依据**：git.lua:83-92,104-141,229-267,470-490
- **原因分析**：模拟索引 A/B/C 和缓冲 A/X/C，随后 git show 返回 128，旧 hunk 仍在但索引变为 nil。实测重置第 2 行得到 A/C。另在 200ms 防抖期间于顶部插入 P，重置第 2 行得到 P/B/X/C，原本未修改的 A 被覆盖。
- **建议方案**：索引失败时清空块、标记和统计，拒绝重置及暂存。操作前校验文件身份、请求序号与 changedtick，过期时重算。覆盖移出索引、快速插行和响应乱序。
  - **处理说明**：索引失败清除差异状态，操作前核验请求、路径和缓冲区版本。临时仓库验证插行后重置和移出索引两种情况。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 索引失效或编辑后立即重置可能误删未暂存内容
  - [2026-12-27 19:15:47] 修复: 索引失败清除差异状态，操作前核验请求、路径和缓冲区版本。临时仓库验证插行后重置和移出索引两种情况。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:19:52

### [x] #97 [P0] `org` Capture 读取失败可能覆盖已有笔记，写入失败仍报告成功
- **依据**：org.lua:236-271,1298-1334,1459-1463,2252-2289,3141-3152
- **原因分析**：读取失败和文件不存在都返回 nil，Capture 用空表继续写回。已有文件读取失败但父目录允许替换时，可能只剩新任务。无头实测将已加载的 inbox.md 设为 nomodifiable，内容未变却提示 Captured。Agenda 撤销和计时回写也忽略写入结果。
- **建议方案**：区分新文件与读取错误，后者停止写入。写入成功再关窗、清草稿或变更撤销栈。模拟读取失败、只读缓冲和替换失败，核对原文及重试能力。
  - **处理说明**：Capture 区分不存在和读取失败，写入失败保留草稿并中止后续操作。验证不可修改缓冲区拒写且原文不变。
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: Capture 读取失败可能覆盖已有笔记，写入失败仍报告成功
  - [2026-12-27 19:15:47] 修复: Capture 区分不存在和读取失败，写入失败保留草稿并中止后续操作。验证不可修改缓冲区拒写且原文不变。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:18:33

### [x] #110 [P1] `ui` 输入型弹窗被鼠标夺取焦点后 Esc 无法退出
- **依据**：Note #140 明确复现于指令搜索、Fuzzy 搜索和模型设置面板。现有开放洞察已涉及 Picker 和 AI 建议弹窗的辅助窗口失焦问题。
- **原因分析**：模态焦点保护未充分约束同一面板内部的窗口切换。鼠标点击非输入区域后，输入缓冲区的局部 Esc 映射失效，导致退出路径中断。
- **建议方案**：合并到现有辅助窗口焦点问题，统一排查 Picker、模型选择器及其他带输入栏的多窗口弹窗。对只读辅助窗口禁用鼠标聚焦并保留滚轮操作，对允许聚焦的窗口统一绑定退出回调。补充鼠标点击列表、预览区后按 Esc 关闭并恢复原窗口的回归测试。
  - **处理说明**：Picker 列表与预览禁用鼠标聚焦，主输入窗转发滚轮并收回异常焦点。模拟点击两窗、强制切窗后按 Esc，均返回原窗口。
- **关联笔记**：#140
- **历史记录**：
  - [2026-12-27 19:15:47] 提出: 输入型弹窗被鼠标夺取焦点后 Esc 无法退出
  - [2026-12-27 19:15:47] 修复: Picker 列表与预览禁用鼠标聚焦，主输入窗转发滚轮并收回异常焦点。模拟点击两窗、强制切窗后按 Esc，均返回原窗口。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 19:18:01

### [x] #70 [P0] `agent_term` 误输入会话参数会终止当前 Codex，后台重启未绑定目标缓冲区
- **依据**：agent_term.lua:565-570,640-727,885-912
- **原因分析**：未知首词直接当会话 ID，后续文本被忽略。切换时先停止原进程，无法恢复目标也会丢掉当前交互。jobstart 的 term 模式作用于当前缓冲区，后台重启时可能选错窗口或启动失败。
- **建议方案**：按文档校验 ID 和多余参数，若支持 Codex 命名会话则在替换存活会话前确认。用 nvim_buf_call 绑定目标。验证误输 sned 不改变 job_id，后台重启保留代码窗及焦点。
  - **处理说明**：切换前校验 UUID 和参数数量，替换运行中的终端前先确认目标存在。用 `nvim_buf_call` 绑定终端缓冲区。模拟终端验证了误输、目标不存在、查询失败时进程保活，以及后台重启保留代码窗焦点。
- **历史记录**：
  - [2026-12-27 13:48:44] 提出: 误输入会话参数会终止当前 Codex，后台重启未绑定目标缓冲区
  - [2026-12-27 13:48:44] 修复: 切换前校验 UUID 和参数数量，替换运行中的终端前先确认目标存在。用 `nvim_buf_call` 绑定终端缓冲区。模拟终端验证了误输、目标不存在、查询失败时进程保活，以及后台重启保留代码窗焦点。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-27 18:46:55

### [x] #96 [P2] `ai` 模型选择器仍用旧后端的模型名称说明 Codex 列表
- **依据**：ai.lua:578-589,4438；acp.lua:237-292
- **原因分析**：模型标题固定列出 Helium、Neon 和 Opus，即使当前后端从未返回这些名字也会显示。按旧型号关键字分组还可能把未知型号都标成 Balanced。
- **建议方案**：标题与候选依据后端实际返回值生成，缺少分组依据时只显示名称和当前选择。分别测试 Codex、旧 Mock、自定义模型以及空列表，保留手动选模。
  - **处理说明**：全局与聊天选模按 ACP 返回顺序展示名称、不同的 ID 和当前选择，去掉固定型号示例及推断分档。已用模拟后端验证默认、自定义型号、冷启动加载和手动切换。
- **历史记录**：
  - [2026-12-27 14:02:26] 提出: 模型选择器仍用旧后端的模型名称说明 Codex 列表
  - [2026-12-27 14:02:26] 修复: 全局与聊天选模按 ACP 返回顺序展示名称、不同的 ID 和当前选择，去掉固定型号示例及推断分档。已用模拟后端验证默认、自定义型号、冷启动加载和手动切换。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-27 18:45:49

### [x] #62 [P1] `ai` AI Refactor 缺少重构思路说明、分块审阅批准回退及退出二次确认
- **依据**：Note #123 (feature_usage.ai_refactor=5): refactor结果缺原因思路说明，仅能整段接受/抛弃，建议分块审阅批准回退，退出前二次确认
- **原因分析**：1) ai.lua:3019 run_refactor() 提示词强制只输出单个代码块，_extract_code_block() 丢弃了重构原因与思路说明；2) ai.lua:1165 open_diff_preview() 仅展示扁平 unified diff，<CR>/a 一次性整段覆写 start_line..end_line，不支持按 hunk 逐块审阅、批准与回退；3) ai.lua:1241 q/<Esc> 直接关闭弹窗丢弃计划，无二次确认。
- **建议方案**：1) 升级 run_refactor() 提示词与解析器，输出结构化重构原因/思路摘要与目标代码；2) 基于 vim.text.diff(indices) 构建分块审阅浮窗(顶部展示思路，按 hunk 支持 ]h/[h 切块、y/<CR> 单块批准、u 单块回退、A 全部应用并动态维护行偏移与 status_hints)；3) q/<Esc> 退出前调 ui.confirm() 默认取消并提示退出后重构计划不可找回；4) 补 verify_ai.lua 测试。
  - **处理说明**：`ai.lua` 升级 `M.refactor()` 提示词要求先输出 `### 重构思路` 要点再给代码块，新增 `_parse_refactor_output()` 与分块审阅弹窗 `open_refactor_preview()`（支持逐块批准/回退、全应用/全回退、动态偏移同步、严格只读、`q/<Esc>` 调 `ui.confirm` 默认取消）；已在 `verify_ai.lua` 补齐断言。
- **追问记录**：
  - [x] #F1 [2026-12-25 15:11:00] 意见：<br>1. 重构思路文字冗长难读，考虑放置到左侧单独浮窗中，限制宽度，方便阅读<br>2. 随着光标在重构块中的移动，在右侧单独浮窗中展示相应的代码diff预览
    - 处理 [2026-12-25 15:18:00]：`ai.lua` 重构 `open_refactor_preview()` 为三浮窗两栏布局：左上独立「重构思路」浮窗限宽 `<=46` 列自动换行，左下紧凑「重构块」列表，右侧独立「代码 Diff 预览」浮窗随 `CursorMoved`/切块实时刷新（含上下 3 行上下文）；支持 `<Tab>`/`<S-Tab>` 切窗、`<M-j>`/`<M-k>` 滚 Diff 及三窗联动关闭与单模态管理；已在 `verify_ai.lua` 补齐断言。
  - [x] #F2 [2026-12-25 16:03:20] 意见：<br>1. 重构思路所在浮窗单独占据左侧，支持通过up/down翻阅<br>2. 取消tab切换浮窗，不好用<br>3. 像前一个版本一样，在居中浮窗直接给出所有重构代码块，随着光标的移动在右侧浮窗中跟着展示代码的diff效果，注意上下文多一些，支持通过M-j/M-k翻阅右侧浮窗
    - 处理 [2026-12-25 16:08:00]：`ai.lua` 重构 `open_refactor_preview()` 为三列并排浮窗：左侧独立「重构思路」浮窗（限宽 `<=38` 列、不可聚焦、支持 `<Up>`/`<Down>` 滚动），居中主浮窗内联展示全部重构块及增删行，移除 `<Tab>` 切窗；右侧独立「代码 Diff 预览」浮窗随光标移动实时渲染并从原缓冲读取上下各 10 行带行号上下文（支持 `<M-j>`/`<M-k>` 滚动）；已在 `verify_ai.lua` 补齐断言。
  - [x] #F3 [2026-12-25 16:33:35] 空间太紧凑了，还是改回上个版本的3格模式，但是整体加宽加高；左上展示重构思路，占据整体2/3以上高度，通过up/down滚动，高亮展示列表字符提升阅读体验；左下列出所有重构块，j/k移动；右侧给出diff预览，同样上下文多一些
    - 处理 [2026-12-25 16:36:00]：`ai.lua` 将 `open_refactor_preview()` 升级为加宽加高的两栏三格布局（最宽 196 / 最高 52，随终端自适应）：左上「重构思路」占左侧 `70%` 高度（`>= 2/3`，支持 `<Up>`/`<Down>` 滚动，高亮列表前缀、加粗与行内代码），左下紧凑「重构块」列表（`j`/`k` 移动实时联动右侧），右侧「代码 Diff 预览」从原缓冲拉取上下各 12 行上下文（支持 `<M-j>`/`<M-k>` 滚动）；保持移除 `<Tab>` 切窗；已在 `verify_ai.lua` 补齐断言。
  - [x] #F4 [2026-12-25 16:45:28] 左侧浮窗进一步加宽；多条重构思路之间用空行隔开，不要挤在一起；当选中某个重构块时，同时背景高亮与之较为相关的重构思路
    - 处理 [2026-12-25 16:48:00]：`ai.lua` 将左侧栏加宽至整体 `44%`（上限 `76` 列，窄屏保留右侧 `>= 34` 列），在多条重构思路间插入空行分隔；新增 `find_related_reasoning()` 按反引号符号、行号范围与代码标识符实时评分（无匹配时按块序号比例兜底），切换重构块时用 `InkstoneAiTargetInfo` 整行背景高亮相关思路并按需自动滚动可见；已在 `verify_ai.lua` 补齐断言。
- **关联笔记**：#123
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 16:59:37

### [x] #48 [P1] `ui` Feedback 编辑区 (vim.ui.input) 无法通过 Ctrl+/ 回退修改
- **依据**：Note #106: feedback: 问题描述编辑区无法通过c-/回退修改
- **原因分析**：telemetry.lua 新建/编辑笔记与追问均调用 vim.ui.input()；ui.lua install_ui_input() 启用 lock_float_keys(strict) 禁用了 Normal 模式 u/<C-r>，且 attach_readline() 仅绑定 <C-a/e/w/u/k/y> 等键并通过 nvim_buf_set_lines 直接改写行，未绑定 <C-/> 与 <C-_>（终端 Ctrl+/ 编码）也未维护撤销栈。
- **建议方案**：1) 在 ui.lua attach_readline() 中维护缓冲区级轻量 undo 快照栈（在 Readline 变更及文本编辑点压栈），同时绑定 Insert/Normal 模式下的 <C-/> 与 <C-_> 执行回退并恢复光标；2) 避免 Neovim 默认 <C-_> 触发反向输入；3) 在 verify_ui.lua 补充输入与 Readline 删除后按 <C-/>/<C-_> 回退的回归测试。
  - **处理说明**：`ui.lua` `attach_readline()` 增加缓冲区级轻量 undo 快照栈（记录 Readline 与文本边界快照），并在 Insert/Normal 模式绑定 `<C-/>` 与 `<C-_>` 执行回退与光标恢复（同时阻断 Neovim 默认反向输入）；已在 `verify_nvim.lua` 补齐断言。
- **追问记录**：
  - [x] #F1 [2026-12-25 13:41:12] note和follow编辑框支持alt回车编辑（注意完整处理记录里面的显示排版）
    - 处理 [2026-12-25 14:00:00]：`ui.lua` `install_ui_input()` 新增 `opts.multiline` 支持 `<M-CR>`/`<A-CR>` 插入换行并按 `\n` 提交；`telemetry.lua` 为 Note/Follow-up 启用多行与 `keep_newlines`，`FEEDBACK.md` 通过 `<br>` 无损往返，列表折叠为单行预览，`K` 详情与 `完整处理记录` 浮窗按缩进对齐多行渲染；已在 `verify_nvim.lua`/`verify_telemetry.lua` 补齐断言。
  - [x] #F2 [2026-12-25 14:50:50] 回车后无法退格删除
    - 处理 [2026-12-25 15:18:00]：`ui.lua` `attach_readline()` 升级 `delete_prev_char()`（`<BS>`/`<C-h>`）在非首行行首时自动将当前行并入上一行并恢复光标到拼接处（同步更新 undo 快照与 `on_change` 回调），并升级 `delete_next_char()`（`<Del>`/`<C-d>`）在非末行行尾时并入下一行；已在 `verify_nvim.lua` 补齐断言。
  - [x] #F3 [2026-12-25 15:46:47] ctrl-k应可以删除空行
    - 处理 [2026-12-25 16:08:00]：`ui.lua` `attach_readline()` 升级 `kill_to_eol()`（`<C-k>`），在行尾（含空行）自动将下一行并入当前行或删除末尾空行，同步维护 undo 快照与 `on_change`；已在 `verify_nvim.lua` 补齐断言。
- **关联笔记**：#106
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 16:15:31

### [x] #59 [P1] `org` Org 编辑增强：自动解析 [/] 进度、插入态 Tab 调层级及修正 - [] 格式
- **依据**：Insight #59 Followup #F1 (ts=1798173674): 复制粘贴/dd/填x/删x未刷新进度；删x或空格形成[]及行首-[]未自动修正
- **原因分析**：1) org.lua:3668 TextChanged/InsertLeave 仅在 InsertLeave 调 schedule_cookie_refresh()，Normal 态 p/dd/rx/x/>> 触发 TextChanged 不刷新进度；2) org.lua:392 normalize_empty_checkbox_line() 仅挂 TextChangedI、正则 %s+ 漏掉行首 -[] 且 pos[2]<prefix_end 拦截删 x/空格后的 []；3) Insert 填 x 常产生 [x ]/[ x] 及 -[x]/- [x]foo，parse_checkbox 无法识别。
- **建议方案**：1) TextChanged/InsertLeave/TextChangedI 统一节流触发进度刷新与规范化(用 undojoin 合并撤销块并用 undotree().seq_cur 避开 u 回退)；2) 扩展规范化覆盖行首 -[]、Normal/Insert 删字符后的 []、-[ ]/-[x] 缺空格、- [x]foo 后缺空格及 [x ]/[ x]/[/ ]/[ -] 双字符误填，同步刷新高亮与状态栏计数；3) BufWipeout/VimLeavePre 清理 cookie_timers 并补 verify_org.lua 测试。
  - **处理说明**：`org_parser.lua` 扩展识别 `[/]`/`[%]` 占位进度（通过 `split_checkbox_prefix()` 剥离行首复选框标记避免误改 `- [/]` DOING 状态）、按浅层缩进统计标题与父复选框子项；`org.lua` 增加 `TextChangedI`/`InsertLeave` 节流自动刷新、`normalize_empty_checkbox_line()` 自动修正行首 `- []` 为 `- [ ] `，并在 Insert `<Tab>`/`<S-Tab>` 支持 PUM 导航与任务缩进/标题升降级联动刷新父进度；已在 `verify_org.lua` 补齐断言。
- **追问记录**：
  - [x] #F1 [2026-12-25 13:34:47] 完成进度的更新不够智能，当复制粘贴添加任务、dd删除任务、填x标记任务完成、删除x时均未能正常刷新；此外删除x或空格形成的'[]'未得到自动修正；在任务行首输入-[]也是个很明显的修正信号；请根据以上思路将其它你能想到自动修复和更新工作也做...
    - 处理 [2026-12-25 14:00:00]：`org_parser.lua` 新增 `normalize_checkbox_line()` 统一自动修复 `-[]`/`- []`/`-[x]`/`- [x]foo`/`[x ]`/`[ x]`/`[/ ]`/`[  ]`；`org.lua` 在 `TextChanged`/`TextChangedI`/`InsertLeave` 统一规范化（`undojoin` 合并撤销块且跳过 `u` 回退）并节流刷新进度 cookie 与高亮，并在 `BufWipeout`/`VimLeavePre` 清理 `cookie_timers`；已在 `verify_org.lua` 补齐断言。
  - [x] #F2 [2026-12-25 14:31:20] 粘贴新增任务后，通过u回退时仅回退了进度，新增的任务仍然在；进度刷新操作是否不应该进入undo栈？
    - 处理 [2026-12-25 15:18:00]：`org.lua` 在 `update_cookies_in_buf()` 内通过 `nvim_buf_call` + `undojoin` 将进度刷新并入前一步编辑的撤销块，并同步 `last_undo_seq`；用户触发 `u` 时立即停止待执行 `cookie_timers` 并在定时回调里校验 `cur_seq >= last_undo_seq`，保证一次 `u` 同步回退任务和进度；已在 `verify_org.lua` 补齐断言。
- **关联笔记**：#118
- **状态**：`done` · 类型 `improvement` · 出现 2 次 · 更新于 2026-12-25 15:27:23

### [x] #64 [P1] `keymaps` <C-o>/<C-i>/<C-t> 复合 <Cmd> 映射触发 E1255 错误
- **依据**：recent_events 在 ts=1798178520 连续记录 E1255: <Cmd> mapping must end with <CR> (首次及 x5 里程碑)，module_errors.core 由 30 增至 32
- **原因分析**：为修复 #125 中 normal! 吞掉 <C-i>(\t)，core/keymaps.lua:192-194 将 <C-o>/<C-i>/<C-t> 改为前置跳转键接 <Cmd>lua ...<CR> 的复合映射；跳转期间触发切窗/BufEnter/终端状态变化时，typebuf 中残留的 <Cmd> 易触发 E1255。agent_term.lua:349-350 存在同类 <C-\><C-n><Cmd> 复合映射，且 verify_agent_term.lua:424-441 未校验 vim.v.errmsg=="" 致漏检。
- **建议方案**：1) 将 core/keymaps.lua:192-194 的 <C-o>/<C-i>/<C-t> 改回纯 Lua 回调：用 pcall(vim.cmd.normal, { args = { vim.v.count1 .. term }, bang = true }) 执行跳转（前置计数防 Ex 吞掉 <C-i> 并保留计数），buftype~='terminal' 时再居中 zz，彻底移除 <Cmd>；2) 将 agent_term.lua:349-350 的复合 <Cmd> 审计改为纯 Lua 回调；3) 在 verify_agent_term.lua 补齐跳转前后 vim.v.errmsg=="" 断言。
  - **处理说明**：`core/keymaps.lua` 将 `<C-o>`/`<C-i>`/`<C-t>` 改为纯 Lua 回调（`tostring(vim.v.count1) .. term` 前置计数防 Ex 吞掉 `<C-i>` 并彻底移除 `<Cmd>`）；`agent_term.lua` 将 `<C-h>`/`<M-q>` 改为 `vim.cmd.stopinsert()` 纯 Lua 回调；已在 `verify_agent_term.lua` 补齐 `vim.v.errmsg == ""` 断言。
- **历史记录**：
  - [2026-12-25 14:26:26] 提出: <C-o>/<C-i>/<C-t> 复合 <Cmd> 映射触发 E1255 错误
  - [2026-12-25 15:18:00] 修复: `core/keymaps.lua` 将 `<C-o>`/`<C-i>`/`<C-t>` 改为纯 Lua 回调（`tostring(vim.v.count1) .. term` 前置计数防 Ex 吞掉 `<C-i>` 并彻底移除 `<Cmd>`）；`agent_term.lua` 将 `<C-h>`/`<M-q>` 改为 `vim.cmd.stopinsert()` 纯 Lua 回调；已在 `verify_agent_term.lua` 补齐 `vim.v.errmsg == ""` 断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 15:22:41

### [x] #65 [P2] `telemetry` E349 等良性交互报错未过滤且误归类至已移除的 cursor 模块
- **依据**：recent_events 新增 error (ts=1798178575, module=cursor): E349: No identifier under cursor，导致已移除模块 module_errors.cursor 增至 3 并计入 new_errors_since
- **原因分析**：1) telemetry.lua:4253-4270 的 BENIGN_VIM_ERRMSG_CODES 遗漏 E349（空白处按 gd/*/#/K/<C-]> 触发）及 E348/E446/E447/E490/E553/E380/E381/E776 等良性交互报错，被 poll_runtime_errors() 误记为错误；2) telemetry.lua:589 的 infer_module() 仍残留已删除插件的 cursor 子串规则，将含 cursor 的通用 Vim 报错归入不存在的 cursor 模块。
- **建议方案**：1) 在 telemetry.lua:4253-4270 的 BENIGN_VIM_ERRMSG_CODES 中补充 E349 及同类良性交互错误码（E348/E446/E447/E490/E553/E380/E381/E776）；2) 删除 telemetry.lua:589 infer_module() 中已废弃的 cursor 子串分支；3) 在 tests/verify_telemetry.lua 补充 E349 过滤且不污染 module_errors 的断言。
  - **处理说明**：`telemetry.lua` 在 `BENIGN_VIM_ERRMSG_CODES` 中补充 `E348`/`E349`/`E380`/`E381`/`E446`/`E447`/`E490`/`E553`/`E776`，并删除 `infer_module()` 中已移除插件的 `cursor` 子串规则；已在 `verify_telemetry.lua` 补齐断言。
- **历史记录**：
  - [2026-12-25 14:29:44] 提出: E349 等良性交互报错未过滤且误归类至已移除的 cursor 模块
  - [2026-12-25 15:18:00] 修复: `telemetry.lua` 在 `BENIGN_VIM_ERRMSG_CODES` 中补充 `E348`/`E349`/`E380`/`E381`/`E446`/`E447`/`E490`/`E553`/`E776`，并删除 `infer_module()` 中已移除插件的 `cursor` 子串规则；已在 `verify_telemetry.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 15:22:12

### [x] #56 [P1] `ai` Refactor 输入框按 Esc 取消仍触发任务，且 Diff 结果窗非严格只读
- **依据**：Note #114: ai: 打开了refactor启动窗口后esc仍然启动了分析任务；refactor结果缓冲区应该为只读模式，只允许normal光标移动
- **原因分析**：1) ai.lua:2991 run_refactor(instruction) 未区分 nil 取消与空串，把 vim.ui.input 按 Esc 传回的 nil 当成空指令并回退默认文案继续发起 ACP 请求；2) ai.lua:1192 open_diff_preview() 异步弹出浮窗时未 stopinsert、未设 bo.readonly=true 与 status_hints，且 readonly 键锁未屏蔽 Visual/部分快捷键。
- **建议方案**：1) ai.lua run_refactor() 开头先判 if instruction == nil then return end 彻底响应 Esc/<C-c> 取消；2) open_diff_preview() 调用 stopinsert、设 bo.readonly=true/modifiable=false 并补 status_hints，用 strict 键锁仅放行 Normal 光标移动(h/j/k/l/gg/G/<C-d/u/f/b>)及 <CR>/a 应用、q/<Esc> 关闭；3) 补充 verify_ai.lua 回归测试。
  - **处理说明**：`ai.lua` 的 `run_refactor()` 开头显式 `if instruction == nil then return end` 响应 Esc 取消；`open_diff_preview()` 调用 `stopinsert`、设置 `readonly=true`/`modifiable=false`/`swapfile=false` 与 `DIFF` 状态栏提示，并采用 `strict` 键锁仅放行 Normal 移动键（保留裸 `g`/`G` 供 `gg`/`G`）及 `<CR>/a/q/<Esc>`；已在 `verify_ai.lua` 补齐断言。
- **追问记录**：
  - [x] #F1 [2026-12-25 13:03:02] refactor的结果没有提供重构原因和思路说明，且要么整体接受要么整体抛弃，建议分块进行审阅、批准、回退；退出重构弹窗前要二次确认，提示退出后重构计划不可找回
    - 处理 [2026-12-25 14:00:00]：已与 #62 一并实现：`ai.lua` 新增重构思路解析与分块审阅弹窗 `open_refactor_preview()`（支持逐块批准/回退、全应用/全回退、动态行偏移及退出前 `ui.confirm` 默认取消确认）。
- **关联笔记**：#114
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 15:00:00

### [x] #61 [P1] `telemetry` :InkstoneNote 打开后停留在 Normal 模式且未保留上次编辑草稿
- **依据**：Note #122 (ft=inkstone_help): 进入:InkstoneNote时光标处于normal模式，没有意义；另外保留上次编辑的草稿
- **原因分析**：1) ui.lua:1710 install_ui_input() 仅同步调用 startinsert! 缺少 vim.schedule 二次兜底；经命令面板(picker.lua:66 close_active() 的 stopinsert)或 Ex 命令行触发 :InkstoneNote 时，延迟生效的 stopinsert 会把刚打开的输入框踢回 Normal 模式；2) ui.lua finish(nil) 取消时未回传当前文本，telemetry.lua:4607/3948 亦无草稿缓存。
- **建议方案**：1) ui.lua install_ui_input() 增加 vim.schedule 校验(窗口有效且未结束、非 Insert 时补调 startinsert!)，并支持 opts.on_cancel(draft) 在 <Esc>/<C-c>/WinClosed 时回传未提交文本；2) telemetry.lua 抽离共享 open_note_input() 统一 :InkstoneNote 与面板 <C-n>，取消时缓存草稿、重开自动回填(光标置末)、提交成功后清空并补 status_hints；3) 补充回归测试。
  - **处理说明**：`ui.lua` `install_ui_input()` 增加 `vim.schedule` 二次 `startinsert!` 兜底及 `opts.on_cancel(draft)` 取消回传草稿；`telemetry.lua` 抽离共享 `open_note_input()` 统一 `:InkstoneNote` 与面板 `<C-n>`，跨热重载暂存/自动回填未提交草稿并在提交后清空；已在 `verify_nvim.lua`/`verify_telemetry.lua` 补齐断言。
- **关联笔记**：#122
- **历史记录**：
  - [2026-12-25 14:00:00] 提出: :InkstoneNote 打开后停留在 Normal 模式且未保留上次编辑草稿
  - [2026-12-25 14:00:00] 修复: `ui.lua` `install_ui_input()` 增加 `vim.schedule` 二次 `startinsert!` 兜底及 `opts.on_cancel(draft)` 取消回传草稿；`telemetry.lua` 抽离共享 `open_note_input()` 统一 `:InkstoneNote` 与面板 `<C-n>`，跨热重载暂存/自动回填未提交草稿并在提交后清空；已在 `verify_nvim.lua`/`verify_telemetry.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 14:59:57

### [x] #63 [P2] `keymaps` 未匹配 Leader 组合缺少大小写误按自动纠偏与 <Space>ad 引导提示
- **依据**：recent_events 新增 <Space>ad (x2, ts=1798172859)、<Space>nr (x1, ts=1798174072)；unmatched_leaders 含 <Space>ad(x2)/<Space>nu(x2)/<Space>aS(x1)/<Space>nA(x1) 等大小写错位
- **原因分析**：core/keymaps.lua:206 UNMATCHED_LEADER_HINTS 仅依赖手工静态表，未覆盖近期出现的 <Space>ad（对应 <leader>aD 审查 Git Diff 或 <leader>d 诊断）与 <Space>nr（对应 <leader>nw 周报），也未动态检测末位大小写切换后的已映射按键，导致同类大小写误按反复缺失引导。
- **建议方案**：1) 在 core/keymaps.lua _leader_hint() 中增加动态大小写兜底：若将末字符切换大小写后存在已映射 <leader> 键（查 maparg 读取 desc），自动提示正确大小写快捷键；2) 补充 <Space>ad 与 <Space>nr 静态提示；3) 在 verify_nvim.lua 增加大小写误按自动引导断言。
  - **处理说明**：`core/keymaps.lua` 在 `UNMATCHED_LEADER_HINTS` 补充 `<Space>ad` 与 `<Space>nr` 静态引导，并在 `_leader_hint()` 增加末字母大小写翻转后的动态 `maparg()` 查表纠偏；已在 `verify_nvim.lua` 补齐断言。
- **历史记录**：
  - [2026-12-25 14:00:00] 提出: 未匹配 Leader 组合缺少大小写误按自动纠偏与 <Space>ad 引导提示
  - [2026-12-25 14:00:00] 修复: `core/keymaps.lua` 在 `UNMATCHED_LEADER_HINTS` 补充 `<Space>ad` 与 `<Space>nr` 静态引导，并在 `_leader_hint()` 增加末字母大小写翻转后的动态 `maparg()` 查表纠偏；已在 `verify_nvim.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 14:59:46

### [x] #46 [P1] `ai` 切换 AI 模型向未附着/过期会话发送请求触发 Session not found
- **依据**：recent_events 连续记录 5 次错误 (ts=1798128271..1798128405): Failed to switch AI model: Session not found: 73a251d4-... (count=4 + v:errmsg x1)
- **原因分析**：ai_chat.lua 的 non_custom_sids() 与 switch_model_action() 未校验 acp_attached==true，将磁盘恢复或旧 ACP 进程遗留的离线 acp_sid 交给 ai.lua apply_model_choice() 调用 acp.set_model()；且对已过期的 analysis/review/chat sid 未识别 Session not found 并清理，导致每次切模型均报 ERROR。
- **建议方案**：1) ai_chat.lua 的 non_custom_sids() 与 switch_model_action() 仅对 acp_attached==true 会话发 set_model，离线会话仅更新本地 model_id 并落盘；2) ai.lua apply_model_choice() 捕获 Session not found 时自动失效对应过期 sid/重置 acp_attached 而不报错；3) 补充离线会话切模型与过期 sid 自愈回归测试。
  - **处理说明**：`ai_chat.lua` 的 `all_sids()`/`non_custom_sids()` 与 `switch_model_action()` 仅对 `acp_attached==true` 会话发送 `set_model`，离线会话仅更新本地模型并落盘，并新增 `invalidate_acp_sid()`；`ai.lua` `apply_model_choice()` 遇 `Session not found` 自动失效过期 sid 不再误报；已在 `verify_ai.lua` 补齐断言。
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 切换 AI 模型向未附着/过期会话发送请求触发 Session not found
  - [2026-12-25 12:19:00] 修复: `ai_chat.lua` 的 `all_sids()`/`non_custom_sids()` 与 `switch_model_action()` 仅对 `acp_attached==true` 会话发送 `set_model`，离线会话仅更新本地模型并落盘，并新增 `invalidate_acp_sid()`；`ai.lua` `apply_model_choice()` 遇 `Session not found` 自动失效过期 sid 不再误报；已在 `verify_ai.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 13:42:50

### [x] #47 [P1] `ai` 编辑器按 u 撤销已应用的 AI 修复后未同步回退建议状态
- **依据**：Note #105; recent_events 紧邻出现 Unable to revert: lines changed since apply. (x2, ts=1798130050) 与 ai_reverted (x2, ts=1798130140)
- **原因分析**：ai.lua apply_finding_fix() 应用修改后设 finding.accepted=true 并提示 press 'u' to undo，但未记录 undotree().seq_cur 也未在 TextChanged 中监听撤销；用户在代码区按 u 回退后，建议仍保持已应用状态，后续在 <leader>al 按 u 回退会因行内容不匹配触发 Unable to revert 告警。
- **建议方案**：1) apply_finding_fix() 记录应用前后 undotree().seq_cur 与原行范围；2) 在 TextChanged 中检测当前 buffer 的 undo 是否回退某已应用 finding（匹配 seq 或行内容恢复为 orig_lines），同步置 accepted=false、还原兄弟 finding 偏移、更新持久化与诊断，并在底部提示已同步回退该 AI 建议状态；3) 补充 verify_ai.lua 回归测试。
  - **处理说明**：`ai.lua` `apply_finding_fix()` 记录 `undo_seq_before`/`undo_seq_after` 与原始行范围，并通过 `internal_buf_mutating` 区分内部写与用户撤销；在 `TextChanged` 中调用 `sync_undone_findings()` 检测回退，同步置 `accepted=false`、还原兄弟建议偏移、更新持久化与诊断并在底部提示；已在 `verify_ai.lua` 补齐断言。
- **关联笔记**：#105
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 编辑器按 u 撤销已应用的 AI 修复后未同步回退建议状态
  - [2026-12-25 12:19:00] 修复: `ai.lua` `apply_finding_fix()` 记录 `undo_seq_before`/`undo_seq_after` 与原始行范围，并通过 `internal_buf_mutating` 区分内部写与用户撤销；在 `TextChanged` 中调用 `sync_undone_findings()` 检测回退，同步置 `accepted=false`、还原兄弟建议偏移、更新持久化与诊断并在底部提示；已在 `verify_ai.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 13:42:20

### [x] #49 [P1] `org` Markdown 按 u 撤销涉及归档子树时应前置拦截并提示用 <leader>nU
- **依据**：Note #107: org: 检查u回退影响的内容，如果与子树归档相关联，则临时禁止u操作并提示需通過<leader>nU回退归档
- **原因分析**：org.lua attach_markdown_buffer() 当前的 Normal u 映射会先无条件执行 normal! u 再事后弹 ui.confirm，若用户取消确认或用 Nu 跨越归档节点（_find_undo_archive_match 仅做单步 seq 精确相等判断），会导致源文档与 archive.md 出现重复副本且未在撤销前阻止操作。
- **建议方案**：1) 在 Normal u 映射中先依据 undotree() 预判回退 count1 步经过的 seq 是否命中/跨越 archive_undo_stack 中同文件的归档记录；2) 命中时直接临时禁止执行 u（保持源 buffer 不变、不再弹确认框），并在底部以 WarningMsg 提示需按 <leader>nU 同步回退归档；3) <leader>nU 恢复弹栈后自动解除限制，更新 verify_org.lua 测试。
  - **处理说明**：`org.lua` 将归档 `undo_after` 移至 `update_cookies_in_buf()` 之后避免 seq 漂移；新增 `_predict_undo_archive_hit()` 遍历 `undotree()` 预判 `u`/`Nu` 是否命中或跨越归档记录，Markdown Normal `u` 命中时直接前置拦截并提示按 `<leader>nU` 同步回退（不改 buffer、不弹 confirm）；已在 `verify_org.lua` 补齐断言。
- **关联笔记**：#107
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: Markdown 按 u 撤销涉及归档子树时应前置拦截并提示用 <leader>nU
  - [2026-12-25 12:19:00] 修复: `org.lua` 将归档 `undo_after` 移至 `update_cookies_in_buf()` 之后避免 seq 漂移；新增 `_predict_undo_archive_hit()` 遍历 `undotree()` 预判 `u`/`Nu` 是否命中或跨越归档记录，Markdown Normal `u` 命中时直接前置拦截并提示按 `<leader>nU` 同步回退（不改 buffer、不弹 confirm）；已在 `verify_org.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 13:34:53

### [x] #50 [P1] `org` Org Capture 写入的代码引用路径丢失项目根，gd 跳转失败
- **依据**：Note #108; recent_events 同期出现 File not found: ~/notes/demo/main.odin (x4), ~/notes/nvim/ORG.md (x1) 与 LSP textDocument/definition not supported (x4)
- **原因分析**：三处缺陷叠加：1) org.lua code_ref_for_cursor() 捕获到全局 ~/notes/inbox.md 时仅写相对路径 rel:line 丢失原项目根；2) follow_link() 调 project_root_for(bufnr) 未传 exclude_org_dir=true，误将含 .git 的 ~/notes 当作项目根；3) org_parser.link_at_cursor() 字符集缺 ~，且 gd 未命中时在 Markdown 中盲调 vim.lsp.buf.definition() 触发告警。
- **建议方案**：1) 捕获到全局 notes 且源文件在 org_dir 外时，ref 写入规范绝对路径（支持 ~/ 缩写）；2) link_at_cursor() 字符集补充 ~，follow_link() 展开 ~/ 并对历史相对路径按 exclude_org_dir 项目根/cwd/已开代码 buffer 依次解析；3) Markdown 的 gd 优先跳转行内 ref，且仅在存在支持 definition 的 LSP 时回退调用；补充回归测试。
  - **处理说明**：`org_parser.lua` `link_at_cursor()` 扩展支持 `~@+` 并过滤 URL；`org.lua` `code_ref_for_cursor()` 对全局 `inbox`/`journal` 捕获写入 `~/` 缩写规范绝对路径（仓库 `TODO.md` 保留相对路径），`follow_link()` 支持 `~/` 展开、`(ref: ...)` 回退与 `exclude_org_dir=true` 多级解析，Markdown `gd` 仅在挂载支持 `textDocument/definition` 的 LSP 时才回退调用；已在 `verify_org.lua` 补齐断言。
- **关联笔记**：#108
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: Org Capture 写入的代码引用路径丢失项目根，gd 跳转失败
  - [2026-12-25 12:19:00] 修复: `org_parser.lua` `link_at_cursor()` 扩展支持 `~@+` 并过滤 URL；`org.lua` `code_ref_for_cursor()` 对全局 `inbox`/`journal` 捕获写入 `~/` 缩写规范绝对路径（仓库 `TODO.md` 保留相对路径），`follow_link()` 支持 `~/` 展开、`(ref: ...)` 回退与 `exclude_org_dir=true` 多级解析，Markdown `gd` 仅在挂载支持 `textDocument/definition` 的 LSP 时才回退调用；已在 `verify_org.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 13:24:44

### [x] #51 [P1] `org_sync` Org Sync 同步中状态栏缺少动画，完成后缺少含 diff 统计的结果提示
- **依据**：Note #109: org: 当sync时在状态栏应该展示动画，而不是简单的ORG:sync标识，完成后在底部给出同步结果，包括diff统计
- **原因分析**：org_sync.lua status_badge() 仅返回静态 ORG:sync 且未接入 statusline.lua 的 120ms spinner 定时器（且在 org.lua 中会被计时徽章遮挡）；同时 org_sync.sync() 未采集 commit/pull 前后的 git diff --shortstat，完成提示仅有通用文案（自动同步更是静默），无法直观看到变更文件数与增删行统计。
- **建议方案**：1) org_sync.lua 暴露 is_syncing() 并在状态切换时调 statusline.notify_activity_change()，在 statusline.lua 的 activity spinner 接入动画徽章（如 ⠋ OrgSync，独立于计时徽章）；2) sync() 采集本地提交与 pull --rebase 前后的 --shortstat（文件数/+增/-删），完成后在底部输出含 diff 统计的中文摘要；3) 补充 verify_org.lua 回归测试。
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneOrgSyncBusy`；`org_sync.lua` 暴露 `is_syncing()`、通知 `statusline.notify_activity_change()`、移除静态 `ORG:sync`，并在 `commit`/`pull --rebase` 采集 `--shortstat` 后输出含纯 ASCII `(+N/-M)` 统计的中文结果摘要及 `checktime`；`statusline.lua` 接入独立于计时徽章的 `OrgSync` 动画胶囊；已在 `verify_org.lua` 补齐断言。
- **关联笔记**：#109
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: Org Sync 同步中状态栏缺少动画，完成后缺少含 diff 统计的结果提示
  - [2026-12-25 12:19:00] 修复: `colors/inkstone.lua` 新增 `InkstoneOrgSyncBusy`；`org_sync.lua` 暴露 `is_syncing()`、通知 `statusline.notify_activity_change()`、移除静态 `ORG:sync`，并在 `commit`/`pull --rebase` 采集 `--shortstat` 后输出含纯 ASCII `(+N/-M)` 统计的中文结果摘要及 `checktime`；`statusline.lua` 接入独立于计时徽章的 `OrgSync` 动画胶囊；已在 `verify_org.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 13:23:13

### [x] #52 [P1] `ai` 移除全局 :AI context 命令，改为在各 Chat 会话内独立配置上下文注入
- **依据**：Note #110: ai: 全局命令'AI context'用处不大，正常应该去聊天会话中设置指定会话的上下文注入项
- **原因分析**：ai.lua 暴露了全局 :AI context 子命令（并同步出现在 statusline 命令提示、命令面板与速查表中），而 ai_context.lua 的 Context Tray 实为模块级全局单例 local tray = {}，导致在某一 Chat 会话内按 C 勾选 @diff/@buffers 会串扰其他会话，且未随会话持久化或分叉隔离。
- **建议方案**：1) 移除全局 :AI context 子命令并同步清理 statusline.lua cmd_hints、ui.lua 速查表及文档，入口收敛到 Chat 面板内 C 键；2) 改造 ai_context.lua open_tray()/build_bundle() 支持传入会话级 tray 状态，在 ai_chat.lua 为每个会话持久化独立 context_tray（含 fork 深拷贝与标题标注 Session #N）；3) 补充多会话上下文隔离测试。
  - **处理说明**：移除全局 `:AI context` 子命令及 `statusline.lua`/`ui.lua`/`DESIGN.md`/`ORG.md` 引用（修正 `inkstone_ai_context` 提示为 `C 清空`）；改造 `ai_context.lua` 全部 Tray 函数、`build_bundle()` 与 `open_tray()` 支持传入会话独立 `tray`（保留 `@org` 项）；`ai_chat.lua` 按会话持久化并 `fork` 深拷贝 `context_tray`；已在 `verify_nvim.lua`/`verify_ai.lua` 补齐断言。
- **关联笔记**：#110
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 移除全局 :AI context 命令，改为在各 Chat 会话内独立配置上下文注入
  - [2026-12-25 12:19:00] 修复: 移除全局 `:AI context` 子命令及 `statusline.lua`/`ui.lua`/`DESIGN.md`/`ORG.md` 引用（修正 `inkstone_ai_context` 提示为 `C 清空`）；改造 `ai_context.lua` 全部 Tray 函数、`build_bundle()` 与 `open_tray()` 支持传入会话独立 `tray`（保留 `@org` 项）；`ai_chat.lua` 按会话持久化并 `fork` 深拷贝 `context_tray`；已在 `verify_nvim.lua`/`verify_ai.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 13:19:43

### [x] #53 [P1] `ai_chat` 切换 Chat 会话时错误中断旧会话生成，且会话列表缺少未读闪烁提示
- **依据**：Note #111; recent_events 紧邻出现 ai_cancel: AI request cancelled (chat) (ts=1798161954)
- **原因分析**：acp.lua 已按 session_id 隔离 active_turns，但 ai_chat.lua 仍使用全局单槽 streaming/active_sid/turn_seq/cancel_seq，导致 switch_session() 与 new_session() 在 streaming 为真时直接调 M.cancel() 杀掉旧会话请求；同时未读标记仅有全局 state.unread_reply，且会话列表弹窗缺少单会话未读标记与闪烁定时器。
- **建议方案**：1) 将 streaming/turn_seq/cancel_seq/unread_reply 下沉到各会话对象，移除 switch_session()/new_session() 中的 M.cancel()，支持后台并行接收响应并落盘；2) 非当前会话（或隐藏态）完成回复时标记该会话 unread_reply=true 并通知状态栏，切入该会话时清除；3) 会话列表为未读会话展示徽章并用定时器闪烁（关窗清理定时器），补充回归测试。
  - **处理说明**：`ai_chat.lua` 将 `streaming`/`turn_seq`/`cancel_seq`/`in_flight_turns`/`unread_reply` 下沉到各会话对象，移除 `new_session()`/`switch_session()` 中的 `M.cancel()`，支持后台并行生成与切入自动清除未读；Sessions Manager 新增纯 ASCII `[NEW]`/`[...]` 徽章与闪烁定时器（关窗自动清理），且无徽章行保留无尾随空格对齐；已在 `verify_ai.lua` 补齐断言。
- **关联笔记**：#111
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 切换 Chat 会话时错误中断旧会话生成，且会话列表缺少未读闪烁提示
  - [2026-12-25 12:19:00] 修复: `ai_chat.lua` 将 `streaming`/`turn_seq`/`cancel_seq`/`in_flight_turns`/`unread_reply` 下沉到各会话对象，移除 `new_session()`/`switch_session()` 中的 `M.cancel()`，支持后台并行生成与切入自动清除未读；Sessions Manager 新增纯 ASCII `[NEW]`/`[...]` 徽章与闪烁定时器（关窗自动清理），且无徽章行保留无尾随空格对齐；已在 `verify_ai.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 13:18:44

### [x] #54 [P1] `agent_term` 全屏 Dev 终端通过 <C-o> 跳回时因全局 zz 映射导致输入栏居中
- **依据**：Note #112: ai: 当dev会话窗口占据全屏时，通过c-o从代码编辑缓冲区跳回到dev会话会导致输入栏居中
- **原因分析**：keymaps.lua:190 将全局 Normal <C-o>/<C-i> 映射为 <C-o>zz/<C-i>zz；全屏 Dev 终端同窗切代码后按 <C-o> 返回 inkstone_agent_term buffer 时，zz 会将底部输入行居中导致下半屏留空；且 agent_term.lua 未监听 BufEnter/BufWinEnter，CursorMoved 见 cur_top 变动反将 follow 置 false 使底对齐失效。
- **建议方案**：1) keymaps.lua 改造 <C-o>/<C-i>/<C-t>，执行跳转后仅在目标 buffer buftype ~= 'terminal' 时再执行 zz；2) agent_term.lua 在 setup_term_buf() 增补 BufEnter/BufWinEnter 监听，更新 term_state.win 并在 follow=true 时调用 snap_to_bottom() 保持视口贴底；3) 补充同窗 <C-o> 返回 Dev 终端不居中的回归测试。
  - **处理说明**：`core/keymaps.lua` 改造 `<C-o>/<C-i>/<C-t>` 仅在 `buftype ~= "terminal"` 时执行 `zz`；`agent_term.lua` 增补 `BufEnter`/`BufWinEnter`/`FocusGained` 监听以更新 `term_state.win` 并在 `follow=true` 时 `snap_to_bottom()`（含 `vim.schedule` 二次保底）；已在 `verify_agent_term.lua` 补齐断言。
- **关联笔记**：#112
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 全屏 Dev 终端通过 <C-o> 跳回时因全局 zz 映射导致输入栏居中
  - [2026-12-25 12:19:00] 修复: `core/keymaps.lua` 改造 `<C-o>/<C-i>/<C-t>` 仅在 `buftype ~= "terminal"` 时执行 `zz`；`agent_term.lua` 增补 `BufEnter`/`BufWinEnter`/`FocusGained` 监听以更新 `term_state.win` 并在 `follow=true` 时 `snap_to_bottom()`（含 `vim.schedule` 二次保底）；已在 `verify_agent_term.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 13:10:11

### [x] #55 [P1] `org` Agenda 隐藏 @sched 且缺计划日期快捷键，需调整计划与同步键位
- **依据**：Note #113: org: agenda中为显示任务的sched状态，也没有快捷键进行添加（建议用s，命令也改为<leader>as），同步按键调整c-s（命令改为<leader>aS）
- **原因分析**：org.lua:1620 build_agenda_content() 用 if t.due ... elseif t.sched 拼接日期，任务同时含 @due 与 @sched 时会隐藏 @sched；open_agenda() 仅绑定 d 设截止、s 同步，缺设 @sched 快捷键；另外 <leader>as 已被 ai.lua 占用于 AI status，Org 键位在 <leader>n*（现计划 <leader>nS、同步 <leader>ns）。
- **建议方案**：1) Agenda 行同时展示并独立高亮 @due 与 @sched；2) Agenda 内 s 绑定设 @sched（复用 date_input_validated），同步改绑 <C-s> 并更新状态栏提示；3) 为避免冲突 AI <leader>as，建议在 Org 命名空间对调为 <leader>ns 设 @sched（md 局部）与 <leader>nS 同步（全局），同步更新 statusline/help/速查表及 verify_org.lua 测试。
  - **处理说明**：`org.lua` Agenda 同时渲染并独立高亮 `@due` 与 `@sched`（过期红/今日黄），`s` 设 `@sched`、`<C-s>` 同步；为避免与 AI `<leader>as` 冲突，对调为 Markdown 局部 `<leader>ns` 设 `@sched`、全局 `<leader>nS` 同步；同步更新 `keymaps.lua`、`statusline.lua`、`ui.lua`、`README.md`、`ORG.md` 与 `verify_nvim.lua`/`verify_org.lua`。
- **关联笔记**：#113
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: Agenda 隐藏 @sched 且缺计划日期快捷键，需调整计划与同步键位
  - [2026-12-25 12:19:00] 修复: `org.lua` Agenda 同时渲染并独立高亮 `@due` 与 `@sched`（过期红/今日黄），`s` 设 `@sched`、`<C-s>` 同步；为避免与 AI `<leader>as` 冲突，对调为 Markdown 局部 `<leader>ns` 设 `@sched`、全局 `<leader>nS` 同步；同步更新 `keymaps.lua`、`statusline.lua`、`ui.lua`、`README.md`、`ORG.md` 与 `verify_nvim.lua`/`verify_org.lua`。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 13:05:06

### [x] #57 [P1] `ui` 模态浮窗未屏蔽 <C-p>/<C-S-p> 等全局快捷键，按键泄露唤出无关弹窗
- **依据**：Note #115: 模态弹窗打开后应屏蔽不响应与当前功能无关的快捷按键，比如ctrl-p总是会唤出fuzzy文件搜索弹窗
- **原因分析**：ui.lua:742 lock_float_keys() 在 readonly 模式（Feedback/Agenda/Help/Diff/Chat 历史等全部浮窗）未屏蔽 <C-p>、<C-S-p>、<C-n>、<A-Arrows> 等全局快捷键，strict 模式也遗漏 <C-S-p>/<A-Arrows> 且未屏蔽 Visual 模式全局 <leader> 键，导致按 <C-p> 直接穿透触发 picker.files()。
- **建议方案**：1) 强化 ui.lua lock_float_keys()：在 readonly 与 strict 模式统一阻断 <C-p>/<C-S-p>/<C-S-P>/<A-Up/Down/Left/Right>/<Insert> 及非白名单全局 Normal/Visual 映射（保留浮窗自身随后绑定的局部键）；2) 在 picker.lua 全局入口或 modal 守卫层补充防穿透校验；3) 在 verify_ui.lua 补充模态窗按 <C-p> 不唤出 picker 的测试。
  - **处理说明**：`ui.lua` 导出 `is_modal_win()`/`has_active_modal()`，强化 `lock_float_keys()` 在 `readonly`/`strict` 的 Normal/Visual/Select 模式统一屏蔽 `<C-p>/<C-S-p>/<C-S-P>/<A-Arrows>/<M-Arrows>/<Insert>/<Space>` 并支持 `opts.allow` 白名单；`picker.lua` 为全局入口快捷键增加浮窗/模态守卫；已在 `verify_nvim.lua` 补齐断言。
- **关联笔记**：#115
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 模态浮窗未屏蔽 <C-p>/<C-S-p> 等全局快捷键，按键泄露唤出无关弹窗
  - [2026-12-25 12:19:00] 修复: `ui.lua` 导出 `is_modal_win()`/`has_active_modal()`，强化 `lock_float_keys()` 在 `readonly`/`strict` 的 Normal/Visual/Select 模式统一屏蔽 `<C-p>/<C-S-p>/<C-S-P>/<A-Arrows>/<M-Arrows>/<Insert>/<Space>` 并支持 `opts.allow` 白名单；`picker.lua` 为全局入口快捷键增加浮窗/模态守卫；已在 `verify_nvim.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 12:47:10

### [x] #58 [P2] `ui` 弹出面板按 <Tab> 切换数据视图时未保留各视图上次光标位置
- **依据**：Note #116: 在弹出面板内通过tab切换数据视图时应该保留上一次的光标位置
- **原因分析**：三处 <Tab> 切换视图面板均丢失原光标：1) telemetry.lua:3869 toggle_archived() 切完视图硬编码重置光标到 {1,0}；2) ui.lua:2116 show_keymaps_help() apply_tab() 同样硬重置 {1,0}；3) org.lua:2063 Agenda <Tab> 切 active/archived 时 refresh_agenda() 沿用旧视图行号并被短视图截断，切回后丢失原位。
- **建议方案**：为上述面板（Feedback、Agenda、Keymaps/Commands 帮助窗）各维护按视图键索引的 view_cursor/topline 状态表：按 <Tab> 离开前保存当前视图的 {lnum, col, topline}，切入目标视图渲染后按目标行数钳制并恢复上次位置（首次进入默认第 1 行）并同步更新滚动条；补充三面板切换视图保位回归测试。
  - **处理说明**：在 `ui.lua`（`show_keymaps_help`）、`telemetry.lua`（Feedback 面板）、`org.lua`（Agenda 面板）三处维护按视图键索引的 `winsaveview()` 状态表（每次重开面板时重置），按 `<Tab>` 切换前保存当前视图并钳制恢复目标视图光标与 `topline`、刷新滚动条；已在 `verify_nvim.lua`、`verify_telemetry.lua`、`verify_org.lua` 补齐断言。
- **关联笔记**：#116
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 弹出面板按 <Tab> 切换数据视图时未保留各视图上次光标位置
  - [2026-12-25 12:19:00] 修复: 在 `ui.lua`（`show_keymaps_help`）、`telemetry.lua`（Feedback 面板）、`org.lua`（Agenda 面板）三处维护按视图键索引的 `winsaveview()` 状态表（每次重开面板时重置），按 `<Tab>` 切换前保存当前视图并钳制恢复目标视图光标与 `topline`、刷新滚动条；已在 `verify_nvim.lua`、`verify_telemetry.lua`、`verify_org.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 12:43:34

### [x] #60 [P1] `picker` 命令面板应分阶段展示主命令与子命令，并支持各段独立模糊匹配
- **依据**：Note #119: 命令面板中搜索指令时应该优先显示不携带子命令的指令，添加空格后再匹配显示携带子命令的指令，支持不完整的输入（指令各部分独立模糊匹配）
- **原因分析**：picker.lua:1405 _build_command_palette_items() 将所有主命令与一/二级子命令拍平（且 AI/Org/Lsp/Session 缺少无参主命令项，无层级 parts 字段）；command_palette() 直接将整串 query 交给 filter_items() 对整行 display 做单次 matchfuzzypos，未区分无空格（主命令优先）与含空格（子命令匹配），也不支持按空格分段独立模糊匹配。
- **建议方案**：1) _build_command_palette_items() 为各顶层命令补齐主命令项并附带 parts/depth 元数据；2) command_palette() 改为分段过滤：无空格时优先展示主命令(depth=1)模糊匹配，含空格(含尾随空格)后展开子命令，按空格切分对 parts[i] 逐段独立模糊匹配并聚合评分与高亮（如 'o sy s' 命中 'Org sync status'）；3) 补充 verify_picker.lua 测试。
  - **处理说明**：`picker.lua` 重构 `_build_command_palette_items()` 为顶层命令补齐 `depth=1` 主命令项并记录 `parts`/`part_cols`（占位符改纯 ASCII `...`）；新增 `_filter_command_palette()` 实现无空格优先主命令、含空格（含尾随空格）展开子命令并按段独立模糊匹配（如 `o sy s` 命中 `Org sync status`）；已在 `verify_nvim.lua` 补齐断言。
- **关联笔记**：#119
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 命令面板应分阶段展示主命令与子命令，并支持各段独立模糊匹配
  - [2026-12-25 12:19:00] 修复: `picker.lua` 重构 `_build_command_palette_items()` 为顶层命令补齐 `depth=1` 主命令项并记录 `parts`/`part_cols`（占位符改纯 ASCII `...`）；新增 `_filter_command_palette()` 实现无空格优先主命令、含空格（含尾随空格）展开子命令并按段独立模糊匹配（如 `o sy s` 命中 `Org sync status`）；已在 `verify_nvim.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 12:26:10

### [x] #45 [P1] `telemetry` E73 标签栈为空被误记为 core 错误并污染计数
- **依据**：recent_events 最新事件(ts=1798115279)出现 module=core 的 "E73: Tag stack empty" 共 count=9 次；module_errors.core 累计达 30（高于自动诊断阈值 error_threshold=3）
- **原因分析**：nvim/lua/inkstone/plugins/telemetry.lua:4000-4012 的 BENIGN_VIM_ERRMSG_CODES 仅过滤了 E20/E21/E31/E37/E42/E353/E384/E385/E444/E486，未包含 E73 (Tag stack empty)。用户在空标签栈下按 <C-t>（keymaps.lua:192 映射为 <C-t>zz）时，Neovim 会向 :messages 输出 E73，经 _extract_message_errors() / _is_benign_vim_errmsg() 后未被跳过，且 infer_module() 将其归类为 core 错误；同时 seen_msg_errors 仅驻留内存，跨会话重启会清零，导致不同会话中...
- **建议方案**：1) 在 telemetry.lua 的 BENIGN_VIM_ERRMSG_CODES 中补充 E73 = true（Tag stack empty），并视情况一并评估标签栈边界类无害导航提示（如 E555/E556/E426/E433）；2) 在回归测试中增加 E73 经 _is_benign_vim_errmsg() 与 _extract_message_errors() 被正确过滤的断言。
  - **处理说明**：`telemetry.lua` 在 `BENIGN_VIM_ERRMSG_CODES` 中补充 `E73`/`E426`/`E433`/`E555`/`E556` 过滤无害标签栈与跳转提示；同时新增 `pending_review_count()` 与持久化 `FEEDBACK.md` 文件监听，配合 `colors/inkstone.lua` 与 `statusline.lua` 在存在 `[?]` 待确认项时以 `? 待确认:N` 高亮闪烁提醒直至全部确认；已在 `verify_telemetry.lua` 补齐断言。
- **历史记录**：
  - [2026-12-24 22:42:46] 提出: E73 标签栈为空被误记为 core 错误并污染计数
  - [2026-12-24 22:42:46] 修复: `telemetry.lua` 在 `BENIGN_VIM_ERRMSG_CODES` 中补充 `E73`/`E426`/`E433`/`E555`/`E556` 过滤无害标签栈与跳转提示；同时新增 `pending_review_count()` 与持久化 `FEEDBACK.md` 文件监听，配合 `colors/inkstone.lua` 与 `statusline.lua` 在存在 `[?]` 待确认项时以 `? 待确认:N` 高亮闪烁提醒直至全部确认；已在 `verify_telemetry.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 23:07:42

### [x] #20 [P2] `org` Agenda 过滤框不支持冒号前缀标签 Tab 补全
- **依据**：Note #29 followup: 'agenda中/通过冒号输入tag时，tab键不能进行自动补全'
- **原因分析**：org.lua 中 Agenda 的 '/' 过滤直接调用通用 vim.ui.input()，而 ui.lua 的 install_ui_input() 使用 lock_float_keys(buf, { mode = 'strict' }) 将 <Tab> 屏蔽为 <Nop>，未接入 M.collect_all_tags() 补全候选。
- **建议方案**：为 Agenda '/' 过滤提供轻量自定义输入回调或给 vim.ui.input 增加可选 complete 回调函数，当输入以 ':' 开头并按 <Tab> 时基于 M.collect_all_tags() 循环/弹出补全（与 markdown Insert 标签补全共用同一数据源）。
  - **处理说明**：`ui.lua` `install_ui_input()` 增强 PUM 兼容（`<Tab>`/`<S-Tab>`/`<CR>`）；`org.lua` Agenda `/` 多标签匹配时弹出可选择补全列表。
- **追问记录**：
  - [x] #F1 [2026-12-24 16:33:00] 增加补全提示列表供选择
    - 处理 [2026-12-24 16:33:00]：`ui.lua` `install_ui_input()` 增强 PUM 兼容（`<Tab>`/`<S-Tab>`/`<CR>`）；`org.lua` Agenda `/` 多标签匹配时弹出可选择补全列表。
  - [x] #F2 [2026-12-24 17:25:17] 支持同时搜索多个tag，用空格分割
    - 处理 [2026-12-24 17:45:00]：`org.lua` 新增 `matches_agenda_filter()` 支持空格分隔多标签与关键字 AND 过滤（含归档视图）及光标感知的多标签 `<Tab>` 补全（优先排除已选标签）；已在 `verify_org.lua` 补齐断言。
  - [x] #F3 [2026-12-24 17:50:33] 空格间隔的多个tag为or关系，逗号间隔的为and关系
    - 处理 [2026-12-24 17:55:00]：`org.lua` 更新 `matches_agenda_filter()`：空格分隔的 `:tag` 组为 OR，逗号（含全角 `，` 与两侧空格）或冒号分隔的标签为 AND，关键词保持 AND；`/` 提示与 `<Tab>` 补全同步支持逗号后继续补全。
  - [x] #F4 [2026-12-24 19:11:41] 检测到输入冒号即可弹出自动补全候选列表
    - 处理 [2026-12-24 19:16:00]：`ui.lua` `install_ui_input()` 新增 `opts.on_change`（`TextChangedI` + `CompleteDone` 同 tick 防重弹）并使 `<CR>` 仅在选中候选（`selected >= 0`）时确认补全；`org.lua` Agenda `/` 输入 `:` 即自动弹出标签候选列表。
  - [x] #F5 [2026-12-24 19:21:14] 补充普通搜索和tag搜索的与或关系
    - 处理 [2026-12-24 19:25:00]：`org.lua` `matches_agenda_filter()` 统一关键词与 `:tag` 的逻辑语义：空格分隔为 OR，逗号（含全角 `，` 与两侧空格）为 AND（如 `:work,deploy :personal,review`）；自动补全收敛到 `:` 触发以免打断逗号后的普通关键词输入。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 20:02:43

### [x] #34 [P1] `lsp` lsp.lua 曾因调用已移除的 vim.lsp.with 导致模块加载失败
- **依据**：recent_events 记录 3 条错误（ts=1798095059，对应 module_errors.lsp=3）：Inkstone failed to setup module 'inkstone.plugins.lsp': ~/.config/nvim/lua/inkstone/plugins/lsp.lua:294: attempt to call field 'with' (a nil value)
- **原因分析**：Neovim 0.13 已移除 vim.lsp.with，旧运行版本在 lsp.lua:294 调用该字段导致整个 inkstone.plugins.lsp setup 失败。经核查当前工作区 nvim/lua/inkstone/plugins/lsp.lua（共 432 行，第 294 行现为 diagnostic 键位映射）已不再包含任何 .with( 调用，推测已在 ts=1798095059 之后完成 0.13 原生迁移，但运行实例可能尚未重载或缺少回归防回退校验。
- **建议方案**：1) 在已运行报错的 Neovim 实例中执行 :InkstoneReload 或重启会话验证 LSP 正常挂载且不再产生 module_errors.lsp；2) 确认 tests/run.sh 覆盖 inkstone.plugins.lsp setup 无报错（以及无残余 vim.lsp.with 调用），防止后续修改回退。
  - **处理说明**：`lsp.lua` 已完成 Neovim 0.13 迁移且无任何 `vim.lsp.with` 调用；在 `verify_nvim.lua` 新增防回退断言。
- **历史记录**：
  - [2026-12-24 17:32:00] 提出: lsp.lua 曾因调用已移除的 vim.lsp.with 导致模块加载失败
  - [2026-12-24 17:32:00] 修复: `lsp.lua` 已完成 Neovim 0.13 迁移且无任何 `vim.lsp.with` 调用；在 `verify_nvim.lua` 新增防回退断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:32:00

### [x] #32 [P0] `ui` sweep_orphaned_scrollbars 未校验窗口有效性触发 Invalid window id
- **依据**：recent_events 近期连续 7 次报错（ts=1798097157..1798098289，占 module_errors.ui=7 全部）：vim.schedule callback: ui.lua:443: Invalid window id (1030/1035/1040/1065/1541/1549/1728) in 'nvim_win_get_buf' inside 'sweep_orphaned_scrollbars'
- **原因分析**：nvim/lua/inkstone/plugins/ui.lua:442-449 遍历 vim.api.nvim_list_wins() 返回的快照列表时，直接调用 vim.api.nvim_win_get_buf(win) 而未先检查 vim.api.nvim_win_is_valid(win)；且在循环内调用 M.close_win_safe(win) 会同步执行 nvim_win_close 并触发 WinClosed autocmd（第 1704 行再次回调 sweep_orphaned_scrollbars），叠加前面第 432-440 行清理 scrollbars 条目，会导致列表中的后续窗口 ID 在访问前已失效。此外第 382 行 float_sig(win)...
- **建议方案**：1) 在 sweep_orphaned_scrollbars() 遍历 nvim_list_wins() 时先判断 vim.api.nvim_win_is_valid(win)，并先收集待关闭窗口列表到局部变量、循环结束后再统一关闭，避免迭代期间重入 WinClosed 造成窗口 ID 失效；2) 可增加轻量 re-entrancy 保护标记防止 WinClosed 递归清扫；3) 在 float_sig(win) 与 visual_line_metrics() 入口补充 nvim_win_is_valid(win) 防护；4) 在回归测试中覆盖并发关闭父浮窗/辅助浮窗时调用 sync_all_scr...
  - **处理说明**：`ui.lua` `sweep_orphaned_scrollbars()` 增加 `in_sweep` 重入保护、窗口有效性校验与快照后统一关闭；`float_sig()` 与 `visual_line_metrics()` 入口校验窗口有效。
- **历史记录**：
  - [2026-12-24 17:31:39] 提出: sweep_orphaned_scrollbars 未校验窗口有效性触发 Invalid window id
  - [2026-12-24 17:31:39] 修复: `ui.lua` `sweep_orphaned_scrollbars()` 增加 `in_sweep` 重入保护、窗口有效性校验与快照后统一关闭；`float_sig()` 与 `visual_line_metrics()` 入口校验窗口有效。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:31:39

### [x] #33 [P0] `ui` modal 遮罩与 resize 引导线被误判为孤儿滚动条提前关闭
- **依据**：ui.lua:60-61 为 modal_backdrop.buf 设 inkstone_scrollbar=true 但未设 inkstone_scrollbar_parent；keymaps.lua:82 为 rs.guide_buf 设 inkstone_scrollbar=true 但未设 inkstone_scrollbar_parent；ui.lua:444-447 未排除 inkstone_modal_backdrop；与 FEEDBACK.md #2 补充意见“屏蔽不够完...
- **原因分析**：ui.lua 的 float_depth()（第 682 行）与 decoration provider（第 1728 行）均显式排除了 inkstone_modal_backdrop==true，但 sweep_orphaned_scrollbars()（第 444-447 行）只判断 inkstone_scrollbar==true 且校验 inkstone_scrollbar_parent 是否有效。由于 modal_backdrop.buf 和 keymaps.lua 的 rs.guide_buf 复用 inkstone_scrollbar=true 却没有父窗口标记，任意一次 WinNew/WinScrolled/WinResized/WinClosed 或 decoration_provider 调度都会把正在生效的全...
- **建议方案**：1) 在 sweep_orphaned_scrollbars() 中显式跳过 vim.b[buf].inkstone_modal_backdrop == true 以及非滚动条辅助窗（或在 keymaps.lua:82 使用独立标记如 vim.b[rs.guide_buf].inkstone_resize_guide = true，并在 float_depth/decoration_provider 中一并排除，不再复用 inkstone_scrollbar）；2) 确保 modal_stack 非空期间即使触发 sync_all_scrollbars()/WinNew/WinScrolled，modal_backdrop.win 也保持存活；3) 在测试中验证打开 modal 后触发 WinScrolled 与 ...
  - **处理说明**：`ui.lua` 解耦 `inkstone_no_scrollbar` 辅助窗标记，`modal_backdrop`、`keymaps.lua` `rs.guide_buf` 与 `org.lua` `agenda_state.preview_buf` 不再复用 `inkstone_scrollbar`。
- **历史记录**：
  - [2026-12-24 17:31:32] 提出: modal 遮罩与 resize 引导线被误判为孤儿滚动条提前关闭
  - [2026-12-24 17:31:32] 修复: `ui.lua` 解耦 `inkstone_no_scrollbar` 辅助窗标记，`modal_backdrop`、`keymaps.lua` `rs.guide_buf` 与 `org.lua` `agenda_state.preview_buf` 不再复用 `inkstone_scrollbar`。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:31:32

### [x] #13 [P1] `telemetry` 待确认条目允许 E 编辑原文且 D 删除无二次确认
- **依据**：Note #71: 'feedback: 不允许在待确认条目上敲击E并编辑原始意见'; Note #72: 'feedback: 删除应进行二次确认，否则没有回退机会'
- **原因分析**：telemetry.lua 的 open_panel() 中 'E' 键仅特判 status == 'open' 且 followup 非空，status == 'review'（待确认 [?]）的条目会直接落入 edit_note()/edit_insight() 修改原始文本；'D' 键则直接调用 delete_entry() 永久移除记录，没有任何二次确认或撤销机会。
- **建议方案**：在 'E' 键处理器开头拦截 entry.item.status == 'review' 并提示使用 'f' 提退回意见或 'x/<CR>' 确认归档；为 'D' 键增加二次确认（例如再按 D 确认、其他键取消，或紧凑确认浮窗），防止误删不可恢复。
  - **处理说明**：`telemetry.lua` `D` 删除改用统一 `ui.confirm` 弹窗（默认取消，取消后自动关闭无残留提示）。
- **追问记录**：
  - [x] #F1 [2026-12-24 17:31:17] 取消删除时缓冲区提示没有消失
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:31:17

### [x] #22 [P2] `org` <leader>fn 归档笔记缺少二次确认
- **依据**：Note #46 followup: '缺少二次确认'
- **原因分析**：org.lua 的 find_notes() 中 <C-d> 删除笔记已接入 vim.ui.select 二次确认，但 <C-a> 直接调用 archive_note_file(choice.path) 移动文件至 archive/，没有任何确认提示。
- **建议方案**：为 find_notes() 的 <C-a> 增加与 <C-d> 一致的紧凑二次确认（确认归档/取消），防止误按移走笔记文件。
  - **处理说明**：`org.lua` `find_notes()` 的 `<C-a>`/`<C-d>` 改用 `ui.confirm()` 叠加于 fuzzy picker 之上（取消不关闭 picker，且默认选中取消）。
- **追问记录**：
  - [x] #F1 [2026-12-24 17:30:59] 二次确认时无需隐藏fuzzy窗口，且默认选项应该为取消，而不是确认
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 17:30:59

### [x] #37 [P1] `cursor` 移除光标呼吸闪烁、easing 动画与残影特效，恢复普通光标
- **依据**：Note #84: '经过多轮改进和测试，光标的呼吸闪烁、easing动画、残影移动没有达到理想状态，我决定取消这一功能，调整回普通光标即可'
- **原因分析**：当前 nvim/lua/inkstone/init.lua（第 18、36 行）仍默认加载并热重载 inkstone.plugins.cursor；cursor.lua 启动了 80ms breathe_timer 发送 OSC 12 序列、定制了 guicursor（InkstoneCursorInsert 珊瑚橙竖条与 blinkwait5000-blinkoff900-blinkon1400）及 4 个 Alucard 残影浮窗池（且第 206 行同样复用 inkstone_scrollbar=true 但未设父窗口标记）。用户经多轮测试已明确决定取消整套光标特效并回归普通光标。
- **建议方案**：遵循无历史包袱原则直接彻底清理：1) 从 init.lua 的 plugin_modules 与 reloadable_modules 中移除 cursor；2) 删除 nvim/lua/inkstone/plugins/cursor.lua（热重载或清理时确保停止旧 _G._inkstone_cursor_anim 定时器、关闭残留浮窗并发送一次 \x1b]112\x07 恢复终端默认光标色）；3) 清理 colors/inkstone.lua 中不再使用的 InkstoneCursorGhost1..4 与自定义动态光标高亮、更新 tests/ 与 DESIGN.md 文档引用，让 Neovim 使用原生...
  - **处理说明**：彻底删除 `cursor.lua` 并从 `init.lua` 移除，清理 `colors/inkstone.lua` 动态光标与残影高亮组；热重载自动清理旧定时器并发送 `\x1b]112\x07` 恢复原生光标。
- **关联笔记**：#84
- **历史记录**：
  - [2026-12-24 17:30:33] 提出: 移除光标呼吸闪烁、easing 动画与残影特效，恢复普通光标
  - [2026-12-24 17:30:33] 修复: 彻底删除 `cursor.lua` 并从 `init.lua` 移除，清理 `colors/inkstone.lua` 动态光标与残影高亮组；热重载自动清理旧定时器并发送 `\x1b]112\x07` 恢复原生光标。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 17:30:33

### [x] #38 [P1] `ui` 二次确认交互默认选中取消，并统一补齐确认/取消底部提示
- **依据**：Note #85: 'ai: chat会话删除二次确认时，确定或取消都没有在底部给予有效提示；且默认选项应该为取消，而不是确认；其它需要二次确认的交互也有这样的问题'
- **原因分析**：核查源码发现多处二次确认存在一致的体验缺陷：1) ai_chat.lua open_sessions_manager()（第 1577-1598 行）按 d 第二次确认删除会话后未输出任何底部提示，move()（第 1502 行）悄悄清空 pending_delete_id 也无取消提示，大写 D 直接无确认删除，且该浮窗未设置 inkstone_status_hints；2) org.lua 中 Agenda a（第 1945 行）、find_notes <C-a>/<C-d>（第 2250、2262 行）、clock_out（第 2443 行）的 vim.ui.select 均把破坏...
- **建议方案**：1) 在 ui.lua 提供轻量的统一确认辅助函数（复用 picker.select()，默认将“取消”排在首位并聚焦，支持可选状态栏提示，确保确认和取消分支均通过 vim.notify/echo 输出清晰底部反馈），不新增全局命令或快捷键；2) 同步改造 ai_chat.lua open_sessions_manager()（d 确认删除与取消均输出明确提示，移除或统一 D 的确认流程，并补齐 vim.b[buf].inkstone_status_hints）、org.lua（Agenda a、Agenda archived D...
  - **处理说明**：`ui.lua` 新增统一 `ui.confirm()`（第 1 行默认取消，不关上层 picker，确认与取消均给底部提示）；接入 `ai_chat.lua` 会话删除（补齐状态栏提示）、`telemetry.lua` 删除及 `org.lua` 归档/删除，`clock_out()` 默认选项置为取消。
- **关联笔记**：#85
- **历史记录**：
  - [2026-12-24 17:30:08] 提出: 二次确认交互默认选中取消，并统一补齐确认/取消底部提示
  - [2026-12-24 17:30:08] 修复: `ui.lua` 新增统一 `ui.confirm()`（第 1 行默认取消，不关上层 picker，确认与取消均给底部提示）；接入 `ai_chat.lua` 会话删除（补齐状态栏提示）、`telemetry.lua` 删除及 `org.lua` 归档/删除，`clock_out()` 默认选项置为取消。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 17:30:08

### [x] #35 [P1] `org` 归档任务后按 u 仅回退源 buffer，未检测并提示同步回退 archive.md
- **依据**：Note #82: 'org: 归档任务后按u进行了不完整的回退，应该检查u回退的修改是否是归档操作，如果是则提醒是否同时回退归档操作'
- **原因分析**：nvim/lua/inkstone/plugins/org.lua 的 archive_block_from_file()（第 899-959 行）将子树写入 archive.md 并压入 archive_undo_stack 后，通过 nvim_buf_set_lines 删除源 buffer 行，该删除会进入 Neovim 原生 undo 树；但 attach_markdown_buffer()（第 2962-3120 行）未拦截或监听 Normal 模式 u 操作。用户在源 buffer 按 u 时只会恢复原文，archive.md 中的归档副本仍保留且 archive_undo_stack 未同步清理，导致数据重复（后续再按 <le...
- **建议方案**：1) 在 archive_undo_stack 记录中补充源 buffer 的 undotree().seq_cur（或 undo 前后 changedtick/原文行特征）；2) 在 attach_markdown_buffer() 中包装 Normal 模式 u（执行 undo 后比对 seq_cur/恢复出的行是否与栈顶归档记录一致）；3) 若命中归档操作，弹出默认选中“取消”的紧凑确认弹窗，询问是否同时从 archive.md 移除对应归档块并弹栈（若用户选择仅保留源 buffer，也应给出明确提示避免后续 <leader>n...
  - **处理说明**：`org.lua` 记录归档前后 `undo_seq_before`/`undo_seq_after`，包装 Markdown Normal `u` 检测撤销归档操作并弹出默认取消的 `ui.confirm` 询问是否同步移除 `archive.md` 副本。
- **关联笔记**：#82
- **历史记录**：
  - [2026-12-24 17:29:43] 提出: 归档任务后按 u 仅回退源 buffer，未检测并提示同步回退 archive.md
  - [2026-12-24 17:29:43] 修复: `org.lua` 记录归档前后 `undo_seq_before`/`undo_seq_after`，包装 Markdown Normal `u` 检测撤销归档操作并弹出默认取消的 `ui.confirm` 询问是否同步移除 `archive.md` 副本。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:29:43

### [x] #36 [P1] `org` Agenda 归档视图按 u 恢复任务位置错误且多出空行
- **依据**：Note #83: 'org: agenda面板上回退归档操作不能将任务正确恢复到原先的位置，并且会在恢复的标题块下方增加多余空行'
- **原因分析**：org.lua 存在两处叠加缺陷：1) archive_block_from_file()（第 930 行）写入 archive.md 时在块末尾追加了空行分隔符 block[#block+1] = ''，而 collect_archived_items()（第 1380 行）调用 org_parser.subtree_range() 得到的 end_lnum 会把这段末尾空行一并算入；Agenda 的 u 处理（第 1978-1980 行）原样复制 s+1..e，导致恢复的标题块下方多出多余空行。2) Agenda 的 u（第 1998-2005 行）完全忽略 archive_undo_stack 中保存的 src...
- **建议方案**：1) Agenda 归档视图按 u 时，先在 archive_undo_stack 中按 arch_path + first_line 匹配记录，命中则直接复用按 src_lnum 精确插回原位、移除对应栈项并调用 update_cookies() 的逻辑；2) 若为跨会话记录（无内存栈项），归档时可在标题追加可选源行元数据（如 @src_line(N)）并在恢复时剥离该标签后钳制行号插回，无行号时再兜底追加；3) 构造 restored 列表时统一剥离归档追加的末尾空白分隔行，...
  - **处理说明**：`org.lua` 归档写入 `@src_line(N)`；Agenda 归档视图按 `u` 优先匹配 `archive_undo_stack` 或按 `@src_line` 精确插回原位并剥离末尾多余空行。
- **关联笔记**：#83
- **历史记录**：
  - [2026-12-24 17:29:16] 提出: Agenda 归档视图按 u 恢复任务位置错误且多出空行
  - [2026-12-24 17:29:16] 修复: `org.lua` 归档写入 `@src_line(N)`；Agenda 归档视图按 `u` 优先匹配 `archive_undo_stack` 或按 `@src_line` 精确插回原位并剥离末尾多余空行。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:29:16

### [x] #2 [P0] `ui` 弹窗缺少 Modal 焦点锁，鼠标点击导致焦点泄露且编辑中笔记丢失
- **依据**：note #62; note #63; options.lua 设置 `opt.mouse = "a"`
  - **处理说明**：`ui.lua` `modal_backdrop` 改用 `inkstone_no_scrollbar` 并显式启用 `mouse = true`，避免被 `sweep_orphaned_scrollbars()` 误关且拦截浮窗外滚动/点击。
- **追问记录**：
  - [x] #F1 [2026-12-24 17:23:18] 屏蔽不够完美，鼠标仍可指向后方界面进行滚动和左右键点击
  - [x] #F2 [2026-12-24 17:23:18] 经测试，feedback面板打开时，鼠标仍然可以滚动编辑器内的代码
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:23:18

### [x] #41 [P2] `keymaps` 未匹配按键 <Space>nu 与全角 <Space>？缺少引导提示
- **依据**：unmatched_leaders: <Space>nu×1 (ts=1798099536，紧邻 Note #82 归档回退操作前)、<Space>？×2
- **原因分析**：keymaps.lua 的 UNMATCHED_LEADER_HINTS 已为 <Space>nU、ng、n|、ag、ao、ni 提供引导，但未覆盖误按小写 <Space>nu（实际撤销归档为 <leader>nU）以及中文输入法状态下误按的全角 <Space>？。
- **建议方案**：在 keymaps.lua 的 UNMATCHED_LEADER_HINTS 中补充 ['<Space>nu'] = '<leader>nU 撤销最近归档（区分大小写，仅 Markdown/Org 内有效）' 与 ['<Space>？'] = '检测到全角问号，请切换英文输入法后按 <leader>? 查看帮助'，并考虑在 on_leader_unmatched 对常见全角标点做输入法提示。
  - **处理说明**：`keymaps.lua` `UNMATCHED_LEADER_HINTS` 补充 `<Space>nu`、`<Space>？`、`<Space>：` 及全角标点输入法引导提示。
- **历史记录**：
  - [2026-12-24 17:22:46] 提出: 未匹配按键 <Space>nu 与全角 <Space>？缺少引导提示
  - [2026-12-24 17:22:46] 修复: `keymaps.lua` `UNMATCHED_LEADER_HINTS` 补充 `<Space>nu`、`<Space>？`、`<Space>：` 及全角标点输入法引导提示。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 17:22:46

### [x] #40 [P2] `telemetry` man.lua 查无手册被重复记录为 core 错误污染计数
- **依据**：recent_events (ts=1798099450): 'man.lua: no manual entry for odin' 与 'v:errmsg: man.lua: no manual entry for odin' 同时计入 core 错误
- **原因分析**：在 Odin 等无系统 man 手册的文件中，若 LSP（ols）尚未 attach 或不可用时按下 K 会触发内置 :Man 查询并报 'man.lua: no manual entry for odin'。该消息既不匹配 is_error_start_line() 的 E\d+: 模式，也未被 BENIGN_VIM_ERRMSG_CODES 过滤，导致 notify_hook 与 poll_runtime_errors() 的 v:errmsg 通道先后将其各记为 1 次 core 错误，污染真实错误统计。
- **建议方案**：在 telemetry.lua 的 _is_benign_vim_errmsg()（及 notify_hook 过滤逻辑）中识别并忽略无害的用户查询未命中消息（如 '^man%.lua: no manual entry for '），避免其同时通过 vim.notify 与 v:errmsg 重复污染 core 错误计数。
  - **处理说明**：`telemetry.lua` 在 `_is_benign_vim_errmsg()` 与 `install_notify_hook()` 中过滤 `man.lua: no manual entry for ...` 查询未命中提示。
- **历史记录**：
  - [2026-12-24 17:22:14] 提出: man.lua 查无手册被重复记录为 core 错误污染计数
  - [2026-12-24 17:22:14] 修复: `telemetry.lua` 在 `_is_benign_vim_errmsg()` 与 `install_notify_hook()` 中过滤 `man.lua: no manual entry for ...` 查询未命中提示。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:22:14

### [x] #39 [P1] `telemetry` 归档条目未按处理顺序倒序排列，且同分钟归档顺序丢失
- **依据**：Note #86: feedback：归档的条目没有按照处理顺序排列，最近归档的应该在最上面
- **原因分析**：telemetry.lua 存在三处叠加问题：1) export_markdown() 第 1209 行调用 sort_notes(resolved_notes) 已按 updated_at 降序排列，但第 1356 行却用 for i = #resolved_notes, 1, -1 do 反向遍历写出，导致 FEEDBACK.md 中已归档笔记变成最旧在上、最新在下；2) format_time() 仅保留到分钟级（%Y-%m-%d %H:%M），parse_time_str() 将秒硬编码为 0，而 load()/open_panel()/cycle_status()/mark_review() 都会调用 sync_from_markdown() 用 Markdown 解析...
- **建议方案**：1) 将 export_markdown() 第 1356 行改为正向遍历 for _, n in ipairs(resolved_notes) do；2) format_time/parse_time_str 支持秒级时间戳（%Y-%m-%d %H:%M:%S），或在 sync_from_markdown() 同步未变更条目时保留内存原有高精度 updated_at（并在 state 中保留归档顺序）；3) 面板 Archived 视图合并或明确按 updated_at 降序展示，同时补充同分钟连续归档并经 sync_from_markdown + export_markdown 往返后的排序回归测试。
  - **处理说明**：`telemetry.lua` `export_markdown()` 正向写出已降序的 `resolved_notes`；时间戳升级至秒级 `%Y-%m-%d %H:%M:%S` 并保留 `_file_order` 打破同秒平局。
- **关联笔记**：#86
- **历史记录**：
  - [2026-12-24 17:21:41] 提出: 归档条目未按处理顺序倒序排列，且同分钟归档顺序丢失
  - [2026-12-24 17:21:41] 修复: `telemetry.lua` `export_markdown()` 正向写出已降序的 `resolved_notes`；时间戳升级至秒级 `%Y-%m-%d %H:%M:%S` 并保留 `_file_order` 打破同秒平局。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:21:41

### [x] #44 [P1] `picker` Ctrl-Shift-P 在非 CSI-u 终端仍无法唤出命令面板
- **依据**：Note #32 新 followup: 'ctrl-shift-p仍然不能有效唤出命令弹窗'
- **原因分析**：nvim/lua/inkstone/plugins/picker.lua:1721-1725 仅在 Normal 模式绑定了 <C-S-p>/<C-S-P>（及 <leader>:）。在未启用 Kitty/CSI-u 键盘协议或 tmux extended-keys 的终端中，Ctrl+Shift+P 要么被终端模拟器截获，要么与 <C-p> 发送相同控制字节（0x10），导致按键实际落入 M.files 或完全无响应；目前缺乏跨终端诊断提示与多模式一致说明。
- **建议方案**：1) 在命令面板帮助/速查与 :InkstoneHelp 中明确说明终端需开启 CSI-u / Kitty 协议（及 tmux 'set -g extended-keys on'）才能区分 <C-S-p> 与 <C-p>，并在启动/诊断中可提供按键探测说明（如 <C-v><C-S-p> 自检）；2) 保持入口正交前提下，核实是否需在 <leader>: 之外补齐 Insert/Visual 下的统一唤出体验，或通过 :InkstoneCommands / 速查表引导用户优先使用无终端兼容性问题的 <leader>:。
  - **处理说明**：`ui.lua` 速查表与 `README.md` 明确 `<leader>:` 为无终端兼容性问题主入口，并注明 `<C-S-p>` 依赖终端 CSI-u / tmux `extended-keys`。
- **关联笔记**：#32
- **历史记录**：
  - [2026-12-24 17:19:17] 提出: Ctrl-Shift-P 在非 CSI-u 终端仍无法唤出命令面板
  - [2026-12-24 17:19:17] 修复: `ui.lua` 速查表与 `README.md` 明确 `<leader>:` 为无终端兼容性问题主入口，并注明 `<C-S-p>` 依赖终端 CSI-u / tmux `extended-keys`。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 17:19:17

### [x] #43 [P1] `org` Markdown 中 O 在上方插入行时误用下方标题或表头模板
- **依据**：Note #27 新 followup: '没有区分O和o两类行插入情况，O是在上方插入，不应该根据下方标题内容确定插入效果'
- **原因分析**：nvim/lua/inkstone/plugins/org.lua:3076-3083 的 Normal 模式 O 映射直接读取当前行 cur（即插入位置下方那一行）并传给 org_parser.smart_newline_template(cur)。当光标位于 TODO 标题行或表格表头/分隔行时，按 O 会错误地在标题上方插入 '- [ ] ' 或在表头上方插入 '|  |  |'，严重破坏文档结构。
- **建议方案**：区分 o 与 O 的上下文来源：O 在 row-1 上方插入时不应根据下方标题、表格表头或分隔行生成模板——若当前行是标题/表格起始行（表头或分隔行）则直接插入空行；仅当上方行 prev（row-2）本身处于普通列表/复选框/引用/表格数据区等续写上下文时，才参考 prev 生成对应模板（或保持纯空行插入）。同时补充 O 在任务标题、普通标题、表头、分隔行及列表项上的回归测试。
  - **处理说明**：`org.lua` 区分 `O` 与 `o`：Normal `O` 在标题/表头/分隔行上方始终插入空行，仅在上方为可续写内容时继承模板。
- **关联笔记**：#27
- **历史记录**：
  - [2026-12-24 17:13:11] 提出: Markdown 中 O 在上方插入行时误用下方标题或表头模板
  - [2026-12-24 17:13:11] 修复: `org.lua` 区分 `O` 与 `o`：Normal `O` 在标题/表头/分隔行上方始终插入空行，仅在上方为可续写内容时继承模板。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:13:11

### [x] #42 [P0] `telemetry` followup 参考浮窗被误判为孤儿滚动条关闭，且缺少多轮历史与滚动
- **依据**：Note #66 followup: '继续检查，经测试原问题与处理意见浮窗未出现 ; 历史信息仍然没有正常展示'；Note #87: '问题的提出、修复、建议、再修复、再建议...完整保留，编辑follow时给出完整记录并支持滚动查看'
- **原因分析**：三处根因叠加：1) telemetry.lua:2963 为 panel.preview_buf 设置了 vim.b[buf].inkstone_scrollbar = true 却未设置 inkstone_scrollbar_parent；当 open_followup_input() 调用 vim.ui.input() 打开输入框触发 WinNew 时，ui.lua:442-448 的 sweep_orphaned_scrollbars() 将参考浮窗误判为孤儿滚动条并调用 close_win_safe() 立即关闭（org.lua:1633 的 agenda_state.preview_buf 存在相同误用）；2) telemetry.lua 的 mark_review()（2080 行）和 edit_followup()（...
- **建议方案**：1) 将“免挂载滚动条”标记与“滚动条窗口本身”解耦（如新增 inkstone_no_scrollbar = true 替代复用 inkstone_scrollbar = true），同步修正 telemetry.lua:2963 与 org.lua:1633，避免参考浮窗被 sweep_orphaned_scrollbars() 误杀；2) 在 telemetry state 与 FEEDBACK.md 中为 insight/note 增加结构化 history 时间线数组（记录 ts、role/kind、text，覆盖提出/处理说明/退回意见/再处理等每轮交互），保留并展示完整过程；3...
  - **处理说明**：`telemetry.lua` 移除参考浮窗误用的 `inkstone_scrollbar` 标记避免被清扫误关；新增结构化 `history` 时间线持久化（支持多轮提出/修复/意见），`open_followup_input()` 支持 `<M-j>/<M-k>` 滚动参考记录。
- **关联笔记**：#66, #87
- **历史记录**：
  - [2026-12-24 17:12:10] 提出: followup 参考浮窗被误判为孤儿滚动条关闭，且缺少多轮历史与滚动
  - [2026-12-24 17:12:10] 修复: `telemetry.lua` 移除参考浮窗误用的 `inkstone_scrollbar` 标记避免被清扫误关；新增结构化 `history` 时间线持久化（支持多轮提出/修复/意见），`open_followup_input()` 支持 `<M-j>/<M-k>` 滚动参考记录。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:12:10

### [x] #21 [P2] `org` 退出计时弹窗缺取消续计项且选择框尺寸过大
- **依据**：Note #74: 'org: 退出任务计时给的选择列表中缺少取消项（即不修改任务状态，继续计时）；此外选择框太大了，没必要'
- **原因分析**：org.lua 的 clock_out() 在弹出 vim.ui.select 前已经清空 clock_state.active 并写入 @clock(...)，因此无法选择 '取消并继续计时'；同时 picker.select() 复用 M.open()，硬编码了 88% 宽 × 78% 高的超大弹窗，对于仅 2-3 个选项的确认列表过于臃肿。
- **建议方案**：1) 将 clock_out() 的选择弹窗前置（或新增 '取消（不改状态，继续计时）' 选项，选中后不停止计时也不写回 @clock）；2) 在 picker.select() 增加紧凑模式（根据选项数量与最大显示宽度自适应高度与宽度，无预览栏居中展示）。
  - **处理说明**：`org.lua` `clock_out()` 将选择框前置并新增 `取消（继续计时，不修改状态）` 项；`picker.lua` 新增 `spec.compact` 自适应紧凑尺寸模式用于 `picker.select()`。
- **历史记录**：
  - [2026-12-24 16:33:00] 提出: 退出计时弹窗缺取消续计项且选择框尺寸过大
  - [2026-12-24 16:33:00] 修复: `org.lua` `clock_out()` 将选择框前置并新增 `取消（继续计时，不修改状态）` 项；`picker.lua` 新增 `spec.compact` 自适应紧凑尺寸模式用于 `picker.select()`。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:33:00

### [x] #23 [P2] `ai_chat` 会话热度图谱 ≥90% 排版拥挤且背景色突兀
- **依据**：Note #36 followup: '图谱说明的大于等于90%排版有问题，字符挤到一块了，且不需要特殊背景色，很突兀'
- **原因分析**：ai_chat.lua 第 1277 行 legend 使用东亚宽窄歧义字符 '≥'（部分终端按 1 列计宽、渲染占 2 列导致字符挤压），并且把带深红背景 #3a1f2b 的 InkstoneTokenCrit 直接套在了图谱文字上，在纯色列表中显得突兀。
- **建议方案**：将图谱文案中的 '≥90%' 替换为 ASCII 安全且宽度稳定的 '>=90%' 并增加间隔空格；新增无背景色的前景色高亮组（如 InkstoneTokenCritFg）用于图谱说明文字，仅在需要强调的会话行或百分比徽章上保留轻度着色。
  - **处理说明**：`colors/inkstone.lua` 新增无背景色 `InkstoneTokenCritFg`；`ai_chat.lua` 会话热度图谱将 `≥90%` 改为 ASCII 安全 `>=90%` 并增加间隔空格。
- **历史记录**：
  - [2026-12-24 16:27:00] 提出: 会话热度图谱 ≥90% 排版拥挤且背景色突兀
  - [2026-12-24 16:27:00] 修复: `colors/inkstone.lua` 新增无背景色 `InkstoneTokenCritFg`；`ai_chat.lua` 会话热度图谱将 `≥90%` 改为 ASCII 安全 `>=90%` 并增加间隔空格。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:27:00

### [x] #24 [P2] `ai_chat` <C-d> 附加目录缺少文件清单与 token 估算预览
- **依据**：Note #39: 'ai: 会话附加上下文内容支持通过ctrl-d指定整个目录后直接整个退出了，且搜索界面未提供目录下将被附加的文件列表，及总token数量'
- **原因分析**：picker.lua 的 directories() 设置了 preview = false，无法展示选定目录下即将被 walk_dir_for_mention(abs, 50) 附加的文件列表、截断提醒及预估 token 总数；同时 ai_chat.lua 的 attach_dir_inline() 会先关闭双窗再打开 picker，若选中根目录时 relative_to(cwd, cwd) 返回空/nil 或异常退出，用户体验为直接退出。
- **建议方案**：为 picker.directories() 启用右侧预览栏，实时调用共享的目录扫描逻辑（上限 50 文件、过滤二进制与忽略目录）展示待附加文件清单与预估总 token；在 attach_dir_inline() 中妥善处理根目录/相对路径回退并确保确认或取消都能稳定回到 AI Chat 输入框。
  - **处理说明**：`ai_context.lua` 导出 `preview_dir_files()`；`picker.lua` `M.directories()` 开启右侧预览栏展示待附加文件清单、截断提示及预估总 token；`ai_chat.lua` `attach_dir_inline()` 安全处理根目录并确保确认/取消均回到对话。
- **历史记录**：
  - [2026-12-24 16:22:00] 提出: <C-d> 附加目录缺少文件清单与 token 估算预览
  - [2026-12-24 16:22:00] 修复: `ai_context.lua` 导出 `preview_dir_files()`；`picker.lua` `M.directories()` 开启右侧预览栏展示待附加文件清单、截断提示及预估总 token；`ai_chat.lua` `attach_dir_inline()` 安全处理根目录并确保确认/取消均回到对话。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:22:00

### [x] #25 [P2] `cursor` 大跨度光标移动仅单格滑块，缺少多帧残影特效
- **依据**：Note #70: '光标移动增加残影特效，类似游戏恶魔城月下里alucard移动效果'
- **原因分析**：cursor.lua 目前在 dr >= 3 或 dc >= 12 时只维护单个 1x1 浮窗（st.win，winblend=20）沿 ease-out 轨迹移动，动画结束即隐藏，没有阶梯透明度的多段残影拖尾。
- **建议方案**：在 cursor.lua 复用轻量浮窗池（如 3-4 个 focusable=false、noautocmd=true 的 1x1 浮窗，配全局开关 vim.g.inkstone_cursor_trail），按插值历史位置设置递增 winblend（如 25/45/65/80）与渐变色阶，动画结束统一隐藏，保持零外部依赖与低开销。
  - **处理说明**：`cursor.lua` 升级大跨度跳转为 4 格 Alucard 冷却蓝色系半透明残影池（`InkstoneCursorGhost1..4`，阶梯 `winblend = {15,38,60,78}`，支持 `vim.g.inkstone_cursor_trail` 开关）。
- **历史记录**：
  - [2026-12-24 16:20:00] 提出: 大跨度光标移动仅单格滑块，缺少多帧残影特效
  - [2026-12-24 16:20:00] 修复: `cursor.lua` 升级大跨度跳转为 4 格 Alucard 冷却蓝色系半透明残影池（`InkstoneCursorGhost1..4`，阶梯 `winblend = {15,38,60,78}`，支持 `vim.g.inkstone_cursor_trail` 开关）。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:20:00

### [x] #12 [P1] `org` 子树折叠失效、提示缺 zA 且从行末按右键无法展开
- **依据**：Note #73: 'org: 子树折叠功能失效...不要M-z...建议只保留za/zA和向右移动光标，且打开后让光标总是位于首行；...从行末移动到折叠行时向右移动光标不...'；recent error 'v:errmsg: E315: ml_get: Invalid lnum: 6' (ts=1798089015)
- **原因分析**：org.lua 的 attach_markdown_buffer() 仅在 FileType 触发且当前窗口正好显示该 buffer 时才设置 foldmethod=expr/foldexpr，缺少 BufWinEnter 补绑，切换/分屏后折叠会失效；仍保留了多余的 <M-z> 绑定且 _line_hint() 未提示 zA；没有对 <Right> 做折叠行展开处理（从行末移动过来或位于折叠行上时默认 <Right> 不总是触发展开，且未把光标固定到首行）。另外 _foldexpr 缓存依赖 changedtick，buffer 行数缩减与折...
- **建议方案**：1) 在 BufWinEnter 中为 markdown buffer 补设 foldmethod/foldexpr/foldenable，并在 _foldexpr() 中校验 lnum 与行数组边界；2) 移除 <M-z>，更新 _line_hint() 与 show_help() 明确 za/zA 与 <Right>；3) 为 markdown Normal 模式映射 <Right>：若 foldclosed('.') ~= -1 则执行 normal! zo 并置光标到折叠首行（col 0），避免 <Left> 误开折叠。
  - **处理说明**：`org.lua` 在 `BufWinEnter` 补设 `foldexpr`/`foldenable`，`_foldexpr()` 严格校验行号边界；移除 `<M-z>`，更新提示为 `za`/`zA`/`<Right>`，`<Right>` 从行末展开折叠并定位首行 col 0，`<Left>` 不再误开折叠。
- **历史记录**：
  - [2026-12-24 16:18:00] 提出: 子树折叠失效、提示缺 zA 且从行末按右键无法展开
  - [2026-12-24 16:18:00] 修复: `org.lua` 在 `BufWinEnter` 补设 `foldexpr`/`foldenable`，`_foldexpr()` 严格校验行号边界；移除 `<M-z>`，更新提示为 `za`/`zA`/`<Right>`，`<Right>` 从行末展开折叠并定位首行 col 0，`<Left>` 不再误开折叠。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 16:18:00

### [x] #11 [P1] `org` <leader>no 未全局绑定导致高频未匹配且缺少计时态显示
- **依据**：Unmatched chord: <Space>no x4 (ts=1798090140); recent error '[Org] 当前行不是待办任务...'; Note #33 followup: '<leader>no应该属于全局按键，<leader>ni属于org编辑模式下按键；agenda面板和org编辑中均没有体现任务正处于计时模式'
- **原因分析**：org.lua 将 <leader>no 绑定在 buffer-local 的 attach_markdown_buffer() 内，而未放入全局 M.setup()，在非 markdown buffer 按 <Space>no 直接触发未匹配告警；同时 apply_buf_highlights() 和 build_agenda_content() 均未读取 clock_state.active 来标注当前正在计时的任务行。
- **建议方案**：将 <leader>no 移回 org.lua M.setup() 全局键位，保留 <leader>ni 为 markdown buffer-local，并同步更新 show_help()；在 apply_buf_highlights() 与 build_agenda_content() 中对比 clock_state.active 的 file+lnum（或标题兜底），为计时中任务渲染醒目的 virt_text/徽章（如 '⏱ 计时中'）。
  - **处理说明**：`org.lua` 将 `<leader>no` 移回全局 `M.setup()`（保留 `<leader>ni` 为 markdown buffer-local），并在编辑器行尾 `virt_text` 与 Agenda 行中为计时中任务渲染 `⏱ 计时中` 徽章。
- **历史记录**：
  - [2026-12-24 16:18:00] 提出: <leader>no 未全局绑定导致高频未匹配且缺少计时态显示
  - [2026-12-24 16:18:00] 修复: `org.lua` 将 `<leader>no` 移回全局 `M.setup()`（保留 `<leader>ni` 为 markdown buffer-local），并在编辑器行尾 `virt_text` 与 Agenda 行中为计时中任务渲染 `⏱ 计时中` 徽章。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 16:18:00

### [x] #26 [P2] `org_sync` Git 同步 SSH 鉴权失败缺少可操作提示
- **依据**：recent error: '[Org Sync] push failed: git@git.sr.ht: Permission denied (publickey,keyboard-interactive). | 致命错误：无法读取远程仓库...'
- **原因分析**：org_sync.lua 在 do_push() 收到非零退出码时直接原样转发 git stderr，未识别 Permission denied (publickey) 等常见 SSH 鉴权错误并给出排查建议，导致每次同步仅报通用错误。
- **建议方案**：在 org_sync.lua 失败处理中匹配 'Permission denied (publickey' 等模式，附加一行中文排查提示（如检查 ssh-add -l、~/.ssh/config 或改用 :Org sync init 更新远端地址），避免用户盲目重试。
  - **处理说明**：`org_sync.lua` 新增 `M._format_sync_error()`，识别 SSH `Permission denied (publickey)` / `Could not read` / `Host key verification failed` 并附带排查建议。
- **历史记录**：
  - [2026-12-24 16:18:00] 提出: Git 同步 SSH 鉴权失败缺少可操作提示
  - [2026-12-24 16:18:00] 修复: `org_sync.lua` 新增 `M._format_sync_error()`，识别 SSH `Permission denied (publickey)` / `Could not read` / `Host key verification failed` 并附带排查建议。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:18:00

### [x] #15 [P1] `telemetry` AI 分析 spinner 改写 buffer 且预览浮窗触发竞态闪烁
- **依据**：Note #67 followup: '问题依然存在'; Note #69 followup: '已经不影响光标移动了，但是仍然在影响完整内容的浮窗展示'
- **原因分析**：telemetry.lua 的 update_analyze_spinner_line() 每 100ms 对 panel.buf 调用 nvim_buf_set_lines() 刷新动画行并执行 redrawstatus。每次改写都会递增 changedtick，触发 ui.lua 的全局 decoration provider（checked_sig[win] ~= float_sig(win)），每 100ms 重新调度 sync_all_scrollbars() 与 nvim_win_set_config()，不断干扰/重绘 preview_win；同时 schedule_preview() 的 60ms 防抖在纵向移动经过空行/长行时与 redraw/spinner 竞态，导致浮窗有时不...
- **建议方案**：1) 将分析中 spinner 改为纯 extmark virt_text（或仅刷新状态栏且降频至 250ms），避免每 100ms 改写 buffer 与 bumped changedtick；2) 预览浮窗定位与更新增加行号/宽度签名校验，在 CursorMoved 与 BufEnter 时先清理旧 timer 并在打开后安全刷新（不依赖后续横向移动触发）。
  - **处理说明**：`telemetry.lua` 将分析 spinner 改为纯 extmark `virt_text`（200ms 刷新，零 `changedtick` 增量，不触发装饰器重排）；`CursorMoved`/`BufEnter`/`WinScrolled` 同步评估长行预览并缓存签名防闪烁。
- **历史记录**：
  - [2026-12-24 16:15:00] 提出: AI 分析 spinner 改写 buffer 且预览浮窗触发竞态闪烁
  - [2026-12-24 16:15:00] 修复: `telemetry.lua` 将分析 spinner 改为纯 extmark `virt_text`（200ms 刷新，零 `changedtick` 增量，不触发装饰器重排）；`CursorMoved`/`BufEnter`/`WinScrolled` 同步评估长行预览并缓存签名防闪烁。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 16:15:00

### [x] #14 [P1] `telemetry` open_followup_input 参考浮窗被未取消的预览定时器覆盖
- **依据**：Note #66 followup: '继续检查，经测试'原问题与处理意见'浮窗未出现'
- **原因分析**：telemetry.lua 的 open_followup_input() 调用 show_preview_for_cursor(true, { title = ' 原问题与处理记录参考 ', anchor_top = true }) 前未调用 stop_preview_timer()，若此前 CursorMoved 挂起的 60ms preview_timer 随后触发，会以无 popts 参数重新调用 show_preview_for_cursor(false)，将标题改回 '完整内容' 并重置窗口位置；同时 preview_win（zindex=120）与 vim.ui.input（默认 zindex=50）层级与行号未协同，且未加入 modal_stack，在...
- **建议方案**：在 show_preview_for_cursor() 入口无条件调用 stop_preview_timer()；在 open_followup_input() 中根据 vim.o.lines 严格计算参考浮窗与输入框互不重叠的 row/height，给参考浮窗和输入框显式分配递增 zindex 并统一受 modal/结束回调生命周期管理，确保在 f 与 E（含编辑补充意见）时稳定置顶可见。
  - **处理说明**：`telemetry.lua` 的 `show_preview_for_cursor()` 入口无条件取消旧 timer 并跳过被 pinned 的参考浮窗；`open_followup_input()` 先 pin 再严格计算参考浮窗(`zindex=130`)与输入框(`zindex=140`)非重叠布局。
- **历史记录**：
  - [2026-12-24 16:15:00] 提出: open_followup_input 参考浮窗被未取消的预览定时器覆盖
  - [2026-12-24 16:15:00] 修复: `telemetry.lua` 的 `show_preview_for_cursor()` 入口无条件取消旧 timer 并跳过被 pinned 的参考浮窗；`open_followup_input()` 先 pin 再严格计算参考浮窗(`zindex=130`)与输入框(`zindex=140`)非重叠布局。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 16:15:00

### [x] #9 [P0] `org` Agenda 归档已打开文件时不刷新界面且缺少二次确认
- **依据**：Note #75: 'org: agenda中任务归档没有及时刷新界面，也没有进行二次确认'
- **原因分析**：org.lua 的 open_agenda() 中 'a' 键回调调用 archive_block_from_file(entry.file, lines, s, e, loaded_b) 后写死 return loaded_b == nil。当任务所属文件已在 buffer 中打开（loaded_b ~= nil）时回调返回 false，导致外层 mutate_agenda_item() 跳过 refresh_agenda()，已归档条目仍滞留在界面上；且归档前没有任何确认步骤。
- **建议方案**：在 Agenda 'a' 键处理中先弹出紧凑二次确认（确认/取消），确认后执行归档并在 loaded_b ~= nil 或 == nil 时都统一返回 true 或直接调用 refresh_agenda()，确保列表与进度即时同步。
  - **处理说明**：`org.lua` Agenda `a` 键新增紧凑二次确认（归档/取消），并在文件是否已在 buffer 打开的所有分支均统一调用 `refresh_agenda()` 即时刷新界面。
- **历史记录**：
  - [2026-12-24 16:14:00] 提出: Agenda 归档已打开文件时不刷新界面且缺少二次确认
  - [2026-12-24 16:14:00] 修复: `org.lua` Agenda `a` 键新增紧凑二次确认（归档/取消），并在文件是否已在 buffer 打开的所有分支均统一调用 `refresh_agenda()` 即时刷新界面。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 16:14:00

### [x] #30 [P2] `ui` Keymaps 速查表未同步 Org 折叠与计时快捷键变更
- **依据**：ui.lua keymap_sections() 仍展示 '<leader>ni / no'（全局分组）与 'md: <M-z>/za fold'，与 org.lua 当前实现不一致（已移除 <M-z>，<leader>no 为全局键而 <leader>ni 仅限 markdown buffer）
- **原因分析**：org.lua 在近期的折叠与计时键位调整中移除了 <M-z> 并统一为 za/zA/<Right> 折叠，同时将 <leader>no 设为全局键、限制 <leader>ni 仅在 markdown 文档内生效；但 ui.lua 的 keymap_sections() 未同步更新，速查表会误导用户按出无效快捷键或在非 markdown buffer 触发未绑定键。
- **建议方案**：更新 ui.lua 中 keymap_sections() 的 Org & Notes 分组：将 <leader>no 单独列为全局键，将 <leader>ni 移入 md: 文档内提示行，并把 '<M-z>/za fold' 更新为 'za/zA/<Right> fold'。
  - **处理说明**：`ui.lua` `keymap_sections()` 已同步 Org & Notes 分组：`<leader>no` 单独列为全局 `Clock out (global)`，`md:` 提示行更新为 `za/zA/<Right> fold · tbl <Tab> · <M-h/l/j/k> · gd · ni/nt/np/nd/nU`（移除已废弃 `<M-z>`）。
- **历史记录**：
  - [2026-12-24 16:08:00] 提出: Keymaps 速查表未同步 Org 折叠与计时快捷键变更
  - [2026-12-24 16:08:00] 修复: `ui.lua` `keymap_sections()` 已同步 Org & Notes 分组：`<leader>no` 单独列为全局 `Clock out (global)`，`md:` 提示行更新为 `za/zA/<Right> fold · tbl <Tab> · <M-h/l/j/k> · gd · ni/nt/np/nd/nU`（移除已废弃 `<M-z>`）。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 16:08:00

### [x] #31 [P2] `keymaps` 高频未匹配组合 <Space>ng 缺少相似入口引导提示
- **依据**：stats.unmatched_leaders['<Space>ng']=4（recent_events 中 ts=1798087560 近期连续出现 3 次）；同时存在 '<Space>n|'=3
- **原因分析**：org.lua 的 <leader>n* 命名空间下并无 <leader>ng（全文搜索为 <leader>fn / <leader>fg，Git 同步为 <leader>ns，Git 状态为 <leader>gg）；keymaps.lua 的 on_leader_unmatched() 仅输出通用的 '[Leader] 未匹配的快捷键: <Space>ng'，未能提示相近的有效入口，导致用户重复误按。
- **建议方案**：遵循入口正交原则不新增重复别名，在 keymaps.lua 的 on_leader_unmatched() 中为高频误按组合增加轻量上下文建议映射（例如 <Space>ng 提示 '<leader>fn 搜笔记 / <leader>fg 全文搜索 / <leader>ns 同步 / <leader>gg Git 状态'）。
  - **处理说明**：`keymaps.lua` 新增 `UNMATCHED_LEADER_HINTS` 与 `M._leader_hint()`，未匹配时对 `<Space>ng`、`<Space>n|`、`<Space>ag`、`<Space>ao`、`<Space>ni`、`<Space>nU` 给出相近有效入口提示而不新增冗余别名。
- **历史记录**：
  - [2026-12-24 16:02:00] 提出: 高频未匹配组合 <Space>ng 缺少相似入口引导提示
  - [2026-12-24 16:02:00] 修复: `keymaps.lua` 新增 `UNMATCHED_LEADER_HINTS` 与 `M._leader_hint()`，未匹配时对 `<Space>ng`、`<Space>n|`、`<Space>ag`、`<Space>ao`、`<Space>ni`、`<Space>nU` 给出相近有效入口提示而不新增冗余别名。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:02:00

### [x] #27 [P1] `telemetry` AI 诊断与修复确认未关联 Notes，导致待确认条目大量重复
- **依据**：Note #80（'feedback: 经AI分析后，部分bug/improve项目与notes中有重复，在分析解决时应注意不要因此产生冗余的修复确认条目'）；FEEDBACK.md 当前 ## 待确认验收 含 42 条记录，存在大量同源成对条目（如 #8/#77、#9/#75、#10/#76、#13/#71/#72、...
- **原因分析**：telemetry.lua 的 build_diagnostic_prompt() 同时下发 open_notes 与含 review 状态的 existing_insights，但提示词仅要求跳过 done/wontfix，未约束避免与 open_notes 或 review 条目重复，也未提供 note_ids 关联字段；merge_insights() 仅按 kind|module|title 精确去重，无法关联用户笔记；mark_review() 与 export_markdown() 将 insight 与 note 独立渲染为 [?]，导致同一修复生成多条冗余确认项。
- **建议方案**：1) 在 build_diagnostic_prompt() 明确要求跳过 review/done/wontfix，且不要为已存在于 open_notes 的问题创建重复 insight（如需整合，增加可选 related_note_ids 字段）；2) 在 state.insights 支持 related_note_ids，在 merge_insights()/mark_review()/archive 流转时同步归档或折叠关联笔记，仅在 ## 待确认验收 展示一条主记录并附注来源 #note；3) 补充对应去重约定到诊断/修复流程。
  - **处理说明**：`telemetry.lua` 新增 `related_note_ids` 关联与去重：诊断提示词要求跳过 `review`/`done`/`wontfix` 并用 `related_note_ids` 关联开放笔记；`M.mark_review()` 与归档流转会自动将关联笔记置为 `done`（`已合并至 #<id>`），`export_markdown()` 与面板同步折叠重复 `[?]` 笔记并持久化 `- **关联笔记**：`。
- **历史记录**：
  - [2026-12-24 16:01:00] 提出: AI 诊断与修复确认未关联 Notes，导致待确认条目大量重复
  - [2026-12-24 16:01:00] 修复: `telemetry.lua` 新增 `related_note_ids` 关联与去重：诊断提示词要求跳过 `review`/`done`/`wontfix` 并用 `related_note_ids` 关联开放笔记；`M.mark_review()` 与归档流转会自动将关联笔记置为 `done`（`已合并至 #<id>`），`export_markdown()` 与面板同步折叠重复 `[?]` 笔记并持久化 `- **关联笔记**：`。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 16:01:00

### [x] #16 [P1] `org` smart_newline_template 在任务标题与表头下生成错误模板
- **依据**：Note #27 followup: '1)在任务标题下新增行应该添加的是具体任务，而不是新的任务标题；2)在表格头下新增行应该自动在数据区添加新一行数据，而不是多了一行头部'
- **原因分析**：org_parser.lua 的 smart_newline_template() 对匹配 '^(#+)%s+[A-Z]+%s+' 的任务标题固定返回 h .. ' TODO '（又新建了一个任务标题而非具体子任务）；对表格行只按 '|' 数量返回空行，未判断下一行是否为分隔行（| --- |），导致在表头下按 o/<CR> 时把新行插在表头与分隔行之间，破坏表格结构。
- **建议方案**：1) 当光标行是任务标题（含 TODO/DOING/WAIT/DONE/CANCEL）时，smart_newline_template() 返回 '- [ ] ' 作为具体任务项；2) 在 org.lua 的 o/Insert <CR> 与 smart_newline_template() 中传入上下文 lines/lnum，若当前行是表头且下一行是分隔行（is_sep_row），自动将新数据行插入分隔行之后并把光标定位到首个数据单元格。
  - **处理说明**：`org_parser.lua` `smart_newline_template()` 在任务标题下返回 `- [ ] ` 并导出 `is_table_sep_line()`；`org.lua` `o`/Insert `<CR>` 在表头行下自动跳过分隔行将新数据行插入数据区。
- **历史记录**：
  - [2026-12-24 15:35:00] 提出: smart_newline_template 在任务标题与表头下生成错误模板
  - [2026-12-24 15:35:00] 修复: `org_parser.lua` `smart_newline_template()` 在任务标题下返回 `- [ ] ` 并导出 `is_table_sep_line()`；`org.lua` `o`/Insert `<CR>` 在表头行下自动跳过分隔行将新数据行插入数据区。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:35:00

### [x] #17 [P1] `org` 日期输入补全含非法候选且未改为实时合法性校验
- **依据**：Note #28 followup: '实现较为生硬，不要补全了，改为对输入串的合法性进行实时校验'; recent error '[Org] invalid date (use YYYY-MM-DD, today, tomorrow, +3d, +1w, or empty to clear)' (ts=1798087407)
- **原因分析**：org.lua 仍使用 date_input_with_tab() 通过 <Tab> 硬循环补全日期；且 org_parser.date_candidates() 返回了 '+1m'、'mon'..'sun' 等候选项，而 resolve_date_input() 根本不支持这些格式，直接触发 invalid date 错误。
- **建议方案**：移除 date_input_with_tab() 的 <Tab> 循环补全，改为带 TextChangedI/TextChanged 实时校验的输入浮窗：每次按键调用 resolve_date_input() 校验并在标题或 footer/virt_text 实时显示解析后的 YYYY-MM-DD 或具体错误原因（非法时高亮警告且阻止回车提交错误值）。
  - **处理说明**：`org.lua` 以 `date_input_validated()` 实时校验浮窗替代 `<Tab>` 硬补全（`TextChangedI` 实时更新合法性 footer，非法拒绝回车提交）；`org_parser.date_candidates()` 移除不受支持的 `+1m`/`mon..sun`。
- **历史记录**：
  - [2026-12-24 15:34:00] 提出: 日期输入补全含非法候选且未改为实时合法性校验
  - [2026-12-24 15:34:00] 修复: `org.lua` 以 `date_input_validated()` 实时校验浮窗替代 `<Tab>` 硬补全（`TextChangedI` 实时更新合法性 footer，非法拒绝回车提交）；`org_parser.date_candidates()` 移除不受支持的 `+1m`/`mon..sun`。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:34:00

### [x] #18 [P1] `cursor` 插入模式光标背景块叠加竖条且括号处闪烁失效
- **依据**：Note #56 followup: '插入模式下的光标风格比较怪异，有时是背景块叠加竖条，有时则仅有竖条；此外当光标位于某些特殊符号上（如小括号），光标闪烁效果会一直不出现'
- **原因分析**：cursor.lua 同时把 guicursor 设为 ver75-InkstoneCursorInsert，又在 update_glow() 中给 col < #line 的字符叠加整格高亮背景 extmark（InkstoneCursorGlowInsert, priority=200），行尾则叠加 '▌'，导致行内呈现背景块+竖条双层怪异外观、行尾仅有竖条；此外 can_osc12() 为真时去掉了 guicursor 原生 blink 尾缀，完全依赖 OSC 12 与 extmark，当光标落在括号上时 Neovim 内置 matchparen（MatchParen）与 glow extmark 冲突覆盖背...
- **建议方案**：统一插入模式光标表现（例如仅用单一干净的 block 或 ver/hor 配合 OSC 12/原生 blinkwait-blinkoff-blinkon，不再同时叠加整格 bg extmark 与 ver75 竖条）；若保留空闲呼吸效果，确保不与 MatchParen 抢占高亮且在终端不支持/未确认 OSC 12 生效时保留原生 blink 兜底。
  - **处理说明**：`cursor.lua` 移除与 `MatchParen`/竖条冲突的 `update_glow()` extmark 叠加层，统一干净插入模式 `ver35` 光标并在 `guicursor` 中常驻慢呼吸原生 blink 尾缀。
- **历史记录**：
  - [2026-12-24 15:31:00] 提出: 插入模式光标背景块叠加竖条且括号处闪烁失效
  - [2026-12-24 15:31:00] 修复: `cursor.lua` 移除与 `MatchParen`/竖条冲突的 `update_glow()` extmark 叠加层，统一干净插入模式 `ver35` 光标并在 `guicursor` 中常驻慢呼吸原生 blink 尾缀。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:31:00

### [x] #19 [P1] `picker` <C-S-p> 终端不可区分且命令面板混入全部 Ex 命令
- **依据**：Note #32 followup: 'c-s-p无法生效；命令列表只需支持inkstone内置的即可，无需支持所有nvim指令'
- **原因分析**：picker.lua 绑定了 <C-S-p>/<C-S-P>，但在未启用 Kitty/CSI-u 键盘协议的终端（含多数 tmux/macOS 终端）中 Ctrl+Shift+P 与 <C-p> 发送相同字节序列，会直接命中文件搜索而非命令面板；同时 _build_command_palette_items() 在 Inkstone SSOT 之后又拼接了全部 nvim_get_commands({}) 与 vim.fn.getcompletion('', 'command') 的内置 Ex 命令，噪音过大。
- **建议方案**：1) _build_command_palette_items() 仅收录 Inkstone 自有命令与子命令（来自 statusline.get_command_hints() SSOT）；2) 保留 <leader>: 作为跨终端主入口，并在 README/Keymaps 明确说明非 CSI-u 终端下 <C-S-p> 会被终端折叠为 <C-p>（避免误导绑定），如仅需单键入口可引导使用 <leader>:。
  - **处理说明**：`picker.lua` `_build_command_palette_items()` 收敛为仅收录 Inkstone 自有命令与子命令（来自 `statusline.get_command_hints()` SSOT）；`ui.lua` 速查表明确主入口 `<leader>:`（CSI-u 终端支持 `<C-S-p>`）。
- **历史记录**：
  - [2026-12-24 15:29:00] 提出: <C-S-p> 终端不可区分且命令面板混入全部 Ex 命令
  - [2026-12-24 15:29:00] 修复: `picker.lua` `_build_command_palette_items()` 收敛为仅收录 Inkstone 自有命令与子命令（来自 `statusline.get_command_hints()` SSOT）；`ui.lua` 速查表明确主入口 `<leader>:`（CSI-u 终端支持 `<C-S-p>`）。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:29:00

### [x] #8 [P0] `ui` 笔记编辑弹窗外反复点击鼠标触发严重错误
- **依据**：Note #77: 'feedback: 打开note编辑窗口后，在弹窗外反复点击鼠标会触发严重错误'；相关历史 insight 仍为 open
- **原因分析**：ui.lua 的 install_ui_input() 与 bounce_to_modal() 在 WinEnter 内通过 vim.schedule 强制 nvim_set_current_win(primary_win) 并立即执行 vim.cmd.startinsert({ bang = true })。反复点击弹窗外窗口（包括同栈下层 panel.win）会连续排队 bounce 回调，并与鼠标点击/拖拽状态、panel.win 的 BufLeave/CursorMoved 预览定时器及 Insert 模式切换竞态；且弹窗被外部关闭时 WinClosed 未触发 on_confirm(nil)，容易引发错误和状态错乱。
- **建议方案**：在 ui.lua 的 bounce_to_modal() 中增加去抖合并（仅保留一次 pending schedule）、校验当前未处于 mouse/cmdwin/textlock 状态且仅当窗口仍有效时安全切回；在 install_ui_input() 的 WinClosed 中补齐 finished/on_confirm(nil) 清理与 modal_id 幂等弹栈；为下层模态窗口点击提供安静吞掉/提示策略，避免高频切入/退出 Insert。
  - **处理说明**：`ui.lua` 的 `bounce_to_modal()` 新增 `modal_bounce_pending` 合并去抖及 `cmdwin`/`c` 模式保护，并在 `install_ui_input()` 的 `WinClosed` 中幂等完成 `finished` 与 `on_confirm(nil)` 清理。
- **历史记录**：
  - [2026-12-24 15:27:00] 提出: 笔记编辑弹窗外反复点击鼠标触发严重错误
  - [2026-12-24 15:27:00] 修复: `ui.lua` 的 `bounce_to_modal()` 新增 `modal_bounce_pending` 合并去抖及 `cmdwin`/`c` 模式保护，并在 `install_ui_input()` 的 `WinClosed` 中幂等完成 `finished` 与 `on_confirm(nil)` 清理。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:27:00

### [x] #10 [P0] `org` <leader>nU 归档撤销在未匹配源记录时仍重复插入原文
- **依据**：Note #76: 'org: <leader>nU功能存在问题，同一次归档可以反复多次回退'
- **原因分析**：org.lua 的 unarchive_last() 虽然会从 archive_undo_stack pop 记录，但在 archive.md 中未找到匹配标题（rem_s/rem_e 为 nil）时，仍会继续执行后续分支把 rec.orig_lines 无条件插回源 buffer；再叠加 Note #75 中 Agenda 归档不刷新界面导致用户容易在同一位置重复触发归档压入多条相同记录，表现为同一次归档可反复回退并产生重复任务。
- **建议方案**：1) 在 unarchive_last() 中仅当确认从 archive.md 成功移除对应块（rem_s and rem_e）时才写回源文件，否则提示归档记录已不存在并中止；2) 修复 Note #75 防止重复归档入栈；3) archive_block_from_file 写入 archive.md 时确保去重或持久化标记，必要时在撤销后立即刷新目标与当前 buffer。
  - **处理说明**：`org.lua` `unarchive_last()` 改为仅当在 `archive.md` 实际命中并移除归档记录后才写回源 buffer，否则提示跳过重复回退。
- **历史记录**：
  - [2026-12-24 15:21:00] 提出: <leader>nU 归档撤销在未匹配源记录时仍重复插入原文
  - [2026-12-24 15:21:00] 修复: `org.lua` `unarchive_last()` 改为仅当在 `archive.md` 实际命中并移除归档记录后才写回源 buffer，否则提示跳过重复回退。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:21:00

### [x] #28 [P1] `telemetry` notify 钩子将 WARN 校验提示误记为 core 错误并污染计数
- **依据**：module_errors.core=19；recent_events 中 level=error、module=core 包含两条正常校验警告：'[Org] 当前行不是待办任务，请将光标移到 TODO/复选框行后再开始计时' (ts=1798089649) 与 '[Org] invalid date (use YYYY-MM-DD, today, tomorrow, +3d, +1w, or empty to clear)' (t...
- **原因分析**：telemetry.lua 的 install_notify_hook() 拦截所有 level >= vim.log.levels.WARN 的通知并一律调用 M.record_error()，硬编码写入 level='error'、kind='error' 并累加 module_errors 与 new_errors_since；同时 infer_module() 未识别 [Org]/[Org Sync]/org/cursor/ui/telemetry 等模块标识，导致大量 Org 用户输入提示被错误计入 core，虚高错误数并误触发自动诊断。
- **建议方案**：1) install_notify_hook() 按级别分流：仅 ERROR 调用 record_error() 计入 module_errors 与 new_errors_since，WARN 仅记为低权重 friction 或忽略明确的输入校验提示；2) 扩展 infer_module()，优先解析消息前缀（如 [Org]/[Org Sync] -> org/org_sync）并补齐 cursor、ui、telemetry、picker 等关键字映射。
  - **处理说明**：`telemetry.lua` `install_notify_hook()` 将 `ERROR` 与 `WARN` 分流（仅 `ERROR` 计入 `module_errors` / `new_errors_since`，`WARN` 记为 `notify_warn` friction）；扩展 `infer_module()` 优先识别 `inkstone/plugins|core/*.lua` 帧路径、`[Org]`/`[Org Sync]`/`[Feedback]` 等前缀及更多模块关键字，并新增运行期 `:messages` + `v:errmsg` 增量轮询与去重。
- **历史记录**：
  - [2026-12-24 15:20:00] 提出: notify 钩子将 WARN 校验提示误记为 core 错误并污染计数
  - [2026-12-24 15:20:00] 修复: `telemetry.lua` `install_notify_hook()` 将 `ERROR` 与 `WARN` 分流（仅 `ERROR` 计入 `module_errors` / `new_errors_since`，`WARN` 记为 `notify_warn` friction）；扩展 `infer_module()` 优先识别 `inkstone/plugins|core/*.lua` 帧路径、`[Org]`/`[Org Sync]`/`[Feedback]` 等前缀及更多模块关键字，并新增运行期 `:messages` + `v:errmsg` 增量轮询与去重。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:20:00

### [x] #29 [P1] `ui` 浮窗滚动条在 buffer 缩减时未钳制 w0，易触发 E315 ml_get 错误
- **依据**：recent_events: 'v:errmsg: E315: ml_get: Invalid lnum: 6'（level=error, count=2, ts=1798093708, module=core，发生在 14:02 批量修复之后）
- **原因分析**：ui.lua 的 visual_line_metrics() 在 wrap=true 时直接将 top_line - 2（来自 vim.fn.line('w0', win)）作为 end_row 传入 vim.api.nvim_win_text_height(win, { start_row = 0, end_row = top_line - 2 })，未按 vim.api.nvim_buf_line_count(buf) - 1 做边界钳制；当浮窗内容行数骤减但 w0 仍停留在旧行号时，底层仍可能产生 E315 ml_get 并写入 v:errmsg。同时 telemetry.lua 的 show_preview_for_cursor() 在 CursorMoved 内同步调用 vim.cmd('redraw')，放大了...
- **建议方案**：1) 在 ui.lua 的 visual_line_metrics() 中获取 line_count 并严格钳制 top_line 与 end_row = math.min(top_line - 2, line_count - 1)，空 buffer 或 end_row < 0 时直接跳过文本高度查询；2) 在 telemetry.lua 的 refresh_panel() 中于 nvim_buf_set_lines() 后确保光标合法且将 show_preview_for_cursor() 的同步 redraw 改为 vim.schedule 或仅在几何变化时触发。
  - **处理说明**：`ui.lua` 的 `visual_line_metrics()` 校验 `buf` 有效性与 `line_count > 0`，钳制 `top_line` 及 `end_row = math.min(top_line - 2, line_count - 1)` 仅在 `end_row >= 0` 时调用 `nvim_win_text_height()`；`telemetry.lua` `show_preview_for_cursor()` 移除 `CursorMoved` 内同步 `vim.cmd('redraw')`。
- **历史记录**：
  - [2026-12-24 15:19:00] 提出: 浮窗滚动条在 buffer 缩减时未钳制 w0，易触发 E315 ml_get 错误
  - [2026-12-24 15:19:00] 修复: `ui.lua` 的 `visual_line_metrics()` 校验 `buf` 有效性与 `line_count > 0`，钳制 `top_line` 及 `end_row = math.min(top_line - 2, line_count - 1)` 仅在 `end_row >= 0` 时调用 `nvim_win_text_height()`；`telemetry.lua` `show_preview_for_cursor()` 移除 `CursorMoved` 内同步 `vim.cmd('redraw')`。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:19:00

### [x] #6 [P1] `telemetry` Chat 调用遥测漏记且 v:errmsg 噪音污染 core 错误计数
- **依据**：stats.feature_usage.ai_chat=19 但 chats=0, cancels=0; module_errors.core=15 含 E486/E21/E444
  - **处理说明**：`ai_chat.lua` 在 `M.send()`/`M.cancel()` 补齐 `telemetry.record_ai_call("chat"/"cancel", ...)`；`telemetry.lua` 在 `VimLeavePre` 通过 `_is_benign_vim_errmsg()` 过滤 `E20/E21/E31/E37/E42/E353/E384/E385/E444/E486` 等交互级提示。
- **历史记录**：
  - [2026-12-24 12:23:00] 提出: Chat 调用遥测漏记且 v:errmsg 噪音污染 core 错误计数
  - [2026-12-24 12:23:00] 修复: `ai_chat.lua` 在 `M.send()`/`M.cancel()` 补齐 `telemetry.record_ai_call("chat"/"cancel", ...)`；`telemetry.lua` 在 `VimLeavePre` 通过 `_is_benign_vim_errmsg()` 过滤 `E20/E21/E31/E37/E42/E353/E384/E385/E444/E486` 等交互级提示。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:23:00

### [x] #7 [P2] `keymaps` Leader 超时守卫误拦截已映射组合键与合法前缀
- **依据**：stats.unmatched_leaders 含 `<Space>a`/`<Space>n`/`<Space>f`/`<Space>:`/`<Space>？`
  - **处理说明**：`options.lua` 将 `timeoutlen` 放宽至 `650`；`keymaps.lua` 新增 `M._classify_leader_chord()`，对已映射组合键直接派发执行，对单键合法前缀仅轻提示且不污染未匹配遥测。
- **历史记录**：
  - [2026-12-24 12:23:00] 提出: Leader 超时守卫误拦截已映射组合键与合法前缀
  - [2026-12-24 12:23:00] 修复: `options.lua` 将 `timeoutlen` 放宽至 `650`；`keymaps.lua` 新增 `M._classify_leader_chord()`，对已映射组合键直接派发执行，对单键合法前缀仅轻提示且不污染未匹配遥测。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 12:23:00

### [x] #3 [P0] `ai` AI 实时分析 JSON 解析失败率高达 53% 且尾部耗时达 47 秒
- **依据**：stats.ai: analyses=15, parse_failures=8 (53.3%), latency_ms 峰值 47461ms
  - **处理说明**：`ai.lua` 检查 `res.stopReason == "cancelled"` 正确归类为取消；`M._parse_findings()` 支持去尾逗号并优先取最后一个合法 JSON 数组；遥测补充脱敏失败元数据；自动后台分析收紧窗口至默认 600 行以降低尾延迟。
- **历史记录**：
  - [2026-12-24 12:20:00] 提出: AI 实时分析 JSON 解析失败率高达 53% 且尾部耗时达 47 秒
  - [2026-12-24 12:20:00] 修复: `ai.lua` 检查 `res.stopReason == "cancelled"` 正确归类为取消；`M._parse_findings()` 支持去尾逗号并优先取最后一个合法 JSON 数组；遥测补充脱敏失败元数据；自动后台分析收紧窗口至默认 600 行以降低尾延迟。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:20:00

### [x] #4 [P1] `ai_chat` AI Chat 消息视图升级为左右分栏气泡与差异化背景
- **依据**：note #65
  - **处理说明**：`colors/inkstone.lua` 与 `ai_chat.lua` 协同升级聊天视图为右对齐提问气泡、左对齐回答气泡，具备独立背景/标题色、中文安全最大宽度换行及代码块语法/复制保护。
- **历史记录**：
  - [2026-12-24 12:20:00] 提出: AI Chat 消息视图升级为左右分栏气泡与差异化背景
  - [2026-12-24 12:20:00] 修复: `colors/inkstone.lua` 与 `ai_chat.lua` 协同升级聊天视图为右对齐提问气泡、左对齐回答气泡，具备独立背景/标题色、中文安全最大宽度换行及代码块语法/复制保护。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 12:20:00

### [x] #1 [P0] `ai_chat` AI 会话与分析取消竞态导致消息无响应及 ACP 错误
- **依据**：note #64; recent_events: "AI analyze error: Can't add this prompt to session ...: the running prompt is being cancelled"
  - **处理说明**：`acp.lua` 按 session 维护 turn token、`cancelling_sessions` 与待发队列（`ai.lua` 分析使用 `replace_queued = true` 仅保留最新快照，`ai_chat.lua` 使用 FIFO 队列），消除 cancel/prompt 竞态与旧回调误清状态。
- **历史记录**：
  - [2026-12-24 12:15:00] 提出: AI 会话与分析取消竞态导致消息无响应及 ACP 错误
  - [2026-12-24 12:15:00] 修复: `acp.lua` 按 session 维护 turn token、`cancelling_sessions` 与待发队列（`ai.lua` 分析使用 `replace_queued = true` 仅保留最新快照，`ai_chat.lua` 使用 FIFO 队列），消除 cancel/prompt 竞态与旧回调误清状态。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:15:00

### 已归档体验笔记

- [x] `#203` [2027-01-02 12:03:28] (`done`, 更新于 2027-01-02 13:27:47, `ft=inkstone_help`): org中的任务树的状态没有随着子任务的添加、删除、完成自动变更
  - **处理说明**：已实现 Org 任务树状态自底向上自动联动，覆盖子任务新增、删除、完成、取消、多级标题/编号复选框及 Agenda 联动撤销（commit 3b3dd4e）；无状态普通标题保持不变，直接修改父行本身不被覆盖。完整回归 14/14 通过。请执行 `:InkstoneReload` 后在真实笔记中验收增删改子任务、撤销与 Agenda 切换效果。
  - **追问** [x] #F1 [2027-01-02 13:09:49] 编辑修改[x]，将已经完成的任务变更为其它状态时，后面的done标记没有一起更新；参考emacs org的任务管理功能，检查是否有其它类似编辑自动刷新功能不完善或有bug
    - **处理** [2027-01-02 13:24:07]：已修复手动编辑任务状态时的 `@done(...)` 同步，并补齐对照 Emacs Org 的编辑自动刷新缺口（commit 894763b）：手动将 `[x]`/`DONE` 改为其他状态会移除残留 `@done`（含多行与 `skip_lnum` 父行），手动由未完成改为 `[x]`/`DONE` 补齐当天 `@done`（保留历史 `[x]` 与旧日期）；修正 Insert/InsertLeave 双字符覆盖（如 `[x/]`→`[/]`）、同行多 Cookie 更新（`[x/y]` + `[p%]`）及复选框 Cookie 解析高亮；补齐 `BufWritePre` 保存前刷盘、UTF-8 安全光标列保持、Insert `<Tab>`/`<S-Tab>` 装饰刷新、CursorHint 即时更新，以及捕获和未加载文件归档/恢复的自动联动。完整回归 14/14 通过（`ORG.md` 行宽校验通过）。请执行 `:InkstoneReload` 后在真实笔记中验收手改 `[x]`、快速 `a/<Esc>`、`:w` 刷盘及多 Cookie 刷新效果。
- [x] `#204` [2027-01-02 12:35:41] (`done`, 更新于 2027-01-02 13:27:45, `ft=markdown`): org子树折叠时，没有将有子任务的任务全部折叠进去
  - **处理说明**：已扩展 Org 折叠层级计算，支持嵌套复选框/列表任务子树及空行、缩进代码块与 Tab 缩进（commit f60b929）；`za`/`zA`/`<Right>`/`<S-Tab>` 可折叠含子任务的任务子树，标题折叠同时囊括全部后代子任务，新增子任务后即时可折。完整回归 14/14 通过（含 `ORG.md` 行宽校验）。请执行 `:InkstoneReload` 后在真实笔记中验收折叠/展开与全局层级切换体验。
  - **历史** [2027-01-02 12:35:41] 提出: org子树折叠时，没有将有子任务的任务全部折叠进去
  - **历史** [2027-01-02 12:35:41] 修复: 已扩展 Org 折叠层级计算，支持嵌套复选框/列表任务子树及空行、缩进代码块与 Tab 缩进（commit f60b929）；`za`/`zA`/`<Right>`/`<S-Tab>` 可折叠含子任务的任务子树，标题折叠同时囊括全部后代子任务，新增子任务后即时可折。完整回归 14/14 通过（含 `ORG.md` 行宽校验）。请执行 `:InkstoneReload` 后在真实笔记中验收折叠/展开与全局层级切换体验。
- [x] `#202` [2027-01-02 12:00:34] (`done`, 更新于 2027-01-02 12:25:50, `ft=go`): 调整kaiju的状态在statusline中的位置，让其位于ai状态的左侧
  - **处理说明**：已将状态栏中 `Kaiju:<state>` 徽标移至 `AI` 状态左侧（commit 924190d），宽窄屏布局断言及完整回归 14/14 通过。请执行 `:InkstoneReload` 后在 Kaiju 工程内确认显示顺序。
  - **历史** [2027-01-02 12:00:34] 提出: 调整kaiju的状态在statusline中的位置，让其位于ai状态的左侧
  - **历史** [2027-01-02 12:00:34] 修复: 已将状态栏中 `Kaiju:<state>` 徽标移至 `AI` 状态左侧（commit 924190d），宽窄屏布局断言及完整回归 14/14 通过。请执行 `:InkstoneReload` 后在 Kaiju 工程内确认显示顺序。
- [x] `#201` [2027-01-02 11:36:45] (`done`, 更新于 2027-01-02 11:48:10, `ft=go`): 当前状态栏出现三个提示（dev新回复、改进:1、待确认:1），提示的闪烁效果会停滞下来，是否与提示数量多有关系？分析并修复
  - **处理说明**：状态栏默认持续闪烁至提醒清空（commit 2678338）。原先固定闪 3 轮后常亮，与提示数量无关。仍可指定轮数或关闭动画。三提示同步闪烁、后台动画切换和完整回归 14/14 通过。
  - **追问** [x] #F1 [2027-01-02 11:45:01] 明白了，恢复原有机制
    - **处理** [2027-01-02 11:47:12]：已恢复默认闪烁 3 轮后停表常亮（commit 12c1445）。未读标记或反馈数量变化时重新闪烁。三提示同步、后台动画切换与完整回归 14/14 通过。
- [x] `#200` [2027-01-01 18:13:17] (`done`, 更新于 2027-01-02 00:53:36, `ft=go`): inkstone ci失败了，通过gh获取失败日志，分析并修复相关问题；注意使用grep抽取错误信息然后进行分析，不要直接将整个ci运行日志送给ai，后续修复ci问题要注意这一点
  - **处理说明**：macOS 的中文输入框测试在握手前截断历史输出。已延后 TTY 初始化并检查写入结果，CI 排查约定先用 grep 提取错误（commit 7150bc0）。Linux 全量回归 14/14 通过。Windows 托管运行器失联且日志不可用，两个平台均待远端复验。
  - **历史** [2027-01-01 18:13:17] 提出: inkstone ci失败了，通过gh获取失败日志，分析并修复相关问题；注意使用grep抽取错误信息然后进行分析，不要直接将整个ci运行日志送给ai，后续修复ci问题要注意这一点
  - **历史** [2027-01-01 18:13:17] 修复: macOS 的中文输入框测试在握手前截断历史输出。已延后 TTY 初始化并检查写入结果，CI 排查约定先用 grep 提取错误（commit 7150bc0）。Linux 全量回归 14/14 通过。Windows 托管运行器失联且日志不可用，两个平台均待远端复验。
- [x] `#199` [2027-01-01 17:51:30] (`done`, 更新于 2027-01-01 22:39:42, `ft=inkstone_agent_term`): <leader>al没有自动定位到光标当前所在代码行的建议
  - **处理说明**：打开 <leader>al 时优先选中当前文件中起始于光标行的建议，其次匹配覆盖该行的建议，无匹配时保留首项（commit ebe376f）。按键及列表光标测试通过，全量回归 14/14 通过。
  - **历史** [2027-01-01 17:51:30] 提出: <leader>al没有自动定位到光标当前所在代码行的建议
  - **历史** [2027-01-01 17:51:30] 修复: 打开 <leader>al 时优先选中当前文件中起始于光标行的建议，其次匹配覆盖该行的建议，无匹配时保留首项（commit ebe376f）。按键及列表光标测试通过，全量回归 14/14 通过。
- [x] `#198` [2027-01-01 17:20:15] (`done`, 更新于 2027-01-01 17:40:47, `ft=markdown`): org中编辑待办任务时没有考虑多行情况（未完的行尾添加\），此时在下一行不应该自动增加对应的项目符号，而应该是自动缩进
  - **处理说明**：任务行末用单个反斜杠续写时，插入模式回车和普通模式 o 会保留原行标记，下一行对齐正文，不重复添加项目符号（commit dcf5ac6）。已验证连续续写、嵌套与编号任务、任务标题和双反斜杠，全量回归 14/14 通过。
  - **追问** [x] #F1 [2027-01-01 17:27:17] 在多行的末尾o或ret添加新行时应该添加新的项目符号
    - **处理** [2027-01-01 17:27:17]：末行不带反斜杠时，o 或回车恢复首行的同级项目符号，复选框重置为空，编号递增（commit 4a6643f）。连续续写及末行新建项目的按键测试通过，全量回归 14/14 通过。
  - **追问** [x] #F2 [2027-01-01 17:35:45] agenda面板中K任务详情的渲染没有针对多行任务进行适配
    - **处理** [2027-01-01 17:35:45]：Agenda 按 K 显示完整多行标题，隐藏续行符和对齐缩进，正文与元数据独立显示（commit 9f99292）。标题和复选框按键测试通过，全量回归 14/14 通过。
  - **追问** [x] #F3 [2027-01-01 17:35:45] 针对多行任务，任务的状态字符应该放置到最后一行末尾（源文件中自动追加的 @done(...)、@clock(...) 等标记）
    - **处理** [2027-01-01 17:35:45]：完成、计时、日期和归档标记写入任务末行，状态前缀保留在首行（commit 661a0b7）。已验证文件回读、计时累计、Agenda 详情与撤销、归档恢复，全量回归 14/14 通过。
- [x] `#196` [2027-01-01 16:47:30] (`done`, 更新于 2027-01-01 17:17:12, `ft=inkstone_help`): 调整:InkstoneDev命令为:AI dev
  - **处理说明**：开发抽屉已统一至 :AI dev，保留 new、send、选区、UUID 恢复及 dev! 重启，同步补全、命令面板与速查表（commit 74495f3）。真实 PTY 收发、取消发送、会话恢复、热重载和命令一致性验证通过，全量回归 14/14 通过。
  - **历史** [2027-01-01 16:47:30] 提出: 调整:InkstoneDev命令为:AI dev
  - **历史** [2027-01-01 16:47:30] 修复: 开发抽屉已统一至 :AI dev，保留 new、send、选区、UUID 恢复及 dev! 重启，同步补全、命令面板与速查表（commit 74495f3）。真实 PTY 收发、取消发送、会话恢复、热重载和命令一致性验证通过，全量回归 14/14 通过。
- [x] `#197` [2027-01-01 16:53:03] (`done`, 更新于 2027-01-01 17:17:12, `ft=inkstone_help`): inkstone作为kaiju插件运行时，无法正常切换ai服务至codex、dsh，switch面板中提示是未安装；检查一下是哪里的问题
  - **处理说明**：已补齐 Kaiju 嵌入进程缺失的 nvm 路径，保留宿主 PATH 优先级，切换面板提示缺失的命令（commit d037600）。本机精简 PATH 下验证 Codex、DSh 的 ACP 和 Dev 四个入口均由不可见变为可见，全量回归 14/14 通过。请在 Kaiju 内用 :AI switch 验收实际连接。
  - **历史** [2027-01-01 16:53:03] 提出: inkstone作为kaiju插件运行时，无法正常切换ai服务至codex、dsh，switch面板中提示是未安装；检查一下是哪里的问题
  - **历史** [2027-01-01 16:53:03] 修复: 已补齐 Kaiju 嵌入进程缺失的 nvm 路径，保留宿主 PATH 优先级，切换面板提示缺失的命令（commit d037600）。本机精简 PATH 下验证 Codex、DSh 的 ACP 和 Dev 四个入口均由不可见变为可见，全量回归 14/14 通过。请在 Kaiju 内用 :AI switch 验收实际连接。
- [x] `#195` [2027-01-01 15:03:26] (`done`, 更新于 2027-01-01 15:14:50, `ft=inkstone_help`): kaiju sync总是回报git pull超时，是否时间限制过于严格？有时代码库有较大变化时拉取较慢是正常的，只要git命令自身没报错就行。建议增加kaiju sync的详情查看窗口，由用户自己决定是否要取消过慢的拉取动作。
  - **处理说明**：已取消 `git fetch --progress` 与 `git merge --ff-only` 的 30s 强制超时并合并重复 `git pull`，改以流式进度与真实 Git 报错为准，同时新增 `:Kaiju sync` / `:Kaiju sync status` 实时详情窗支持 `c` 手动取消（不写 `fetch_error` 退避）、`q`/`<Esc>` 转后台继续运行及 `r` 空闲重试；80 列状态栏优先保留取消与后台提示，`KaijuSync` 胶囊满 5s 显示已耗时（commit 1e429be）。验证：`./nvim/tests/run.sh` 14/14 通过（含流式进度、无超时、取消、真实报错、命令发现一致性与性能套件），`nvim/KAIJU.md` 行宽 `<= 200` 校验通过。尚需人工验收：`:InkstoneReload` 后对真实 Kaiju 仓库执行 `:Kaiju sync` / `:Kaiju sync status` 体验大变更拉取、进度刷新与手动取消。
  - **历史** [2027-01-01 15:03:26] 提出: kaiju sync总是回报git pull超时，是否时间限制过于严格？有时代码库有较大变化时拉取较慢是正常的，只要git命令自身没报错就行。建议增加kaiju sync的详情查看窗口，由用户自己决定是否要取消过慢的拉取动作。
  - **历史** [2027-01-01 15:03:26] 修复: 已取消 `git fetch --progress` 与 `git merge --ff-only` 的 30s 强制超时并合并重复 `git pull`，改以流式进度与真实 Git 报错为准，同时新增 `:Kaiju sync` / `:Kaiju sync status` 实时详情窗支持 `c` 手动取消（不写 `fetch_error` 退避）、`q`/`<Esc>` 转后台继续运行及 `r` 空闲重试；80 列状态栏优先保留取消与后台提示，`KaijuSync` 胶囊满 5s 显示已耗时（commit 1e429be）。验证：`./nvim/tests/run.sh` 14/14 通过（含流式进度、无超时、取消、真实报错、命令发现一致性与性能套件），`nvim/KAIJU.md` 行宽 `<= 200` 校验通过。尚需人工验收：`:InkstoneReload` 后对真实 Kaiju 仓库执行 `:Kaiju sync` / `:Kaiju sync status` 体验大变更拉取、进度刷新与手动取消。
- [x] `#194` [2027-01-01 14:04:33] (`done`, 更新于 2027-01-01 14:10:10, `ft=odin`): <leader>ax/aX清理ai建议时缺少二次确认
  - **处理说明**：已为 `<leader>ax` / `:AI clear` 与 `<leader>aX` / `:AI clear!` 接入 `ui.confirm` 高危二次确认（`danger = true`，默认取消；commit b7be863）：弹窗显示待清理的文件名、建议条数（`aX` 同时显示忽略指纹条数）；当前范围无待清理项时仅底部提示、不弹窗；编程入口 `ai.clear()` 保持无交互同步行为。同步更新 `DESIGN.md` 与 `README.md`（行宽 `<= 200`）。验证：`./nvim/tests/run.sh` 全量 14/14 通过（在 `verify_ai.lua` 与 `verify_ai_ext.lua` 覆盖取消保留、确认清理、保留忽略指纹及空状态跳过弹窗）。尚需人工验收：执行 `:InkstoneReload` 后实测 `<leader>ax` 与 `<leader>aX` 确认框文案与取消/确认行为。
  - **历史** [2027-01-01 14:04:33] 提出: <leader>ax/aX清理ai建议时缺少二次确认
  - **历史** [2027-01-01 14:04:33] 修复: 已为 `<leader>ax` / `:AI clear` 与 `<leader>aX` / `:AI clear!` 接入 `ui.confirm` 高危二次确认（`danger = true`，默认取消；commit b7be863）：弹窗显示待清理的文件名、建议条数（`aX` 同时显示忽略指纹条数）；当前范围无待清理项时仅底部提示、不弹窗；编程入口 `ai.clear()` 保持无交互同步行为。同步更新 `DESIGN.md` 与 `README.md`（行宽 `<= 200`）。验证：`./nvim/tests/run.sh` 全量 14/14 通过（在 `verify_ai.lua` 与 `verify_ai_ext.lua` 覆盖取消保留、确认清理、保留忽略指纹及空状态跳过弹窗）。尚需人工验收：执行 `:InkstoneReload` 后实测 `<leader>ax` 与 `<leader>aX` 确认框文案与取消/确认行为。
- [x] `#193` [2027-01-01 13:14:24] (`done`, 更新于 2027-01-01 14:08:49, `ft=inkstone_help`): 在feedback中提出note，并修复一轮之后，在bug/improvement中有时还会留下ai分析生成的重复条目，应该与处理完成待确认的条目进行合理的合并
  - **处理说明**：已实现笔记与 AI 洞察的双向自动对账与防重合并（commit 09ffead）：(1) 在 `sync_from_markdown()`、`mark_review()`、`set_note_status()`、`cycle_status()` 与 `merge_insights()` 统一调用 `reconcile_related_links()`，当笔记进入 `[?]`/`[x]` 时自动将仅覆盖已处理笔记（含 `evidence` 中 `笔记 #N` / `Note #N` 回退匹配）且无独立开放追问的重复 `open` 洞察归档为 `已合并至笔记 #N`；(2) 自诊提示 `payload` 新增 `handled_notes`（仅含 `review` 笔记，不重发已归档 `done` 笔记正文），`merge_insights()` 同时确定性跳过引用 `review`/`done` 笔记的新增候选。验证：`./nvim/tests/run.sh` 全量 14/14 通过（新增 8 项 `#193` 双向对账与保护边界回归，保留既有 `done` 笔记跳过契约）。尚需人工验收：执行 `:InkstoneReload` 后在真实 Feedback 流程中复核一轮修复后的条目自动合并效果。
  - **历史** [2027-01-01 13:14:24] 提出: 在feedback中提出note，并修复一轮之后，在bug/improvement中有时还会留下ai分析生成的重复条目，应该与处理完成待确认的条目进行合理的合并
  - **历史** [2027-01-01 13:14:24] 修复: 已实现笔记与 AI 洞察的双向自动对账与防重合并（commit 09ffead）：(1) 在 `sync_from_markdown()`、`mark_review()`、`set_note_status()`、`cycle_status()` 与 `merge_insights()` 统一调用 `reconcile_related_links()`，当笔记进入 `[?]`/`[x]` 时自动将仅覆盖已处理笔记（含 `evidence` 中 `笔记 #N` / `Note #N` 回退匹配）且无独立开放追问的重复 `open` 洞察归档为 `已合并至笔记 #N`；(2) 自诊提示 `payload` 新增 `handled_notes`（仅含 `review` 笔记，不重发已归档 `done` 笔记正文），`merge_insights()` 同时确定性跳过引用 `review`/`done` 笔记的新增候选。验证：`./nvim/tests/run.sh` 全量 14/14 通过（新增 8 项 `#193` 双向对账与保护边界回归，保留既有 `done` 笔记跳过契约）。尚需人工验收：执行 `:InkstoneReload` 后在真实 Feedback 流程中复核一轮修复后的条目自动合并效果。
- [x] `#191` [2027-01-01 12:43:00] (`done`, 更新于 2027-01-01 13:22:11, `ft=inkstone_help`): 对inkstone的整体色调搭配进行复盘分析，包括所有背景、字体、动画、线条，以及各个窗口、弹窗设计的统一性，结合美学和人体工学给出相关意见
  - **处理说明**：已在 DESIGN.md 第 6.1 节“视觉复盘与建议”分析配色、字体、线条、动效和窗口层次，建议优先改善选中行与深层浮窗的弱文字，保留当前主题供评估（commit 82308c8）。独立 Neovim 核对 363 个高亮组和 52 种显式底色，隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。低色、透明终端和实际字体观感待实机复核。
  - **历史** [2027-01-01 12:43:00] 提出: 对inkstone的整体色调搭配进行复盘分析，包括所有背景、字体、动画、线条，以及各个窗口、弹窗设计的统一性，结合美学和人体工学给出相关意见
  - **历史** [2027-01-01 12:43:00] 修复: 已在 DESIGN.md 第 6.1 节“视觉复盘与建议”分析配色、字体、线条、动效和窗口层次，建议优先改善选中行与深层浮窗的弱文字，保留当前主题供评估（commit 82308c8）。独立 Neovim 核对 363 个高亮组和 52 种显式底色，隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。低色、透明终端和实际字体观感待实机复核。
- [x] `#192` [2027-01-01 12:44:56] (`done`, 更新于 2027-01-01 13:22:02, `ft=inkstone_help`): org编辑插入模式下，c-a怎么变成粘贴了？
  - **处理说明**：Org Markdown 正文插入模式的 Ctrl-A 现回到当前行首（缩进前）。原来触发 Neovim 的 i_CTRL-A，重复上次输入。普通模式递增数字、笔记搜索归档确认和日期输入保持原行为（commit 45fd831）。中文正文、列表、表格及专用窗口回归通过，隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，实际编辑手感待验收。
  - **历史** [2027-01-01 12:44:56] 提出: org编辑插入模式下，c-a怎么变成粘贴了？
  - **历史** [2027-01-01 12:44:56] 修复: Org Markdown 正文插入模式的 Ctrl-A 现回到当前行首（缩进前）。原来触发 Neovim 的 i_CTRL-A，重复上次输入。普通模式递增数字、笔记搜索归档确认和日期输入保持原行为（commit 45fd831）。中文正文、列表、表格及专用窗口回归通过，隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，实际编辑手感待验收。
- [x] `#190` [2027-01-01 11:57:15] (`done`, 更新于 2027-01-01 12:39:58, `ft=inkstone_help`): ai切换中dsh的冷启动时间怎么没了？
  - **处理说明**：已消除本机 Linux 首次建会话时 Node 诊断报告采集网络信息造成的额外等待，保留文件锁和模型目录验证（commit 179bc34）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。此前：dsh 冷启动计时已覆盖进程启动、初始化和首次建会话，超时提示区分账号与 API Key（commit c0abef8）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。此前：dsh 首次建会话耗时不足 1 秒且无告警时也会在行尾显示冷启动时间。仅有首轮结果时标明“延时为冷启动”（commit b8bf9b7）。模拟 ACP 已复现并验证两种情况，模型列表回退提示正常。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，实网显示待验收。
  - **追问** [x] #F1 [2027-01-01 12:04:23] dsh模型列表总是超时是什么原因？我在dsh-tui里直接体验/model切换模型并没有感觉到明显阻塞；如果是接口的问题，官方是否有解释？
    - **处理** [2027-01-01 12:09:09]：每次打开切换菜单都新建进程，首次请求模型目录会等待。dsh-tui 可预加载并复用缓存，首次失败也能用内置目录。官方文档说明了回退机制，未查到对应故障公告。隔离模拟目录无响应时 initialize 用时 20.847 秒，首次建会话仅 25 毫秒。实网 API Key 单次 HTTP 200，193 毫秒，未复现持续超时。已验证双来源提示和计时，实际账号线路待验收（commit c0abef8）。
  - **追问** [x] #F2 [2027-01-01 12:31:42] 既然api key调用http响应这么快，为何透过dsh就要花这么长时间？
    - **处理** [2027-01-01 12:37:02]：同一 API Key 实测，直连 /models 158 ms，dsh 内部 166 ms，均返回 200。随后 Linux 文件锁模块调用 process.report.getReport() 识别 libc，首次建会话耗时 15.9 秒。仅对 dsh ACP 子进程追加 --report-exclude-network 后，首次建会话降至 31 ms。隔离 Neovim 实测冷启动 1.0 秒、热会话约 9 ms，账号线路另待体验。（commit 179bc34）
- [x] `#188` [2027-01-01 11:05:37] (`done`, 更新于 2027-01-01 12:38:43, `ft=inkstone_help`): feedback的问题详情显示中，历史追问和处理说明的字体颜色要略微不同，提升可阅读性
  - **处理说明**：详情与参考浮窗改用深青底和柔和青色边框，问答按近似亮度的暗青、靛蓝分段，保留主面板整条选中（commit 7b90534）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。此前：主面板改为整条选中，问答交替底色仅在详情和参考浮窗显示（commit 58f4ff4）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。此前：历史记录统一正文颜色，每轮问答共用整行底色，相邻轮次交替显示（commit 0b14f0e）。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过。此前：历史追问用淡紫，处理说明用青绿。反馈面板、详情和多行续文同步，配色及详情高亮回归通过，终端实际对比度待验收。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit fcce034）。
  - **追问** [x] #F1 [2027-01-01 11:38:45] 看起来太花了，调整为整段用略微不同背景颜色，一段包括一问一答
    - **处理** [2027-01-01 11:44:02]：已按一问一答分段，面板、详情和参考浮窗采用相同规则。多轮、未回复追问和多行续文回归通过，实际底色对比度待验收（commit 0b14f0e）。
  - **追问** [x] #F2 [2027-01-01 11:49:38] 在feedback面板中看不到整体详情，此时不用对问答标记不同背景色，反而破坏了条目的选择效果；另外K详情浮窗相当于二级弹窗，但是整体颜色没有与feedback面板做明显区分
    - **处理** [2027-01-01 11:58:14]：主面板已取消问答底色，选中高亮连续覆盖追问与回复（commit 58f4ff4）。K 浮窗层次见 #139（commit 5ba510e）。多轮选中和独立配色回归通过，实际终端观感待验收。
  - **追问** [x] #F3 [2027-01-01 12:28:51] 详情中选择的背景色太亮了，考虑其它彩色背景，否则不易阅读；inkstone中所有的颜色搭配要从美学、人体工学角度多考虑，不要随意任选
    - **处理** [2027-01-01 12:37:02]：TrueColor 下详情及分段底色均不亮于主面板，正文最低对比度约 10.8:1，辅助标签约 4.8:1。已验证多轮问答、续行、主面板选中与 256 色分段，实际终端观感待验收。（commit 7b90534）
- [x] `#189` [2027-01-01 11:41:07] (`done`, 更新于 2027-01-01 11:50:02, `ft=inkstone_help`): ai切换时，增加不交接工作的选项
  - **处理说明**：新增「不交接工作」，直接切换 ACP 和 Dev，跳过总结、预览和草稿填入。默认仍为本地整理，取消菜单保留原服务（commit cfcd6a6）。模拟 ACP、PTY 验证通过，隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，待体验切换菜单。
  - **历史** [2027-01-01 11:41:07] 提出: ai切换时，增加不交接工作的选项
  - **历史** [2027-01-01 11:41:07] 修复: 新增「不交接工作」，直接切换 ACP 和 Dev，跳过总结、预览和草稿填入。默认仍为本地整理，取消菜单保留原服务（commit cfcd6a6）。模拟 ACP、PTY 验证通过，隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，待体验切换菜单。
- [x] `#181` [2027-01-01 00:36:48] (`done`, 更新于 2027-01-01 11:40:43, `ft=inkstone_help`): ai切换面板中，dsh的延时是最高的，这完全不合理，我目前的上网地点与其非常接近；并且向其切换时经常提示：“ACP正忙，请稍后重试”
  - **处理说明**：内置 dsh ACP 的账号和 API Key 模型目录请求各改为 20 秒。已用本机 dsh 验证两项配置，模拟完整检测和切换通过，实际网络等待待体验。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 9f0723f）。此前：dsh 已恢复完整建会话检测，保留冷热耗时与后台让位。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，原 PATH 的 verify_fuzz 报 E31，修改前也可复现（commit 749f160）。此前：结论：已修复 dsh 冷启动延时误当稳态延时与后台任务占用导致的“ACP 正忙”，并将 dsh 额度列明确为无适配器（commit 6ec95d9、010eeb9）。根因：原菜单只测冷启动首次 `session/new`，dsh 的 `deepseek-account` 拉取 `/models` 偶发超时；后台自动 L1 分析占用 ACP 且切换时未让位。调整：`acp.lua` 对支持 `sessionCapabilities.close` 的后端补测热 `session/new` 作为稳态延时并附带冷启动/模型列表回退诊断；区分前台请求与 `background = true` 后台任务，手动 `:AI switch` 主动取消后台任务且切换期间抑制新自动 L1，仅初始化或前台任务拒绝并给出 `:AI cancel` 提示；`ai.lua` 无配额适配器显示 `额度 无适配`。验证：全量 `./nvim/tests/run.sh` 14 项全通过，待实网打开 `:AI switch` 验收 dsh 延时/诊断及后台分析期间切换体验。
  - **追问** [x] #F1 [2027-01-01 01:06:14] dsh的额度查询为何这么耗时且易出错？
    - **处理** [2027-01-01 01:21:00]：dsh 在 Inkstone 中没有独立配额查询适配器，面板额度列显示 `额度 无适配`，不会发起额度查询；耗时与报错来自 dsh ACP 冷启动建会话时 `deepseek-account` 同步拉取 `/models` 模型目录，失败/超时后回退内置目录并把诊断显示为 `冷启动 ... (模型列表超时已回退)`，热会话 `session/new` 仅约几十毫秒。已将无适配器文案从 `额度 --` 明确为 `额度 无适配`（commit 010eeb9）。验证：全量 `./nvim/tests/run.sh` 14 项全通过，待实网打开 `:AI switch` 查看 dsh 行冷启动诊断与额度列。
  - **追问** [x] #F2 [2027-01-01 01:24:33] 拉取/models可以作为切换完成后的异步动作，不用放在检测/切换时就完成
    - **处理** [2027-01-01 01:43:13]：dsh 探测和切换只等 initialize，菜单标记“已握手”。切换成功后后台建会话加载模型，登录状态也延后验证。模拟慢响应与前后台抢占回归通过（commit f656456）。
  - **追问** [x] #F3 [2027-01-01 01:56:17] 经过体验，dsh还是完成完整的检测更好；尝试分析为何模型目录拉取耗时的原因，是否可考虑在状态目录进行缓存（有效期24h）
    - **处理** [2027-01-01 02:12:17]：本机 dsh 首次建会话等待远端 /models，单次默认 5 秒，凭据隔离的进程内缓存默认 10 分钟刷新。ACP 无目录注入接口，状态目录另存 24h 无法缩短建会话，故保留现有模型选择器缓存，不用旧目录判断可用性。模拟冷启动、热延时与前后台抢占通过，实网耗时待验收。（commit 749f160）
  - **追问** [x] #F4 [2027-01-01 11:10:26] 5秒钟有点短，改成20秒钟
    - **处理** [2027-01-01 11:20:56]：通过随仓库提供的 --patch 覆盖两条请求，不改个人配置。考虑两次串行等待，dsh 建会话和探测、dsh/auto 切换默认 45 秒，仍尊重更短的显式期限。（commit 9f0723f）
- [x] `#187` [2027-01-01 01:34:30] (`done`, 更新于 2027-01-01 11:36:10, `ft=inkstone_help`): dsh的dev会话启动用时特别久，需要分析原因所在（考虑调整启动命令为dsh-tui）；我已經在终端尝试了dsh-tui，启动速度非常快
  - **处理说明**：Dev 只识别 dsh-tui，不回退 profile。已验证启动器缺失、自动选择、直接启动和续聊。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit dca04fe）。此前：Dev 仅使用 dsh-tui，已取消 profile 回退。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，原 PATH 的 verify_fuzz 报 E31，修改前也可复现（commit 3efeb7a）。此前：Dev 优先启动 dsh-tui，缺失时回退原 profile。原命令绕过了本机启动器的内置宿主入口和续聊参数处理。模拟启动、回退与 UUID 续聊通过，实际首屏耗时待验收（commit b3a461e）。
  - **追问** [x] #F1 [2027-01-01 01:48:02] 不需要回退，原profile就是dsh-tui提供的
    - **处理** [2027-01-01 02:12:17]：缺少启动器时固定服务报告不可用，自动模式跳过。ACP 仍用 dsh --profile acp。模拟缺失、直接启动和 UUID 续聊通过，真实首屏速度待体验。（commit 3efeb7a）
  - **追问** [x] #F2 [2027-01-01 11:12:58] 我的意思是只需考虑dsh-tui一个命令就好，无需将dsh --profile dsh-tui作为后备手段
    - **处理** [2027-01-01 11:20:56]：已核对启动和续聊两条路径，移除对裸 dsh 的 Dev 特判。仅安装 dsh 时固定 Dev 不可用，自动模式跳过，ACP 独立使用 dsh。（commit dca04fe）
- [x] `#180` [2026-12-31 22:36:18] (`done`, 更新于 2027-01-01 11:35:19, `ft=inkstone_help`): 切换ai后的敏感内容确认弹窗里面的文字是乱的
  - **处理说明**：选择原服务总结后直接发送本地整理的摘录，取消脱敏步骤，保留目标草稿预览。模拟发送、取消、失败回退与不自动提交通过。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过（commit 9fa67e1）。此前：原服务可选总结，默认本地分段整理。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，原 PATH 的 verify_fuzz 报 E31，修改前也可复现（commit ea54705）。此前：已清洗 Dev 交接摘录中的 ANSI/框线字符并以 Normal 模式打开审阅弹窗（commit 8bf45d2）；后续按追问锁定为 Normal/Visual 审阅模式、放大弹窗并支持 `<C-f>/<C-b>` 翻页（commit e421891）；同时修复追问回复被父级说明覆盖导致丢失的问题（commit f88fc53）。
  - **追问** [x] #F1 [2027-01-01 00:29:13] 没有限定在normal/visual模式，弹窗过小，且标题栏提示的c-f/c-b完全不起作用
    - **处理** [2027-01-01 00:34:00]：已在 `ui.lua` 新增 `allow_insert = false` 审阅模式并挂载 `attach_panel_scroll`，`agent_term.lua` 按屏幕比例放大交接弹窗至约 80%x75%，`statusline.lua` 补齐 Visual 模式提示（commit e421891）；新增回归覆盖插入键拦截、`<C-f>/<C-b>` 翻页、`dd`/`Vjd`/`u`、Visual `<Esc>` 及 `q` 取消，全量 `./nvim/tests/run.sh` 14 项全通过。
  - **追问** [x] #F2 [2027-01-01 00:40:01] 为何我的追问没有处理回复？
    - **处理** [2027-01-01 01:02:40]：原因在于此前写回 `#F1` 时误用了 `**处理说明**` 而非规范的 `**处理**`，`telemetry.lua` 的 `parse_note_followup_line()` 未识别后落入父级说明分支，覆盖了 `#180` 原说明并丢弃了 `#F1` 回复。已修复 `telemetry.lua` 按缩进深度同时解析 `**处理**` / `处理` 及更深缩进的 `**处理说明**` / `处理说明`，并在新条目/新章节重置 `last_followup` 防止跨条串写，同步补充 `playbooks/feedback.md` 规范与 `verify_feedback.lua` 回归，并已恢复 `#F1` 回复（commit f88fc53）。全量 `./nvim/tests/run.sh` 14 项全通过，待在 `:InkstoneFeedback` 中验收。
  - **追问** [x] #F3 [2027-01-01 02:04:24] 切换前的ai可用时，可要求ai来总结梳理交接内容，从而提高交接质量；否则本地对文字排版进行优化，避免内容杂乱不易阅读
    - **处理** [2027-01-01 02:12:17]：原服务空闲且与 Dev 匹配时，先审阅脱敏再发送给原服务，切换后复核摘要才填草稿。总结失败保留删改后的摘录。模拟 ACP 及 PTY 验证取消、迟到回调、失败回退和不自动提交，摘要质量待体验。（commit ea54705）
  - **追问** [x] #F4 [2027-01-01 11:14:39] 不用脱敏，都是我自己的数据和帐号
    - **处理** [2027-01-01 11:20:56]：无需脱敏或额外确认。选择总结即发给原服务，切换后仅预览草稿，回车填入但不自动提交。（commit 9fa67e1）
- [x] `#186` [2027-01-01 01:30:47] (`done`, 更新于 2027-01-01 11:08:06, `ft=inkstone_help`): 增加<leader>aX用于清理所有ai建议；另外命令面板和命令缓冲区均未对AI!子命令进行正确补全提示
  - **处理说明**：清全部建议改用 :AI clear!，保留 <leader>aX。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，原 PATH 的 verify_fuzz 报 E31，修改前也可复现（commit bbe5ae1）。此前：<leader>aX 复用 :AI! clear，清空所有建议与忽略指纹。命令面板、Tab、状态栏和速查表已同步，快捷键与补全回归通过（commit 7a2b77f）。
  - **追问** [x] #F1 [2027-01-01 01:48:59] 取消AI! clear命令，改为AI clear!
    - **处理** [2027-01-01 02:12:17]：已统一命令面板、Tab、状态栏与速查表。清全部建议和忽略指纹、普通 clear 与补全回归通过，待验收。（commit bbe5ae1）
- [x] `#182` [2027-01-01 00:46:23] (`done`, 更新于 2027-01-01 11:03:32, `ft=inkstone_help`): ai切换面板中agy额度查询经常超时，合理延长时间，并且自动重试；并且探测延时和查询额度期间分别给出动画提示，进行列对齐，提升面板查看体验
  - **处理说明**：探测和查询中的文字与动画已调暗，完成后恢复正常颜色。隔离 PATH 运行 `./nvim/tests/run.sh` 14 项通过，原 PATH 的 verify_fuzz 报 E31，修改前也可复现（commit 4d1474c）。此前：结论：已延长 agy 配额查询超时并自动重试一次，切换面板为探测延时与额度查询分别提供行内动画和固定列对齐（commit 569b6aa）。调整：`ai_quota.lua` 单次超时默认 12 秒（`vim.g.inkstone_ai_quota_timeout_ms`，范围 100..60000），agy 与自定义用量命令超时或失败自动重试一次，取消时同时回收进程与重试计时器；切换总期限仍为 30 秒并按两次尝试分配预算；`ai.lua` 服务菜单延时列/额度列分别显示独立 120ms 动画（非 TrueColor Windows 回退 ASCII），关闭即停表，并按固定列宽对齐服务名、状态、延时、额度与诊断。验证：`./nvim/tests/run.sh` 14 项全通过，含超时重试、配置项、双动画与列对齐回归；待实网查看面板动画并验收超时重试体验。
  - **追问** [x] #F1 [2027-01-01 01:27:27] 内容标题没有给予高亮；另外codex出现过一次额度为0,但仍然标记为可用
    - **处理** [2027-01-01 01:43:13]：服务标题和名称已高亮，剩余额度为 0% 时显示“已耗尽”。模拟 Codex 零额度与刷新后高亮回归通过（commit 1e6041e）。
  - **追问** [x] #F2 [2027-01-01 01:59:06] 查询动画中的文字应该用暗色，以示区分
    - **处理** [2027-01-01 02:12:17]：模拟刷新验证暗色范围、恢复、列对齐、标题高亮和 agy 超时重试通过，终端实际对比度待体验。（commit 4d1474c）
- [x] `#185` [2027-01-01 01:25:08] (`done`, 更新于 2027-01-01 01:49:51, `ft=inkstone_help`): dsh的dev会话只显示一个屏幕的内容，不能滚动查看历史
  - **处理说明**：全屏 dsh 自管历史。终端模式用 PgUp/PgDn，普通模式只有一屏时也可用 Ctrl+U/Ctrl+D 翻页。模拟 PTY 验证双向转发，真实长对话待验收（commit 21e2b10）。
  - **历史** [2027-01-01 01:25:08] 提出: dsh的dev会话只显示一个屏幕的内容，不能滚动查看历史
  - **历史** [2027-01-01 01:25:08] 修复: 全屏 dsh 自管历史。终端模式用 PgUp/PgDn，普通模式只有一屏时也可用 Ctrl+U/Ctrl+D 翻页。模拟 PTY 验证双向转发，真实长对话待验收（commit 21e2b10）。
- [x] `#179` [2026-12-31 22:34:37] (`done`, 更新于 2027-01-01 01:27:45, `ft=inkstone_help`): 切换ai服务至dsh，重启vim后上次的ai会话内容丢失
  - **处理说明**：结论：已持久化并按工程恢复 dsh Dev 会话、保护聊天落盘，并为恢复与启动过程补充状态提示（commit 80db123、9772b4c）。调整：`agent_term.lua` 按工程分别持久化 `agy`/`dsh` 会话 ID，从 `$DSH_HOME/sessions/<projectKey>` 识别新建 TUI 会话（排除 ACP 会话）并在重启时自动 `--resume`，失败清记录回退；`ai_chat.lua` 将 `session_writers` 移入全局热重载状态表并兜底重建；新增 `starting`/`is_starting()` 在首次 PTY 输出前驱动状态栏 `Dev` 启动动画，自动恢复 dsh 时提示历史折叠并常驻 `<C-e> dsh展开历史` 提示。验证：全量 `./nvim/tests/run.sh` 14 项全通过（含 dsh 自动恢复提示、状态栏提示与启动状态断言），待重启 Neovim 与实网 dsh 验收。
  - **追问** [x] #F1 [2027-01-01 01:11:23] 重启nvim后再打开dev会话耗时很久才出现界面，且历史记录不完整，只有最近两条的样子
    - **处理** [2027-01-01 01:21:00]：已确认保存的 dsh 会话日志完整（`797e701e...` 含 552 条事件、10 条用户消息、36 条助手消息），“只有最近两条”是因为 dsh-tui 默认只渲染最近 120 行并在顶部折叠提示，按 `Ctrl+E` 可展开全部历史，并非 Inkstone 丢失；启动慢来自 dsh-tui 自身 profile/Node 启动、历史回放与模型目录查询，Inkstone 仅异步拉起终端。调整：启动期间状态栏显示 `Dev` 动画，自动恢复时提示 `Ctrl+E` 并在 Dev 状态栏常驻 `<C-e> dsh展开历史`（commit 9772b4c）。验证：全量 `./nvim/tests/run.sh` 14 项全通过；实网恢复后按 `Ctrl+E` 可展开完整历史，待重启 Neovim 验收。
- [x] `#183` [2027-01-01 01:10:01] (`done`, 更新于 2027-01-01 01:10:25, `ft=inkstone_help`): 使用dsh时打开dev会话
- [x] `#177` [2026-12-31 22:13:20] (`done`, 更新于 2027-01-01 00:26:34, `ft=inkstone_help`): 状态栏ai状态调整为：AI(后端名称:模型名称:额度剩余百分比:额度恢复倒计时)
  - **处理说明**：已将状态栏 AI 徽标统一调整为 `AI(后端:模型:剩余%:倒计时)`（缺失字段省略、无嵌套括号）（commit b81cf11）：`ai_quota.active_quota_info()` 对任意剩余百分比均返回限制性窗口的 `reset_at`（并列 `0%` 取最晚恢复、`>0%` 取最早重置），`short_model_label()` 解析 DSh 的 JSON 元组，切换完成即从 `session/new` 捕获模型，倒计时定时器按 `30s`/`1s` 自适应刷新。全量 `./nvim/tests/run.sh` 14 项全通过，待实网验收。
  - **历史** [2026-12-31 22:13:20] 提出: 状态栏ai状态调整为：AI(后端名称:模型名称:额度剩余百分比:额度恢复倒计时)
  - **历史** [2026-12-31 22:13:20] 修复: 已将状态栏 AI 徽标统一调整为 `AI(后端:模型:剩余%:倒计时)`（缺失字段省略、无嵌套括号）（commit b81cf11）：`ai_quota.active_quota_info()` 对任意剩余百分比均返回限制性窗口的 `reset_at`（并列 `0%` 取最晚恢复、`>0%` 取最早重置），`short_model_label()` 解析 DSh 的 JSON 元组，切换完成即从 `session/new` 捕获模型，倒计时定时器按 `30s`/`1s` 自适应刷新。全量 `./nvim/tests/run.sh` 14 项全通过，待实网验收。
- [x] `#178` [2026-12-31 22:34:12] (`done`, 更新于 2027-01-01 00:26:28, `ft=inkstone_help`): 切换ai服务时未判断是否还有额度；ai服务列表也补充显示剩余额度
  - **处理说明**：已为切换与服务菜单补齐剩余额度检查和展示（commit 999ee8a）：`:AI switch` 菜单并行查询可用配额适配器并自动放宽浮窗宽度对齐显示（无适配器如 `dsh` 显示 `额度 --`），关闭菜单立即回收进程；切换时并行校验额度（上限 5s，查询异常不误拦健康 ACP），剩余 `0%` 时 `auto` 模式顺延下一服务、手动指定则拒绝切换并保留原连接与恢复倒计时，成功时直接复用预查配额缓存。全量 `./nvim/tests/run.sh` 14 项全通过，待实网验收。
  - **历史** [2026-12-31 22:34:12] 提出: 切换ai服务时未判断是否还有额度；ai服务列表也补充显示剩余额度
  - **历史** [2026-12-31 22:34:12] 修复: 已为切换与服务菜单补齐剩余额度检查和展示（commit 999ee8a）：`:AI switch` 菜单并行查询可用配额适配器并自动放宽浮窗宽度对齐显示（无适配器如 `dsh` 显示 `额度 --`），关闭菜单立即回收进程；切换时并行校验额度（上限 5s，查询异常不误拦健康 ACP），剩余 `0%` 时 `auto` 模式顺延下一服务、手动指定则拒绝切换并保留原连接与恢复倒计时，成功时直接复用预查配额缓存。全量 `./nvim/tests/run.sh` 14 项全通过，待实网验收。
- [x] `#175` [2026-12-31 11:23:04] (`done`, 更新于 2026-12-31 11:59:13, `ft=inkstone_help`): 在dev会话中打开c-o展开分析详情时，分析输出期间输入栏没有固定在最底部
  - **处理说明**：代码调整：在 `nvim/lua/inkstone/plugins/agent_term.lua` 新增 `InkstoneAgentTermClamp` `on_win` 装饰器回调（绘制前零 `SIGWINCH`、零 hit-enter 将 `t`-mode `topline` 钉在 `effective_bottom`），补齐 `clamp_term_bottom()` 的 `lnum` 钳制与 `on_lines`/`TermLeave` 对齐，并修复 `<C-\><C-n>` 切至 `nt` 模式时未触发 `TermLeave` 导致 `in_term_mode` 过期与 `moved_up()` 在 `anchor_lnum == nil` 时漏判的问题。原因：`<C-o>` 详情流式重绘产生尾部空行时，Neovim `terminal.c` 会在重绘期把 `w_topline` 重置回底部空行之后。验证：在 `nvim/tests/verify_agent_term.lua` 新增真实 PTY 回归（`T1_tall`..`T6_normal_gg` 全部通过，覆盖缩高重绘、流式增长、打字输入及 `nt` 模式 `gg` 回看）；`./nvim/tests/run.sh` 8 套 Lua 回归全部通过，已原位更新 `nvim/DESIGN.md`。人工体验：执行 `:InkstoneReload` 后在 `:InkstoneDev` 按 `<C-o>` 展开分析详情实测流式输出期间输入栏是否始终贴底。
  - **历史** [2026-12-31 11:23:04] 提出: 在dev会话中打开c-o展开分析详情时，分析输出期间输入栏没有固定在最底部
  - **历史** [2026-12-31 11:23:04] 修复: 代码调整：在 `nvim/lua/inkstone/plugins/agent_term.lua` 新增 `InkstoneAgentTermClamp` `on_win` 装饰器回调（绘制前零 `SIGWINCH`、零 hit-enter 将 `t`-mode `topline` 钉在 `effective_bottom`），补齐 `clamp_term_bottom()` 的 `lnum` 钳制与 `on_lines`/`TermLeave` 对齐，并修复 `<C-\><C-n>` 切至 `nt` 模式时未触发 `TermLeave` 导致 `in_term_mode` 过期与 `moved_up()` 在 `anchor_lnum == nil` 时漏判的问题。原因：`<C-o>` 详情流式重绘产生尾部空行时，Neovim `terminal.c` 会在重绘期把 `w_topline` 重置回底部空行之后。验证：在 `nvim/tests/verify_agent_term.lua` 新增真实 PTY 回归（`T1_tall`..`T6_normal_gg` 全部通过，覆盖缩高重绘、流式增长、打字输入及 `nt` 模式 `gg` 回看）；`./nvim/tests/run.sh` 8 套 Lua 回归全部通过，已原位更新 `nvim/DESIGN.md`。人工体验：执行 `:InkstoneReload` 后在 `:InkstoneDev` 按 `<C-o>` 展开分析详情实测流式输出期间输入栏是否始终贴底。
- [x] `#176` [2026-12-31 11:39:04] (`done`, 更新于 2026-12-31 11:59:02, `ft=inkstone_help`): 检查是否充分利用了neovim 0.13版本的内置特性，避免重复早轮子，后续更新neovim版本也同样遵循这个准则
  - **处理说明**：调整结论（`commit 2282b40`）：移除 `lsp.lua` 冗余且丢失 `"command"` 的 `build_capabilities()`；将 70 处废弃 `buffer =` 键与 11 处 `vim.fn.mkdir` 迁移为 Neovim 0.13 原生 `buf =` 与 `vim.fs.mkdir`；在 `verify_nvim.lua` 新增 `vim.uri.from_fname` 修复与 Neovim 0.13 废弃 API 静态守卫；将「优先内置能力 + 升级版本核对 `news.txt`/`deprecated.txt`」准则写入 `AGENTS.md`、`inkstone-dev/SKILL.md` 与 `DESIGN.md`。保留项说明：`explorer`/`picker`/`statusline`/`completion`/`session` 均为内置能力不覆盖的增强；`vim.lsp.config`、`vim.hl.hl_op`、`vim.text.diff`、`vim.uri`、`nvim_win_resize`、Treesitter、`vim.ui.select` 及 `Q`/`al`/`il` 均已原生可用。验证：`./nvim/tests/run.sh` 8 套 Lua 回归全通过（含静态守卫）。人工体验：执行 `:InkstoneReload` 验证日常编辑、补全与 LSP 功能正常。
  - **历史** [2026-12-31 11:39:04] 提出: 检查是否充分利用了neovim 0.13版本的内置特性，避免重复早轮子，后续更新neovim版本也同样遵循这个准则
  - **历史** [2026-12-31 11:39:04] 修复: 调整结论（`commit 2282b40`）：移除 `lsp.lua` 冗余且丢失 `"command"` 的 `build_capabilities()`；将 70 处废弃 `buffer =` 键与 11 处 `vim.fn.mkdir` 迁移为 Neovim 0.13 原生 `buf =` 与 `vim.fs.mkdir`；在 `verify_nvim.lua` 新增 `vim.uri.from_fname` 修复与 Neovim 0.13 废弃 API 静态守卫；将「优先内置能力 + 升级版本核对 `news.txt`/`deprecated.txt`」准则写入 `AGENTS.md`、`inkstone-dev/SKILL.md` 与 `DESIGN.md`。保留项说明：`explorer`/`picker`/`statusline`/`completion`/`session` 均为内置能力不覆盖的增强；`vim.lsp.config`、`vim.hl.hl_op`、`vim.text.diff`、`vim.uri`、`nvim_win_resize`、Treesitter、`vim.ui.select` 及 `Q`/`al`/`il` 均已原生可用。验证：`./nvim/tests/run.sh` 8 套 Lua 回归全通过（含静态守卫）。人工体验：执行 `:InkstoneReload` 验证日常编辑、补全与 LSP 功能正常。
- [x] `#174` [2026-12-31 11:11:09] (`done`, 更新于 2026-12-31 11:27:31, `ft=inkstone_help`): c-d触发feedback后台分析后，dev会话尚未有任何结果，状态栏就给出了dev回复通知
  - **处理说明**：定位到 3 处竞态根因：(1) 热会话 `agy` 下 `send_text()`/`flush_pending_sends()` 在补发 `\r`（250ms 后）及进入 `OSC 7501;state=working` 前就启动了 1200ms 非 OSC `schedule_activity_idle`，回显提示词改变了 `buf_content_sig`，导致一旦 `working` 延迟超过 ~950ms 即误报 `! Dev新回复`；(2) 冷启动 `agy -c -i <prompt>` 同样提前启动 1200ms 计时器且预置 `has_user_turn = true`，启动横幅停顿或启动期 `idle` 会误触发未读通知；(3) `send_text()` 未清理旧 `unread_reply`，且非 OSC TUI 补发 `\r` 前未刷新 `hidden_sig` 基线。已在 `nvim/lua/inkstone/plugins/agent_term.lua` 新增 `osc_expected`/`awaiting_osc_turn`/`turn_start_timer` 与统一 `begin_dispatched_turn()`：派发时先清旧未读并保持 `Dev` 动画，等待 `OSC 7501;state=working` 期间不启动非 OSC 空闲通知计时器并忽略启动期 `idle`，兜底超时（`vim.g.inkstone_dev_turn_start_timeout_ms`，默认 `15000ms`）仅停动画不误报未读；非 OSC TUI 在补发 `\r` 时刷新 `hidden_sig` 并于此时启动空闲检测。已同步更新 `nvim/DESIGN.md`（原位核对），并在 `nvim/tests/verify_agent_term.lua` 补充 `#174` 回归测试（热 `agy` 延迟 `working`、冷启动横幅/启动期 `idle`/兜底超时、非 OSC raw TUI 回显与真实回复）。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（`AGENT TERM E2E SUMMARY: 0 failure(s)`）。尚需人工体验：执行 `:InkstoneReload` 后在 `:InkstoneFeedback` 按 `<C-d>` 触发后台分析，确认产生真实结果前状态栏仅显示 `Dev` 动画而不误报 `! Dev新回复`。
  - **历史** [2026-12-31 11:11:09] 提出: c-d触发feedback后台分析后，dev会话尚未有任何结果，状态栏就给出了dev回复通知
  - **历史** [2026-12-31 11:11:09] 修复: 定位到 3 处竞态根因：(1) 热会话 `agy` 下 `send_text()`/`flush_pending_sends()` 在补发 `\r`（250ms 后）及进入 `OSC 7501;state=working` 前就启动了 1200ms 非 OSC `schedule_activity_idle`，回显提示词改变了 `buf_content_sig`，导致一旦 `working` 延迟超过 ~950ms 即误报 `! Dev新回复`；(2) 冷启动 `agy -c -i <prompt>` 同样提前启动 1200ms 计时器且预置 `has_user_turn = true`，启动横幅停顿或启动期 `idle` 会误触发未读通知；(3) `send_text()` 未清理旧 `unread_reply`，且非 OSC TUI 补发 `\r` 前未刷新 `hidden_sig` 基线。已在 `nvim/lua/inkstone/plugins/agent_term.lua` 新增 `osc_expected`/`awaiting_osc_turn`/`turn_start_timer` 与统一 `begin_dispatched_turn()`：派发时先清旧未读并保持 `Dev` 动画，等待 `OSC 7501;state=working` 期间不启动非 OSC 空闲通知计时器并忽略启动期 `idle`，兜底超时（`vim.g.inkstone_dev_turn_start_timeout_ms`，默认 `15000ms`）仅停动画不误报未读；非 OSC TUI 在补发 `\r` 时刷新 `hidden_sig` 并于此时启动空闲检测。已同步更新 `nvim/DESIGN.md`（原位核对），并在 `nvim/tests/verify_agent_term.lua` 补充 `#174` 回归测试（热 `agy` 延迟 `working`、冷启动横幅/启动期 `idle`/兜底超时、非 OSC raw TUI 回显与真实回复）。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（`AGENT TERM E2E SUMMARY: 0 failure(s)`）。尚需人工体验：执行 `:InkstoneReload` 后在 `:InkstoneFeedback` 按 `<C-d>` 触发后台分析，确认产生真实结果前状态栏仅显示 `Dev` 动画而不误报 `! Dev新回复`。
- [x] `#172` [2026-12-31 00:54:40] (`done`, 更新于 2026-12-31 11:08:56, `ft=go`): 执行kaiju rebuild时，在状态栏增加动画提示
  - **处理说明**：已为 `:Kaiju rebuild` 接入状态栏实时动画与全周期状态追踪：(1) `nvim/colors/inkstone.lua` 新增 `InkstoneKaijuRebuildBusy` 高亮（暖橙 `#ff9e64` on `#343b50`，含 256/16 色回退）；(2) `nvim/lua/inkstone/plugins/statusline.lua` 将 `kaiju.is_rebuilding()` / `kaiju.rebuild_stage()` 接入 `query_ai_activity()`、`activity_has_spinner()` 与 `ai_activity_pills()`，在常规与上下文状态栏中均显示错相动画胶囊（`KaijuRebuild` / `KaijuRebuild:restart` / `KaijuRebuild:recover`）；(3) `nvim/lua/inkstone/plugins/kaiju.lua` 在 `ui.confirm` 确认后立即激活重编译动画并防重入，收到 `jobId` 后以 `95s` 单次超时轮询 `return actions.status("<jobId>")`（配合 Kaiju CLI 的 `resumePluginStatus` 跨重启接续），在 `succeeded`/`failed`/不可重试错误/超时及 `teardown()` 时自动停表、刷新 `Kaiju:<state>` 并脱敏通知结果；(4) 同步更新 `nvim/DESIGN.md`、`nvim/KAIJU.md` 与 `nvim/tests/verify_kaiju.lua`。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归测试通过（覆盖高亮、取消不启动、常规/上下文状态栏胶囊、阶段切换、重复触发拦截、瞬时超时重试、失败/脱敏与 `teardown()` 清理，Go 测试因无 `nvim/kaiju/go.work` 跳过）。尚需人工体验：`:InkstoneReload` 后在真实 Kaiju 编辑器中执行 `:Kaiju rebuild`，确认编译与重启期间状态栏动画胶囊观感及完成/失败收尾提示。
  - **追问** [x] #F1 [2026-12-31 01:20:04] 尝试执行rebuild失败，底部提示是由于inkstone工作区占用焦点导致的
    - **处理** [2026-12-31 01:27:30]：已修复嵌入式 Inkstone 工作区下 `:Kaiju rebuild` 被 `ed.IsInputFocused()` 拦截的两处环节（日常编辑期间仍保持 `IsFocusedOnInput() == true`，不影响 `<Space>` 等 Vim 按键）：(1) `nvim/kaiju/plugin.go` 新增 `closingDepth`/`yieldInputUntil` 原子字段、请求型 RPC `inkstone_yield_input`（`5s` TTL 兜底）及 `Workspace.PrepareForClose()`，并在 `attach()` 与 `syncMCP()` 中保留 `kaiju_host.channel`；(2) `nvim/lua/inkstone/plugins/kaiju.lua` 仅在嵌入模式执行 `:Kaiju rebuild` 的 `actions.can_run` 预检期间调用 `vim.rpcrequest(ch, "inkstone_yield_input", true)` 短时让渡焦点，回调与 `on_abort` 立即释放，同时更新旧版未同步插件时的兜底提示文案；(3) 同步更新 `nvim/DESIGN.md`、`nvim/KAIJU.md`（行宽 <= 200）、`nvim/kaiju/plugin_test.go` 与 `nvim/tests/verify_kaiju.lua`（顺带修复 `mock_dispatch` 未透传子进程句柄的问题）。验证结果：临时 `go.work` 下 `go -C nvim/kaiju vet` 与 `go test -v -tags=editor,debug,rawsrc,filedrop ./...` 全部通过（15 PASS / 1 SKIP IBus，含真实 `inkstone_yield_input` RPC 往返与嵌套 `PrepareForClose()` 断言）；`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（`verify_kaiju.lua` 覆盖嵌入/非嵌入模式、成功/失败/teardown 释放）；已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重编译更新 `/home/jack/dev/kaiju/kaijuengine.com`（Kaiju 源码仓库保持干净）。尚需人工体验：重启 Kaiju 编辑器加载新编译的 `kaijuengine.com`（并在 Neovim 中执行 `:InkstoneReload`），在 Inkstone 标签页内直接执行 `:Kaiju rebuild` 验证预检通过、状态栏动画胶囊及重启恢复流程。
  - **追问** [x] #F2 [2026-12-31 01:30:57] 仍然失败，日志见:messages
    - **处理** [2026-12-31 01:43:50]：通过 `~/.local/state/nvim/inkstone_telemetry/events.jsonl` 确认报错为 `[Kaiju] Kaiju request failed: finish the focused input before rebuilding plugins`，根因是 Kaiju 上游 `Service.Run(req)`（`src/editor/editor_action/action.go:461`）在执行 `actions.run` 前会再次调用 `action.canRun`，而此前仅在 `actions.can_run` 外层包裹了 `yield_embedded_input(true/false)`，确认弹窗后发起 `actions.run` 时未再次短时让渡焦点；同时清理了 `kaiju.lua` 内误引入的重复局部 `yield_embedded_input` 定义。已修复：(1) `nvim/lua/inkstone/plugins/kaiju.lua` 删除重复定义，并在确认后发起 `actions.run("editor.rebuildPlugins", {})` 前同样短时调用 `yield_embedded_input(true)`，回调首行与 `on_abort` 幂等释放（编译轮询期间不让渡焦点）；(2) 同步更新 `nvim/DESIGN.md` 与 `nvim/tests/verify_kaiju.lua`（覆盖 `can_run` + `actions.run` 完整 4 次 `true/false` 序列以及 `actions.run` 在途 `teardown()` 中止释放）。本次仅改动 Lua，Go 插件无需重编译。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归测试通过（exit 0，Go 测试因无 `nvim/kaiju/go.work` 跳过）。尚需人工体验：在 Neovim 中执行 `:InkstoneReload` 后，于嵌入式 Inkstone 标签页内再次执行 `:Kaiju rebuild`，确认通过确认框后进入 `KaijuRebuild` 状态栏动画并完成重启恢复。
  - **追问** [x] #F3 [2026-12-31 01:46:58] 编译重启ok了，但是未见到动画提示
    - **处理** [2026-12-31 11:04:46]：结合 `events.jsonl`（`01:45:24` 出现 `[Kaiju] a build is already in progress`）与 Kaiju 上游源码（`src/editor/automation/workspace.go:392,599`、`src/automation/session/session.go:261,286`）定位根因：Kaiju `eval "return actions.run(...)"` 将动作作为队列命令提交，Lua 层返回 `value = true`，真正的 `editor_action.Result` 放在顶层 `action` 字段（`{"value":true,"output":"","action":{"ok":true,"data":{"jobId":"plugin-...","willSave":false}}}`）；而此前 `kaiju.lua` 的 `extract_task_id()` 仅检查 `data.value` 与顶层 `data`，未读取 `data.action`，导致 `job_id` 解析为 `nil`，确认后 ~30ms 即触发 `finish_rebuild(seq)` 停掉状态栏动画并提前解除防重入锁（故二次触发会穿透到 Kaiju 报 `a build is already in progress`，同时 `build`/`play`/`playtest` 的任务 ID 通知也一并丢失）。已修复：(1) `nvim/lua/inkstone/plugins/kaiju.lua` 新增 `extract_action_result()`，调整 `extract_task_id()` 优先提取 `data.action.data`/`data.action`（兼容 `data.value`/`data` 与 `taskId`），并在 `show_action_result()` 与 `rebuild` 回调中统一校验 `action.ok == false`；`extract_job_status()` 同步兼容 `action` 回退；(2) 更新 `nvim/tests/verify_kaiju.lua` 将 `actions.run` 模拟响应对齐真实 Kaiju `{ value = true, output = "", action = ... }` 协议（并先验证修复前失败复现 `[Kaiju] playtest (180s): {`），同时保留旧 `value` 结构覆盖；(3) 原位同步 `nvim/DESIGN.md`。本次仅改动 Lua，Go 插件无需重编译。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归测试通过（exit 0，Go 测试因无 `nvim/kaiju/go.work` 跳过），文档行宽校验通过。尚需人工体验：执行 `:InkstoneReload` 后运行 `:Kaiju rebuild`，确认编译期间状态栏持续显示暖橙色 `KaijuRebuild` 旋转动画胶囊与任务 ID 通知，编译期间重入提示 `正在重编译插件` 且重启恢复后正常收尾。
- [x] `#173` [2026-12-31 01:32:47] (`done`, 更新于 2026-12-31 01:41:22, `ft=inkstone_help`): feedback面板中通过K打开#172的详情仅显示最后一行内容
  - **处理说明**：根因是 Feedback `K` 详情浮窗（`wrap=true`，未开 `smoothscroll`）调用 `ui.scroll_to_bottom()` 时 `skipcol=0`，当倒数第二行（如 `#172` 的 `#F1` 处理说明）单行折行视觉高度超过浮窗高度且末行仅 1 行时，Neovim 为保持光标可见强制将 `topline` 顶推至末行导致整窗只剩最后一行。已修复：(1) `nvim/lua/inkstone/plugins/ui.lua` 升级 `M.scroll_to_bottom()` 按 `nvim_win_text_height` 与 `winbar_h` 计算超出高度并自动开启 `smoothscroll=true` + `scrolloff=0` 写入精确 `skipcol`（末行自身超长时将光标置行末防止回弹）；升级 `M.page_scroll()` 支持 `wrap + smoothscroll`（兼容浮窗默认 `foldenable=true`）按 `<C-e>`/`<C-y>` 视觉行平滑翻页；(2) `nvim/lua/inkstone/plugins/telemetry.lua` 与 `nvim/lua/inkstone/plugins/org.lua` 为 Feedback/Agenda `K` 详情浮窗开启 `smoothscroll=true` 与 `scrolloff=0`；(3) 同步更新 `nvim/DESIGN.md`，并在 `nvim/tests/verify_nvim.lua` 与 `nvim/tests/verify_telemetry.lua` 新增 `#173` 回归（覆盖超长倒数第二行、超长末行及 `<M-k>`/`<M-j>` 上下平滑滚动）。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归测试通过（exit 0，Go 测试因无 `nvim/kaiju/go.work` 跳过）。尚需人工体验：`:InkstoneReload` 后在 `:InkstoneFeedback` 对 `#172` 按 `K` 确认详情区完整展示 `#F1` 处理尾部与 `#F2` 追问，且 `<M-k>`/`<M-j>` 可平滑翻阅全文。
  - **历史** [2026-12-31 01:32:47] 提出: feedback面板中通过K打开#172的详情仅显示最后一行内容
  - **历史** [2026-12-31 01:32:47] 修复: 根因是 Feedback `K` 详情浮窗（`wrap=true`，未开 `smoothscroll`）调用 `ui.scroll_to_bottom()` 时 `skipcol=0`，当倒数第二行（如 `#172` 的 `#F1` 处理说明）单行折行视觉高度超过浮窗高度且末行仅 1 行时，Neovim 为保持光标可见强制将 `topline` 顶推至末行导致整窗只剩最后一行。已修复：(1) `nvim/lua/inkstone/plugins/ui.lua` 升级 `M.scroll_to_bottom()` 按 `nvim_win_text_height` 与 `winbar_h` 计算超出高度并自动开启 `smoothscroll=true` + `scrolloff=0` 写入精确 `skipcol`（末行自身超长时将光标置行末防止回弹）；升级 `M.page_scroll()` 支持 `wrap + smoothscroll`（兼容浮窗默认 `foldenable=true`）按 `<C-e>`/`<C-y>` 视觉行平滑翻页；(2) `nvim/lua/inkstone/plugins/telemetry.lua` 与 `nvim/lua/inkstone/plugins/org.lua` 为 Feedback/Agenda `K` 详情浮窗开启 `smoothscroll=true` 与 `scrolloff=0`；(3) 同步更新 `nvim/DESIGN.md`，并在 `nvim/tests/verify_nvim.lua` 与 `nvim/tests/verify_telemetry.lua` 新增 `#173` 回归（覆盖超长倒数第二行、超长末行及 `<M-k>`/`<M-j>` 上下平滑滚动）。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归测试通过（exit 0，Go 测试因无 `nvim/kaiju/go.work` 跳过）。尚需人工体验：`:InkstoneReload` 后在 `:InkstoneFeedback` 对 `#172` 按 `K` 确认详情区完整展示 `#F1` 处理尾部与 `#F2` 追问，且 `<M-k>`/`<M-j>` 可平滑翻阅全文。
- [x] `#170` [2026-12-31 00:36:02] (`done`, 更新于 2026-12-31 01:03:47, `ft=go`): 当dev会话在等待后台任务，前台没有任何工作时，状态栏的动画会消失
  - **处理说明**：`agent_term.lua` 原先仅靠 `on_lines` 输出 + `1200ms` 静默计时器判断 `busy`，当 `agy` 等待后台任务/子代理且前台无新输出时会误停 `Dev` 动画。现为 `agy` 子进程默认注入 `AGY_CLI_OSC7501=on` 并监听 `TermRequest` OSC 7501 状态（`working`/`idle`/`blocked`/`done`/`error`，跨热重载保活）：`state=working` 期间持续保持 `Dev` 动画且不被静默计时器清除；冷启动 `working -> idle` 不误报未读，空闲重绘不误触动画；`done`/`error`/`blocked` 立即停止动画并在隐藏态触发未读提醒；未发出 OSC 7501 的后端（如 `codex`/shell）继续沿用原 `on_lines` + 静默超时回退。已补充 `verify_agent_term.lua` 单测与真实 PTY 回归（覆盖 `AGY_CLI_OSC7501=on` 注入、静默超 `idle_ms` 保活、跨热重载保持、冷启动 `working->idle` 防误报及 `done` 提醒），`DESIGN.md` 已原位同步。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（退出码 0）。尚需人工体验：已有旧 `:InkstoneDev` 进程需执行一次 `:InkstoneDev!` 重启以注入 `AGY_CLI_OSC7501=on` 后实测等待后台任务时的状态栏动画。
  - **历史** [2026-12-31 00:36:02] 提出: 当dev会话在等待后台任务，前台没有任何工作时，状态栏的动画会消失
  - **历史** [2026-12-31 00:36:02] 修复: `agent_term.lua` 原先仅靠 `on_lines` 输出 + `1200ms` 静默计时器判断 `busy`，当 `agy` 等待后台任务/子代理且前台无新输出时会误停 `Dev` 动画。现为 `agy` 子进程默认注入 `AGY_CLI_OSC7501=on` 并监听 `TermRequest` OSC 7501 状态（`working`/`idle`/`blocked`/`done`/`error`，跨热重载保活）：`state=working` 期间持续保持 `Dev` 动画且不被静默计时器清除；冷启动 `working -> idle` 不误报未读，空闲重绘不误触动画；`done`/`error`/`blocked` 立即停止动画并在隐藏态触发未读提醒；未发出 OSC 7501 的后端（如 `codex`/shell）继续沿用原 `on_lines` + 静默超时回退。已补充 `verify_agent_term.lua` 单测与真实 PTY 回归（覆盖 `AGY_CLI_OSC7501=on` 注入、静默超 `idle_ms` 保活、跨热重载保持、冷启动 `working->idle` 防误报及 `done` 提醒），`DESIGN.md` 已原位同步。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（退出码 0）。尚需人工体验：已有旧 `:InkstoneDev` 进程需执行一次 `:InkstoneDev!` 重启以注入 `AGY_CLI_OSC7501=on` 后实测等待后台任务时的状态栏动画。
- [x] `#171` [2026-12-31 00:37:12] (`done`, 更新于 2026-12-31 01:03:32, `ft=inkstone_help`): 快捷键cheatsheat中错误的放入了:Kaiju指令；并且指令tab页中的说明文字与<leader:看到的不一致；有必要对cheatsheat、指令速查弹窗、状态栏指令提示等建立一个系统性的一致性检查机制
  - **处理说明**：(1) 清理 `ui.lua` `keymap_sections()` 中混入的 `Kaiju Engine` 指令区块与 `:AI` / `:Inkstone*` / `:Lsp` 硬编码指令备注（标题简化为 `Git` / `Org & Notes`），Keymaps 标签页仅保留快捷键；(2) 重构 `picker.lua` `_build_command_palette_items()`：每条命令生成唯一 `depth == 1` 根项并严格复用 `spec.desc`，所有非 `!` 子项生成 `depth == 2/3` 并保留 `sub[2]` 原文、`(默认)` 标记与配套按键，改用 `strdisplaywidth` 按显示列对齐；(3) 在 `statusline.lua` 新增 `M.audit_command_surfaces()` 六项系统性一致性审计（SSOT ↔ 已注册 Ex 命令及跟踪表、1/2 级 Tab 补全、Commands 标签页、命令面板 `<leader>:`、状态栏命令行提示、Keymaps 标签页零 Ex 指令泄漏与映射核对），接入 `verify_nvim.lua` 随 `./nvim/tests/run.sh` 自动运行；(4) 更新 `verify_kaiju.lua` 断言默认 Keymaps 页不含 `:Kaiju` 且 `DESIGN.md` 已原位同步。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（退出码 0）。
  - **历史** [2026-12-31 00:37:12] 提出: 快捷键cheatsheat中错误的放入了:Kaiju指令；并且指令tab页中的说明文字与<leader:看到的不一致；有必要对cheatsheat、指令速查弹窗、状态栏指令提示等建立一个系统性的一致性检查机制
  - **历史** [2026-12-31 00:37:12] 修复: (1) 清理 `ui.lua` `keymap_sections()` 中混入的 `Kaiju Engine` 指令区块与 `:AI` / `:Inkstone*` / `:Lsp` 硬编码指令备注（标题简化为 `Git` / `Org & Notes`），Keymaps 标签页仅保留快捷键；(2) 重构 `picker.lua` `_build_command_palette_items()`：每条命令生成唯一 `depth == 1` 根项并严格复用 `spec.desc`，所有非 `!` 子项生成 `depth == 2/3` 并保留 `sub[2]` 原文、`(默认)` 标记与配套按键，改用 `strdisplaywidth` 按显示列对齐；(3) 在 `statusline.lua` 新增 `M.audit_command_surfaces()` 六项系统性一致性审计（SSOT ↔ 已注册 Ex 命令及跟踪表、1/2 级 Tab 补全、Commands 标签页、命令面板 `<leader>:`、状态栏命令行提示、Keymaps 标签页零 Ex 指令泄漏与映射核对），接入 `verify_nvim.lua` 随 `./nvim/tests/run.sh` 自动运行；(4) 更新 `verify_kaiju.lua` 断言默认 Keymaps 页不含 `:Kaiju` 且 `DESIGN.md` 已原位同步。验证结果：`./nvim/tests/run.sh` 全部 8 套 Lua 回归通过（退出码 0）。
- [x] `#169` [2026-12-30 23:36:36] (`done`, 更新于 2026-12-31 00:03:33, `ft=odin`): <leader>al弹窗中的建议描述中会出现提前换行，影响阅读体验；看样子由中文字体导致的换行排版问题已经出现了不少次了。。。
  - **处理说明**：根因是 Neovim `linebreak = true` 仅按 ASCII `breakat` 断行，在中英混排（如中文句前含 `` `func_name` `` 或空格）时会把整段中文当作不可拆单词提前换行（无头实测 116 列混排文本在 60 列窗口 `linebreak=true` 占 3 行、`linebreak=false` 占 2 行）。已做系统性治理：(1) 在 `ui.lua` 新增 `has_wide_chars()` 与 `apply_prose_wrap(win, buf, opts)` 统一管理正文折行浮窗（`ui.float_win` 自动按内容检测宽字符）；(2) 在 `ai.lua`（`<leader>al` `detail_win` 与 `<leader>ar` `reason_win`）与 `ai_chat.lua`（`transcript_win`）移除硬编码 `.linebreak = true` 改用 `ui.apply_prose_wrap(win, nil, { breakindent = true })`；(3) 在 `lsp.lua` `fit_diagnostic_float()` 回测高度前调用 `ui.apply_prose_wrap(fwin, fbuf)`（中文诊断关 `linebreak`，纯英文保留）；(4) 修复 `ai_chat.lua` `wrap_display_line()` 仅在避免拆断 ASCII token（`[%w_%-=%.:/]`）且前缀宽度 `>= 65%` 时回退至空格；(5) 同步 `DESIGN.md` 并在 `verify_feedback.lua` 加入回归测试与静态防回退检查（扫描 `lua/inkstone/plugins/*.lua` 确保零硬编码 `.linebreak = true`）。`./nvim/tests/run.sh` 全部 8 套回归通过。需执行 `:InkstoneReload` 后人工验收。
  - **历史** [2026-12-30 23:36:36] 提出: <leader>al弹窗中的建议描述中会出现提前换行，影响阅读体验；看样子由中文字体导致的换行排版问题已经出现了不少次了。。。
  - **历史** [2026-12-30 23:36:36] 修复: 根因是 Neovim `linebreak = true` 仅按 ASCII `breakat` 断行，在中英混排（如中文句前含 `` `func_name` `` 或空格）时会把整段中文当作不可拆单词提前换行（无头实测 116 列混排文本在 60 列窗口 `linebreak=true` 占 3 行、`linebreak=false` 占 2 行）。已做系统性治理：(1) 在 `ui.lua` 新增 `has_wide_chars()` 与 `apply_prose_wrap(win, buf, opts)` 统一管理正文折行浮窗（`ui.float_win` 自动按内容检测宽字符）；(2) 在 `ai.lua`（`<leader>al` `detail_win` 与 `<leader>ar` `reason_win`）与 `ai_chat.lua`（`transcript_win`）移除硬编码 `.linebreak = true` 改用 `ui.apply_prose_wrap(win, nil, { breakindent = true })`；(3) 在 `lsp.lua` `fit_diagnostic_float()` 回测高度前调用 `ui.apply_prose_wrap(fwin, fbuf)`（中文诊断关 `linebreak`，纯英文保留）；(4) 修复 `ai_chat.lua` `wrap_display_line()` 仅在避免拆断 ASCII token（`[%w_%-=%.:/]`）且前缀宽度 `>= 65%` 时回退至空格；(5) 同步 `DESIGN.md` 并在 `verify_feedback.lua` 加入回归测试与静态防回退检查（扫描 `lua/inkstone/plugins/*.lua` 确保零硬编码 `.linebreak = true`）。`./nvim/tests/run.sh` 全部 8 套回归通过。需执行 `:InkstoneReload` 后人工验收。
- [x] `#168` [2026-12-30 21:17:19] (`done`, 更新于 2026-12-30 23:34:18, `ft=odin`): chat会话编辑体验不完整，不支持c-u删除从当前位置到行首所有字符，不排除还有其它问题
  - **处理说明**：已在 `ai_chat.lua` 与 `ui.lua` 完整恢复 AI Chat 及其他输入框编辑体验：(1) 恢复 Insert `<C-u>` 删至行首、`<C-d>` 向右删除；(2) 修复 `ui.lua` `yank()` 多行 kill ring 崩溃；(3) 追问 `#F1` 抽取共享 `ui.input_edit_allow()`，统一应用至 `vim.ui.input`、`org.lua` 日期输入与 Quick Capture 并转发 `on_change`；(4) 追问 `#F2` 更新 `ui.lua` `kill_to_bol()`，在多行输入空行上按 Insert `<C-u>` 时删除当前空行（第 2 行起光标回上一行行尾，第 1 行时移至新第 1 行行首，存入 `"\n"` 到 kill ring、压入撤销栈并触发 `on_change` 同步窗口高度；单行空缓冲与非空行行首保持无操作）。同步更新 `DESIGN.md` 与 `verify_feedback.lua`；`./nvim/tests/run.sh` 全部 8 套回归通过。需执行 `:InkstoneReload` 后人工体验验收。
  - **追问** [x] #F1 [2026-12-30 21:46:19] 其它编辑输入栏也同步检查一下
    - **处理** [2026-12-30 21:57:00]：已审计全库 `attach_readline`/`vim.ui.input` 入口，抽取 `ui.input_edit_allow()` 统一应用至 `vim.ui.input`、`org.lua` 日期输入与 Quick Capture；`vim.ui.input` 补齐 Readline `on_change` 转发与 Normal `TextChanged` 监听并恢复原生 `i`/`a` 光标位置编辑，已通过 `verify_feedback.lua`（`vim.ui.input <C-u>+on_change` 与 Normal 编辑键）及 `verify_nvim.lua` 回归。
  - **追问** [x] #F2 [2026-12-30 22:11:21] c-u如果应用在空行上，允许删除所在空行
    - **处理** [2026-12-30 23:12:00]：已更新 `ui.lua` `kill_to_bol()`，在多行输入空行上执行 Insert `<C-u>` 会删除该空行、记录撤销快照、写入 `"\n"` 至 kill ring 并调用 `on_change` 同步高度（覆盖中间空行、末行空行、首行空行及非空行行首无操作回归测试）。
- [x] `#166` [2026-12-30 20:58:54] (`done`, 更新于 2026-12-30 23:10:15, `ft=inkstone_help`): 用不同背景色区分chat模式（ask、agent、auto），颜色越鲜艳表明授权越多
  - **处理说明**：按追问 `#F3` 收敛配色：移除刺眼的 `Agent`/`Auto` 窗口与气泡大面积背景染色，统一保持沉稳暗色背景（`NormalFloat` / `FloatBorder` / `InkstoneChatUserBg` / `InkstoneChatAssistantBg`），仅通过标题与 AI 名称前景色区分三档模式（`Ask` 蓝 `#7aa2f7` → `Agent` 琥珀 `#e5c07b` → `Auto` 珊瑚红 `#ff6b7d`）；同时将从 Chat 唤出的子弹窗（`S`/`F`/`C`/`M`/`<C-x>`/`<C-d>`）全部改为堆叠模式（`zindex` 层级 2+、`ui.push_modal`），不再关闭原对话窗口，关闭子弹窗后焦点自动回到原输入框。保留 `#F2`（Normal `<C-a>` 切模式）与文档同步。`./nvim/tests/run.sh` 全部 8 套回归通过。需执行 `:InkstoneReload` 后人工验收。
  - **追问** [x] #F1 [2026-12-30 21:09:35] 气泡的颜色也跟随模式调整，从美学设计角度与背景色匹配度更高
    - **处理** [2026-12-30 21:13:00]：已新增 `InkstoneChatAgent{User,Assistant}{Bg,Header}` 与 `InkstoneChatAuto{User,Assistant}{Bg,Header}` 同色系气泡高亮并在 `ai_chat.lua` `render_transcript()` 中经 `chat_bubble_hl()` 按模式切换，`verify_feedback.lua` 断言色度递增及动态 extmark 切换通过。（注：后续已按 `#F3` 收敛为仅保留标题与 AI 名称前景色区分。）
  - **追问** [x] #F2 [2026-12-30 21:18:19] 模式切换快捷键改为c-a
    - **处理** [2026-12-30 21:24:00]：已将 `transcript_buf` 与 `input_buf` Normal 模式切换快捷键改为 `<C-a>`，释放 `input_buf` Normal `A`，保留 Insert `<C-a>` 回到行首，已同步全部提示与文档并通过 `verify_feedback.lua` 测试。
  - **追问** [x] #F3 [2026-12-30 21:44:52] 经过体验，背景色的变化太过扎眼，仅修改标题和AI名称的字体颜色就好；此外当从chat会话框中通过快捷键唤出其它弹框时，采用堆叠的形式，不要关闭原对话框
    - **处理** [2026-12-30 21:57:00]：已收敛 `colors/inkstone.lua` 与 `ai_chat.lua` 为仅标题和 AI 名称前景色随模式变化；`S`/`F`/`C`/`M`/`<C-x>`/`<C-d>` 全部改为堆叠弹出（`zindex` 层级 2+），新增 `restore_chat_focus()` 保持原对话窗存活，并通过 `verify_feedback.lua` 断言（标题/AI 名称色与 `S`/`F`/`C` 堆叠恢复焦点）。
- [x] `#167` [2026-12-30 21:14:35] (`done`, 更新于 2026-12-30 21:51:44, `ft=odin`): chat会话中注入的文件已经删除了（直接编辑删除了@XXXXX），但是F查看已注入文件列表还存在
  - **处理说明**：已在 `ai_chat.lua` 新增 `prune_injected_files_after_turn()`：在撤回提问（Normal `u`）、会话加载（`hydrate_session`）与打开/刷新 `F` 面板时自动裁剪已失效轮次对应的文件记录（全部轮次撤回后同步清空 `rules_injected`/`injected_special`）；同时在 `F` 已注入文件列表新增 `d`/`<Del>` 手动移除当前条目（同步清理 `context_tray` 同路径文件并动态刷新标题数量），并在 `statusline.lua` 补齐 `{ "d", "移除" }` 提示。`./nvim/tests/run.sh` 全部 8 套回归通过。注：未发送的草稿内直接删 `@file` 本就不会进入 `injected_files`，已发送后需撤回或在 `F` 面板按 `d` 移除。需执行 `:InkstoneReload` 后人工验收。
  - **历史** [2026-12-30 21:14:35] 提出: chat会话中注入的文件已经删除了（直接编辑删除了@XXXXX），但是F查看已注入文件列表还存在
  - **历史** [2026-12-30 21:14:35] 修复: 已在 `ai_chat.lua` 新增 `prune_injected_files_after_turn()`：在撤回提问（Normal `u`）、会话加载（`hydrate_session`）与打开/刷新 `F` 面板时自动裁剪已失效轮次对应的文件记录（全部轮次撤回后同步清空 `rules_injected`/`injected_special`）；同时在 `F` 已注入文件列表新增 `d`/`<Del>` 手动移除当前条目（同步清理 `context_tray` 同路径文件并动态刷新标题数量），并在 `statusline.lua` 补齐 `{ "d", "移除" }` 提示。`./nvim/tests/run.sh` 全部 8 套回归通过。注：未发送的草稿内直接删 `@file` 本就不会进入 `injected_files`，已发送后需撤回或在 `F` 面板按 `d` 移除。需执行 `:InkstoneReload` 后人工验收。
- [x] `#165` [2026-12-30 20:51:15] (`done`, 更新于 2026-12-30 21:08:15, `ft=odin`): 改进<leader>d预览窗口的大小自适应，当前经常出现少显示一行的情况
  - **处理说明**：根因是 `vim.diagnostic.open_float` 在 `wrap=true` + `linebreak=true` 与中文双宽字符场景下按字符粗算高度，常比真实折行行数少 1 行。已在 `nvim/lua/inkstone/plugins/lsp.lua` 新增 `open_diagnostic_float()` / `fit_diagnostic_float()`，统一接管 `<leader>d` 与 `]d`/`[d` 跳转浮窗：先按真实显示宽度扩宽（上限 `min(96, columns-8)`），再用 `vim.api.nvim_win_text_height()` 回测实际折行视觉行数重设高度（空间不足时自动翻转上下锚点，超长诊断按可用视口高度封顶以保留 `<M-j>/<M-k>` 滚动）；同步更新 `DESIGN.md`。`./nvim/tests/run.sh` 全部 8 套回归通过（覆盖英文 `linebreak`、中文折行、多来源诊断精确高度及 30 行超长封顶）。需在 Odin/ols 实际诊断中执行 `:InkstoneReload` 后人工验收。
  - **历史** [2026-12-30 20:51:15] 提出: 改进<leader>d预览窗口的大小自适应，当前经常出现少显示一行的情况
  - **历史** [2026-12-30 20:51:15] 修复: 根因是 `vim.diagnostic.open_float` 在 `wrap=true` + `linebreak=true` 与中文双宽字符场景下按字符粗算高度，常比真实折行行数少 1 行。已在 `nvim/lua/inkstone/plugins/lsp.lua` 新增 `open_diagnostic_float()` / `fit_diagnostic_float()`，统一接管 `<leader>d` 与 `]d`/`[d` 跳转浮窗：先按真实显示宽度扩宽（上限 `min(96, columns-8)`），再用 `vim.api.nvim_win_text_height()` 回测实际折行视觉行数重设高度（空间不足时自动翻转上下锚点，超长诊断按可用视口高度封顶以保留 `<M-j>/<M-k>` 滚动）；同步更新 `DESIGN.md`。`./nvim/tests/run.sh` 全部 8 套回归通过（覆盖英文 `linebreak`、中文折行、多来源诊断精确高度及 30 行超长封顶）。需在 Odin/ols 实际诊断中执行 `:InkstoneReload` 后人工验收。
- [x] `#164` [2026-12-30 16:09:28] (`done`, 更新于 2026-12-30 16:16:34, `ft=inkstone_help`): feedback中问题的Wontfix状态似乎没用，因为问题要么被删除，要么被解决了
  - **处理说明**：在 `telemetry.lua` 中全面移除 `wontfix`（`[-]`）状态，将反馈流转简化为三态：`open`（`[ ]`）、`review`（`[?]`）、`done`（`[x]`）。清理了 `export_markdown()`、`render_panel()`、进度统计、归档标题（`## 已处理归档`）、诊断提示词、`set_note_status()` 及状态栏提示（待处理 `x: 确认/完成`、归档 `x: 重开`）；在归档视图按 `x` 现在直接将 `done` 恢复为 `review`/`open`。已更新 `verify_telemetry.lua` 与 `DESIGN.md`，通过 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 16:09:28] 提出: feedback中问题的Wontfix状态似乎没用，因为问题要么被删除，要么被解决了
  - **历史** [2026-12-30 16:09:28] 修复: 在 `telemetry.lua` 中全面移除 `wontfix`（`[-]`）状态，将反馈流转简化为三态：`open`（`[ ]`）、`review`（`[?]`）、`done`（`[x]`）。清理了 `export_markdown()`、`render_panel()`、进度统计、归档标题（`## 已处理归档`）、诊断提示词、`set_note_status()` 及状态栏提示（待处理 `x: 确认/完成`、归档 `x: 重开`）；在归档视图按 `x` 现在直接将 `done` 恢复为 `review`/`open`。已更新 `verify_telemetry.lua` 与 `DESIGN.md`，通过 `./nvim/tests/run.sh`。
- [x] `#159` [2026-12-30 12:21:15] (`done`, 更新于 2026-12-30 16:10:11, `ft=inkstone_help`): ai建议内容较多时，<leader>al唤出的建议窗口应允许up/down滚动查看建议说明（与<leader>ar代码重构交互的体验相接近）
  - **处理说明**：在 `ai.lua` 将建议标题（`[SEV | category] Title  (range)`）移入 `detail_win` 固定 `winbar`（`WinBar:NormalFloat,WinBarNC:NormalFloat`，支持 `%` 转义与宽度截断），保留 `smoothscroll = true` / `scrolloff = 0` 并按 `text_wh = wh - winbar_h` 计算滚动范围；在 `ui.lua` 的 `float_sig()` 与 `update_scrollbar()` 中计入 `winbar_h` 与 `skipcol`，滚动条自标题下方开始对齐。已在 `verify_ai.lua` 补齐 `#159 #F1`/`#F2` 回归断言并通过 `./nvim/tests/run.sh`。
  - **追问** [x] #F1 [2026-12-30 15:54:40] 我刚刚在建议弹窗中查看了src/velet/gameplay.go L161行的ai建议，Up/Down似乎没有生效
    - **处理** [2026-12-30 16:03:00]：根因为真实建议详情通常仅约 5–6 个逻辑行（说明为单行超长自动换行），原 `max_top` 按逻辑行数计算导致 `max_top = 1` 无法滚动。现已改为 `smoothscroll = true` 按视觉行滚动并同步滚动条 `skipcol`，回归验证 `v1=3/52 v2=3/208 v3=1/0 cur=1->1`。
  - **追问** [x] #F2 [2026-12-30 16:06:30] 滚动时应保持建议的标题固定不动
    - **处理** [2026-12-30 16:09:00]：已将建议标题移入 `detail_win` 固定 `winbar`（与浮窗背景一致、正文不再重复渲染标题），并同步调整 `text_wh` 与滚动条偏移；回归验证 `lc=3 wh=11 th=33 v1=1/156 v2=1/312 v3=1/0` 且滚动期间 `winbar` 恒定、`%` 转义正常。
- [x] `#152` [2026-12-30 10:48:16] (`done`, 更新于 2026-12-30 15:58:32, `ft=inkstone_help`): dev会话中的输入栏没有保持在最下方
  - **处理说明**：修复 `agent_term.lua` 在 `/btw` 关闭后 Normal 模式 `gg -> G` 及再次进入终端插入模式时底部出现空白的根因：除 `effective_bottom(buf)` 与 `CursorMoved` 恢复 `follow = true` 外，新增 `compact_trailing_blanks()` 在 `TermEnter` 时对 `libvterm` 执行纯高度 split 抖动以裁剪末尾空行并触发 scrollback 下拉。已通过真实 PTY（`gg -> G -> i`）及 `verify_agent_term.lua` / `./nvim/tests/run.sh` 验证。
  - **追问** [x] #F1 [2026-12-30 11:29:52] 在dev中使用/btw交流过后，输入栏下方会留出大量空白
    - **处理** [2026-12-30 11:46:00]：新增 `effective_bottom(buf)` 裁掉末尾 `>= 2` 行连续空白并统一用于锚定与钳制，回归验证 `w$` 紧贴 `INPUT_BAR>` 且无尾部留白。
  - **追问** [x] #F2 [2026-12-30 12:00:35] 仍然有问题，/btw交流完并关闭其子区后，回到normal模式，gg然后再G，仍会看到下方出现大量空白空间
    - **处理** [2026-12-30 12:02:00]：`CursorMoved` 在 `pos[1] >= last` 时优先恢复 `follow = true` 并立即 `snap_to_bottom()`，不再停留在 `effective_bottom` 之后的空白行；已补齐 `gg -> G` 回归验证通过。
  - **追问** [x] #F3 [2026-12-30 12:09:55] 还是上回的步骤，`gg - >G`然后再进入插入模式，大量空白又会出现
    - **处理** [2026-12-30 14:28:00]：新增 `compact_trailing_blanks()`（仅调整高度、保持列宽不变，带 `500ms` 冷却与重入保护）在 `TermEnter` 时裁剪 `libvterm` 尾部空行；真实 PTY 复现 `gg -> G -> i` 后输入栏紧贴底部，已通过 `verify_agent_term.lua`。
- [x] `#157` [2026-12-30 11:57:15] (`done`, 更新于 2026-12-30 15:56:29, `ft=inkstone_help`): 为:Kaiju build/play新增的可选构建模式没有在命令搜索弹窗中进行自动补全；后续新加命令时要记得进行这个检查
  - **处理说明**：在 `statusline.lua` 的 `cmd_hints.Kaiju` 中为 `build` 与 `play` 补充嵌套 `sub` 定义（`debug` 默认 / `release`），使 Command Palette（`<leader>:`）、命令行状态栏提示与 `<leader>?` Commands 速查表同步自动展开与模糊补全（如 `kaiju build `、`kj b r`、`kaiju play `）；已精简命令说明文字为“构建工程（默认 debug）”“构建并运行（默认 debug）”；已在 `AGENTS.md` 固化同步维护规范，并通过 `verify_kaiju.lua` 及 `./nvim/tests/run.sh`。
  - **追问** [x] #F1 [2026-12-30 12:05:54] 进一步调整命令说明文字，无需列出debug|release，说明默认为debug
    - **处理** [2026-12-30 14:28:00]：已将 `statusline.lua` `cmd_hints.Kaiju` 的 `build`/`play` 说明精简为“构建工程（默认 debug）”和“构建并运行（默认 debug）”，保留嵌套 `sub` 自动补全。
- [x] `#158` [2026-12-30 12:15:21] (`done`, 更新于 2026-12-30 15:55:51, `ft=inkstone_help`): 当ai配额用尽后，在状态栏给出重置倒计时
  - **处理说明**：在 `ai_quota.lua` 新增 `parse_iso_epoch()`、`reset_at` 解析、`active_quota_info()` 及 `format_countdown()`（纯 ASCII `1d1h`/`1h2m`/`3m`/`45s`/`0m`）；在 `ai.lua` 新增纯内存倒计时定时器与到期节流刷新，当当前模型配额为 `0%` 时状态栏显示 `0%(<countdown>)` 或 `0%(reset)`。已通过 `verify_ai.lua` 及 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 12:15:21] 提出: 当ai配额用尽后，在状态栏给出重置倒计时
  - **历史** [2026-12-30 12:15:21] 修复: 在 `ai_quota.lua` 新增 `parse_iso_epoch()`、`reset_at` 解析、`active_quota_info()` 及 `format_countdown()`（纯 ASCII `1d1h`/`1h2m`/`3m`/`45s`/`0m`）；在 `ai.lua` 新增纯内存倒计时定时器与到期节流刷新，当当前模型配额为 `0%` 时状态栏显示 `0%(<countdown>)` 或 `0%(reset)`。已通过 `verify_ai.lua` 及 `./nvim/tests/run.sh`。
- [x] `#160` [2026-12-30 12:26:09] (`done`, 更新于 2026-12-30 15:49:32, `ft=inkstone_help`): <leader>d查看ai建议详情时，建议较长会自动换行，此时敲击M-l会导致自动换行消失，且标题部分会出现多个重复的按键说明；该体验不好，文字描述的自动换行应保持，M-l适合查看换行后难以阅读的内容（比如代码、markdown表格等）；其它预览窗口也同理
  - **处理说明**：在 `ui.lua` 新增 `has_structured_wide_line()` 与 `close_scrollbar_overlay()`，并加重复提示防护：纯文字自动换行浮窗（如 `<leader>d` 诊断详情）保持 `wrap = true` 且标题默认提示 `<M-j>/<M-k>`；仅代码块、Markdown 表格及代码文件类型在 `<M-l>` 时取消换行横向查看并在 `<M-h>` 回到 `leftcol == 0` 时自动恢复换行。已通过 `verify_feedback.lua` 及 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 12:26:09] 提出: <leader>d查看ai建议详情时，建议较长会自动换行，此时敲击M-l会导致自动换行消失，且标题部分会出现多个重复的按键说明；该体验不好，文字描述的自动换行应保持，M-l适合查看换行后难以阅读的内容（比如代码、markdown表格等）；其它预览窗口也同理
  - **历史** [2026-12-30 12:26:09] 修复: 在 `ui.lua` 新增 `has_structured_wide_line()` 与 `close_scrollbar_overlay()`，并加重复提示防护：纯文字自动换行浮窗（如 `<leader>d` 诊断详情）保持 `wrap = true` 且标题默认提示 `<M-j>/<M-k>`；仅代码块、Markdown 表格及代码文件类型在 `<M-l>` 时取消换行横向查看并在 `<M-h>` 回到 `leftcol == 0` 时自动恢复换行。已通过 `verify_feedback.lua` 及 `./nvim/tests/run.sh`。
- [x] `#162` [2026-12-30 13:03:37] (`done`, 更新于 2026-12-30 15:47:47, `ft=inkstone_help`): ai建议列表S切换至全局时没有列对齐，导致阅读体验下降；如果文件路径较长，可在对齐时考虑优先给出文件名并省略部分路径前缀；另外建议的类型描述`[xxxx]`应在括号外填充空格进行列对齐，不要在括号内填充
  - **处理说明**：在 `ai.lua` 新增 `format_compact_loc()`（优先保留文件名与行号，省略前导目录为 `.../dir/file.lua:line`）并重写 `build_popup_records()` 为两遍显示宽度对齐，`[category]` 紧凑包裹且仅在括号外填充空格对齐。已补充 `verify_ai.lua` 回归断言并通过 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 13:03:37] 提出: ai建议列表S切换至全局时没有列对齐，导致阅读体验下降；如果文件路径较长，可在对齐时考虑优先给出文件名并省略部分路径前缀；另外建议的类型描述`[xxxx]`应在括号外填充空格进行列对齐，不要在括号内填充
  - **历史** [2026-12-30 13:03:37] 修复: 在 `ai.lua` 新增 `format_compact_loc()`（优先保留文件名与行号，省略前导目录为 `.../dir/file.lua:line`）并重写 `build_popup_records()` 为两遍显示宽度对齐，`[category]` 紧凑包裹且仅在括号外填充空格对齐。已补充 `verify_ai.lua` 回归断言并通过 `./nvim/tests/run.sh`。
- [x] `#161` [2026-12-30 12:36:12] (`done`, 更新于 2026-12-30 15:47:00, `ft=inkstone_help`): 关闭kaiju时，kaiju editor总是会提醒inkstone工作区可能有尚未保存的数据，可否提供更准确的判断？
  - **处理说明**：在 `nvim/kaiju/plugin.go` 将脏状态检测限定为真实文件缓冲区（`buflisted=1, bufmodified=1, buftype==""`），监听 `BufUnload/BufDelete/BufWipeout/BufWritePost/TextChanged/TextChangedI` 与 `OptionSet modified`，忽略 `:InkstoneDev` 终端、`nofile` 及临时缓冲区，并在 `UnsavedChanges()` 中回报具体脏文件名。`nvim/kaiju` Go 测试通过（`0.571s`），已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重新编译 `/home/jack/dev/kaiju/kaijuengine.com`。
  - **历史** [2026-12-30 12:36:12] 提出: 关闭kaiju时，kaiju editor总是会提醒inkstone工作区可能有尚未保存的数据，可否提供更准确的判断？
  - **历史** [2026-12-30 12:36:12] 修复: 在 `nvim/kaiju/plugin.go` 将脏状态检测限定为真实文件缓冲区（`buflisted=1, bufmodified=1, buftype==""`），监听 `BufUnload/BufDelete/BufWipeout/BufWritePost/TextChanged/TextChangedI` 与 `OptionSet modified`，忽略 `:InkstoneDev` 终端、`nofile` 及临时缓冲区，并在 `UnsavedChanges()` 中回报具体脏文件名。`nvim/kaiju` Go 测试通过（`0.571s`），已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重新编译 `/home/jack/dev/kaiju/kaijuengine.com`。
- [x] `#163` [2026-12-30 14:30:06] (`done`, 更新于 2026-12-30 15:42:46, `ft=inkstone_agent_term`): 当ai chat会话达到上下文上限时，自动compact会话
  - **处理说明**：在 `acp.lua` 新增按会话跟踪 `available_commands_update` 并导出 `session_has_command()`；在 `ai_chat.lua` 实现三段式自动压缩（默认阈值 `vim.g.inkstone_ai_auto_compact_pct = 90`）：回合结束后、发送前等待/触发（带 `last_compacted_user_turns` 防循环保护）、及上下文超限错误（排除配额/限流）时自动重试一次。优先调用后端原生 `/compact`（保留 `acp_sid`），不可用或压缩未降阈值时摘要并轮转至新 ACP 会话；压缩状态随会话持久化并在转录区渲染 `system` 分隔提示。已补充 `mock_acp.py` 与 `verify_ai.lua` 回归覆盖（6 项断言全部通过），同步更新 `DESIGN.md` 与 `README.md`，通过 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 14:30:06] 提出: 当ai chat会话达到上下文上限时，自动compact会话
  - **历史** [2026-12-30 14:30:06] 修复: 在 `acp.lua` 新增按会话跟踪 `available_commands_update` 并导出 `session_has_command()`；在 `ai_chat.lua` 实现三段式自动压缩（默认阈值 `vim.g.inkstone_ai_auto_compact_pct = 90`）：回合结束后、发送前等待/触发（带 `last_compacted_user_turns` 防循环保护）、及上下文超限错误（排除配额/限流）时自动重试一次。优先调用后端原生 `/compact`（保留 `acp_sid`），不可用或压缩未降阈值时摘要并轮转至新 ACP 会话；压缩状态随会话持久化并在转录区渲染 `system` 分隔提示。已补充 `mock_acp.py` 与 `verify_ai.lua` 回归覆盖（6 项断言全部通过），同步更新 `DESIGN.md` 与 `README.md`，通过 `./nvim/tests/run.sh`。
- [x] `#148` [2026-12-30 08:45:44] (`done`, 更新于 2026-12-30 12:13:59, `ft=inkstone_help`): feedback面板增加c-d快捷键，用于一键后台启动dev会话分析解决所有当前feedback中遗留问题，需要二次确认
  - **处理说明**：修复 `agent_term.lua` 两处根因：① 冷启动 `agy` 时不再依赖首帧 `on_lines` 后 `chansend` 竞态提交，改为直接通过原生 `agy -c -i <prompt>`（`--prompt-interactive`）注入初始提示并立即激活 `Dev` 状态栏动画；② `:InkstoneReload` 热重载后归一 `ready_for_input`/`tui_mode`（避免旧会话长期 `nil` 卡死 `pending_sends`），并将已有 TUI 会话回车延迟提高到 `250ms`（保留 `codex` 多行排队语义）。已通过 `verify_agent_term.lua` 冷启动 `-c -i` 与热重载恢复回归及全量 `./nvim/tests/run.sh`。
  - **追问** [x] #F1 [2026-12-30 09:18:57] 实现不完整，c-d没有正常启动分析，仅将分析内容加到了dev会话输入栏中
    - **处理** [2026-12-30 10:25:00]：增加 `ready_for_input` 队列、单行化提示与正文/`\r` 分开发送。
  - **追问** [x] #F2 [2026-12-30 10:45:13] dev会话仍然未启动分析工作
    - **处理** [2026-12-30 10:55:00]：改为冷启动 `agy -c -i <prompt>` 原生注入，并修复热重载后 `ready_for_input`/`tui_mode` 为 `nil` 导致 `pending_sends` 永久挂起的问题，已补齐回归并验证通过。
- [x] `#155` [2026-12-30 11:36:05] (`done`, 更新于 2026-12-30 11:53:00, `ft=inkstone_help`): inkstone作为kaiju插件运行时，通过/搜索文字时无法输入中文
  - **处理说明**：在 `nvim/kaiju/grid.go` 的 `mode_change` 中将 `g.editing` 扩展为包含 Neovim 命令行模式（`cmdline_normal`、`cmdline_insert`、`cmdline_replace`），同步更新 `nvim/KAIJU.md`；在 `nvim/kaiju/plugin_test.go` 新增 `TestCmdlineEditingModeAllowsChineseInput` 并通过 Go 测试（`0.247s`），已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重新编译更新 `/home/jack/dev/kaiju/kaijuengine.com`。
  - **历史** [2026-12-30 11:36:05] 提出: inkstone作为kaiju插件运行时，通过/搜索文字时无法输入中文
  - **历史** [2026-12-30 11:36:05] 修复: 在 `nvim/kaiju/grid.go` 的 `mode_change` 中将 `g.editing` 扩展为包含 Neovim 命令行模式（`cmdline_normal`、`cmdline_insert`、`cmdline_replace`），同步更新 `nvim/KAIJU.md`；在 `nvim/kaiju/plugin_test.go` 新增 `TestCmdlineEditingModeAllowsChineseInput` 并通过 Go 测试（`0.247s`），已执行 `./nvim/install.sh --kaiju` 并通过 `rebuild_kaiju_editor.go` 重新编译更新 `/home/jack/dev/kaiju/kaijuengine.com`。
- [x] `#156` [2026-12-30 11:38:23] (`done`, 更新于 2026-12-30 11:52:31, `ft=inkstone_help`): 归档的feedback条目未按归档时间进行倒排序，比如刚刚归档的#148跑到了归档列表的中间去
  - **处理说明**：在 `telemetry.lua` 归档视图（`<Tab>`）将已归档的 `insight` 与 `note` 合并为统一列表，严格按 `updated_at`（归档/更新时间）倒序渲染（同秒按 ID 倒序），避免新归档笔记排在全部旧归档 `insight` 之后；`export_markdown()` 的 `### 已归档体验笔记` 小节结构保持不变以兼容 `FEEDBACK.md` 往返解析。已在 `verify_telemetry.lua` 补齐“新归档笔记排在旧归档改进项上方”回归断言并通过 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 11:38:23] 提出: 归档的feedback条目未按归档时间进行倒排序，比如刚刚归档的#148跑到了归档列表的中间去
  - **历史** [2026-12-30 11:38:23] 修复: 在 `telemetry.lua` 归档视图（`<Tab>`）将已归档的 `insight` 与 `note` 合并为统一列表，严格按 `updated_at`（归档/更新时间）倒序渲染（同秒按 ID 倒序），避免新归档笔记排在全部旧归档 `insight` 之后；`export_markdown()` 的 `### 已归档体验笔记` 小节结构保持不变以兼容 `FEEDBACK.md` 往返解析。已在 `verify_telemetry.lua` 补齐“新归档笔记排在旧归档改进项上方”回归断言并通过 `./nvim/tests/run.sh`。
- [x] `#151` [2026-12-30 09:11:38] (`done`, 更新于 2026-12-30 11:45:08, `ft=inkstone_help`): ai建议的diff预览浮窗缺少M-h/l横向滚动支持；包括K帮助文档也调整为通过M-h/j/k/l进行滚动阅读；将该交互作为上下文预览窗口的标准交互方式
  - **处理说明**：全面审计并修复全部上下文浮窗的 `<M-h/j/k/l>`（尤其是左右横移）：① 修复 `ui.lua` 中 `scroll_to_bottom` 内误嵌套重复定义 `M.pan_float` 的缺陷；② `ui.pan_float()` 自动设置 `virtualedit="all"` / `sidescrolloff=0`、计入 `inline` `virt_text` 行号列宽度、补全 `botline` 读取范围（解决未重绘 `wrap=true` 浮窗首次横移无效）并在自动解除折行后同步刷新滚动条；③ `ui.input()` 新增 `on_pan_ref` 并接入 `telemetry.lua` Follow-up 固定参考浮窗；④ `ai_chat.lua` 历史记录区补齐 `<M-h>/<M-l>` 与 `<M-h/j/k/l>` 提示；⑤ `ai.lua` 建议列表 Normal 状态栏补齐 `<M-h/j/k/l>`、`lsp.lua` `find_lsp_float()` 扩展识别 `nowrite` / `previewwindow`。已在 `verify_feedback.lua` 补齐短行+行内 gutter 横移与 `on_pan_ref` 回归并通过 `./nvim/tests/run.sh`。
  - **追问** [x] #F1 [2026-12-30 10:38:19] 窗口标题的按键说明也需要同步更新一下
    - **处理** [2026-12-30 10:55:00]：已统一同步 `ui.lua`、`completion.lua`、`ai.lua` 与 `telemetry.lua` 浮窗标题按键提示为 `<M-h/j/k/l>` 并通过全量回归验证。
  - **追问** [x] #F2 [2026-12-30 11:13:50] 是否已确认所有上下文窗口已经完整适配了M-h/j/k/l滚动？尤其是左右滚动？
    - **处理** [2026-12-30 11:22:00]：已逐窗审计并修复 `ui.pan_float`（`virtualedit="all"`、行内 gutter 宽度、未重绘 `botline`、去除嵌套重复定义）、Follow-up `on_pan_ref`、`ai_chat` 历史区 `<M-h>/<M-l>` 及 `lsp.lua` `nowrite`/`previewwindow`，通过全量回归验证。
- [x] `#154` [2026-12-30 11:10:49] (`done`, 更新于 2026-12-30 11:29:10, `ft=inkstone_help`): <leader>al有时无法正常弹出，虽然编辑缓冲区明显有ai提示说明；另外如果当前缓冲区没有提示，但是其它缓冲区或者文件有，会影响弹出吗？
  - **处理说明**：已修复 `ai.lua` 两处根因并补充 `ai_store.get_all_file_records(root)`：① 打开 `<leader>al` 前先从 `InkstoneAi` 命名空间恢复实时诊断（覆盖 `:InkstoneReload` 或未落盘导致 `buf_state` 为空但编辑区仍有提示的场景）；② 按当前缓冲区根目录判断 `review_findings` 归属，避免其他工作区根的 `review_findings` 误遮蔽当前缓冲区。跨缓冲区行为说明：当前缓冲区有建议时优先展示当前缓冲区（可按 `S` 切换全范围）；当前缓冲区为空时，自动依次回退到同工作区 `review_findings`、其他已加载缓冲区、已持久化工作区文件（`ai_store`），以及兜底其他已打开缓冲区的建议（不会因为当前缓冲区没有提示而无法弹出）。已在 `verify_ai.lua` 补齐三组回归断言并通过 `./nvim/tests/run.sh`。
  - **历史** [2026-12-30 11:10:49] 提出: <leader>al有时无法正常弹出，虽然编辑缓冲区明显有ai提示说明；另外如果当前缓冲区没有提示，但是其它缓冲区或者文件有，会影响弹出吗？
  - **历史** [2026-12-30 11:10:49] 修复: 已修复 `ai.lua` 两处根因并补充 `ai_store.get_all_file_records(root)`：① 打开 `<leader>al` 前先从 `InkstoneAi` 命名空间恢复实时诊断（覆盖 `:InkstoneReload` 或未落盘导致 `buf_state` 为空但编辑区仍有提示的场景）；② 按当前缓冲区根目录判断 `review_findings` 归属，避免其他工作区根的 `review_findings` 误遮蔽当前缓冲区。跨缓冲区行为说明：当前缓冲区有建议时优先展示当前缓冲区（可按 `S` 切换全范围）；当前缓冲区为空时，自动依次回退到同工作区 `review_findings`、其他已加载缓冲区、已持久化工作区文件（`ai_store`），以及兜底其他已打开缓冲区的建议（不会因为当前缓冲区没有提示而无法弹出）。已在 `verify_ai.lua` 补齐三组回归断言并通过 `./nvim/tests/run.sh`。
- [x] `#150` [2026-12-30 09:03:55] (`done`, 更新于 2026-12-30 10:40:20, `ft=inkstone_help`): 在kaiju插件中打开的term子窗口中打开的nvim也被误认为是插件中运行，无法正常退出
  - **处理说明**：`nvim/kaiju/plugin.go` 不再向子进程注入 `KAIJU_EMBEDDED=1`（仅通过 RPC 在根嵌入实例设置 `vim.g.inkstone_kaiju_embedded = true`），`desktop.go` 过滤继承的 `KAIJU_EMBEDDED`；`kaiju.lua` 仅以 `vim.g.inkstone_kaiju_embedded == true` 判断嵌入模式，并对旧二进制残留的 `KAIJU_EMBEDDED=1` 立即清空且在 `NVIM` 环境变量存在（终端嵌套子 `nvim`）时拒绝启用末窗保护。已补齐 `verify_kaiju.lua` 回归断言。
  - **历史** [2026-12-30 09:03:55] 提出: 在kaiju插件中打开的term子窗口中打开的nvim也被误认为是插件中运行，无法正常退出
  - **历史** [2026-12-30 09:03:55] 修复: `nvim/kaiju/plugin.go` 不再向子进程注入 `KAIJU_EMBEDDED=1`（仅通过 RPC 在根嵌入实例设置 `vim.g.inkstone_kaiju_embedded = true`），`desktop.go` 过滤继承的 `KAIJU_EMBEDDED`；`kaiju.lua` 仅以 `vim.g.inkstone_kaiju_embedded == true` 判断嵌入模式，并对旧二进制残留的 `KAIJU_EMBEDDED=1` 立即清空且在 `NVIM` 环境变量存在（终端嵌套子 `nvim`）时拒绝启用末窗保护。已补齐 `verify_kaiju.lua` 回归断言。
- [x] `#147` [2026-12-30 08:43:26] (`done`, 更新于 2026-12-30 09:16:51, `ft=inkstone_help`): 状态栏缺少Kaiju sync动画提示；注意后台活动均需在状态栏有相应的动画提示，可将其作为设计准则
  - **处理说明**：在 `inkstone.lua` 新增 `InkstoneKaijuSyncBusy`，在 `kaiju.lua` 暴露 `is_syncing()` 并在启动/结束/清理时调用 `statusline.notify_activity_change()`，在 `statusline.lua` 的 `query_ai_activity()`/`ai_activity_pills()` 接入错相 `KaijuSync` 旋转动画；已将该准则写入 `AGENTS.md` 与 `nvim/DESIGN.md`，并在 `verify_kaiju.lua` 补齐动画显示与清理断言。
  - **历史** [2026-12-30 08:43:26] 提出: 状态栏缺少Kaiju sync动画提示；注意后台活动均需在状态栏有相应的动画提示，可将其作为设计准则
  - **历史** [2026-12-30 08:43:26] 修复: 在 `inkstone.lua` 新增 `InkstoneKaijuSyncBusy`，在 `kaiju.lua` 暴露 `is_syncing()` 并在启动/结束/清理时调用 `statusline.notify_activity_change()`，在 `statusline.lua` 的 `query_ai_activity()`/`ai_activity_pills()` 接入错相 `KaijuSync` 旋转动画；已将该准则写入 `AGENTS.md` 与 `nvim/DESIGN.md`，并在 `verify_kaiju.lua` 补齐动画显示与清理断言。
- [x] `#149` [2026-12-30 08:49:10] (`done`, 更新于 2026-12-30 09:07:25, `ft=inkstone_help`): 状态栏中不用再额外浪费空间说明j/k、gg/G移动这样的常规按键
  - **处理说明**：清理 `statusline.lua`、`telemetry.lua`、`org.lua`、`picker.lua`、`ai_chat.lua`、`ui.lua`、`ai.lua` 状态栏提示中的常规移动键（`j/k`、`gg/G`、`h/j/k/l`），保留 `Up/Down` 滚相邻窗、`<M-h/j/k/l>` 滚预览、`<C-n>/<C-p>` 与 `<C-f>/<C-b>` 等非平凡快捷键；已将精简原则写入 `AGENTS.md` 并在 `verify_feedback.lua` 补齐断言。
  - **历史** [2026-12-30 08:49:10] 提出: 状态栏中不用再额外浪费空间说明j/k、gg/G移动这样的常规按键
  - **历史** [2026-12-30 08:49:10] 修复: 清理 `statusline.lua`、`telemetry.lua`、`org.lua`、`picker.lua`、`ai_chat.lua`、`ui.lua`、`ai.lua` 状态栏提示中的常规移动键（`j/k`、`gg/G`、`h/j/k/l`），保留 `Up/Down` 滚相邻窗、`<M-h/j/k/l>` 滚预览、`<C-n>/<C-p>` 与 `<C-f>/<C-b>` 等非平凡快捷键；已将精简原则写入 `AGENTS.md` 并在 `verify_feedback.lua` 补齐断言。
- [x] `#146` [2026-12-28 12:13:56] (`done`, 更新于 2026-12-28 19:54:32, `ft=inkstone_help`): telemetry数据来源无需考虑脱敏，优先考虑修复、改进效果
  - **处理说明**：关联 #123。后续诊断样本不再脱敏，已同步采集、自诊及文档，并验证路径和原始错误可回读。
  - **历史** [2026-12-28 12:13:56] 提出: telemetry数据来源无需考虑脱敏，优先考虑修复、改进效果
  - **历史** [2026-12-28 12:13:56] 修复: 关联 #123。后续诊断样本不再脱敏，已同步采集、自诊及文档，并验证路径和原始错误可回读。
- [x] `#143` [2026-12-28 09:40:06] (`done`, 更新于 2026-12-28 10:21:39, `ft=inkstone_help`): grr/<leader>fd/<leader>fg应在预览浮窗中高亮与当前选中条目相关的代码行，其它类似情况也应这样处理
  - **处理说明**：关联 #117。已验证 grr 多引用、<leader>fd 诊断范围与 <leader>fg 正则结果的定位。
  - **历史** [2026-12-28 09:40:06] 提出: grr/<leader>fd/<leader>fg应在预览浮窗中高亮与当前选中条目相关的代码行，其它类似情况也应这样处理
  - **历史** [2026-12-28 09:40:06] 修复: 关联 #117。已验证 grr 多引用、<leader>fd 诊断范围与 <leader>fg 正则结果的定位。
- [x] `#144` [2026-12-28 09:52:15] (`done`, 更新于 2026-12-28 10:20:30, `ft=inkstone_help`): <leader>al面板需要再大一些，目前有些拥挤
  - **处理说明**：扩大 <leader>al 建议面板及详情区域，窄屏仍按可用空间布局。已在 120x36 窗口验证尺寸和边界。
  - **历史** [2026-12-28 09:52:15] 提出: <leader>al面板需要再大一些，目前有些拥挤
  - **历史** [2026-12-28 09:52:15] 修复: 扩大 <leader>al 建议面板及详情区域，窄屏仍按可用空间布局。已在 120x36 窗口验证尺寸和边界。
- [x] `#145` [2026-12-28 10:04:58] (`done`, 更新于 2026-12-28 10:20:05, `ft=inkstone_help`): <leader>am弹窗时，状态栏现实了c-x/c-v这样不符合当前上下文的快捷键，检查并清理；后续更新功能要注意状态栏提示快捷键的准确性
  - **处理说明**：<leader>am 隐藏分屏和预览提示。Picker 在普通和插入模式下按实际功能生成提示与映射，已验证分屏键不会误选模型。
  - **历史** [2026-12-28 10:04:58] 提出: <leader>am弹窗时，状态栏现实了c-x/c-v这样不符合当前上下文的快捷键，检查并清理；后续更新功能要注意状态栏提示快捷键的准确性
  - **历史** [2026-12-28 10:04:58] 修复: <leader>am 隐藏分屏和预览提示。Picker 在普通和插入模式下按实际功能生成提示与映射，已验证分屏键不会误选模型。
- [x] `#142` [2026-12-27 20:49:03] (`done`, 更新于 2026-12-28 10:00:55, `ft=inkstone_help`): fuzzy picker的下列功能意义有限，请判断是否可以删除精简：<br>1. <leader>fc/fk: 已经有<leader>:和<leader>?了<br>2. <leader>fd：已经有<leader>al了<br>3. <leader>fh/fp: 用处不大
  - **处理说明**：移除 <leader>fc/fk/fh/fp、命令别名与上次选择器快照。命令使用 <leader>:，快捷键参考 <leader>? 或 :map，帮助使用 :help。已验证四项映射与速查项移除。按命名空间过滤 <leader>fd，仅列出所有缓冲区的非 AI 诊断。<leader>al 管理 AI 建议，<leader>d 显示当前行全部来源。已通过同一行混合诊断的三组按键回归。
  - **历史** [2026-12-27 20:49:03] 提出: fuzzy picker的下列功能意义有限，请判断是否可以删除精简：<br>1. <leader>fc/fk: 已经有<leader>:和<leader>?了<br>2. <leader>fd：已经有<leader>al了<br>3. <leader>fh/fp: 用处不大
  - **历史** [2026-12-27 20:49:03] 修复: 移除 <leader>fc/fk/fh/fp、命令别名与上次选择器快照。命令使用 <leader>:，快捷键参考 <leader>? 或 :map，帮助使用 :help。保留 <leader>fd 聚合全部缓冲区诊断，<leader>al 仅管理 AI 建议。已验证四项映射与速查项移除，并用非 AI 诊断验证 fd。
  - **历史** [2026-12-28 09:50:23] 修复: 按命名空间过滤 <leader>fd，仅列出所有缓冲区的非 AI 诊断。<leader>al 管理 AI 建议，<leader>d 显示当前行全部来源。已通过同一行混合诊断的三组按键回归。
- [x] `#141` [2026-12-27 20:11:40] (`done`, 更新于 2026-12-27 20:26:25, `ft=inkstone_help`): agenda/feedback/context-tray面板中的上下移动应直接在各条目间跳转，而不是可以移动到任意行
  - **处理说明**：随 #111 处理，三个面板均已通过按条目上下移动的无头按键回归。
  - **历史** [2026-12-27 20:11:40] 提出: agenda/feedback/context-tray面板中的上下移动应直接在各条目间跳转，而不是可以移动到任意行
  - **历史** [2026-12-27 20:11:40] 修复: 随 #111 处理，三个面板均已通过按条目上下移动的无头按键回归。
- [x] `#134` [2026-12-27 11:05:28] (`done`, 更新于 2026-12-27 19:37:23, `ft=inkstone_help`): cheatsheat/org-agenda/feedback等支持鼠标滚动的弹窗，没有正确限制滚动偏移，导致滚动到底时出现大量空白
  - **处理说明**：关联 #95。公共滚动逻辑限制末页偏移，已用 headless 浮窗验证。
  - **历史** [2026-12-27 11:05:28] 提出: cheatsheat/org-agenda/feedback等支持鼠标滚动的弹窗，没有正确限制滚动偏移，导致滚动到底时出现大量空白
  - **历史** [2026-12-27 11:05:28] 修复: 关联 #95。公共滚动逻辑限制末页偏移，已用 headless 浮窗验证。
- [x] `#140` [2026-12-27 18:45:43] (`done`, 更新于 2026-12-27 19:18:01, `ft=inkstone_help`): 指令搜索面板、fuzzy搜索面板、模型设置面板中可以用鼠标强制将焦点转移到非输入栏，导致无法再正常通过esc推出面板。请一起排查还有没有其它带有输入栏的弹窗存在该交互bug
  - **处理说明**：关联 #110。模拟点击结果与预览后测试 Esc 恢复原窗口，图形前端仍请实际验收。
  - **历史** [2026-12-27 18:45:43] 提出: 指令搜索面板、fuzzy搜索面板、模型设置面板中可以用鼠标强制将焦点转移到非输入栏，导致无法再正常通过esc推出面板。请一起排查还有没有其它带有输入栏的弹窗存在该交互bug
  - **历史** [2026-12-27 18:45:43] 修复: 关联 #110。模拟点击结果与预览后测试 Esc 恢复原窗口，图形前端仍请实际验收。
- [x] `#136` [2026-12-27 13:48:44] (`done`, 更新于 2026-12-27 18:47:46, `ft=inkstone_agent_term`): 重开 Neovim 后 Dev 抽屉误恢复了自动审查会话
  - **处理说明**：按当前账号、Dev 工作目录和 Codex 终端来源筛选最近更新的主会话，按 UUID 续聊。已通过本机索引核对上次 Dev 会话，隔离回归覆盖分页、跳过自动审查及子任务、无历史新建和取消过期查询，五套测试均通过。
  - **历史** [2026-12-27 13:48:44] 提出: 重开 Neovim 后 Dev 抽屉误恢复了自动审查会话
  - **历史** [2026-12-27 13:48:44] 修复: 按当前账号、Dev 工作目录和 Codex 终端来源筛选最近更新的主会话，按 UUID 续聊。已通过本机索引核对上次 Dev 会话，隔离回归覆盖分页、跳过自动审查及子任务、无历史新建和取消过期查询，五套测试均通过。
- [x] `#138` [2026-12-27 14:02:26] (`done`, 更新于 2026-12-27 18:47:28, `ft=lua`): AI 代码与测试文件按功能命名，配额查询集中适配不同后端
  - **处理说明**：`ai_quota.lua` 统一配额来源、解析和模型匹配，`ai_app_server.lua` 复用查询协议，测试入口改为 `verify_ai.lua`。验证了两种内置后端、显式命令覆盖、切换后端的缓存隔离和未知后端降级，五套隔离回归通过。
  - **历史** [2026-12-27 14:02:26] 提出: AI 代码与测试文件按功能命名，配额查询集中适配不同后端
  - **历史** [2026-12-27 14:02:26] 修复: `ai_quota.lua` 统一配额来源、解析和模型匹配，`ai_app_server.lua` 复用查询协议，测试入口改为 `verify_ai.lua`。验证了两种内置后端、显式命令覆盖、切换后端的缓存隔离和未知后端降级，五套隔离回归通过。
- [x] `#139` [2026-12-27 14:17:12] (`done`, 更新于 2026-12-27 18:47:04, `ft=lua`): 调整 Inkstone 默认模型为 gpt-6.3-astra[medium]
  - **处理说明**：新聊天、分析、审查和反馈诊断默认使用 `gpt-6.3-astra[medium]`，保留显式配置和已有会话选模。已核对本机 Codex 模型缓存，模拟验证优先选用 medium 和模型缺失时回退，五套隔离回归通过。
  - **历史** [2026-12-27 14:17:12] 提出: 调整 Inkstone 默认模型为 gpt-6.3-astra[medium]
  - **历史** [2026-12-27 14:17:12] 修复: 新聊天、分析、审查和反馈诊断默认使用 `gpt-6.3-astra[medium]`，保留显式配置和已有会话选模。已核对本机 Codex 模型缓存，模拟验证优先选用 medium 和模型缺失时回退，五套隔离回归通过。
- [x] `#137` [2026-12-27 13:56:07] (`done`, 更新于 2026-12-27 18:38:33, `ft=inkstone_dir`): 用 `:e <dir>` 独立浏览时需要 `../` 返回上级，项目树保留固定根目录
  - **处理说明**：左侧项目树和独立目录页都在路径下方显示 `../`。回车或 `-` 返回上级，`g<CR>` 进入子目录。各视图独立切换，不改变工作目录。
  - **追问** [x] #F1 [2026-12-27 14:20:26] 我现在已经在左侧打开了nvim目录，很显然，没有出现父目录选项../
    - **处理** [2026-12-27 14:20:26]：移除侧栏隐藏父目录和禁用导航键的限制。已在左侧打开 nvim 目录并从屏幕读回 `../`，验证热重载、返回上级、进入子目录和焦点保持，五套隔离回归通过。
  - **追问** [x] #F2 [2026-12-27 18:35:21] 重新打开 Vim 后，左侧打开 ./nvim 仍看不到 ../。
    - **处理** [2026-12-27 18:35:21]：现场确认左窗是 Neovim 内置 directory。修复与 nvim.dir 的接管冲突，支持热重载接管已有目录页。已在本机运行中的左窗读回 ../，右侧 Dev 和工作目录保留。新增 VimEnter 后启动、分屏和重载回归，六套隔离测试通过。
- [x] `#135` [2026-12-27 13:39:25] (`done`, 更新于 2026-12-27 18:38:26, `ft=inkstone_help`): 通过 Codex 补充 ACP 账户配额查询
  - **处理说明**：`:AI status` 通过 Codex App Server 查询各窗口用量与本地重置时间，按 R 强刷，状态栏显示主额度最低剩余比例。已用本机账户验证 5 小时和每周配额，五套隔离回归通过。
  - **历史** [2026-12-27 13:39:25] 提出: 通过 Codex 补充 ACP 账户配额查询
  - **历史** [2026-12-27 13:39:25] 修复: `:AI status` 通过 Codex App Server 查询各窗口用量与本地重置时间，按 R 强刷，状态栏显示主额度最低剩余比例。已用本机账户验证 5 小时和每周配额，五套隔离回归通过。
- [x] `#126` [2026-12-25 13:18:34] (`done`, 更新于 2026-12-25 16:21:39, `ft=inkstone_help`): ai: chat会话发出的问题无法像agy一样撤回，也不支持alt换行编辑
  - **处理说明**：`ai_chat.lua` 为输入框绑定 `<M-CR>`/`<A-CR>` 插入换行并新增 `sync_input_height()` 动态伸缩 `1..6` 行（提交/草稿/历史同步支持多行）；新增 `M.recall_last_message()`（Normal `u`）撤回上一条问题回填输入框、移除对应轮次并解绑 `acp_sid`；已在 `verify_ai.lua` 补齐断言。
  - **追问** [x] #F1 [2026-12-25 14:53:13] 换行后无法退格；回到normal模式再撤回太麻烦，建议直接用ctrl-u
    - **处理** [2026-12-25 15:18:00]：依赖 `ui.lua` `attach_readline()` 多行 `<BS>`/`<Del>` 并行，并在 `ai_chat.lua` 传入 `skip={ ["<C-u>"]=true }` + `on_change` 联动 `sync_input_height()` 与草稿保存，在 `input_buf` 的 Insert/Normal 模式直接绑定 `<C-u>` 撤回上一条提问（同时保留历史窗 Normal `<C-u>` 翻页与状态栏提示）；已在 `verify_ai.lua` 补齐断言。
  - **追问** [x] #F2 [2026-12-25 15:46:25] c-u应该只适用于插入模式；且已经收到响应的请求应该不能撤回；进入多行编辑后，ctrl-p/ctrl-n的功能应该切换为纵向移动光标；参考agy的多行编辑功能，ctrl-k应该可以删除空行
    - **处理** [2026-12-25 16:08:00]：`ai_chat.lua` 将 `<C-u>` 撤回限制为仅 Insert 模式；`recall_last_message()` 拦截已收到有效回复的轮次并提示无法撤回；`<C-p>`/`<C-n>` 在多行输入时改为纵向移动光标（单行保持历史切换）；`<C-k>` 复用 `ui.lua` 空行删除并联动 `sync_input_height()`；已在 `verify_ai.lua` 补齐断言。
- [x] `#130` [2026-12-25 15:26:03] (`done`, 更新于 2026-12-25 16:19:36, `ft=inkstone_help`): alt-n会导致大部分弹窗意外关闭
  - **处理说明**：`ui.lua` 在 `lock_float_keys()` 中统一于 `n/v/x/s/i` 模式拦截未显式重绑的 `<M-a>`..`<M-z>`/`<M-A>`..`<M-Z>`/`<M-0>`..`<M-9>`（防止终端 `ESC+n` 被拆解为 `<Esc>` 关闭浮窗），并在 `ui.confirm()` 中接入 `lock_float_keys(strict)`；已在 `verify_nvim.lua` 补齐 `float_win` 与 `ui.confirm` 断言。
  - **历史** [2026-12-25 15:26:03] 提出: alt-n会导致大部分弹窗意外关闭
  - **历史** [2026-12-25 15:26:03] 修复: `ui.lua` 在 `lock_float_keys()` 中统一于 `n/v/x/s/i` 模式拦截未显式重绑的 `<M-a>`..`<M-z>`/`<M-A>`..`<M-Z>`/`<M-0>`..`<M-9>`（防止终端 `ESC+n` 被拆解为 `<Esc>` 关闭浮窗），并在 `ui.confirm()` 中接入 `lock_float_keys(strict)`；已在 `verify_nvim.lua` 补齐 `float_win` 与 `ui.confirm` 断言。
- [x] `#131` [2026-12-25 15:28:53] (`done`, 更新于 2026-12-25 16:18:51, `ft=inkstone_help`): org agenda: 归档操作只限于整个子任务树，单个任务不适用；回退已归档任务时没有在org文件内正确追加空行
  - **处理说明**：`org.lua` Agenda `a` 拦截非标题任务（`kind ~= "heading"`）并提示仅支持归档标题子任务树（确认提示补充行数）；归档回退 `u` 在命中会话记录时原样保留 `orig_lines` 空行，从 `archive.md` 兜底恢复时仅移除归档附加的单个分隔空行并在紧邻下一标题或文末追加空行（直接插入 `restored` 以避免开窗 buffer 丢失空行）；已在 `verify_org.lua` 补齐断言。
  - **历史** [2026-12-25 15:28:53] 提出: org agenda: 归档操作只限于整个子任务树，单个任务不适用；回退已归档任务时没有在org文件内正确追加空行
  - **历史** [2026-12-25 15:28:53] 修复: `org.lua` Agenda `a` 拦截非标题任务（`kind ~= "heading"`）并提示仅支持归档标题子任务树（确认提示补充行数）；归档回退 `u` 在命中会话记录时原样保留 `orig_lines` 空行，从 `archive.md` 兜底恢复时仅移除归档附加的单个分隔空行并在紧邻下一标题或文末追加空行（直接插入 `restored` 以避免开窗 buffer 丢失空行）；已在 `verify_org.lua` 补齐断言。
- [x] `#124` [2026-12-25 13:06:23] (`done`, 更新于 2026-12-25 15:53:05, `ft=inkstone_help`): org: 编辑sched、due时间时，当sched晚于due时应该给出错误告警
  - **处理说明**：`org.lua` 新增 `_check_sched_vs_due()`，在 `date_input_validated()` 实时 footer 校验及 `<leader>nd`/`<leader>ns`/Agenda `d`/`s` 提交时检测 `@sched > @due` 并以 `ErrorMsg` 明确告警；已在 `verify_org.lua` 补齐断言。
  - **追问** [x] #F1 [2026-12-25 14:57:47] 校验不够及时，提交时未出现错误提示，下次打开才出现
    - **处理** [2026-12-25 15:18:00]：`org.lua` `date_input_validated()` 放宽浮窗最小宽度至 `66` 列完整展示报错、为 `attach_readline` 传入 `on_change=update_validation_footer` 并增加 `InsertEnter` 触发实时校验，`<CR>` 检测到 `@sched > @due` 时拦截提交并保持红字 footer 与 `ErrorMsg` 提示；`apply_date` 预填当前行已有日期并将直调/Agenda 错误提示改为 `vim.schedule` 输出避免被重绘冲掉；已在 `verify_org.lua` 补齐断言。
- [x] `#125` [2026-12-25 13:09:46] (`done`, 更新于 2026-12-25 14:59:31, `ft=inkstone_help`): normal模式下无法通过c-i/c-o在编辑缓冲区和dev ai会话之间切换
  - **处理说明**：`core/keymaps.lua` 将 `<C-o>/<C-i>/<C-t>` 改为原生 `<Cmd>` 映射（修复 `vim.cmd("normal! \t")` 把 `<C-i>` 当空白吞掉导致跳转失效的问题），并在终端 buffer 内跳过 `zz`；已在 `verify_agent_term.lua` 补齐往返断言。
  - **历史** [2026-12-25 13:09:46] 提出: normal模式下无法通过c-i/c-o在编辑缓冲区和dev ai会话之间切换
  - **历史** [2026-12-25 13:09:46] 修复: `core/keymaps.lua` 将 `<C-o>/<C-i>/<C-t>` 改为原生 `<Cmd>` 映射（修复 `vim.cmd("normal! \t")` 把 `<C-i>` 当空白吞掉导致跳转失效的问题），并在终端 buffer 内跳过 `zz`；已在 `verify_agent_term.lua` 补齐往返断言。
- [x] `#121` [2026-12-25 11:21:02] (`done`, 更新于 2026-12-25 14:54:39, `ft=inkstone_help`): 代码、文件编辑缓冲区中，进入insert模式后光标要进行闪烁，参考当前:InkstoneDev体验
  - **处理说明**：`core/options.lua` 新增原生 `opt.guicursor`（`i-ci-ve`/`r-cr-o`/`t` 启用 `blinkwait300-blinkoff450-blinkon450`，Normal/Visual 保持稳态方块）；`init.lua` 将 `inkstone.core.options` 加入 `:InkstoneReload` 核心重载并移除 `cleanup_legacy_cursor_anim()` 中的 `set guicursor&`；已在 `verify_nvim.lua` 补齐断言。
  - **追问** [x] #F1 [2026-12-25 13:44:59] 实现不成功，插入模式下没有看到光标闪烁
    - **处理** [2026-12-25 14:00:00]：缩短等待时间并将亮暗周期调整为更明显的 `blinkwait300-blinkoff450-blinkon450`，且 `:InkstoneReload` 现已重载 `core.options` 并停止重置 `guicursor&`。
- [x] `#127` [2026-12-25 13:30:10] (`done`, 更新于 2026-12-25 14:51:03, `ft=inkstone_help`): org: 每次重新打开agenda应清空undo操作，避免意外回退
  - **处理说明**：`org.lua` `M.open_agenda()` 打开时重置 `agenda_state.undo_stack = {}`；已在 `verify_org.lua` 补齐断言。
  - **历史** [2026-12-25 13:30:10] 提出: org: 每次重新打开agenda应清空undo操作，避免意外回退
  - **历史** [2026-12-25 13:30:10] 修复: `org.lua` `M.open_agenda()` 打开时重置 `agenda_state.undo_stack = {}`；已在 `verify_org.lua` 补齐断言。
- [x] `#122` [2026-12-25 12:46:39] (`done`, 更新于 2026-12-25 14:00:00, `ft=inkstone_help`): 进入:InkstoneNote时光标处于normal模式，没有意义；另外保留上次编辑的草稿
  - **处理说明**：已合并至 #61
  - **历史** [2026-12-25 12:46:39] 提出: 进入:InkstoneNote时光标处于normal模式，没有意义；另外保留上次编辑的草稿
  - **历史** [2026-12-25 14:00:00] 修复: 已合并至 #61
- [x] `#120` [2026-12-25 11:19:04] (`done`, 更新于 2026-12-25 13:49:39, `ft=inkstone_help`): ai: 当dev会话全屏时，即使光标当前已经位于dev会话中了，状态栏仍然在提示有新dev响应，明显冗余；其它提示也要注意类似问题
  - **处理说明**：`agent_term.lua` 新增 `is_focused()` 并在 `has_unread_reply()`/`schedule_activity_idle()` 中抑制当前聚焦窗口的 `! Dev新回复`（同时修复 `resolve_term_win()` 校验 buffer）；`telemetry.lua` 新增 `is_panel_open()` 并在打开/关闭 Feedback 面板时刷新状态栏，`statusline.lua` 在面板打开期间抑制冗余的 `! Bug/改进` 与 `? 待确认` 提醒；`ai_chat.lua` 在打开并查看当前会话时同步清除未读；已在 `verify_agent_term.lua`/`verify_telemetry.lua` 补齐断言。
  - **历史** [2026-12-25 11:19:04] 提出: ai: 当dev会话全屏时，即使光标当前已经位于dev会话中了，状态栏仍然在提示有新dev响应，明显冗余；其它提示也要注意类似问题
  - **历史** [2026-12-25 11:19:04] 修复: `agent_term.lua` 新增 `is_focused()` 并在 `has_unread_reply()`/`schedule_activity_idle()` 中抑制当前聚焦窗口的 `! Dev新回复`（同时修复 `resolve_term_win()` 校验 buffer）；`telemetry.lua` 新增 `is_panel_open()` 并在打开/关闭 Feedback 面板时刷新状态栏，`statusline.lua` 在面板打开期间抑制冗余的 `! Bug/改进` 与 `? 待确认` 提醒；`ai_chat.lua` 在打开并查看当前会话时同步清除未读；已在 `verify_agent_term.lua`/`verify_telemetry.lua` 补齐断言。
- [x] `#119` [2026-12-25 11:05:49] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): 命令面板中搜索指令时应该优先显示不携带子命令的指令，添加空格后再匹配显示携带子命令的指令，支持不完整的输入（指令各部分独立模糊匹配）
  - **处理说明**：已合并至 #60
  - **历史** [2026-12-25 11:05:49] 提出: 命令面板中搜索指令时应该优先显示不携带子命令的指令，添加空格后再匹配显示携带子命令的指令，支持不完整的输入（指令各部分独立模糊匹配）
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #60
- [x] `#118` [2026-12-25 10:54:28] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): org: 提升输入智能。在任务后方输入[/]后应该自动根据子任务情况刷新整理完成进度；在插入编辑新任务时可通过tab/shift-tab调整任务层级，同步刷新父任务完成进度；在任务行首输入- []后应当自动将其调整为- [ ]这样的合法格式
  - **处理说明**：已合并至 #59
  - **历史** [2026-12-25 10:54:28] 提出: org: 提升输入智能。在任务后方输入[/]后应该自动根据子任务情况刷新整理完成进度；在插入编辑新任务时可通过tab/shift-tab调整任务层级，同步刷新父任务完成进度；在任务行首输入- []后应当自动将其调整为- [ ]这样的合法格式
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #59
- [x] `#116` [2026-12-25 10:36:09] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): 在弹出面板内通过tab切换数据视图时应该保留上一次的光标位置
  - **处理说明**：已合并至 #58
  - **历史** [2026-12-25 10:36:09] 提出: 在弹出面板内通过tab切换数据视图时应该保留上一次的光标位置
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #58
- [x] `#115` [2026-12-25 10:16:48] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): 模态弹窗打开后应屏蔽不响应与当前功能无关的快捷按键，比如ctrl-p总是会唤出fuzzy文件搜索弹窗
  - **处理说明**：已合并至 #57
  - **历史** [2026-12-25 10:16:48] 提出: 模态弹窗打开后应屏蔽不响应与当前功能无关的快捷按键，比如ctrl-p总是会唤出fuzzy文件搜索弹窗
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #57
- [x] `#114` [2026-12-25 10:11:43] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): ai: 打开了refactor启动窗口后esc仍然启动了分析任务；refactor结果缓冲区应该为只读模式，只允许normal光标移动
  - **处理说明**：已合并至 #56
  - **历史** [2026-12-25 10:11:43] 提出: ai: 打开了refactor启动窗口后esc仍然启动了分析任务；refactor结果缓冲区应该为只读模式，只允许normal光标移动
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #56
- [x] `#113` [2026-12-25 09:58:16] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): org: agenda中为显示任务的sched状态，也没有快捷键进行添加（建议用s，命令也改为<leader>as），同步按键调整c-s（命令改为<leader>aS）
  - **处理说明**：已合并至 #55
  - **历史** [2026-12-25 09:58:16] 提出: org: agenda中为显示任务的sched状态，也没有快捷键进行添加（建议用s，命令也改为<leader>as），同步按键调整c-s（命令改为<leader>aS）
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #55
- [x] `#112` [2026-12-25 09:38:43] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): ai: 当dev会话窗口占据全屏时，通过c-o从代码编辑缓冲区跳回到dev会话会导致输入栏居中
  - **处理说明**：已合并至 #54
  - **历史** [2026-12-25 09:38:43] 提出: ai: 当dev会话窗口占据全屏时，通过c-o从代码编辑缓冲区跳回到dev会话会导致输入栏居中
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #54
- [x] `#111` [2026-12-25 09:32:56] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): ai: 切换chat会话时不应导致旧会话的响应被取消中断，并且在多会话列表有未读新响应的会话需要闪烁
  - **处理说明**：已合并至 #53
  - **历史** [2026-12-25 09:32:56] 提出: ai: 切换chat会话时不应导致旧会话的响应被取消中断，并且在多会话列表有未读新响应的会话需要闪烁
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #53
- [x] `#110` [2026-12-25 09:25:06] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): ai: 全局命令'AI context'用处不大，正常应该去聊天会话中设置指定会话的上下文注入项
  - **处理说明**：已合并至 #52
  - **历史** [2026-12-25 09:25:06] 提出: ai: 全局命令'AI context'用处不大，正常应该去聊天会话中设置指定会话的上下文注入项
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #52
- [x] `#109` [2026-12-25 08:50:51] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): org: 当sync时在状态栏应该展示动画，而不是简单的ORG:sync标识，完成后在底部给出同步结果，包括diff统计
  - **处理说明**：已合并至 #51
  - **历史** [2026-12-25 08:50:51] 提出: org: 当sync时在状态栏应该展示动画，而不是简单的ORG:sync标识，完成后在底部给出同步结果，包括diff统计
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #51
- [x] `#108` [2026-12-25 08:47:42] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): org: capture的任务中的代码引用无法跳转
  - **处理说明**：已合并至 #50
  - **历史** [2026-12-25 08:47:42] 提出: org: capture的任务中的代码引用无法跳转
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #50
- [x] `#107` [2026-12-25 08:42:41] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): org: 检查u回退影响的内容，如果与子树归档相关联，则临时禁止u操作并提示需通過<leader>nU回退归档
  - **处理说明**：已合并至 #49
  - **历史** [2026-12-25 08:42:41] 提出: org: 检查u回退影响的内容，如果与子树归档相关联，则临时禁止u操作并提示需通過<leader>nU回退归档
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #49
- [x] `#106` [2026-12-25 08:40:41] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): feedback: 问题描述编辑区无法通过c-/回退修改
  - **处理说明**：已合并至 #48
  - **历史** [2026-12-25 08:40:41] 提出: feedback: 问题描述编辑区无法通过c-/回退修改
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #48
- [x] `#105` [2026-12-25 00:37:33] (`done`, 更新于 2026-12-25 12:19:00, `ft=inkstone_help`): ai: 已经应用了某条ai建议后，在代码编辑中通过u回退修改时应该判断回退的内容是否与某个ai建议关联，如果相关联应该同步回退ai建议的应用状态，并在底部进行提示
  - **处理说明**：已合并至 #47
  - **历史** [2026-12-25 00:37:33] 提出: ai: 已经应用了某条ai建议后，在代码编辑中通过u回退修改时应该判断回退的内容是否与某个ai建议关联，如果相关联应该同步回退ai建议的应用状态，并在底部进行提示
  - **历史** [2026-12-25 12:19:00] 修复: 已合并至 #47
- [x] `#104` [2026-12-24 20:59:24] (`done`, 更新于 2026-12-24 22:41:05, `ft=inkstone_help`): ai: chat多会话面板列出多个会话时没有注意列对齐，如果会话名称过长可以省略多余字符（最多显示10个字符）
  - **处理说明**：`ai_chat.lua` 新增 `fit_chars()`（清理控制空白、超 30 字符截断为前 27 字符 + 纯 ASCII `...`，避免东亚歧义宽 `…` 错位，同时放宽会话标题存储上限至 40 字符）与 `pad_display()` 按 `strdisplaywidth` 动态计算各列宽度对齐，`●` 后增加双空格防止歧义宽贴紧 `#id`，弹窗宽度按最长行动态自适应（`68..132` 列）、分隔线宽度同步匹配；`telemetry.lua` 将 `Unmatched <Space>:` 与 Markdown 摘要中的 `×` 统一改为纯 ASCII ` (xN)` 并分项高亮；在 `verify_ai.lua`、`verify_telemetry.lua` 补齐断言。
  - **历史** [2026-12-24 20:59:24] 提出: ai: chat多会话面板列出多个会话时没有注意列对齐，如果会话名称过长可以省略多余字符（最多显示10个字符）
  - **历史** [2026-12-24 20:59:24] 修复: `ai_chat.lua` 新增 `fit_chars()`（清理控制空白、超 20 字符截断为前 17 字符 + 纯 ASCII `...`，避免东亚歧义宽 `…` 错位，同时放宽会话标题存储上限至 40 字符）与 `pad_display()` 按 `strdisplaywidth` 动态计算各列宽度对齐，`●` 后增加双空格防止歧义宽贴紧 `#id`，弹窗最大宽度放宽至 116、分隔线宽度随窗体自适应；`telemetry.lua` 将 `Unmatched <Space>:` 与 Markdown 摘要中的 `×` 统一改为纯 ASCII ` (xN)` 并分项高亮；在 `verify_ai.lua`、`verify_telemetry.lua` 补齐断言。
- [x] `#102` [2026-12-24 19:53:51] (`done`, 更新于 2026-12-24 20:59:10, `ft=inkstone_help`): ai: 当dev/chat会话结束并产生了回复且相应窗口未打开时，在状态栏给出给出较为醒目的通知
  - **处理说明**：`colors/inkstone.lua` 新增高对比琥珀色高亮组 `InkstoneAiNotify`；`ai_chat.lua` 在隐藏状态下收到非取消/非错误/非空回复时置位未读标记，打开窗口自动清除；`agent_term.lua` 用 `attach_gen` 支持热重载重挂 `on_lines`，基于内容签名对比 + 空闲防抖（默认 `1200ms`，退出时立即检测）在抽屉隐藏产生新输出时置位未读标记，重开或聚焦自动清除；`statusline.lua` 纯内存渲染 `! Dev新回复` / `! Chat新回复` / `! Dev / Chat新回复`（同时覆盖常规编辑区与上下文面板）。
  - **追问** [x] #F1 [2026-12-24 20:37:53] 当chat和dev会话在运行时，应该在状态栏分别给出运行动画
    - **处理** [2026-12-24 20:42:00]：`colors/inkstone.lua` 新增 `InkstoneDevBusy` 与 `InkstoneChatBusy` 高亮组；`statusline.lua` 维护纯内存 120ms 动画定时器（按相位错开分别为 `Dev` / `Chat` 渲染独立 spinner，常规编辑区与上下文面板同步展示，对应通道运行中时不与新回复角标重复，热重载及退出时自动清理定时器）；`ai_chat.lua` 导出 `is_busy()` 并在 `ai.lua` 避免重复显示 `ACP:working`；`agent_term.lua` 导出 `is_busy()`，后台/失焦输出与 `send_text` 自动点亮 `Dev` 动画，前台聚焦时仅对多行/突发输出触发以免单字符敲击闪烁，隐藏时保持动画直至空闲转为 `! Dev新回复`。
  - **追问** [x] #F2 [2026-12-24 20:48:43] chat和dev都有新回复提示时，字体排版有点问题，第二个星号和后面的字好像挤到一起了；另外请添加闪烁效果以增加提醒的醒目性
    - **处理** [2026-12-24 20:52:00]：`statusline.lua` 移除易发生东亚歧义宽重叠的 `★`/`·` 符号，统一改为纯 ASCII `!` 前缀与 ` / ` 分隔（`! Dev新回复` / `! Chat新回复` / `! Dev / Chat新回复`）并在相邻角标间插入空格；`colors/inkstone.lua` 新增 `InkstoneAiNotifyDim` 高亮组，`statusline.lua` 通过纯内存定时器在 `InkstoneAiNotify` / `InkstoneAiNotifyDim` 间以 `600ms`（可通过 `vim.g.inkstone_notify_blink_ms` 调整）轻柔闪烁，读取后立即停止。
- [x] `#101` [2026-12-24 19:50:08] (`done`, 更新于 2026-12-24 20:44:54, `ft=inkstone_help`): org: 当光标位于表格中且处于normal模式时，tab按键会移往下一个cell，哪怕位于最后一列
  - **处理说明**：`org_parser.table_cell_step()` 新增 `opts.extend_col`（默认 `true` 保留 Insert `<Tab>` 新增列）；`org.lua` Normal 模式 `<Tab>`/`<S-Tab>` 传 `{ extend_col = false }`，位于最后一列时自动跳过分隔行并换行至下一行首格（末行循环至表头首格），不新增列。
  - **追问** [x] #F1 [2026-12-24 19:56:44] 同理，normal模式下ret按键会移往下一行的首个cell
    - **处理** [2026-12-24 20:15:00]：`org_parser.table_cell_step()` 新增 `opts.next_row` 分支跳过分隔行并定位至下一行首格（末行循环至表头首格、不增删行列）；`org.lua` 在 Markdown Normal 模式绑定 `<CR>`，表格行内触发 `next_row = true`，非表格行透传原生 `<CR>`（保留 `vim.v.count`）。
  - **追问** [x] #F2 [2026-12-24 20:36:58] 当位于表格最后一行时，ret不要回到第一行，直接移动到下一行（如果有），之后脱离表格范围恢复正常ret按键行为
    - **处理** [2026-12-24 20:42:00]：`org_parser.table_cell_step()` 的 `opts.next_row` 分支在表格最后一个非分隔行不再回绕到表头；若表格下方存在下一行则移至该行首个非空白字符（空行则为列 0），之后离开表格范围自然恢复原生 `<CR>`；若表格已位于 EOF 则停留在当前行。
- [x] `#103` [2026-12-24 20:05:11] (`done`, 更新于 2026-12-24 20:27:09, `ft=inkstone_help`): ai: dev会话可以通过c-p/c-n使用历史记录了，但chat会话仍然不行
  - **处理说明**：`init.lua` 将 `ai_context`/`ai_store`/`ai_chat` 加入 `reloadable_modules`（热重载不再跳过 `ai_chat.lua`）；`ai_chat.lua` 将会话/草稿/窗口/未读状态持久化至 `_G._inkstone_ai_chat_state` 并在 `setup()` 中重绑已打开窗口键位；修复 `TextChanged`/`TextChangedI` 异步触发误清 `hist_idx` 的问题（改为 `changedtick == hist_applied_tick` 精确比对）；`user_input_history()` 汇总当前工作区历史供新空会话 `<C-p>` 回溯。
  - **历史** [2026-12-24 20:05:11] 提出: ai: dev会话可以通过c-p/c-n使用历史记录了，但chat会话仍然不行
  - **历史** [2026-12-24 20:05:11] 修复: `init.lua` 将 `ai_context`/`ai_store`/`ai_chat` 加入 `reloadable_modules`（热重载不再跳过 `ai_chat.lua`）；`ai_chat.lua` 将会话/草稿/窗口/未读状态持久化至 `_G._inkstone_ai_chat_state` 并在 `setup()` 中重绑已打开窗口键位；修复 `TextChanged`/`TextChangedI` 异步触发误清 `hist_idx` 的问题（改为 `changedtick == hist_applied_tick` 精确比对）；`user_input_history()` 汇总当前工作区历史供新空会话 `<C-p>` 回溯。
- [x] `#95` [2026-12-24 18:44:37] (`done`, 更新于 2026-12-24 20:03:06, `ft=inkstone_help`): feedback: 不要再自动显示详情浮窗，通过K主动唤出
  - **处理说明**：`telemetry.lua` 禁用 Feedback 面板 `CursorMoved`/`BufEnter` 自动弹出详情浮窗（仅通过 `K` 主动开关，或在 `f`/`E` 填写追问时固定参考浮窗），光标移至其他行或操作/取消追问时自动关闭。
  - **追问** [x] #F1 [2026-12-24 19:00:39] 本情况下，在详情的末尾不用再提示归档、提出意见的按键说明（不适用）；此外敲击esc可用于消除详情弹窗，而不是直接退出feedback面板（agenda同样使用该情况）
    - **处理** [2026-12-24 19:16:00]：`telemetry.lua` 移除详情浮窗末尾不适用的归档/追问提示并在状态栏显示 `K/q/<Esc> 关详情`；`ui.attach_preview_scroll()` 支持传入 `close_preview_fn`，Feedback 与 Agenda 在详情浮窗打开时按 `<Esc>` 优先关闭详情浮窗而非退出面板。
  - **追问** [x] #F2 [2026-12-24 19:18:12] q按键也同esc
    - **处理** [2026-12-24 19:25:00]：`ui.attach_preview_scroll()` 将 `<Esc>` 与 `q` 统一包装为详情浮窗打开时优先关闭详情而不退出面板，Feedback 状态栏提示更新为 `K/q/<Esc> 关详情`。
  - **追问** [x] #F3 [2026-12-24 19:37:06] K唤出详情浮窗和f追加建议时，详情内容自动滚动到最后面
    - **处理** [2026-12-24 19:46:00]：`ui.lua` 新增 `M.scroll_to_bottom(win)`（复用 `compute_max_top()` 确保底部无空白），`telemetry.lua` `show_preview_for_cursor()` 在 `K` 详情与 `f`/`E` 参考浮窗打开时自动滚动到最后面。
- [x] `#98` [2026-12-24 19:32:10] (`done`, 更新于 2026-12-24 20:01:04, `ft=inkstone_help`): 统一agenda/feedback面板的切换按钮为tab（与cheatsheat相同）
  - **处理说明**：`org.lua` Agenda 将切换视图按键由 `A` 统一为 `<Tab>`（同步更新 `agenda_status_hints()` 与 `ORG.md`）；`telemetry.lua` Feedback 移除冗余 `a` 键仅保留 `<Tab>`（同步更新状态栏与提示文案）。
  - **历史** [2026-12-24 19:32:10] 提出: 统一agenda/feedback面板的切换按钮为tab（与cheatsheat相同）
  - **历史** [2026-12-24 19:32:10] 修复: `org.lua` Agenda 将切换视图按键由 `A` 统一为 `<Tab>`（同步更新 `agenda_status_hints()` 与 `ORG.md`）；`telemetry.lua` Feedback 移除冗余 `a` 键仅保留 `<Tab>`（同步更新状态栏与提示文案）。
- [x] `#99` [2026-12-24 19:34:47] (`done`, 更新于 2026-12-24 20:00:08, `ft=inkstone_help`): agenda/feedback中搜索产生的字符高亮不要波及到编辑缓冲区
  - **处理说明**：`colors/inkstone.lua` 新增透明 `InkstoneNoSearch` 高亮组；`ui.lua` 在 `push_modal()` 期间屏蔽背景窗口 `Search`/`CurSearch`/`IncSearch`，并在 `pop_modal()`/`prune_modals()` 退出最后一层 modal 时立即及延迟恢复原 `/` 寄存器与 `v:hlsearch` 状态。
  - **历史** [2026-12-24 19:34:47] 提出: agenda/feedback中搜索产生的字符高亮不要波及到编辑缓冲区
  - **历史** [2026-12-24 19:34:47] 修复: `colors/inkstone.lua` 新增透明 `InkstoneNoSearch` 高亮组；`ui.lua` 在 `push_modal()` 期间屏蔽背景窗口 `Search`/`CurSearch`/`IncSearch`，并在 `pop_modal()`/`prune_modals()` 退出最后一层 modal 时立即及延迟恢复原 `/` 寄存器与 `v:hlsearch` 状态。
- [x] `#100` [2026-12-24 19:38:56] (`done`, 更新于 2026-12-24 19:58:52, `ft=inkstone_help`): ai: dev/chat会话中支持c-p/c-n使用输入历史，类似bash
  - **处理说明**：`ai_chat.lua` 为 `input_buf` 增加 `<C-p>/<C-n>` 历史回溯（基于当前会话 `sess.history` 用户消息，自动暂存/恢复未发送草稿，编辑/发送后重置）；`agent_term.lua` 在 Terminal 模式绑定 `<C-p>/<C-n>` 发送 `<Up>/<Down>` 给 PTY 驱动 agy 历史并更新状态栏提示。
  - **历史** [2026-12-24 19:38:56] 提出: ai: dev/chat会话中支持c-p/c-n使用输入历史，类似bash
  - **历史** [2026-12-24 19:38:56] 修复: `ai_chat.lua` 为 `input_buf` 增加 `<C-p>/<C-n>` 历史回溯（基于当前会话 `sess.history` 用户消息，自动暂存/恢复未发送草稿，编辑/发送后重置）；`agent_term.lua` 在 Terminal 模式绑定 `<C-p>/<C-n>` 发送 `<Up>/<Down>` 给 PTY 驱动 agy 历史并更新状态栏提示。
- [x] `#97` [2026-12-24 19:07:08] (`done`, 更新于 2026-12-24 19:41:14, `ft=inkstone_help`): org: 当处于插入模式，且光标位于表格中时，回车会自动追加新的表格行
  - **处理说明**：`org.lua` 放宽 Markdown Insert `<CR>` 对表格行的列位置限制（行内任意单元格位置回车均在下方追加新表格行并跳过分隔行），追加后自动对齐表格并定位至新行首个单元格。
  - **追问** [x] #F1 [2026-12-24 19:20:00] 实现有问题，经测试回车没有生成新的一行
    - **处理** [2026-12-24 19:25:00]：根因是 `:InkstoneReload` 未对已打开的 Markdown buffer 重新绑定按键；`org.lua` `M.setup()` 现立即重绑所有已加载 Markdown buffer 并以 `attach_token` 在 `BufWinEnter` 兜底；`org_parser.format_table()` 保留缩进，Insert `<CR>` 改为单次原子更新并在 `verify_org.lua` 增加真实 Insert 模式（`i<CR>hello<Esc>`）回归测试。
- [x] `#92` [2026-12-24 17:44:20] (`done`, 更新于 2026-12-24 19:05:52, `ft=inkstone_help`): org: 在agenda中用K查看任务详情时，详情浮窗有时不会挨着光标所在位置，并且内容也不够完整
  - **处理说明**：`ui.lua` `place_preview_avoiding_cursor()` 优先使用 `vim.fn.screenpos()` 并紧贴光标行上下方定位（移除先落到底部面板外的逻辑）；`org.lua` `show_agenda_preview()` 补充读取完整任务正文/子树/子任务、父标题及 `@clock`/`@done`/`@archived`/`@src` 等元数据，支持 `<M-j>/<M-k>` 滚动与右侧滚动条。
  - **历史** [2026-12-24 17:44:20] 提出: org: 在agenda中用K查看任务详情时，详情浮窗有时不会挨着光标所在位置，并且内容也不够完整
  - **历史** [2026-12-24 17:44:20] 修复: `ui.lua` `place_preview_avoiding_cursor()` 优先使用 `vim.fn.screenpos()` 并紧贴光标行上下方定位（移除先落到底部面板外的逻辑）；`org.lua` `show_agenda_preview()` 补充读取完整任务正文/子树/子任务、父标题及 `@clock`/`@done`/`@archived`/`@src` 等元数据，支持 `<M-j>/<M-k>` 滚动与右侧滚动条。
- [x] `#93` [2026-12-24 18:39:24] (`done`, 更新于 2026-12-24 19:01:11, `ft=inkstone_help`): feedback面板中条目的详情内容过多时，支持通过M-j/M-k滚动查看；agenda的任务详情同样如此；以上操作可以作为一个基本操作体验，保持整体方案的一致性
  - **处理说明**：`ui.lua` 新增统一复用辅助 `M.attach_preview_scroll(buf, get_preview_win)` 并接入 `telemetry.lua` 与 `org.lua`，Feedback 与 Agenda 均支持 `<M-j>/<M-k>` 钳制滚动详情浮窗、右侧滚动条与状态栏动态提示；同步更新 `DESIGN.md` 规范约定。
  - **历史** [2026-12-24 18:39:24] 提出: feedback面板中条目的详情内容过多时，支持通过M-j/M-k滚动查看；agenda的任务详情同样如此；以上操作可以作为一个基本操作体验，保持整体方案的一致性
  - **历史** [2026-12-24 18:39:24] 修复: `ui.lua` 新增统一复用辅助 `M.attach_preview_scroll(buf, get_preview_win)` 并接入 `telemetry.lua` 与 `org.lua`，Feedback 与 Agenda 均支持 `<M-j>/<M-k>` 钳制滚动详情浮窗、右侧滚动条与状态栏动态提示；同步更新 `DESIGN.md` 规范约定。
- [x] `#94` [2026-12-24 18:41:14] (`done`, 更新于 2026-12-24 18:59:29, `ft=inkstone_help`): feedback: 填写follow意见时，历史信息浮窗标题有无用的c-f/c-b提示
  - **处理说明**：`telemetry.lua` 与 `org.lua` 为详情/参考浮窗显式设置 `vim.w[win].inkstone_scroll_hint = "<M-j>/<M-k>"` 并移除标题中的硬编码滚动提示，彻底消除 `ui.update_scrollbar()` 自动追加的无用 `<C-f>/<C-b>` 提示。
  - **历史** [2026-12-24 18:41:14] 提出: feedback: 填写follow意见时，历史信息浮窗标题有无用的c-f/c-b提示
  - **历史** [2026-12-24 18:41:14] 修复: `telemetry.lua` 与 `org.lua` 为详情/参考浮窗显式设置 `vim.w[win].inkstone_scroll_hint = "<M-j>/<M-k>"` 并移除标题中的硬编码滚动提示，彻底消除 `ui.update_scrollbar()` 自动追加的无用 `<C-f>/<C-b>` 提示。
- [x] `#89` [2026-12-24 17:16:29] (`done`, 更新于 2026-12-24 17:48:37, `ft=inkstone_help`): feedback/agenda/cheatsheat/dev-ai等面板中，通过ctrl-f向下翻页会导致下方出现大片空白
  - **处理说明**：`ui.lua` 新增 `M.page_scroll()` 与 `M.attach_panel_scroll()`（兼容非折行与折行/折叠窗口，精确钳制 `topline <= max_top`），统一接入 `ui.float_win()`、`agent_term.lua`、`ai_chat.lua`（记录区/会话列表/已注入文件）、`explorer.lua`、`outline.lua`、`git.lua`、`lsp.lua`、`completion.lua` 与 `telemetry.lua` 参考浮窗；已在 `verify_nvim.lua` 与 `verify_agent_term.lua` 补齐 EOF 翻页钳制测试。
  - **历史** [2026-12-24 17:16:29] 提出: feedback/agenda/cheatsheat/dev-ai等面板中，通过ctrl-f向下翻页会导致下方出现大片空白
  - **历史** [2026-12-24 17:16:29] 修复: `ui.lua` 新增 `M.page_scroll()` 与 `M.attach_panel_scroll()`（兼容非折行与折行/折叠窗口，精确钳制 `topline <= max_top`），统一接入 `ui.float_win()`、`agent_term.lua`、`ai_chat.lua`（记录区/会话列表/已注入文件）、`explorer.lua`、`outline.lua`、`git.lua`、`lsp.lua`、`completion.lua` 与 `telemetry.lua` 参考浮窗；已在 `verify_nvim.lua` 与 `verify_agent_term.lua` 补齐 EOF 翻页钳制测试。
- [x] `#90` [2026-12-24 17:27:48] (`done`, 更新于 2026-12-24 17:47:22, `ft=inkstone_help`): feedback: 编辑follow消息时光标移动体验不完整，不支持c-f/c-b移动
  - **处理说明**：`ui.lua` `install_ui_input()` 移除 `on_scroll_ref` 对 `<C-f>`/`<C-b>` 的劫持（参考记录滚动改用 `<M-j>/<M-k>` 与 `<PageDown>/<PageUp>`），恢复 Insert 模式下完整 Readline `<C-b>`/`<C-f>` 左右移动并使 `attach_readline()` 支持多行光标跨行移动；已在 `verify_nvim.lua` 补齐 CJK 字符 `<C-b>/<C-f>` 与 `<M-j>/<M-k>` 测试。
  - **历史** [2026-12-24 17:27:48] 提出: feedback: 编辑follow消息时光标移动体验不完整，不支持c-f/c-b移动
  - **历史** [2026-12-24 17:27:48] 修复: `ui.lua` `install_ui_input()` 移除 `on_scroll_ref` 对 `<C-f>`/`<C-b>` 的劫持（参考记录滚动改用 `<M-j>/<M-k>` 与 `<PageDown>/<PageUp>`），恢复 Insert 模式下完整 Readline `<C-b>`/`<C-f>` 左右移动并使 `attach_readline()` 支持多行光标跨行移动；已在 `verify_nvim.lua` 补齐 CJK 字符 `<C-b>/<C-f>` 与 `<M-j>/<M-k>` 测试。
- [x] `#91` [2026-12-24 17:35:15] (`done`, 更新于 2026-12-24 17:46:36, `ft=inkstone_help`): feedback: 不要拼接多个follow意见成为一个长字符串，每个follow意见相互独立，且有各自的处理过程
  - **处理说明**：`telemetry.lua` 新增结构化 `followups` 数组（每条含独立 `id`/`ts`/`text`/`status`/`resolution`/`resolved_at`），移除 `" ; "` 字符串拼接；`FEEDBACK.md` 按 `**追问记录**`/`**追问**` 分条落盘与回读（兼容迁移旧 `" ; "` 格式），面板/预览浮窗分条独立渲染，`E` 仅编辑当前未处理的追问；已在 `verify_telemetry.lua` 补齐多轮独立追问与旧格式迁移回归测试。
  - **历史** [2026-12-24 17:35:15] 提出: feedback: 不要拼接多个follow意见成为一个长字符串，每个follow意见相互独立，且有各自的处理过程
  - **历史** [2026-12-24 17:46:36] 修复: `telemetry.lua` 新增结构化 `followups` 数组（每条含独立 `id`/`ts`/`text`/`status`/`resolution`/`resolved_at`），移除 `" ; "` 字符串拼接；`FEEDBACK.md` 按 `**追问记录**`/`**追问**` 分条落盘与回读（兼容迁移旧 `" ; "` 格式），面板/预览浮窗分条独立渲染，`E` 仅编辑当前未处理的追问；已在 `verify_telemetry.lua` 补齐多轮独立追问与旧格式迁移回归测试。
- [x] `#88` [2026-12-24 16:54:00] (`done`, 更新于 2026-12-24 17:35:19, `ft=inkstone_help`): feedback: 将面板中新增note的快捷键改为ctrl-n，避免影响字符串搜索功能
  - **处理说明**：`telemetry.lua` 将面板新增笔记按键改为 `<C-n>`（同步更新状态栏提示），释放小写 `n` 供 `/` 搜索跳转。
  - **历史** [2026-12-24 16:54:00] 提出: feedback: 将面板中新增note的快捷键改为ctrl-n，避免影响字符串搜索功能
  - **历史** [2026-12-24 17:35:19] 修复: `telemetry.lua` 将面板新增笔记按键改为 `<C-n>`（同步更新状态栏提示），释放小写 `n` 供 `/` 搜索跳转。
- [x] `#29` [2026-12-23 13:25:00] (`done`, 更新于 2026-12-24 16:50:00, `ft=inkstone_help`): org: 建立标签数据库，搜索标签和为标题添加标签时提供自动补全，通过冒号前缀明确表明是在搜索标签；fuzzy搜索org数据时同样支持标签搜索
  - **处理说明**：同 `#20`：Agenda `/` 过滤框支持 `:tag` 前缀 `<Tab>` 自动补全。
  - **追问** [x] #F1 [2026-12-24 16:50:00] agenda中/通过冒号输入tag时，tab键不能进行自动补全
- [x] `#28` [2026-12-23 13:22:00] (`done`, 更新于 2026-12-24 16:50:00, `ft=markdown`): org: 为todo任务编辑截止、计划日期时，通过tab提供自动补全功能
  - **处理说明**：同 `#17`：日期输入改为 `date_input_validated()` 实时合法性校验，非法拒绝提交。
  - **追问** [x] #F1 [2026-12-24 16:50:00] 实现较为生硬，不要补全了，改为对输入串的合法性进行实时校验
- [x] `#33` [2026-12-23 14:20:00] (`done`, 更新于 2026-12-24 16:49:00, `ft=markdown`): org: <leader>n?弹出的全局快捷按键说明有误（或者实现也有问题），<leader>nU/no属于org编辑模式下的快捷键，不适合作为全局按键；此外<leader>ni应该仅适用于todo任务，目前未作合理限制；当clock out后没有在任务后方显示累计消耗时间，也没有弹窗提示是否要将任务状态切换为已完成
  - **处理说明**：同 `#11`：`<leader>no` 恢复为全局按键，编辑器与 Agenda 均渲染 `⏱ 计时中` 徽章。
  - **追问** [x] #F1 [2026-12-24 16:49:00] 原始问题描述有误，<leader>no应该属于全局按键，<leader>ni属于org编辑模式下按键；agenda面板和org编辑中均没有体现任务正处于计时模式
- [x] `#36` [2026-12-23 14:34:00] (`done`, 更新于 2026-12-24 16:49:00, `ft=inkstone_help`): ai: 统计并显示会话的token使用量，当接近上下文上限时给出提示和建议处理方式；在会话列表中根据上下文大小用不同颜色显示会话，颜色越深表明越接近上下文上限，最上方可给出颜色图谱说明
  - **处理说明**：同 `#23`：`ai_chat.lua` 图谱 `>=90%` 改为 ASCII 安全并改用无背景色 `InkstoneTokenCritFg`。
  - **追问** [x] #F1 [2026-12-24 16:49:00] 图谱说明的大于等于90%排版有问题，字符挤到一块了，且不需要特殊背景色，很突兀
- [x] `#87` [2026-12-24 16:48:00] (`done`, 更新于 2026-12-24 16:48:00, `ft=inkstone_help`): feedback: 问题的提出、修复、建议、再修复、再建议。。。直到修复成功，这个过程的记录应该完整保留，类似bug issue，在编辑follow消息时应给出完整的记录供查看，如果内容较多则需支持滚动查看
  - **处理说明**：已合并至 #42
  - **历史** [2026-12-24 16:48:00] 提出: feedback: 问题的提出、修复、建议、再修复、再建议。。。直到修复成功，这个过程的记录应该完整保留，类似bug issue，在编辑follow消息时应给出完整的记录供查看，如果内容较多则需支持滚动查看
  - **历史** [2026-12-24 16:48:00] 修复: 已合并至 #42
- [x] `#39` [2026-12-23 14:56:00] (`done`, 更新于 2026-12-24 16:46:00, `ft=inkstone_help`): ai: 会话附加上下文内容支持通过ctrl-d指定整个目录后直接整个退出了，且搜索界面未提供目录下将被附加的文件列表，及总token数量
  - **处理说明**：同 `#24`：`picker.directories()` 新增待附加文件与 token 估算预览，`attach_dir_inline()` 安全回到对话。
  - **历史** [2026-12-23 14:56:00] 提出: ai: 会话附加上下文内容支持通过ctrl-d指定整个目录后直接整个退出了，且搜索界面未提供目录下将被附加的文件列表，及总token数量
  - **历史** [2026-12-24 16:46:00] 修复: 同 `#24`：`picker.directories()` 新增待附加文件与 token 估算预览，`attach_dir_inline()` 安全回到对话。
- [x] `#46` [2026-12-23 15:42:00] (`done`, 更新于 2026-12-24 16:45:00, `ft=inkstone_help`): org: 缺少写作笔记管理功能，无法归档和删除
  - **处理说明**：同 `#22`：`org.lua` `<leader>fn` `<C-a>` 归档笔记增加紧凑二次确认。
  - **追问** [x] #F1 [2026-12-24 16:45:00] 缺少二次确认
- [x] `#56` [2026-12-23 22:58:00] (`done`, 更新于 2026-12-24 16:44:00, `ft=inkstone_help`): 光标闪烁没有做出来渐变消失和出现的效果，此外插入模式下光标不够明显
  - **处理说明**：同 `#18`：`cursor.lua` 移除冲突的 `update_glow()` extmark 叠加层，统一干净插入光标与常驻慢呼吸原生 blink。
  - **追问** [x] #F1 [2026-12-24 16:44:00] 插入模式下的光标风格比较怪异，有时是背景块叠加竖条，有时则仅有竖条；此外当光标位于某些特殊符号上（如小括号），光标闪烁效果会一直不出现
- [x] `#67` [2026-12-24 11:32:00] (`done`, 更新于 2026-12-24 16:43:00, `ft=inkstone_help`): feedback: open note的内容过长时，光标从其它行移动过去有时不会自动出现浮窗展示完整内容，需要将光标横向移动一格才会正常触发浮窗
  - **处理说明**：同 `#15`：`telemetry.lua` 在 `CursorMoved`/`BufEnter`/`WinScrolled` 同步评估长行预览并缓存签名。
  - **追问** [x] #F1 [2026-12-24 16:43:00] 问题依然存在
- [x] `#69` [2026-12-24 11:42:00] (`done`, 更新于 2026-12-24 16:43:00, `ft=inkstone_help`): feedback: 当AI分析启动时，光标无法正常移动和查看内容
  - **处理说明**：同 `#15`：`telemetry.lua` spinner 改为纯 extmark `virt_text`（200ms 刷新，零 `changedtick` 增量）。
  - **追问** [x] #F1 [2026-12-24 16:43:00] 已经不影响光标移动了，但是仍然在影响完整内容的浮窗展示
- [x] `#70` [2026-12-24 12:02:00] (`done`, 更新于 2026-12-24 16:42:00, `ft=inkstone_help`): 光标移动增加残影特效，类似游戏恶魔城月下里alucard移动效果
  - **处理说明**：同 `#25`：`cursor.lua` 升级为 4 格 Alucard 半透明残影拖尾特效。
  - **历史** [2026-12-24 12:02:00] 提出: 光标移动增加残影特效，类似游戏恶魔城月下里alucard移动效果
  - **历史** [2026-12-24 16:42:00] 修复: 同 `#25`：`cursor.lua` 升级为 4 格 Alucard 半透明残影拖尾特效。
- [x] `#71` [2026-12-24 12:09:00] (`done`, 更新于 2026-12-24 16:42:00, `ft=inkstone_help`): feedback: 不允许在待确认条目上敲击E并编辑原始意见
  - **处理说明**：同 `#13`：`telemetry.lua` 禁止在待确认 `[?]` 条目上按 `E` 编辑原文。
  - **历史** [2026-12-24 12:09:00] 提出: feedback: 不允许在待确认条目上敲击E并编辑原始意见
  - **历史** [2026-12-24 16:42:00] 修复: 同 `#13`：`telemetry.lua` 禁止在待确认 `[?]` 条目上按 `E` 编辑原文。
- [x] `#72` [2026-12-24 12:23:00] (`done`, 更新于 2026-12-24 16:42:00, `ft=inkstone_help`): feedback: 删除应进行二次确认，否则没有回退机会
  - **处理说明**：同 `#13`：`telemetry.lua` `D` 删除改为双击二次确认。
  - **历史** [2026-12-24 12:23:00] 提出: feedback: 删除应进行二次确认，否则没有回退机会
  - **历史** [2026-12-24 16:42:00] 修复: 同 `#13`：`telemetry.lua` `D` 删除改为双击二次确认。
- [x] `#73` [2026-12-24 13:08:00] (`done`, 更新于 2026-12-24 16:41:00, `ft=inkstone_help`): org: 子树折叠功能失效，且命令缓冲区对折叠快捷键提示不完整（没有zA）；折叠方式太多，不要M-z；折叠后的打开方式太多，既可以向左/向右移动光标打开，也可以za/zA打开，建议只保留za/zA和向右移动光标，且打开后让光标总是位于首行；另外有个bug是当光标从行末移动到折叠行时，向右移动光标不...
  - **处理说明**：同 `#12`：`org.lua` `BufWinEnter` 补设折叠、移除 `<M-z>`、更新提示含 `zA`、`<Right>` 行末展开定位首行 col 0、`<Left>` 保持折叠。
  - **历史** [2026-12-24 13:08:00] 提出: org: 子树折叠功能失效，且命令缓冲区对折叠快捷键提示不完整（没有zA）；折叠方式太多，不要M-z；折叠后的打开方式太多，既可以向左/向右移动光标打开，也可以za/zA打开，建议只保留za/zA和向右移动光标，且打开后让光标总是位于首行；另外有个bug是当光标从行末移动到折叠行时，向右移动光标不...
  - **历史** [2026-12-24 16:41:00] 修复: 同 `#12`：`org.lua` `BufWinEnter` 补设折叠、移除 `<M-z>`、更新提示含 `zA`、`<Right>` 行末展开定位首行 col 0、`<Left>` 保持折叠。
- [x] `#74` [2026-12-24 13:45:00] (`done`, 更新于 2026-12-24 16:41:00, `ft=inkstone_help`): org: 退出任务计时给的选择列表中缺少取消项（即不修改任务状态，继续计时）；此外选择框太大了，没必要
  - **处理说明**：同 `#21`：`org.lua` `clock_out()` 选择框前置支持取消续计，`picker.select()` 启用紧凑自适应尺寸。
  - **历史** [2026-12-24 13:45:00] 提出: org: 退出任务计时给的选择列表中缺少取消项（即不修改任务状态，继续计时）；此外选择框太大了，没必要
  - **历史** [2026-12-24 16:41:00] 修复: 同 `#21`：`org.lua` `clock_out()` 选择框前置支持取消续计，`picker.select()` 启用紧凑自适应尺寸。
- [x] `#75` [2026-12-24 13:48:00] (`done`, 更新于 2026-12-24 16:41:00, `ft=inkstone_help`): org: agenda中任务归档没有及时刷新界面，也没有进行二次确认
  - **处理说明**：同 `#9`：`org.lua` Agenda `a` 键新增二次确认并在所有分支强制刷新界面。
  - **历史** [2026-12-24 13:48:00] 提出: org: agenda中任务归档没有及时刷新界面，也没有进行二次确认
  - **历史** [2026-12-24 16:41:00] 修复: 同 `#9`：`org.lua` Agenda `a` 键新增二次确认并在所有分支强制刷新界面。
- [x] `#86` [2026-12-24 16:40:00] (`done`, 更新于 2026-12-24 16:40:00, `ft=inkstone_help`): feedback：归档的条目没有按照处理顺序排列，最近归档的应该在最上面
  - **处理说明**：已合并至 #39
  - **历史** [2026-12-24 16:40:00] 提出: feedback：归档的条目没有按照处理顺序排列，最近归档的应该在最上面
  - **历史** [2026-12-24 16:40:00] 修复: 已合并至 #39
- [x] `#76` [2026-12-24 13:51:00] (`done`, 更新于 2026-12-24 16:40:00, `ft=inkstone_help`): org: <leader>nU功能存在问题，同一次归档可以反复多次回退
  - **处理说明**：同 `#10`：`org.lua` `unarchive_last()` 仅在 `archive.md` 命中并删除记录后才还原源 buffer。
  - **历史** [2026-12-24 13:51:00] 提出: org: <leader>nU功能存在问题，同一次归档可以反复多次回退
  - **历史** [2026-12-24 16:40:00] 修复: 同 `#10`：`org.lua` `unarchive_last()` 仅在 `archive.md` 命中并删除记录后才还原源 buffer。
- [x] `#77` [2026-12-24 13:53:00] (`done`, 更新于 2026-12-24 16:40:00, `ft=inkstone_help`): feedback: 打开note编辑窗口后，在弹窗外反复点击鼠标会触发严重错误
  - **处理说明**：同 `#8`：`ui.lua` 合并去抖 `bounce_to_modal()` 并保护 `cmdwin`/`c` 模式与 `WinClosed` 幂等清理。
  - **历史** [2026-12-24 13:53:00] 提出: feedback: 打开note编辑窗口后，在弹窗外反复点击鼠标会触发严重错误
  - **历史** [2026-12-24 16:40:00] 修复: 同 `#8`：`ui.lua` 合并去抖 `bounce_to_modal()` 并保护 `cmdwin`/`c` 模式与 `WinClosed` 幂等清理。
- [x] `#78` [2026-12-24 14:03:00] (`done`, 更新于 2026-12-24 16:40:00, `ft=inkstone_help`): feedback: 待确认的条目被错误归档后，回退回来应仍然位于待确认列表中
  - **处理说明**：`telemetry.lua` 归档时记录 `prev_status` 并新增 `restore_target_status()`；归档视图按 `u` 或循环恢复时，`[?]` 来源条目自动回退至待确认 `[?]`。
  - **历史** [2026-12-24 14:03:00] 提出: feedback: 待确认的条目被错误归档后，回退回来应仍然位于待确认列表中
  - **历史** [2026-12-24 16:40:00] 修复: `telemetry.lua` 归档时记录 `prev_status` 并新增 `restore_target_status()`；归档视图按 `u` 或循环恢复时，`[?]` 来源条目自动回退至待确认 `[?]`。
- [x] `#79` [2026-12-24 14:04:00] (`done`, 更新于 2026-12-24 16:37:00, `ft=inkstone_help`): feedback: 按照处理的顺序排列条目，而不是按照id编号进行排序
  - **处理说明**：`telemetry.lua` 新增 `sort_notes()` 并更新 `sort_insights()`，所有面板分组与 Markdown 导出统一按 `updated_at` 处理顺序倒序排列（不再按 ID 排序）。
  - **历史** [2026-12-24 14:04:00] 提出: feedback: 按照处理的顺序排列条目，而不是按照id编号进行排序
  - **历史** [2026-12-24 16:37:00] 修复: `telemetry.lua` 新增 `sort_notes()` 并更新 `sort_insights()`，所有面板分组与 Markdown 导出统一按 `updated_at` 处理顺序倒序排列（不再按 ID 排序）。
- [x] `#81` [2026-12-24 15:14:00] (`done`, 更新于 2026-12-24 16:36:00, `ft=inkstone_help`): org: agenda中的a、O按键失效，光标错误进入了插入状态；clock-out提供的任务状态切换确定窗口无需编辑输入区，只需在可选项里选择回车即可
  - **处理说明**：`picker.lua` 的 `M.open()` 补齐 `zindex = 50 + layer * 10` 防止弹窗被 Agenda 遮挡；`picker.select()` 对 `<= 12` 项（或 `no_prompt = true`）改用无输入区的单窗 Normal 选择菜单（`j/k`/`1-9`/`<CR>`/`<Esc>`）。
  - **历史** [2026-12-24 15:14:00] 提出: org: agenda中的a、O按键失效，光标错误进入了插入状态；clock-out提供的任务状态切换确定窗口无需编辑输入区，只需在可选项里选择回车即可
  - **历史** [2026-12-24 16:36:00] 修复: `picker.lua` 的 `M.open()` 补齐 `zindex = 50 + layer * 10` 防止弹窗被 Agenda 遮挡；`picker.select()` 对 `<= 12` 项（或 `no_prompt = true`）改用无输入区的单窗 Normal 选择菜单（`j/k`/`1-9`/`<CR>`/`<Esc>`）。
- [x] `#85` [2026-12-24 16:28:00] (`done`, 更新于 2026-12-24 16:28:00, `ft=inkstone_help`): ai: chat会话删除二次确认时，确定或取消都没有在底部给予有效提示；且默认选项应该为取消，而不是确认；其它需要二次确认的交互也有这样的问题
  - **处理说明**：已合并至 #38
  - **历史** [2026-12-24 16:28:00] 提出: ai: chat会话删除二次确认时，确定或取消都没有在底部给予有效提示；且默认选项应该为取消，而不是确认；其它需要二次确认的交互也有这样的问题
  - **历史** [2026-12-24 16:28:00] 修复: 已合并至 #38
- [x] `#84` [2026-12-24 16:22:00] (`done`, 更新于 2026-12-24 16:22:00, `ft=inkstone_help`): 经过多轮改进和测试，光标的呼吸闪烁、easing动画、残影移动没有达到理想状态，我决定取消这一功能，调整回普通光标即可
  - **处理说明**：已合并至 #37
  - **历史** [2026-12-24 16:22:00] 提出: 经过多轮改进和测试，光标的呼吸闪烁、easing动画、残影移动没有达到理想状态，我决定取消这一功能，调整回普通光标即可
  - **历史** [2026-12-24 16:22:00] 修复: 已合并至 #37
- [x] `#83` [2026-12-24 16:11:00] (`done`, 更新于 2026-12-24 16:11:00, `ft=inkstone_help`): org: agenda面板上回退归档操作不能将任务正确恢复到原先的位置，并且会在恢复的标题块下方增加多余空行
  - **处理说明**：已合并至 #36
  - **历史** [2026-12-24 16:11:00] 提出: org: agenda面板上回退归档操作不能将任务正确恢复到原先的位置，并且会在恢复的标题块下方增加多余空行
  - **历史** [2026-12-24 16:11:00] 修复: 已合并至 #36
- [x] `#82` [2026-12-24 16:08:00] (`done`, 更新于 2026-12-24 16:08:00, `ft=inkstone_help`): org: 归档任务后按u进行了不完整的回退，应该检查u回退的修改是否是归档操作，如果是则提醒是否同时回退归档操作
  - **处理说明**：已合并至 #35
  - **历史** [2026-12-24 16:08:00] 提出: org: 归档任务后按u进行了不完整的回退，应该检查u回退的修改是否是归档操作，如果是则提醒是否同时回退归档操作
  - **历史** [2026-12-24 16:08:00] 修复: 已合并至 #35
- [x] `#80` [2026-12-24 14:27:00] (`done`, 更新于 2026-12-24 14:27:00, `ft=inkstone_help`): feedback: 经AI分析后，部分bug/improve/notes中有重复，在分析解决时应注意不要因此产生冗余的修复确认条目
  - **处理说明**：已合并至 #27
  - **历史** [2026-12-24 14:27:00] 提出: feedback: 经AI分析后，部分bug/improve/notes中有重复，在分析解决时应注意不要因此产生冗余的修复确认条目
  - **历史** [2026-12-24 14:27:00] 修复: 已合并至 #27
- [x] `#42` [2026-12-23 15:16:00] (`done`, 更新于 2026-12-24 14:00:00, `ft=inkstone_help`): org: todo任务过了sched时间并处于doing状态时，在agenda中的active子类下未出现该任务
  - **处理说明**：`org.lua` `collect_agenda_items()` 调整分组判定：`DOING` 且仅 `@sched` 过期（无 `@due` 过期）的任务归入 `Active` 而非 `Overdue`。
  - **历史** [2026-12-23 15:16:00] 提出: org: todo任务过了sched时间并处于doing状态时，在agenda中的active子类下未出现该任务
  - **历史** [2026-12-24 14:00:00] 修复: `org.lua` `collect_agenda_items()` 调整分组判定：`DOING` 且仅 `@sched` 过期（无 `@due` 过期）的任务归入 `Active` 而非 `Overdue`。
- [x] `#43` [2026-12-23 15:30:00] (`done`, 更新于 2026-12-24 13:59:00, `ft=inkstone_help`): org: 调整agenda中类别顺序，将active放置到第二，位于overdue之后
  - **处理说明**：`org.lua` `build_agenda_content()` 调整分类顺序为 `Overdue → Active → Today → Upcoming → Backlog`。
  - **历史** [2026-12-23 15:30:00] 提出: org: 调整agenda中类别顺序，将active放置到第二，位于overdue之后
  - **历史** [2026-12-24 13:59:00] 修复: `org.lua` `build_agenda_content()` 调整分类顺序为 `Overdue → Active → Today → Upcoming → Backlog`。
- [x] `#47` [2026-12-23 15:45:00] (`done`, 更新于 2026-12-24 13:57:00, `ft=inkstone_help`): org: capture弹窗只需插入编辑即可，无需进入normal状态
  - **处理说明**：`org.lua` `capture()` 在 Insert 模式绑定 `<Esc>` 直接取消关闭弹窗（与 `<C-c>` 一致），保持纯插入编辑体验。
  - **历史** [2026-12-23 15:45:00] 提出: org: capture弹窗只需插入编辑即可，无需进入normal状态
  - **历史** [2026-12-24 13:57:00] 修复: `org.lua` `capture()` 在 Insert 模式绑定 `<Esc>` 直接取消关闭弹窗（与 `<C-c>` 一致），保持纯插入编辑体验。
- [x] `#48` [2026-12-23 15:51:00] (`done`, 更新于 2026-12-24 13:56:00, `ft=inkstone_help`): fuzzy: ctrl-p搜索文件不支持绝对路径搜索，此外默认搜索库理应包含当前编辑文件所在目录
  - **处理说明**：`picker.lua` `M._parse_path_query` 补充支持 `./` 与 `../` 相对路径动态浏览（按 `cwd` 解析），保留原有 `~/`、`/`、`C:/` 绝对路径浏览与当前文件目录合并功能。
  - **历史** [2026-12-23 15:51:00] 提出: fuzzy: ctrl-p搜索文件不支持绝对路径搜索，此外默认搜索库理应包含当前编辑文件所在目录
  - **历史** [2026-12-24 13:56:00] 修复: `picker.lua` `M._parse_path_query` 补充支持 `./` 与 `../` 相对路径动态浏览（按 `cwd` 解析），保留原有 `~/`、`/`、`C:/` 绝对路径浏览与当前文件目录合并功能。
- [x] `#49` [2026-12-23 15:54:00] (`done`, 更新于 2026-12-24 13:56:00, `ft=inkstone_help`): org: agenda中通过t将某个任务切换为done状态后无法undo
  - **处理说明**：`org.lua` 新增 `agenda_state.undo_stack`（上限 30 步），在 Agenda 活跃视图按 `u` 可撤回最近一次 `t`/`p`/`d` 修改并即时同步源文件与装饰。
  - **历史** [2026-12-23 15:54:00] 提出: org: agenda中通过t将某个任务切换为done状态后无法undo
  - **历史** [2026-12-24 13:56:00] 修复: `org.lua` 新增 `agenda_state.undo_stack`（上限 30 步），在 Agenda 活跃视图按 `u` 可撤回最近一次 `t`/`p`/`d` 修改并即时同步源文件与装饰。
- [x] `#50` [2026-12-23 15:57:00] (`done`, 更新于 2026-12-24 13:54:00, `ft=inkstone_help`): org: 在agenda中支持通过I指定开始某个任务的消耗计时，O退出当前计时并提示是否标记为完成；通过I指定开始任务时，任务的状态自动切换为doing状态，如果1分钟内clock out则回退到之前状态
  - **处理说明**：`org.lua` 新增 `M.clock_in_entry()` 与 Agenda `I`/`O` 快捷键；`I` 自动切为 `DOING` 并记录 `prev_state`，`O` 结束计时时若不足 60 秒则自动回退原状态，否则写入 `@clock(...)` 并弹窗询问是否标为 `DONE`。
  - **历史** [2026-12-23 15:57:00] 提出: org: 在agenda中支持通过I指定开始某个任务的消耗计时，O退出当前计时并提示是否标记为完成；通过I指定开始任务时，任务的状态自动切换为doing状态，如果1分钟内clock out则回退到之前状态
  - **历史** [2026-12-24 13:54:00] 修复: `org.lua` 新增 `M.clock_in_entry()` 与 Agenda `I`/`O` 快捷键；`I` 自动切为 `DOING` 并记录 `prev_state`，`O` 结束计时时若不足 60 秒则自动回退原状态，否则写入 `@clock(...)` 并弹窗询问是否标为 `DONE`。
- [x] `#53` [2026-12-23 22:40:00] (`done`, 更新于 2026-12-24 13:54:00, `ft=inkstone_help`): org: ctrl-i会折叠当前子树，而不是正常跳转
  - **处理说明**：终端中 `<Tab>` 与 `<C-i>` 同为 `0x09`，`org.lua` 已将 Normal 模式 `<Tab>` 改为仅在表格行内切换单元格，其它行一律执行 `<C-i>zz` 前进跳转；折叠当前节改为 `<M-z>`（或原生 `za`）。
  - **历史** [2026-12-23 22:40:00] 提出: org: ctrl-i会折叠当前子树，而不是正常跳转
  - **历史** [2026-12-24 13:54:00] 修复: 终端中 `<Tab>` 与 `<C-i>` 同为 `0x09`，`org.lua` 已将 Normal 模式 `<Tab>` 改为仅在表格行内切换单元格，其它行一律执行 `<C-i>zz` 前进跳转；折叠当前节改为 `<M-z>`（或原生 `za`）。
- [x] `#62` [2026-12-24 11:15:00] (`done`, 更新于 2026-12-24 13:53:00, `ft=inkstone_help`): 所有弹窗均没有正常表现为modal模式，鼠标操作会导致焦点回到底层界面，继而影响后续操作体验
  - **处理说明**：`ui.lua` 新增统一 `modal_stack`（`push_modal`/`pop_modal`/`WinEnter` 焦点回弹），已覆盖 `float_win`、`vim.ui.input`、`picker`、`ai.list`、`ai_chat` 主窗与会话/文件浮窗、`ai_context` Tray 及 `org.capture`。
  - **历史** [2026-12-24 11:15:00] 提出: 所有弹窗均没有正常表现为modal模式，鼠标操作会导致焦点回到底层界面，继而影响后续操作体验
  - **历史** [2026-12-24 13:53:00] 修复: `ui.lua` 新增统一 `modal_stack`（`push_modal`/`pop_modal`/`WinEnter` 焦点回弹），已覆盖 `float_win`、`vim.ui.input`、`picker`、`ai.list`、`ai_chat` 主窗与会话/文件浮窗、`ai_context` Tray 及 `org.capture`。
- [x] `#41` [2026-12-23 15:09:00] (`done`, 更新于 2026-12-24 13:51:00, `ft=inkstone_help`): org: 待办任务的当前状态在命令缓冲区中展示时不要使用特殊背景色，只需使用醒目的字体风格即可，如颜色、加粗
  - **处理说明**：`colors/inkstone.lua` 将 `InkstoneOrgHintTodo/Doing/Wait/Done/Cancel` 改为 `bg = "NONE"` 并保留醒目前景色与加粗样式。
  - **历史** [2026-12-23 15:09:00] 提出: org: 待办任务的当前状态在命令缓冲区中展示时不要使用特殊背景色，只需使用醒目的字体风格即可，如颜色、加粗
  - **历史** [2026-12-24 13:51:00] 修复: `colors/inkstone.lua` 将 `InkstoneOrgHintTodo/Doing/Wait/Done/Cancel` 改为 `bg = "NONE"` 并保留醒目前景色与加粗样式。
- [x] `#40` [2026-12-23 15:05:00] (`done`, 更新于 2026-12-24 13:47:00, `ft=inkstone_help`): org agenda和feedback面板中，当光标所在条目过长时，通过浮窗显示完整内容
  - **处理说明**：Feedback 面板与 Org Agenda 均已支持长行停留自动浮窗预览及 `K` 随时开关完整详情浮窗（Layer 2 配色，关闭主面板时自动清理）。
  - **历史** [2026-12-23 15:05:00] 提出: org agenda和feedback面板中，当光标所在条目过长时，通过浮窗显示完整内容
  - **历史** [2026-12-24 13:47:00] 修复: Feedback 面板与 Org Agenda 均已支持长行停留自动浮窗预览及 `K` 随时开关完整详情浮窗（Layer 2 配色，关闭主面板时自动清理）。
- [x] `#38` [2026-12-23 14:39:00] (`done`, 更新于 2026-12-24 13:37:00, `ft=inkstone_help`): ai: 改进F显示的注入文件列表，在上方给出文件数、token数汇总
  - **处理说明**：`ai_chat.lua` `render_files_viewer` 顶部汇总展示当前会话已注入文件总数与合计估算 Token 数。
  - **历史** [2026-12-23 14:39:00] 提出: ai: 改进F显示的注入文件列表，在上方给出文件数、token数汇总
  - **历史** [2026-12-24 13:37:00] 修复: `ai_chat.lua` `render_files_viewer` 顶部汇总展示当前会话已注入文件总数与合计估算 Token 数。
- [x] `#37` [2026-12-23 14:35:00] (`done`, 更新于 2026-12-24 13:35:00, `ft=markdown`): ai: context tray支持通过A一键全选
  - **处理说明**：`ai_context.lua` 新增 `M.tray_select_all()` 并在 Context Tray 绑定 `A` 一键全选/清空（`statusline.lua` 同步补充提示），顺手应用 Layer 2 浮窗配色。
  - **历史** [2026-12-23 14:35:00] 提出: ai: context tray支持通过A一键全选
  - **历史** [2026-12-24 13:35:00] 修复: `ai_context.lua` 新增 `M.tray_select_all()` 并在 Context Tray 绑定 `A` 一键全选/清空（`statusline.lua` 同步补充提示），顺手应用 Layer 2 浮窗配色。
- [x] `#35` [2026-12-23 14:27:00] (`done`, 更新于 2026-12-24 13:33:00, `ft=markdown`): ai: 改善ai多会话，支持为各会话命名，支持搜索会话
  - **处理说明**：`ai_chat.lua` 支持 `custom_title` 持久化（防首轮提问覆盖），会话管理面板新增 `r` 重命名、`/` 关键词搜索与 `X` 清除筛选（`statusline.lua` 同步更新提示）。
  - **历史** [2026-12-23 14:27:00] 提出: ai: 改善ai多会话，支持为各会话命名，支持搜索会话
  - **历史** [2026-12-24 13:33:00] 修复: `ai_chat.lua` 支持 `custom_title` 持久化（防首轮提问覆盖），会话管理面板新增 `r` 重命名、`/` 关键词搜索与 `X` 清除筛选（`statusline.lua` 同步更新提示）。
- [x] `#63` [2026-12-24 11:16:00] (`done`, 更新于 2026-12-24 12:30:00, `ft=inkstone_help`): feedback: 正在编辑的note会由于鼠标点击消失掉，应该与没有实现modal模式相关
  - **处理说明**：`ui.lua` 移除 `vim.ui.input` 的破坏性 `BufLeave -> finish(nil)` 并接入 `modal_stack` 焦点锁，鼠标点出浮窗外不会丢失编辑中的笔记，仅 `<CR>` 提交或 `<Esc>`/`<C-c>` 取消。
  - **历史** [2026-12-24 11:16:00] 提出: feedback: 正在编辑的note会由于鼠标点击消失掉，应该与没有实现modal模式相关
  - **历史** [2026-12-24 12:30:00] 修复: `ui.lua` 移除 `vim.ui.input` 的破坏性 `BufLeave -> finish(nil)` 并接入 `modal_stack` 焦点锁，鼠标点出浮窗外不会丢失编辑中的笔记，仅 `<CR>` 提交或 `<Esc>`/`<C-c>` 取消。
- [x] `#64` [2026-12-24 11:18:00] (`done`, 更新于 2026-12-24 12:29:00, `ft=inkstone_help`): ai: chat会话中频繁发送消息会导致会话错误，表现为ai不响应之前发送的所有消息
  - **处理说明**：`acp.lua` 新增 turn token、`cancelling_sessions` 与 per-session `pending_prompts` 队列；`ai_chat.lua` 改为 FIFO 排队发送并增加 `turn_seq` 与 `in_flight_turns` 保护，连发消息均依次获得回复。
  - **历史** [2026-12-24 11:18:00] 提出: ai: chat会话中频繁发送消息会导致会话错误，表现为ai不响应之前发送的所有消息
  - **历史** [2026-12-24 12:29:00] 修复: `acp.lua` 新增 turn token、`cancelling_sessions` 与 per-session `pending_prompts` 队列；`ai_chat.lua` 改为 FIFO 排队发送并增加 `turn_seq` 与 `in_flight_turns` 保护，连发消息均依次获得回复。
- [x] `#65` [2026-12-24 11:19:00] (`done`, 更新于 2026-12-24 12:28:00, `ft=inkstone_help`): ai: 改进chat会话界面，可参考社交聊天软件，提问消息在右侧，回答消息在左侧，两侧的消息各自有最大宽度限制，避免长消息充满整个对话框；提问和回复内容可分别用不同背景色加强区分
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneChatUserBg/Header` 与 `InkstoneChatAssistantBg/Header`；`ai_chat.lua` 重构 `render_transcript()` 实现右对齐提问气泡、左对齐回答气泡、中文安全最大宽度换行与代码块保护。
  - **历史** [2026-12-24 11:19:00] 提出: ai: 改进chat会话界面，可参考社交聊天软件，提问消息在右侧，回答消息在左侧，两侧的消息各自有最大宽度限制，避免长消息充满整个对话框；提问和回复内容可分别用不同背景色加强区分
  - **历史** [2026-12-24 12:28:00] 修复: `colors/inkstone.lua` 新增 `InkstoneChatUserBg/Header` 与 `InkstoneChatAssistantBg/Header`；`ai_chat.lua` 重构 `render_transcript()` 实现右对齐提问气泡、左对齐回答气泡、中文安全最大宽度换行与代码块保护。
- [x] `#68` [2026-12-24 11:41:00] (`done`, 更新于 2026-12-24 12:25:00, `ft=inkstone_help`): feedback: 弹出浮窗显示完整内容时，应注意光标当前所在位置，尽量不让浮窗覆盖光标所在行
  - **处理说明**：`ui.lua` 新增共享定位辅助 `M.place_preview_avoiding_cursor()`，Feedback 面板与 Org Agenda 详情浮窗均按光标屏幕行自动选择上方或下方弹出，严禁覆盖光标行。
  - **历史** [2026-12-24 11:41:00] 提出: feedback: 弹出浮窗显示完整内容时，应注意光标当前所在位置，尽量不让浮窗覆盖光标所在行
  - **历史** [2026-12-24 12:25:00] 修复: `ui.lua` 新增共享定位辅助 `M.place_preview_avoiding_cursor()`，Feedback 面板与 Org Agenda 详情浮窗均按光标屏幕行自动选择上方或下方弹出，严禁覆盖光标行。
- [x] `#66` [2026-12-24 11:26:00] (`done`, 更新于 2026-12-24 11:26:00, `ft=inkstone_help`): feedback: 添加编辑follow意见时，将之前的问题和处理记录也显示出来供参考
  - **处理说明**：已合并至 #42
  - **追问** [x] #F1 [2026-12-24 11:26:00] 继续检查，经测试'原问题与处理意见'浮窗未出现
  - **追问** [x] #F2 [2026-12-24 11:26:00] 历史信息仍然没有正常展示
- [x] `#57` [2026-12-24 00:03:00] (`done`, 更新于 2026-12-24 11:24:00, `ft=inkstone_help`): ai: chat会话输入栏上方仍然有重复的快捷按键提示，状态栏里已经有了；normal模式下应该允许往上移动光标浏览历史聊天记录，方便拷贝使用生成的代码片段或者关键描述信息
  - **处理说明**：`ai_chat.lua` 精简输入栏标题为 `> Ask` / `> Ask [INSERT]`（移除重复提示）；Normal 模式下在输入栏按 `k`/`<Up>` 可直接进入历史记录底部自由滚动与拷贝，在历史底部按 `j`/`<Down>` 返回输入栏。
  - **历史** [2026-12-24 00:03:00] 提出: ai: chat会话输入栏上方仍然有重复的快捷按键提示，状态栏里已经有了；normal模式下应该允许往上移动光标浏览历史聊天记录，方便拷贝使用生成的代码片段或者关键描述信息
  - **历史** [2026-12-24 11:24:00] 修复: `ai_chat.lua` 精简输入栏标题为 `> Ask` / `> Ask [INSERT]`（移除重复提示）；Normal 模式下在输入栏按 `k`/`<Up>` 可直接进入历史记录底部自由滚动与拷贝，在历史底部按 `j`/`<Down>` 返回输入栏。
- [x] `#58` [2026-12-24 00:17:00] (`done`, 更新于 2026-12-24 00:41:00, `ft=inkstone_help`): feedback: 追加修改意见导致条目重新进入open状态后，在该条目上按E应该是编辑修改追加的意见，而不是原始记录
  - **处理说明**：`telemetry.lua` 新增 `M.edit_followup()`，在 `status == "open"` 且已有 `followup`（补充意见）的条目上按 `E` 会打开编辑补充意见的 8 行宽框而非覆盖原始记录。
  - **追问** [x] #F1 [2026-12-24 00:41:00] hello
- [x] `#59` [2026-12-24 00:18:00] (`done`, 更新于 2026-12-24 00:39:00, `ft=inkstone_help`): feedback: f按键只适用于待确认的条目，而不是所有条目都可追加意见
  - **处理说明**：`telemetry.lua` 的 `f` 快捷键与 `M.add_followup()` 均改为仅允许 `status == "review"`（`[?]` 待确认）条目使用；在其它状态条目上按 `f` 会友好提示且不改变状态。
  - **历史** [2026-12-24 00:18:00] 提出: feedback: f按键只适用于待确认的条目，而不是所有条目都可追加意见
  - **历史** [2026-12-24 00:39:00] 修复: `telemetry.lua` 的 `f` 快捷键与 `M.add_followup()` 均改为仅允许 `status == "review"`（`[?]` 待确认）条目使用；在其它状态条目上按 `f` 会友好提示且不改变状态。
- [x] `#60` [2026-12-24 00:20:00] (`done`, 更新于 2026-12-24 00:38:00, `ft=inkstone_help`): feedback: A触发分析时，没有动画提示分析正在进行中
  - **处理说明**：`telemetry.lua` 在 `M.analyze()` 期间启动 100ms spinner 定时器，面板顶部显示 `⠋ 正在运行 AI 自我诊断分析，请稍候...` 并在底部状态栏显示 `Feedback ⠋ 分析中`，结束/报错/关闭时自动清理定时器。
  - **历史** [2026-12-24 00:20:00] 提出: feedback: A触发分析时，没有动画提示分析正在进行中
  - **历史** [2026-12-24 00:38:00] 修复: `telemetry.lua` 在 `M.analyze()` 期间启动 100ms spinner 定时器，面板顶部显示 `⠋ 正在运行 AI 自我诊断分析，请稍候...` 并在底部状态栏显示 `Feedback ⠋ 分析中`，结束/报错/关闭时自动清理定时器。
- [x] `#31` [2026-12-23 13:31:00] (`done`, 更新于 2026-12-24 00:19:00, `ft=inkstone_help`): 修改Ai命令为全大写AI
  - **处理说明**：将用户命令 `:Ai` 统一重命名为 `:AI`（涉及 `ai.lua`、`statusline.lua`、`ui.lua`、`init.lua`、`README.md` 及测试），`:InkstoneReload` 会自动清理旧 `:Ai`。
  - **历史** [2026-12-23 13:31:00] 提出: 修改Ai命令为全大写AI
  - **历史** [2026-12-24 00:19:00] 修复: 将用户命令 `:Ai` 统一重命名为 `:AI`（涉及 `ai.lua`、`statusline.lua`、`ui.lua`、`init.lua`、`README.md` 及测试），`:InkstoneReload` 会自动清理旧 `:Ai`。
- [x] `#52` [2026-12-23 22:23:00] (`done`, 更新于 2026-12-24 00:08:00, `ft=inkstone_help`): 鉴于状态栏已经完整给出了当前光标所在面板支持的快捷按键，面板内头部无需再额外说明按键
  - **处理说明**：移除 Feedback 面板与 Org Agenda 顶部的 `Keys:` 快捷键说明行，以及 AI Chat 会话/文件管理浮窗底部的重复按键提示行，统一以底部状态栏为准。
  - **历史** [2026-12-23 22:23:00] 提出: 鉴于状态栏已经完整给出了当前光标所在面板支持的快捷按键，面板内头部无需再额外说明按键
  - **历史** [2026-12-24 00:08:00] 修复: 移除 Feedback 面板与 Org Agenda 顶部的 `Keys:` 快捷键说明行，以及 AI Chat 会话/文件管理浮窗底部的重复按键提示行，统一以底部状态栏为准。
- [x] `#54` [2026-12-23 22:42:00] (`done`, 更新于 2026-12-23 23:57:00, `ft=inkstone_help`): 弹窗的多层叠加体验不好，没有采用不同的颜色，导致内容较多时难以做区分
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneFloatLayer2/3`、`InkstoneFloatBorder2/3`、`InkstoneFloatTitle2/3` 分层配色；`ui.lua` 提供 `float_depth()` 与 `float_winhighlight(layer)`，已在 `float_win`、`vim.ui.input`、`picker`、Feedback 详情浮窗、AI Chat 会话/文件浮窗及 Org Capture 中自动按层级区分背景与边框。
  - **历史** [2026-12-23 22:42:00] 提出: 弹窗的多层叠加体验不好，没有采用不同的颜色，导致内容较多时难以做区分
  - **历史** [2026-12-23 23:57:00] 修复: `colors/inkstone.lua` 新增 `InkstoneFloatLayer2/3`、`InkstoneFloatBorder2/3`、`InkstoneFloatTitle2/3` 分层配色；`ui.lua` 提供 `float_depth()` 与 `float_winhighlight(layer)`，已在 `float_win`、`vim.ui.input`、`picker`、Feedback 详情浮窗、AI Chat 会话/文件浮窗及 Org Capture 中自动按层级区分背景与边框。
- [x] `#55` [2026-12-23 22:44:00] (`done`, 更新于 2026-12-23 23:56:00, `ft=inkstone_help`): feedback: 针对ai对问题的处理结果，可以提出进一步修改意见，而不是只能确认归档
  - **处理说明**：`telemetry.lua` 新增 `followup`（`**补充意见**`）字段与 `f` 快捷键（8 行宽框输入）：对 `[?]` 或任意条目提出意见后自动退回 `open` 待处理状态，保留原 `处理说明` 并在面板与浮窗中同步展示。
  - **历史** [2026-12-23 22:44:00] 提出: feedback: 针对ai对问题的处理结果，可以提出进一步修改意见，而不是只能确认归档
  - **历史** [2026-12-23 23:56:00] 修复: `telemetry.lua` 新增 `followup`（`**补充意见**`）字段与 `f` 快捷键（8 行宽框输入）：对 `[?]` 或任意条目提出意见后自动退回 `open` 待处理状态，保留原 `处理说明` 并在面板与浮窗中同步展示。
- [x] `#25` [2026-12-23 12:19:00] (`done`, 更新于 2026-12-23 22:46:00, `ft=inkstone_help`): feedback面板的y命令没什么用，FEEDBACK.md文件已经很容易查看了
  - **处理说明**：移除反馈面板内的 `y` 快捷键及 `yank_open_markdown` 实现，同步精简菜单与状态栏提示。
  - **历史** [2026-12-23 12:19:00] 提出: feedback面板的y命令没什么用，FEEDBACK.md文件已经很容易查看了
  - **历史** [2026-12-23 22:46:00] 修复: 移除反馈面板内的 `y` 快捷键及 `yank_open_markdown` 实现，同步精简菜单与状态栏提示。
- [x] `#26` [2026-12-23 12:29:00] (`done`, 更新于 2026-12-23 22:44:00, `ft=inkstone_help`): feedback面板标题栏提示了支持的快捷键，该显示是冗余的，面板头部已经给了相对更详细的使用说明
  - **处理说明**：精简 `Inkstone Feedback` 浮窗标题为 `Inkstone Feedback`（归档视图为 `Inkstone Feedback [Archived]`），移除标题栏内重复的快捷键列表。
  - **历史** [2026-12-23 12:29:00] 提出: feedback面板标题栏提示了支持的快捷键，该显示是冗余的，面板头部已经给了相对更详细的使用说明
  - **历史** [2026-12-23 22:44:00] 修复: 精简 `Inkstone Feedback` 浮窗标题为 `Inkstone Feedback`（归档视图为 `Inkstone Feedback [Archived]`），移除标题栏内重复的快捷键列表。
- [x] `#30` [2026-12-23 13:29:00] (`done`, 更新于 2026-12-23 22:20:00, `ft=inkstone_help`): feedback: ai完成修复、改进工作后，应将相应的条目自动置为待确认状态，并附加针对其完成的检查、修复、改进工作（可在浮窗中展示说明），经确认后进入archived状态
  - **处理说明**：`telemetry.lua` 新增四态（`open`/`review`/`done`/`wontfix`）与 `resolution`（`**处理说明**`）字段；`FEEDBACK.md` 支持 `## 待确认验收` 与 `[?]` 标记，面板光标停留或按 `K` 可在浮窗查看完整处理说明，按 `x`/`<CR>` 确认后移入归档 `[x]`。同步更新 `AGENTS.md` 规范。
  - **历史** [2026-12-23 13:29:00] 提出: feedback: ai完成修复、改进工作后，应将相应的条目自动置为待确认状态，并附加针对其完成的检查、修复、改进工作（可在浮窗中展示说明），经确认后进入archived状态
  - **历史** [2026-12-23 22:20:00] 修复: `telemetry.lua` 新增四态（`open`/`review`/`done`/`wontfix`）与 `resolution`（`**处理说明**`）字段；`FEEDBACK.md` 支持 `## 待确认验收` 与 `[?]` 标记，面板光标停留或按 `K` 可在浮窗查看完整处理说明，按 `x`/`<CR>` 确认后移入归档 `[x]`。同步更新 `AGENTS.md` 规范。
- [x] `#45` [2026-12-23 15:33:00] (`done`, 更新于 2026-12-23 22:19:00, `ft=inkstone_help`): feedback面板中的R键似乎没有效果
  - **处理说明**：修复 `telemetry.lua` 面板 `R` 键逻辑：始终强制重新解析 `FEEDBACK.md`（若不存在则自动生成）、刷新内存/磁盘状态与面板内容，并通过 `nvim_echo` 即时提示最新统计（待确认/待处理/已归档数量）。
  - **历史** [2026-12-23 15:33:00] 提出: feedback面板中的R键似乎没有效果
  - **历史** [2026-12-23 22:19:00] 修复: 修复 `telemetry.lua` 面板 `R` 键逻辑：始终强制重新解析 `FEEDBACK.md`（若不存在则自动生成）、刷新内存/磁盘状态与面板内容，并通过 `nvim_echo` 即时提示最新统计（待确认/待处理/已归档数量）。
- [x] `#51` [2026-12-23 16:12:00] (`done`, 更新于 2026-12-23 22:18:00, `ft=inkstone_help`): dev ai会话打开时，neovim退出耗时较长，怀疑与ai配额用光的状态有关系
  - **处理说明**：`agent_term.lua` 的 `VimLeavePre` 改为调用 `M.stop({ force = true })`，直接向进程组/PID 发送 `SIGKILL` 并跳过 `jobwait(250)`，避免退出时等待阻塞的 `agy` 会话或配额超时。
  - **历史** [2026-12-23 16:12:00] 提出: dev ai会话打开时，neovim退出耗时较长，怀疑与ai配额用光的状态有关系
  - **历史** [2026-12-23 22:18:00] 修复: `agent_term.lua` 的 `VimLeavePre` 改为调用 `M.stop({ force = true })`，直接向进程组/PID 发送 `SIGKILL` 并跳过 `jobwait(250)`，避免退出时等待阻塞的 `agy` 会话或配额超时。
- [x] `#32` [2026-12-23 13:33:00] (`done`, 更新于 2026-12-23 13:33:00, `ft=inkstone_help`): 增加命令搜索执行弹窗（参考sublime），通过contrl-shift-p弹出
  - **处理说明**：已合并至 #44
  - **追问** [x] #F1 [2026-12-23 13:33:00] c-s-p无法生效；命令列表只需支持inkstone内置的即可，无需支持所有nvim指令
  - **追问** [x] #F2 [2026-12-23 13:33:00] ctrl-shift-p仍然不能有效唤出命令弹窗
- [x] `#27` [2026-12-23 12:49:00] (`done`, 更新于 2026-12-23 12:49:00, `ft=markdown`): org: o/O/ret等方式添加新行时根据光标上下文自动填充模板内容，如新的todo任务/表格行/列表/链接/引用；在表格内敲击tab不应该再折叠当前子树，转而采用如下表现：tab会自动格式化表格（废弃<leader>n=快捷键）和切换同行下一个cell，如果位于最后一列则增加新列，shift-tab往反方向切换cell
  - **处理说明**：已合并至 #43
  - **追问** [x] #F1 [2026-12-23 12:49:00] 基本功能有了，但仍然有缺陷：1)在任务标题下新增行应该添加的是具体任务，而不是新的任务标题；2)在表格头下新增行应该自动在数据区添加新一行数据，而不是多了一行头部
  - **追问** [x] #F2 [2026-12-23 12:49:00] 没有区分O和o两类行插入情况，O是在上方插入，不应该根据下方标题内容确定插入效果

