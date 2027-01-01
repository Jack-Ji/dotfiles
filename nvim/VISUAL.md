# Inkstone 视觉设计参考基准

本文档沉淀 **Inkstone** 的视觉设计原则、对比度红线、表面层级、字形排版、动效预算与跨终端验收清单，
作为后续配色、浮窗、面板和交互修改的统一参考基准。

- 主题实现：`nvim/colors/inkstone.lua`
- 平台能力：`nvim/lua/inkstone/core/platform.lua`
- 共享浮窗与滚动条：`nvim/lua/inkstone/plugins/ui.lua`
- 架构总览：[DESIGN.md](DESIGN.md)

---

## 1. 核心视觉原则与层级优先级

1. **墨蓝低噪基底，提亮额度留给焦点**：大面积编辑区保持低饱和墨蓝（`#1c1e26`），
   仅对当前焦点、选中项、需要阅读的元信息及关键状态提升亮度。
2. **颜色不是唯一载体**：状态、增删、未读、高危确认、生效服务必须同时有文字、前缀符号或位置区分，
   保证在灰度、色弱和低色终端下依然可辨。
3. **无强制 Nerd Font，避免 East Asian Ambiguous 字符**：统一使用纯 ASCII（`...`、`*`、`(xN)`、`!`、`?`）
   或稳定通用符号（`▸` `▾` `▎` `┃` `│` `●`），不在状态栏或对齐列将 `EAW=A` 符号（如 `×`、`…`、`★`）紧贴文字。
4. **同屏幕叠加优先级**（从高到低）：
   1. 输入光标 / 当前焦点窗边框（`InkstoneFloatBorderFocus`）
   2. 当前搜索命中（`CurSearch` / `IncSearch`）与选中行匹配字符（`InkstonePickerMatchSel`）
   3. 选中行 / 视觉选区（`InkstonePickerCursor` / `Visual`）
   4. 诊断、错误与高危提示
   5. 语义范围底色（Diff 行背景、问答轮次交替底色、引用高亮）
   6. 装饰线、空白符与背景分屏分隔线

---

## 2. 对比度红线与语义调色板

使用线性化 sRGB 相对亮度公式 `(Lmax + 0.05) / (Lmin + 0.05)`（默认不透明 TrueColor 测量）：

| 类别 | 最低目标 | 代表高亮组 | 实测配对（TrueColor） | 对比度 |
| --- | --- | --- | --- | --- |
| 长正文与主内容 | `>= 7.0:1` | `Normal` | `#d8dee9` / `#1c1e26` | 12.31:1 |
| 一/二/三级浮窗正文 | `>= 7.0:1` | `NormalFloat` / `Layer2` / `Layer3` | `#d8dee9` / `#252936` · `#2d3348` · `#e5eaf5` / `#363d54` | 10.73 / 9.26 / 8.92:1 |
| 必要小字与元信息 | `>= 4.5:1` | `FloatFooter` / `InkstoneFloatFooter2/3` | `#9aa5ce` / `#252936` · `#a6b2d6` / `#2d3348` · `#acb8d8` / `#363d54` | 5.97 / 5.93 / 5.43:1 |
| 面板弱文字（选中底上） | `>= 4.5:1` | `InkstoneFeedbackMuted` / `Detail` | `#9aa5ce` / `#2f374f` · `#a0abc9` / `#2f374f` | 4.86 / 5.15:1 |
| 选中行匹配字符 | `>= 4.5:1` | `InkstonePickerMatchSel` / `PmenuMatchSel` | `#ffd787` / `#33467c` | 6.64:1 |
| 内联提示与 CodeLens | `>= 4.5:1` | `LspInlayHint` / `LspCodeLens` | `#8792b0` / `#20232e` · `#1c1e26` | 5.05 / 5.36:1 |
| 取消任务与非活动栏 | `>= 4.5:1` | `InkstoneOrgCancel` / `StatusLineNC` / `TabLine` | `#8792b0` / `#1c1e26` · `#9aa5ce` / `#212430` | 5.36 / 6.36:1 |
| 忙碌状态栏文字 | `>= 4.5:1` | `InkstoneChatBusy` | `#94b8ff` / `#343b50` | 5.59:1 |
| 关键边框与滑块 | `>= 3.0:1` | `FloatBorder` / `PmenuBorder` / `PmenuThumb` | `#677394` / `#252936` · `#7aa2f7` / `#1f222e` | 3.08 / 6.29:1 |
| 弱装饰（不强求 4.5:1） | 可辨且克制 | `LineNr` / `WinSeparator` / `Whitespace` | `#6c7693` / `#1c1e26` · `#4c5673` / `#1c1e26` | 3.68 / 2.28:1 |

