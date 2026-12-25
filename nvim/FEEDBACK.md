# Inkstone 体验反馈与改进清单

> 由 `inkstone.plugins.telemetry` 自动收集与分析生成（仅含脱敏元数据、错误信号与手动笔记，不含业务源码或对话正文）。

- **更新时间**：2026-12-25 21:43:47
- **累计会话**：64 次（上次 AI 分析：2026-12-25 21:43:47）
- **修复进度**：待处理 0（Bug 0 · 改进 0 · 笔记 0）｜待确认 0｜已修复 163｜暂不处理 0
- **自动分析阈值**：errors ≥ 3 · frictions ≥ 8 · notes ≥ 2 · sessions ≥ 5（冷却 1800s）

## 待处理 Bug

_暂无待处理 Bug。_

## 体验改进建议

_暂无待处理改进建议。_

## 随手体验笔记

_暂无待处理笔记（使用 `:InkstoneNote <一句话>` 记录）。_

## 关键使用指标摘要

- **启动耗时**：平均 `41ms` / 峰值 `54ms`（采样 20 次）
- **AI 调用**：analyze=24 · review=3 · chat=28 · cancel=5 · parse_fail=9 · acp_err=1（平均耗时 `61529ms` / 峰值 `421601ms`）
- **AI 建议采纳**：采纳 3 (38%) · 回退 3 (38%) · 忽略 2 (25%)
- **LSP**：attach=57 · 异常退出=0
- **高频未匹配 `<Space>` 组合**：`<Space>ng` (x9)、`<Space>ao` (x4)、`<Space>no` (x4)、`<Space>a` (x3)、`<Space>ad` (x3)、`<Space>f:` (x3)、`<Space>n` (x3)、`<Space>n|` (x3)、`<Space>:` (x2)、`<Space><Space>` (x2)
- **模块错误分布**：`core` (x54)、`ui` (x35)、`ai` (x9)、`cursor` (x4)、`git` (x3)、`lsp` (x3)
- **高频功能使用**：`ai_chat` (x76)、`ai_list` (x33)、`ai_refactor` (x11)

## 已处理 / 暂不处理归档

