# Inkstone 视觉设计参考基准

本文档沉淀 **Inkstone** 的视觉设计原则、对比度红线、表面与光标行阶梯、状态栏与信息面板规范、
字形排版、模式感知光标、动效预算、Kaiju 宿主渲染及跨终端验收清单，
作为后续配色、浮窗、面板和交互修改的统一参考基准。

- 主题实现：`nvim/colors/inkstone.lua`
- 平台能力：`nvim/lua/inkstone/core/platform.lua`
- 共享浮窗、滚动条与信息面板着色：`nvim/lua/inkstone/plugins/ui.lua`
- 全局状态栏与响应式降级：`nvim/lua/inkstone/plugins/statusline.lua`
- Kaiju 原生宿主渲染：`nvim/kaiju/{grid,cursor,fonts}.go`
- 架构总览：[DESIGN.md](DESIGN.md)

---

## 1. 核心视觉原则与层级优先级

1. **墨蓝低噪基底，提亮额度留给焦点**：大面积编辑区保持低饱和墨蓝（`#1c1e26`），
   侧栏使用略深基底（`#181a22`），仅对当前焦点、选中项、需要阅读的元信息及关键状态提升亮度。
2. **颜色不是唯一载体**：状态、增删、未读、高危确认、生效服务必须同时有文字、前缀符号或位置区分，
   保证在灰度、色弱和低色终端下依然可辨。
3. **无强制 Nerd Font，克制字形与 `ambiwidth=single` 边界**：
   - 严格禁止 Emoji（`⏱` `⚡` `⏳` `🧑` `⚠`）及在 CJK 终端易碰撞的 `EAW=A` 字符（`×` `…` `≥` `★` `±`）
     进入状态栏、截断后缀与对齐列；优先纯 ASCII（`...`、`*`、`(xN)`、`!`、`?`、`[!]`、`[CLK]`、`+/-`）。
   - 允许有限几何/框线符号（`▸` `▾` `●` `▎` `┃` `│` `─` `╭╮╰╯` `╱` `▁` `█` `░`），其中属于 `EAW=A` 的
     框线与圆点默认要求终端 `ambiwidth=single`，且在正文/标题中使用时右侧必须留空格、禁止紧贴文字。
4. **同屏幕叠加优先级**（从高到低）：
   1. 输入光标 / 当前焦点窗边框（`InkstoneFloatBorderFocus`）
   2. 当前搜索命中（`CurSearch` / `IncSearch`）与选中行匹配字符（`InkstonePickerMatchSel`）
   3. 选中行 / 浮窗光标行 / 视觉选区（`InkstonePickerCursor` / `InkstoneFloatCursorLine1..3` / `Visual`）
   4. 诊断、错误与高危提示
   5. 语义范围底色（Diff 行背景、问答轮次交替底色、引用高亮、AI 气泡卡片）
   6. 装饰线、滚动条轨道、空白符与背景分屏分隔线

---

## 2. 对比度红线与语义调色板

使用线性化 sRGB 相对亮度公式 `(Lmax + 0.05) / (Lmin + 0.05)`（默认不透明 TrueColor 测量）：