### 颜色语义边界

- **中性蓝（`#7aa2f7` / `#a9c4ff`）**：普通焦点、层级抬升（L2/L3）、常规标题、活动滑块。
- **琥珀金（`#e5c07b` / `#ff9e64` / `#ffd787`）**：警告、匹配命中、当前行号、Agent 模式。
  **不要用橙色作为普通三级浮窗边框**，避免与警告状态混淆。
- **珊瑚红（`#f7768e`）**：错误、删除、逾期、Auto 模式、高危二次确认（`ui.confirm(..., { danger = true })`）。
- **青绿（`#4fd6be` / `#9ece6a`）**：成功、新增、链接、提示（Hint）、已确认归档。
- **冷紫（`#bb9af7`）**：关键字、等待态、Feedback 笔记分类、Feedback 诊断忙态。

---

## 3. 表面阶梯、浮窗层级与滚动条

### 单调表面阶梯（TrueColor / 256 色）

| 层级 | 用途 | TrueColor 背景 | 256 色 `ctermbg` | 默认边框 / 标题 |
| --- | --- | --- | --- | --- |
| Base | 编辑区、`Normal` | `#1c1e26`（透明模式下为 `NONE`） | `234` | `WinSeparator` `#4c5673` |
| L1 | 主浮窗、Picker、Chat、补全菜单 | `#252936` | `236` | `FloatBorder` `#677394`（焦点窗用 `InkstoneFloatBorderFocus` `#7aa2f7`） |
| L2 | 二级叠窗（AI 建议叠窗、会话/文件管理、二级确认） | `#2d3348` | `237` | `InkstoneFloatBorder2` `#7aa2f7` / `InkstoneFloatTitle2` |
| L3 | 三级叠窗（中性冰蓝，不再使用警告橙） | `#363d54` | `238` | `InkstoneFloatBorder3` `#a9c4ff` / `InkstoneFloatTitle3` |
| Danger | 高危确认（删会话、放弃重构、重启 Kaiju） | 复用 L1/L2/L3 底色 | `236` / `237` / `238` | `InkstoneFloatBorderDanger1/2/3` `#f7768e` / `InkstoneFloatTitleDanger` |
| Detail | Feedback `K` 详情与追问参考浮窗 | `#14252b`（轮次 `#172c32` / `#20263a`） | `234` | `InkstoneFeedbackPreviewBorder` `#86c3bd` |

- 所有浮窗必须通过 `ui.float_winhighlight(layer, title_hl, opts)` 生成 `winhighlight`，
  自动匹配各层 `FloatFooter` 与 `Comment` 映射（代码预览浮窗传 `{ keep_comment = true }` 保留语法注释语义）。
- 组合多窗界面（如 `Picker`、`AI Suggestions` 四窗格）的列表、详情、预览、输入必须**共用同一 `layer` 与 `zindex`**，
  只对当前焦点窗（或输入框）应用 `focused = true` 边框强调。
- 模态遮罩使用 `Normal` 底色与 `winblend = 78`、`zindex = 40`，仅拦截背景交互，不污染前景文字。
- 普通正文浮窗使用圆角边框（`border = "rounded"`）；遮罩与自绘滚动条辅助窗必须 `border = "none"`。

### 宿主匹配滚动条

- 自绘右边框滚动条（`│` / `┃`）与横向 `footer` 滚动条（`-` / `=`）均通过 `ui.lua` 的 `resolve_scrollbar_hls()` 自动匹配宿主底色：
  - L1：`InkstoneFloatSbar` / `InkstoneFloatThumb`
  - L2：`InkstoneFloatSbar2` / `InkstoneFloatThumb2`
  - L3：`InkstoneFloatSbar3` / `InkstoneFloatThumb3`
  - Feedback 详情：`InkstoneFeedbackPreviewSbar` / `InkstoneFeedbackPreviewThumb`
- 原生补全滑块 `PmenuThumb` 使用 `#7aa2f7`（相对轨道 `#1f222e` 达 6.29:1），避免低对比消失。

### 选中态与匹配字符优先级

- 列表选中行先绘制 `InkstonePickerCursor`（`priority = 100`），再绘制多选标记与匹配字符（`priority = 150`）。
- 选中行内命中字符统一使用 `InkstonePickerMatchSel`（`#ffd787` on `#33467c`，6.64:1），与原生 `PmenuMatchSel` 保持一致；
  非选中行使用 `InkstonePickerMatch`（`#ff9e64` bold）。