### [x] #62 [P1] `ai` AI Refactor 缺少重构思路说明、分块审阅批准回退及退出二次确认
- **依据**：Note #123 (feature_usage.ai_refactor=5): refactor结果缺原因思路说明，仅能整段接受/抛弃，建议分块审阅批准回退，退出前二次确认
- **原因分析**：1) ai.lua:3019 run_refactor() 提示词强制只输出单个代码块，_extract_code_block() 丢弃了重构原因与思路说明；2) ai.lua:1165 open_diff_preview() 仅展示扁平 unified diff，<CR>/a 一次性整段覆写 start_line..end_line，不支持按 hunk 逐块审阅、批准与回退；3) ai.lua:1241 q/<Esc> 直接关闭弹窗丢弃计划，无二次确认。
- **建议方案**：1) 升级 run_refactor() 提示词与解析器，输出结构化重构原因/思路摘要与目标代码；2) 基于 vim.text.diff(indices) 构建分块审阅浮窗(顶部展示思路，按 hunk 支持 ]h/[h 切块、y/<CR> 单块批准、u 单块回退、A 全部应用并动态维护行偏移与 status_hints)；3) q/<Esc> 退出前调 ui.confirm() 默认取消并提示退出后重构计划不可找回；4) 补 verify_agy.lua 测试。
- **处理说明**：`ai.lua` 升级 `M.refactor()` 提示词要求先输出 `### 重构思路` 要点再给代码块，新增 `_parse_refactor_output()` 与分块审阅弹窗 `open_refactor_preview()`（支持逐块批准/回退、全应用/全回退、动态偏移同步、严格只读、`q/<Esc>` 调 `ui.confirm` 默认取消）；已在 `verify_agy.lua` 补齐断言。
- **追问记录**：
  - [x] #F1 [2026-12-25 15:11:00] 意见：<br>1. 重构思路文字冗长难读，考虑放置到左侧单独浮窗中，限制宽度，方便阅读<br>2. 随着光标在重构块中的移动，在右侧单独浮窗中展示相应的代码diff预览
    - 处理 [2026-12-25 15:18:00]：`ai.lua` 重构 `open_refactor_preview()` 为三浮窗两栏布局：左上独立「重构思路」浮窗限宽 `<=46` 列自动换行，左下紧凑「重构块」列表，右侧独立「代码 Diff 预览」浮窗随 `CursorMoved`/切块实时刷新（含上下 3 行上下文）；支持 `<Tab>`/`<S-Tab>` 切窗、`<M-j>`/`<M-k>` 滚 Diff 及三窗联动关闭与单模态管理；已在 `verify_agy.lua` 补齐断言。
  - [x] #F2 [2026-12-25 16:03:20] 意见：<br>1. 重构思路所在浮窗单独占据左侧，支持通过up/down翻阅<br>2. 取消tab切换浮窗，不好用<br>3. 像前一个版本一样，在居中浮窗直接给出所有重构代码块，随着光标的移动在右侧浮窗中跟着展示代码的diff效果，注意上下文多一些，支持通过M-j/M-k翻阅右侧浮窗
    - 处理 [2026-12-25 16:08:00]：`ai.lua` 重构 `open_refactor_preview()` 为三列并排浮窗：左侧独立「重构思路」浮窗（限宽 `<=38` 列、不可聚焦、支持 `<Up>`/`<Down>` 滚动），居中主浮窗内联展示全部重构块及增删行，移除 `<Tab>` 切窗；右侧独立「代码 Diff 预览」浮窗随光标移动实时渲染并从原缓冲读取上下各 10 行带行号上下文（支持 `<M-j>`/`<M-k>` 滚动）；已在 `verify_agy.lua` 补齐断言。
  - [x] #F3 [2026-12-25 16:33:35] 空间太紧凑了，还是改回上个版本的3格模式，但是整体加宽加高；左上展示重构思路，占据整体2/3以上高度，通过up/down滚动，高亮展示列表字符提升阅读体验；左下列出所有重构块，j/k移动；右侧给出diff预览，同样上下文多一些
    - 处理 [2026-12-25 16:36:00]：`ai.lua` 将 `open_refactor_preview()` 升级为加宽加高的两栏三格布局（最宽 196 / 最高 52，随终端自适应）：左上「重构思路」占左侧 `70%` 高度（`>= 2/3`，支持 `<Up>`/`<Down>` 滚动，高亮列表前缀、加粗与行内代码），左下紧凑「重构块」列表（`j`/`k` 移动实时联动右侧），右侧「代码 Diff 预览」从原缓冲拉取上下各 12 行上下文（支持 `<M-j>`/`<M-k>` 滚动）；保持移除 `<Tab>` 切窗；已在 `verify_agy.lua` 补齐断言。
  - [x] #F4 [2026-12-25 16:45:28] 左侧浮窗进一步加宽；多条重构思路之间用空行隔开，不要挤在一起；当选中某个重构块时，同时背景高亮与之较为相关的重构思路
    - 处理 [2026-12-25 16:48:00]：`ai.lua` 将左侧栏加宽至整体 `44%`（上限 `76` 列，窄屏保留右侧 `>= 34` 列），在多条重构思路间插入空行分隔；新增 `find_related_reasoning()` 按反引号符号、行号范围与代码标识符实时评分（无匹配时按块序号比例兜底），切换重构块时用 `InkstoneAiTargetInfo` 整行背景高亮相关思路并按需自动滚动可见；已在 `verify_agy.lua` 补齐断言。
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
- **处理说明**：`ai.lua` 的 `run_refactor()` 开头显式 `if instruction == nil then return end` 响应 Esc 取消；`open_diff_preview()` 调用 `stopinsert`、设置 `readonly=true`/`modifiable=false`/`swapfile=false` 与 `DIFF` 状态栏提示，并采用 `strict` 键锁仅放行 Normal 移动键（保留裸 `g`/`G` 供 `gg`/`G`）及 `<CR>/a/q/<Esc>`；已在 `verify_agy.lua` 补齐断言。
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
- **处理说明**：`ai_chat.lua` 的 `all_sids()`/`non_custom_sids()` 与 `switch_model_action()` 仅对 `acp_attached==true` 会话发送 `set_model`，离线会话仅更新本地模型并落盘，并新增 `invalidate_acp_sid()`；`ai.lua` `apply_model_choice()` 遇 `Session not found` 自动失效过期 sid 不再误报；已在 `verify_agy.lua` 补齐断言。
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 切换 AI 模型向未附着/过期会话发送请求触发 Session not found
  - [2026-12-25 12:19:00] 修复: `ai_chat.lua` 的 `all_sids()`/`non_custom_sids()` 与 `switch_model_action()` 仅对 `acp_attached==true` 会话发送 `set_model`，离线会话仅更新本地模型并落盘，并新增 `invalidate_acp_sid()`；`ai.lua` `apply_model_choice()` 遇 `Session not found` 自动失效过期 sid 不再误报；已在 `verify_agy.lua` 补齐断言。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-25 13:42:50