| 类别 | 最低目标 | 代表高亮组 | 实测配对（TrueColor） | 对比度 |
| --- | --- | --- | --- | --- |
| 长正文与主内容 | `>= 7.0:1` | `Normal` / `NormalFloat` / `Layer2` / `Layer3` | `#d8dee9` / `#1c1e26` · `#252936` · `#2d3348` · `#e5eaf5` / `#363d54` | 12.31 / 10.73 / 9.26 / 8.92:1 |
| 浮窗光标行正文 | `>= 7.0:1` | `NormalFloat`..`Layer3` on `FloatCursorLine1..3` | `#d8dee9` / `#30374f` · `#38415e` · `#e5eaf5` / `#414b6a` | 8.71 / 7.45 / 7.14:1 |
| 代码注释（含当前行） | `>= 4.5:1` | `Comment` on `Normal` / `CursorLine` | `#8590b0` / `#1c1e26` · `#242734` | 5.24 / 4.67:1 |
| 浮窗弱文字与页脚 | `>= 4.5:1` | `FloatFooter` / `FloatMuted1..3`（含光标行） | `#9aa5ce` / `#252936`..`#30374f` · `#aeb9dc` / `#38415e` · `#bcc7e6` / `#414b6a` | 5.97..4.84 / 5.16 / 5.10:1 |
| 面板弱文字与标题（选中底上） | `>= 4.5:1` | `InkstoneFeedbackMuted` / `Bracket` / `OrgCancel` / `BugTitle` | `#9aa5ce` / `#2f374f` · `#ff8097` / `#2f374f` | 4.86 / 4.94:1 |
| 三级叠窗语义前景 | `>= 4.5:1` | `InkstoneFloatError3` / `Info3`（含光标行） | `#ffa8b8` / `#363d54`..`#414b6a` · `#adc8ff` / `#363d54`..`#414b6a` | 5.91..4.73 / 6.39..5.12:1 |
| 选中行匹配与临界标 | `>= 4.5:1` | `InkstonePickerMatchSel` / `InkstoneTokenCritFg` | `#ffd787` / `#33467c` · `#ff99ac` / `#33467c` | 6.64 / 4.51:1 |
| 状态栏诊断与忙态胶囊 | `>= 4.5:1` | `InkstoneStatusDiag*` / `InkstoneChatBusy` | `#f7768e` / `#2b3040` · `#94b8ff` / `#343b50` | 4.96 / 5.59:1 |
| 内联提示与 CodeLens | `>= 4.5:1` | `LspInlayHint` / `LspCodeLens` | `#8792b0` / `#20232e` · `#1c1e26` | 5.05 / 5.36:1 |
| 关键边框与滑块 | `>= 3.0:1` | `FloatBorder` / `PmenuThumb` / `FloatThumb1..3` | `#677394` / `#252936` · `#7aa2f7` / `#1f222e` | 3.08 / 6.29:1 |
| 轨道与弱装饰 | 可辨且克制 | `FloatSbar1..3` / `LineNr` / `WinSeparator` | `#5d6885` / `#252936` · `#6c7693` / `#1c1e26` · `#4c5673` / `#1c1e26` | 2.61 / 3.68 / 2.28:1 |

### 颜色语义边界

- **中性蓝（`#7aa2f7` / `#a9c4ff`）**：普通焦点、层级抬升（L2/L3）、常规标题、活动滑块、分屏缩放导引线（`InkstoneResizeGuide`）。
- **琥珀金（`#e5c07b` / `#ff9e64` / `#ffd787`）**：警告、匹配命中、当前行号、Command / Operator-Pending 模式、Agent 模式。
  **不要用橙/黄作为普通三级浮窗边框或中性布局导引线**，避免与警告状态混淆。
- **珊瑚红（`#f7768e` / `#ff8097`）**：错误、删除、逾期、Replace / Auto 模式、高危二次确认（`ui.confirm(..., { danger = true })`）。
- **青绿（`#4fd6be` / `#9ece6a`）**：成功、新增、链接、提示（Hint）、Terminal 模式、已确认归档。
- **冷紫（`#bb9af7`）**：关键字、Visual 模式、等待态、Feedback 笔记分类、Feedback 诊断忙态。

---

## 3. 表面阶梯、浮窗层级、侧栏与滚动条

### 单调表面与光标行阶梯（TrueColor / 256 色）