- 主面板（Feedback / Agenda）仅整项选中，不叠加局部问答交替底色；只有详情浮窗内部按轮次轻微交替。

---

## 4. 字形、标题层级与中英文排版

- **Markdown 标题层级**（同时作用于 `markdownH1..H6` 与 `@markup.heading.1..6`）：
  - H1：`#7aa2f7` 粗体 · H2：`#4fd6be` 粗体 · H3：`#bb9af7` 粗体
  - H4：`#e5c07b` 常规字重 · H5：`#a9d1e8` 常规字重 · H6：`#9aa5ce` 常规字重
  - 低层标题取消粗体，减少长文档视觉噪音，同时保留色阶与 `#` 前缀。
- **粗体使用约束**：粗体保留给活动标题、模式徽标、当前行号、高优先级标记与关键快捷键；说明文本与普通列表保持常规字重。
- **斜体与中文回退**：中文回退字体易产生粗糙合成斜体，注释/参数外避免大面积斜体；在不支持斜体的终端自动跳过。
- **折行规范**：所有正文折行浮窗统一走 `ui.apply_prose_wrap(win, buf, opts)`，对含宽字符的中文内容禁用 `linebreak = true`。
- **标准检查样本**：`0O 1Il 中文 │ ▸ ⠋`，用来核对数字/字母辨识、中文双宽对齐、边框连线与转帧高度。

---

## 5. 动效与注意力预算

- **单一主节奏**：状态栏后台任务转帧与 `:AI switch` 服务菜单转帧统一为 **120 ms**；
  Feedback 面板内部诊断行采用其 2 倍谐波 **240 ms**，避免不同频率错拍闪烁。
- **未读有限脉冲**：未读回复与 Feedback 提醒默认每 `600 ms` 明暗切换（`vim.g.inkstone_notify_blink_ms`），
  完成 **`vim.g.inkstone_notify_blink_cycles`（默认 `3` 次完整周期）** 后自动停表并保持**常亮**，
  兼顾首次提醒与长时阅读安静度。新提醒集合变化时重新计数。
- **全局减少动态效果（`vim.g.inkstone_reduced_motion`）**：
  设为 `true` 时同时生效：
  1. `core/options.lua` 禁用插入/替换/终端光标闪烁。
  2. `statusline.lua`、`telemetry.lua`、`ai.lua` 服务菜单停止转帧定时器，改用静态纯 ASCII `*` 前缀。
  3. `statusline.lua` 与 `ai_chat.lua` 会话列表禁用未读闪烁，直接常亮显示。
- **终端光标**：默认保留 `blinkwait300-blinkoff450-blinkon450`（可通过 `inkstone_reduced_motion` 关闭）。

---

## 6. 跨终端退化与验收清单

### 终端色彩等级（`platform.term_colors()`）

主题按以下顺序选择色彩回退，也可通过 `vim.g.inkstone_term_colors`（`256` / `16` / `8`）显式覆盖：

- **GUI / TrueColor**：完整 24-bit 十六进制配色与 ANSI `terminal_color_0..15`。
- **256 色**（含默认 macOS `Apple_Terminal`）：单调背景索引 `234 -> 236 -> 237 -> 238`，保证三层浮窗不塌缩为同一灰阶。
- **16 色**（如 `TERM=linux` / `16color` / `rxvt`）：使用 0–15 标准索引，靠标题、边框与符号区分层级。
- **8 色**（如无 `COLORTERM`/`TERM_PROGRAM` 的 `dumb` / `vt100` / `ansi` / 裸 `xterm`）：自动折叠高亮索引至 0–7 并对选区启用 `reverse`。
- **透明背景（`vim.g.inkstone_transparent = true`）**：仅清除编辑区基础背景（`Normal`/`WinBar`），浮窗维持独立表面色以保证可读性。

### 修改后最小验收清单

1. **自动化回归**：运行 `./nvim/tests/run.sh`，确保对比度、256/16/8 色回退、层叠滚动条、匹配高亮与有限闪烁断言全通过。
2. **双宽排版**：在 80 列与 140 列分别打开中文长文、Picker、Feedback 主面板与 `K` 详情，确认无截断、错列或标题与首行左边距错位。
3. **叠窗与高危动作**：验证 L1 -> L2 -> L3/Danger 叠窗背景可区分、关闭后焦点回到原输入行，高危确认显示动词、对象与默认取消。
4. **灰度辨识**：转为灰度视角仍可识别当前行、生效服务、未读标记与高危确认。
5. **动效与收尾**：验证多任务并行、完成、取消与 `inkstone_reduced_motion = true` 下无残影、跳列或泄漏定时器。