### [x] #47 [P1] `ai` 编辑器按 u 撤销已应用的 AI 修复后未同步回退建议状态
- **依据**：Note #105; recent_events 紧邻出现 Unable to revert: lines changed since apply. (x2, ts=1798130050) 与 ai_reverted (x2, ts=1798130140)
- **原因分析**：ai.lua apply_finding_fix() 应用修改后设 finding.accepted=true 并提示 press 'u' to undo，但未记录 undotree().seq_cur 也未在 TextChanged 中监听撤销；用户在代码区按 u 回退后，建议仍保持已应用状态，后续在 <leader>al 按 u 回退会因行内容不匹配触发 Unable to revert 告警。
- **建议方案**：1) apply_finding_fix() 记录应用前后 undotree().seq_cur 与原行范围；2) 在 TextChanged 中检测当前 buffer 的 undo 是否回退某已应用 finding（匹配 seq 或行内容恢复为 orig_lines），同步置 accepted=false、还原兄弟 finding 偏移、更新持久化与诊断，并在底部提示已同步回退该 AI 建议状态；3) 补充 verify_ai.lua 回归测试。
- **处理说明**：`ai.lua` `apply_finding_fix()` 记录 `undo_seq_before`/`undo_seq_after` 与原始行范围，并通过 `internal_buf_mutating` 区分内部写与用户撤销；在 `TextChanged` 中调用 `sync_undone_findings()` 检测回退，同步置 `accepted=false`、还原兄弟建议偏移、更新持久化与诊断并在底部提示；已在 `verify_agy.lua` 补齐断言。
- **关联笔记**：#105
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 编辑器按 u 撤销已应用的 AI 修复后未同步回退建议状态
  - [2026-12-25 12:19:00] 修复: `ai.lua` `apply_finding_fix()` 记录 `undo_seq_before`/`undo_seq_after` 与原始行范围，并通过 `internal_buf_mutating` 区分内部写与用户撤销；在 `TextChanged` 中调用 `sync_undone_findings()` 检测回退，同步置 `accepted=false`、还原兄弟建议偏移、更新持久化与诊断并在底部提示；已在 `verify_agy.lua` 补齐断言。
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
- **处理说明**：移除全局 `:AI context` 子命令及 `statusline.lua`/`ui.lua`/`DESIGN.md`/`ORG.md` 引用（修正 `inkstone_ai_context` 提示为 `C 清空`）；改造 `ai_context.lua` 全部 Tray 函数、`build_bundle()` 与 `open_tray()` 支持传入会话独立 `tray`（保留 `@org` 项）；`ai_chat.lua` 按会话持久化并 `fork` 深拷贝 `context_tray`；已在 `verify_nvim.lua`/`verify_agy.lua` 补齐断言。
- **关联笔记**：#110
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 移除全局 :AI context 命令，改为在各 Chat 会话内独立配置上下文注入
  - [2026-12-25 12:19:00] 修复: 移除全局 `:AI context` 子命令及 `statusline.lua`/`ui.lua`/`DESIGN.md`/`ORG.md` 引用（修正 `inkstone_ai_context` 提示为 `C 清空`）；改造 `ai_context.lua` 全部 Tray 函数、`build_bundle()` 与 `open_tray()` 支持传入会话独立 `tray`（保留 `@org` 项）；`ai_chat.lua` 按会话持久化并 `fork` 深拷贝 `context_tray`；已在 `verify_nvim.lua`/`verify_agy.lua` 补齐断言。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-25 13:19:43

### [x] #53 [P1] `ai_chat` 切换 Chat 会话时错误中断旧会话生成，且会话列表缺少未读闪烁提示
- **依据**：Note #111; recent_events 紧邻出现 ai_cancel: AI request cancelled (chat) (ts=1798161954)
- **原因分析**：acp.lua 已按 session_id 隔离 active_turns，但 ai_chat.lua 仍使用全局单槽 streaming/active_sid/turn_seq/cancel_seq，导致 switch_session() 与 new_session() 在 streaming 为真时直接调 M.cancel() 杀掉旧会话请求；同时未读标记仅有全局 state.unread_reply，且会话列表弹窗缺少单会话未读标记与闪烁定时器。
- **建议方案**：1) 将 streaming/turn_seq/cancel_seq/unread_reply 下沉到各会话对象，移除 switch_session()/new_session() 中的 M.cancel()，支持后台并行接收响应并落盘；2) 非当前会话（或隐藏态）完成回复时标记该会话 unread_reply=true 并通知状态栏，切入该会话时清除；3) 会话列表为未读会话展示徽章并用定时器闪烁（关窗清理定时器），补充回归测试。
- **处理说明**：`ai_chat.lua` 将 `streaming`/`turn_seq`/`cancel_seq`/`in_flight_turns`/`unread_reply` 下沉到各会话对象，移除 `new_session()`/`switch_session()` 中的 `M.cancel()`，支持后台并行生成与切入自动清除未读；Sessions Manager 新增纯 ASCII `[NEW]`/`[...]` 徽章与闪烁定时器（关窗自动清理），且无徽章行保留无尾随空格对齐；已在 `verify_agy.lua` 补齐断言。
- **关联笔记**：#111
- **历史记录**：
  - [2026-12-25 12:19:00] 提出: 切换 Chat 会话时错误中断旧会话生成，且会话列表缺少未读闪烁提示
  - [2026-12-25 12:19:00] 修复: `ai_chat.lua` 将 `streaming`/`turn_seq`/`cancel_seq`/`in_flight_turns`/`unread_reply` 下沉到各会话对象，移除 `new_session()`/`switch_session()` 中的 `M.cancel()`，支持后台并行生成与切入自动清除未读；Sessions Manager 新增纯 ASCII `[NEW]`/`[...]` 徽章与闪烁定时器（关窗自动清理），且无徽章行保留无尾随空格对齐；已在 `verify_agy.lua` 补齐断言。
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