| 层级 | 用途 | TrueColor 背景 | 256 色 `ctermbg` | 配套光标行（正向提亮） | 默认边框 / 标题 |
| --- | --- | --- | --- | --- | --- |
| Sidebar | Explorer、Outline、`:Git` 面板 | `#181a22`（透明模式 `NONE`） | `233` | `CursorLine` `#242734` | `WinBar:InkstoneSidebarWinBar` |
| Base | 编辑区、`Normal` | `#1c1e26`（透明模式 `NONE`） | `234` | `CursorLine` `#242734`（1.12x） | `WinSeparator` `#4c5673` |
| L1 | 主浮窗、Picker、Chat、补全菜单 | `#252936` | `236` | `InkstoneFloatCursorLine1` `#30374f`（1.23x） | `FloatBorder` `#677394`（焦点窗用 `InkstoneFloatBorderFocus` `#7aa2f7`） |
| L2 | 二级叠窗（AI 建议叠窗、会话/文件/Tray、二级确认） | `#2d3348` | `237` | `InkstoneFloatCursorLine2` `#38415e`（1.24x） | `InkstoneFloatBorder2` `#7aa2f7` / `InkstoneFloatTitle2` |
| L3 | 三级叠窗（中性冰蓝，映射高对比语义前景） | `#363d54` | `238` | `InkstoneFloatCursorLine3` `#414b6a`（1.25x） | `InkstoneFloatBorder3` `#a9c4ff` / `InkstoneFloatTitle3` |
| Danger | 高危确认（删文件/目录、删会话、回退/撤销/重置、中止在途任务、放弃重构、清建议、重启 Kaiju） | 复用 L1/L2/L3 | `236`/`237`/`238` | 同层 `FloatCursorLine` | `FloatBorderDanger1..3` / `TitleDanger` |
| Detail | Feedback `K` 详情与追问参考浮窗 | `#14252b`（轮次 `#172c32`/`#20263a`） | `234` | `FeedbackPreviewCL` `#1d353d` | `FeedbackPreviewBorder`/`Title`/`Footer` |

- 所有浮窗（含 AI Chat 与 Feedback `K` 详情 `theme = "feedback_preview"`）必须通过 `ui.float_winhighlight(layer, title_hl, opts)` 生成 `winhighlight`，
  自动匹配各层 `FloatFooter`、`CursorLine`、`Comment`（非斜体 `InkstoneFloatMuted1..3`）与 L3 语义映射；代码预览/Diff 浮窗传 `{ keep_comment = true }` 保留语法注释语义。
- `ui.float_win()` 在 `enter ~= false` 时默认开启 `focused = true`（L1 显示 `InkstoneFloatBorderFocus` 蓝框）；
  组合多窗界面（`Picker`、`AI Chat`、`AI Suggestions` 四窗格、`AI Refactor` 三窗格）共用同一 `layer` 与 `zindex = 50 + layer * 10`，只对当前焦点窗应用 `focused = true`。
- AI Chat 气泡底色保持清晰分离：用户气泡 `#263650`（偏亮卡片），助手气泡 `#1f2330`（偏深卡片），均与 `NormalFloat` `#252936` 可辨。
- 模态遮罩使用独立的 `InkstoneModalBackdrop`（恒带实底 `#11131a`、`winblend = 78`、`zindex = 40`），确保透明背景下遮罩依然有效压暗背景。
- 普通正文浮窗使用圆角边框（`border = "rounded"`）；遮罩、缩放导引线与自绘滚动条辅助窗必须 `border = "none"`。

### 状态栏与信息面板统一模板

1. **状态栏显式背景红线**：渲染进全局 `statusline` 或浮窗 `winbar` 的所有高亮组均须显式携带与宿主一致的
   `bg` / `ctermbg`（如 `InkstoneStatusDiag*` 携带 `#2b3040` / `237`、`InkstoneFloatBar*1..3` 携带各层底色），
   严禁直接混入 `bg = NONE` 的全局高亮组产生色块黑洞。
2. **状态栏字重与 80 列响应式降级**：`StatusLine` 保持常规字重，仅模式徽标、文件状态标（`[+]`/`[RO]`，
   `InkstoneStatusFileFlag`）、关键快捷键与告警胶囊加粗；常规编辑态状态栏超宽时按优先级逐级折叠：
   `enc[ff]` -> `LSP` -> `pathshorten()` -> `ft` -> `git diff` 统计 -> 仅文件名 `:t` -> 隐藏 `git`，
   始终保住模式、文件名、诊断、活动胶囊与光标位置。
3. **信息浮窗与列表面板规范**：
   - 使用 `ui.divider(width)` 按窗口宽度生成 `─` 分隔线（避免硬编码固定长度或混用 `-`）。
   - 键值/状态面板（`:Lsp info`、`:AI status`、`Git Blame`、`Org Clock Report`、`Org Sync Status`）统一通过
     `ui.style_kv_buf()` 着色标题、分隔线、键名、语义状态、配额条与空状态占位符；原始 Lua 数据浮窗（如 `:Kaiju`）
     附加 `syntax = "lua"`。
   - 浮窗标题仅保留身份与计数，不在标题内重复堆砌底部状态栏已展示的快捷键提示；空列表与加载占位符统一使用 `InkstoneFeedbackMuted`。

### 宿主匹配滚动条与选中态优先级

- 自绘右边框滚动条（`│` / `┃`）与横向 `footer` 滚动条（`-` / `=`）均通过 `ui.lua` 的 `resolve_scrollbar_hls()` 自动匹配宿主底色（L1/L2/L3/Detail）。
- 原生补全滑块 `PmenuThumb` 使用 `#7aa2f7`（相对轨道 `#1f222e` 达 6.29:1），避免低对比消失。
- 列表选中行先绘制 `InkstonePickerCursor`（`priority = 100`），再绘制多选标记与匹配字符（`priority = 150`）；
  选中行内命中字符统一使用 `InkstonePickerMatchSel`（`#ffd787` on `#33467c`，6.64:1），
  非选中行使用 `InkstonePickerMatch`（`#ff9e64` bold）。
- 主面板（Feedback / Agenda）仅整项选中，不叠加局部问答交替底色；只有详情浮窗内部按轮次轻微交替。

---

## 4. 字形、标题层级与中英文排版

- **Markdown 标题层级**（同时作用于 `markdownH1..H6` 与 `@markup.heading.1..6`）：
  - H1：`#7aa2f7` 粗体 · H2：`#4fd6be` 粗体 · H3：`#bb9af7` 粗体
  - H4：`#e5c07b` 常规字重 · H5：`#a9d1e8` 常规字重 · H6：`#9aa5ce` 常规字重
- **粗体使用约束**：粗体保留给活动标题、模式徽标、文件修改标、当前行号、高优先级标记与关键快捷键；正文、文件路径、说明文本与普通列表保持常规字重。
- **斜体与中文回退**：中文回退字体易产生粗糙合成斜体，除代码注释/参数外禁止在中文面板和浮窗说明使用 `Comment` 斜体（浮窗默认自动映射为非斜体 `InkstoneFloatMuted1..3`）；在不支持斜体的终端自动跳过。
- **折行规范**：所有正文折行浮窗统一走 `ui.apply_prose_wrap(win, buf, opts)`，对含宽字符的中文内容禁用 `linebreak = true`。
- **标准检查样本**：`0O 1Il 中文 │ ▸ ⠋ ╭─╮`，用来核对数字/字母辨识、中文双宽对齐、圆角边框与转帧高度。

---

## 5. 光标设计规范

光标颜色与状态栏模式徽标严格同源，并通过“形状 + 颜色 + 闪烁”多重编码，保证任意终端下都不靠单一通道识别模式。

| 模式 | `guicursor` 范围 | 状态栏徽标 | 形状 | 高亮组 | 光标色 / 字符色 | 字符对比 / 对 `CursorLine` | 闪烁节奏（默认） |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Normal / showmatch | `n-sm` | `NORMAL` | `block` | `Cursor` | `#8eb2ff` / `#1c1e26` | 7.89:1 / 7.04:1 | 常亮 |
| Visual / Select | `v` | `VISUAL` | `block` | `InkstoneCursorVisual` | `#bb9af7` / `#1c1e26` | 7.19:1 / 6.42:1 | 常亮 |
| Command | `c` | `COMMAND` | `block` | `InkstoneCursorCommand` | `#e5c07b` / `#1c1e26` | 9.63:1 / 8.59:1 | 常亮 |
| Operator-Pending | `o` | `O-PEND` | `hor20` | `InkstoneCursorCommand` | `#e5c07b` / `#1c1e26` | 9.63:1 / 8.59:1 | 常亮 |
| Insert | `i-ci-ve` | `INSERT` | `ver25` | `InkstoneCursorInsert` | `#9ece6a` / `#1c1e26` | 9.10:1 / 8.12:1 | `wait300-off450-on450` |
| Replace | `r-cr` | `REPLACE` | `hor20` | `InkstoneCursorReplace` | `#f7768e` / `#1c1e26` | 6.28:1 / 5.61:1 | `wait300-off450-on450` |
| Terminal | `t` | `TERM` | `block` | `TermCursor` | `#4fd6be` / `#1c1e26` | 9.26:1 / 8.27:1 | `wait300-off450-on450` |
| Terminal（非焦点） | - | - | `block` | `TermCursorNC` | `#4c5673` / `#d8dee9` | 5.39:1 / - | 常亮 |