- [x] `#126` [2026-12-25 13:18:34] (`done`, 更新于 2026-12-25 16:21:39, `ft=inkstone_help`): ai: chat会话发出的问题无法像agy一样撤回，也不支持alt换行编辑
  - **处理说明**：`ai_chat.lua` 为输入框绑定 `<M-CR>`/`<A-CR>` 插入换行并新增 `sync_input_height()` 动态伸缩 `1..6` 行（提交/草稿/历史同步支持多行）；新增 `M.recall_last_message()`（Normal `u`）撤回上一条问题回填输入框、移除对应轮次并解绑 `acp_sid`；已在 `verify_agy.lua` 补齐断言。
  - **追问** [x] #F1 [2026-12-25 14:53:13] 换行后无法退格；回到normal模式再撤回太麻烦，建议直接用ctrl-u
    - **处理** [2026-12-25 15:18:00]：依赖 `ui.lua` `attach_readline()` 多行 `<BS>`/`<Del>` 并行，并在 `ai_chat.lua` 传入 `skip={ ["<C-u>"]=true }` + `on_change` 联动 `sync_input_height()` 与草稿保存，在 `input_buf` 的 Insert/Normal 模式直接绑定 `<C-u>` 撤回上一条提问（同时保留历史窗 Normal `<C-u>` 翻页与状态栏提示）；已在 `verify_agy.lua` 补齐断言。
  - **追问** [x] #F2 [2026-12-25 15:46:25] c-u应该只适用于插入模式；且已经收到响应的请求应该不能撤回；进入多行编辑后，ctrl-p/ctrl-n的功能应该切换为纵向移动光标；参考agy的多行编辑功能，ctrl-k应该可以删除空行
    - **处理** [2026-12-25 16:08:00]：`ai_chat.lua` 将 `<C-u>` 撤回限制为仅 Insert 模式；`recall_last_message()` 拦截已收到有效回复的轮次并提示无法撤回；`<C-p>`/`<C-n>` 在多行输入时改为纵向移动光标（单行保持历史切换）；`<C-k>` 复用 `ui.lua` 空行删除并联动 `sync_input_height()`；已在 `verify_agy.lua` 补齐断言。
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
  - **处理说明**：`ai_chat.lua` 新增 `fit_chars()`（清理控制空白、超 30 字符截断为前 27 字符 + 纯 ASCII `...`，避免东亚歧义宽 `…` 错位，同时放宽会话标题存储上限至 40 字符）与 `pad_display()` 按 `strdisplaywidth` 动态计算各列宽度对齐，`●` 后增加双空格防止歧义宽贴紧 `#id`，弹窗宽度按最长行动态自适应（`68..132` 列）、分隔线宽度同步匹配；`telemetry.lua` 将 `Unmatched <Space>:` 与 Markdown 摘要中的 `×` 统一改为纯 ASCII ` (xN)` 并分项高亮；在 `verify_agy.lua`、`verify_telemetry.lua` 补齐断言。
  - **历史** [2026-12-24 20:59:24] 提出: ai: chat多会话面板列出多个会话时没有注意列对齐，如果会话名称过长可以省略多余字符（最多显示10个字符）
  - **历史** [2026-12-24 20:59:24] 修复: `ai_chat.lua` 新增 `fit_chars()`（清理控制空白、超 20 字符截断为前 17 字符 + 纯 ASCII `...`，避免东亚歧义宽 `…` 错位，同时放宽会话标题存储上限至 40 字符）与 `pad_display()` 按 `strdisplaywidth` 动态计算各列宽度对齐，`●` 后增加双空格防止歧义宽贴紧 `#id`，弹窗最大宽度放宽至 116、分隔线宽度随窗体自适应；`telemetry.lua` 将 `Unmatched <Space>:` 与 Markdown 摘要中的 `×` 统一改为纯 ASCII ` (xN)` 并分项高亮；在 `verify_agy.lua`、`verify_telemetry.lua` 补齐断言。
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