- 辅助链接：`lCursor -> Cursor`、`CursorIM -> InkstoneCursorInsert`。
- **双通道与宿主适配**：GUI 与 Kaiju 宿主同时渲染形状、模式色及双宽中文完整光标覆盖（`block` 与 `horizontal` 在双宽字符均覆盖 2 列）；普通 TTY 若忽略模式色，自动退化为形状 + 状态栏模式徽标。
- **闪烁原则**：浏览/命令/等待操作态（Normal/Visual/Command/Operator-Pending）保持常亮稳重；等待键入的态
  （Insert/Replace/Terminal）启用 `blinkwait300-blinkoff450-blinkon450`。`vim.g.inkstone_reduced_motion = true`
  时全部模式保持常亮（运行期修改后可执行 `:InkstoneReload` 或 `require("inkstone.core.options").apply_guicursor()` 立即生效）。

---

## 6. 动画设计与注意力预算

### 四层动画模型

| 层级 | 用途 | 节奏 / 时长 | 约束 |
| --- | --- | --- | --- |
| 瞬态微反馈 | Yank / Put 操作确认 | `150 ms` 一次性 | 零定时器泄漏；`reduced_motion` 跳过 |
| 连续进度 | 后台异步任务与服务探测 | 主节奏 `120 ms` · 面板次节奏 `240 ms` | 同任务只留一个主要运动位；完成立即停表 |
| 消息提醒 | 未读回复、会话 `[NEW]` 与待处理反馈脉冲 | `600 ms` 间隔 | 状态栏提醒共用计时器，清空即停。会话列表默认闪烁 3 轮 |
| 结构过渡与节流 | 分屏缩放、预览延迟、滚屏、终端贴底跟随 | `16–160 ms` 防抖 / 合并 | 优先减少抖动与多余 `SIGWINCH` |

### 全量动效点位与静音退化（`vim.g.inkstone_reduced_motion`）

| 动效点位 | 位置 | 默认行为 | `reduced_motion = true` |
| --- | --- | --- | --- |
| Yank / Put 高亮 | `core/autocmds.lua` | `vim.hl.hl_op({ timeout = 150 })` | 跳过闪烁高亮 |
| 插入/替换/终端光标 | `core/options.lua` / `kaiju/cursor.go` | `blinkwait300-blinkoff450-blinkon450` | 全部模式常亮（保留形状与色彩） |
| 状态栏后台任务徽标 | `plugins/statusline.lua` | `120 ms` 主转帧（共享帧序列） | 停表，静态 `*` 前缀 |
| `:AI switch` 服务探测 | `plugins/ai.lua` | `120 ms` 延时/额度转帧 | 停表，静态 `*` 前缀 |
| Feedback 诊断行 | `plugins/telemetry.lua` | `240 ms` 低对比 extmark；左侧标签纯文字 | 停表，静态 `*` 前缀 |
| 未读回复 / 反馈 / Chat 会话 `[NEW]` 脉冲 | `plugins/statusline.lua` / `ai_chat.lua` | 状态栏持续闪烁，列表闪烁 3 轮后常亮 | 停表，直接常亮 |
| Agenda 悬停预览防抖 | `plugins/org.lua` | 光标停留 `120 ms` 后弹出详情 | 保留（属交互防抖） |
| 终端分屏缩放预览 | `core/keymaps.lua` | 中性焦点蓝竖线预览，`160 ms` 后一次性提交 | 保留（属防卡顿节流） |
| 长段折行翻页 | `plugins/ui.lua` 等 | `smoothscroll = true` 视觉行滚动 | 保留（属结构可读性） |
| Dev 终端贴底跟随 | `plugins/agent_term.lua` | `35 ms` 节流，上翻自动暂停 | 保留（属输入防抖） |

配置项：`vim.g.inkstone_notify_blink_ms`（默认 `600`）、`vim.g.inkstone_notify_blink_cycles`（正整数限制两处闪烁轮数，`0` 直接常亮）、
`vim.g.inkstone_reduced_motion`（默认 `false`）。

---

## 7. Kaiju 原生 Go 宿主渲染基准

嵌入式 Kaiju 工作区（`nvim/kaiju/{grid,cursor,fonts}.go`）与终端 TrueColor 保持同等视觉语义：

- **首帧底色一致**：`newGrid` 默认初始化为 Inkstone 墨蓝 `#1c1e26` / `#d8dee9`，消除加载首帧灰黑闪屏。
- **字重与文本修饰**：英文/ASCII 粗体使用内置 `gomonobold`，中文与回退字形粗体使用 1px 偏移合成；
  完整渲染 `underline` / `underdouble` / `underdotted` / `underdashed` / `undercurl`（按 `sp` 绘制波浪线）与 `strikethrough`。
- **双宽字符光标与样式热更新**：`block` 与 `horizontal` 光标停留在双宽中文字符上时完整覆盖 2 列；`hl_attr_define` 更新样式时自动标脏所有引用该样式的可见行。
- **字形探针**：`symbolProbes` 覆盖全部 UI 图标、盲文转帧、圆角边框（`╭╮╰╯─│`）、Diff 斜线（`╱`）、Git 删除符（`▁`）与进度块（`█░`）。

---

## 8. 跨终端退化与验收清单

### 终端色彩等级（`platform.term_colors()`）

主题按以下顺序选择色彩回退，也可通过 `vim.g.inkstone_term_colors`（`256` / `16` / `8`）显式覆盖：

- **GUI / TrueColor**：完整 24-bit 十六进制配色与 ANSI `terminal_color_0..15`。
- **256 色**（含默认 macOS `Apple_Terminal`）：单调背景索引 `233(Sidebar) -> 234(Base) -> 236(L1) -> 237(L2) -> 238(L3)` 与对应光标行 `235/238/239/240`。
- **16 色**（如 `TERM=linux` / `16color` / `rxvt`）：使用 0–15 标准索引，`CursorLine` 启用 `underline`，任意高亮组严禁前景与背景同色。
- **8 色**（如无 `COLORTERM`/`TERM_PROGRAM` 的 `dumb` / `vt100` / `ansi` / 裸 `xterm`）：自动折叠高亮索引至 0–7 并防同色碰撞，`Visual` 启用 `reverse`，`InkstonePanelActiveItem` 保持独立蓝底可辨。
- **透明背景（`vim.g.inkstone_transparent = true`）**：清除编辑区/侧栏基底（`Normal`/`InkstoneSidebar`/`WinBar`）
  及行内虚文本背景（`DiagnosticVirtualText*`/`LspInlayHint`），浮窗维持独立表面色，
  模态遮罩通过 `InkstoneModalBackdrop` 维持压暗效果。

### 修改后最小验收清单

1. **自动化回归**：运行 `./nvim/tests/run.sh`，确保对比度矩阵、浮窗光标行正向阶梯、全表 16/8 色零碰撞、状态栏显式背景与 80 列降级、字形守卫、光标模式色与 Kaiju 渲染测试全通过。
2. **双宽与窄屏排版**：在 80 列与 140 列分别打开中文长文、常规编辑状态栏、Picker、Feedback、Agenda 与信息浮窗，确认无截断、错列或标题补丁。
3. **叠窗、光标行与高危动作**：验证 L1 -> L2 -> L3/Danger 叠窗与各自 `CursorLine` 清晰可辨、关闭后焦点回到原输入行，高危确认（含 Explorer 递归删除）使用红框并默认取消。
4. **光标与宿主**：在终端与 Kaiju 宿主分别切换 Normal / Visual / Command / Operator-Pending / Insert / Replace / Terminal，确认形状、模式色、中文双宽光标、诊断波浪线、粗体标题与热重载一致。
5. **灰度与静音**：转为灰度视角仍可识别当前行、生效服务、未读标记与高危确认；验证 `inkstone_reduced_motion = true` 全量静音。
