# Inkstone 体验反馈与改进清单

> 由 `inkstone.plugins.telemetry` 自动收集与分析生成（仅含脱敏元数据、错误信号与手动笔记，不含业务源码或对话正文）。

- **更新时间**：2026-12-24 11:53:41
- **累计会话**：52 次（上次 AI 分析：2026-12-24 11:29）
- **修复进度**：待处理 0（Bug 0 · 改进 0 · 笔记 0）｜待确认 36｜已修复 31｜暂不处理 0
- **自动分析阈值**：errors ≥ 3 · frictions ≥ 8 · notes ≥ 2 · sessions ≥ 5（冷却 1800s）

## 待确认验收

### [?] #1 [P0] `ai_chat` AI 会话与分析取消竞态导致消息无响应及 ACP 错误
- **依据**：note #64; recent_events: "AI analyze error: Can't add this prompt to session ...: the running prompt is being cancelled"
- **处理说明**：`acp.lua` 按 session 维护 turn token、`cancelling_sessions` 与待发队列（`ai.lua` 分析使用 `replace_queued = true` 仅保留最新快照，`ai_chat.lua` 使用 FIFO 队列），消除 cancel/prompt 竞态与旧回调误清状态。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 11:53

### [?] #2 [P0] `ui` 弹窗缺少 Modal 焦点锁，鼠标点击导致焦点泄露且编辑中笔记丢失
- **依据**：note #62; note #63; options.lua 设置 `opt.mouse = "a"`
- **处理说明**：`ui.lua` 新增 `modal_stack` 焦点守卫并移除 `vim.ui.input`、`picker`、`ai.list`、`ai_chat` 会话/文件浮窗、`ai_context` 的破坏性 `BufLeave` 关闭逻辑，点击浮窗外自动拉回焦点。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 11:53

### [?] #3 [P0] `ai` AI 实时分析 JSON 解析失败率高达 53% 且尾部耗时达 47 秒
- **依据**：stats.ai: analyses=15, parse_failures=8 (53.3%), latency_ms 峰值 47461ms
- **处理说明**：`ai.lua` 检查 `res.stopReason == "cancelled"` 正确归类为取消；`M._parse_findings()` 支持去尾逗号并优先取最后一个合法 JSON 数组；遥测补充脱敏失败元数据；自动后台分析收紧窗口至默认 600 行以降低尾延迟。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 11:53

### [?] #4 [P1] `ai_chat` AI Chat 消息视图升级为左右分栏气泡与差异化背景
- **依据**：note #65
- **处理说明**：`colors/inkstone.lua` 与 `ai_chat.lua` 协同升级聊天视图为右对齐提问气泡、左对齐回答气泡，具备独立背景/标题色、中文安全最大宽度换行及代码块语法/复制保护。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 11:53

### [?] #5 [P1] `telemetry` Feedback 添加与编辑补充意见时保留原问题及处理记录参考
- **依据**：note #66
- **处理说明**：`telemetry.lua` 在 `f` 与 `E` 编辑补充意见期间置顶固定 `原问题与处理记录参考` 浮窗并在其下方打开输入框，保留原问题正文、`处理说明` 与已有补充意见供对照编辑。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 11:53

### [?] #6 [P1] `telemetry` Chat 调用遥测漏记且 v:errmsg 噪音污染 core 错误计数
- **依据**：stats.feature_usage.ai_chat=19 但 chats=0, cancels=0; module_errors.core=15 含 E486/E21/E444
- **处理说明**：`ai_chat.lua` 在 `M.send()`/`M.cancel()` 补齐 `telemetry.record_ai_call("chat"/"cancel", ...)`；`telemetry.lua` 在 `VimLeavePre` 通过 `_is_benign_vim_errmsg()` 过滤 `E20/E21/E31/E37/E42/E353/E384/E385/E444/E486` 等交互级提示。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 11:53

### [?] #7 [P2] `keymaps` Leader 超时守卫误拦截已映射组合键与合法前缀
- **依据**：stats.unmatched_leaders 含 `<Space>a`/`<Space>n`/`<Space>f`/`<Space>:`/`<Space>？`
- **处理说明**：`options.lua` 将 `timeoutlen` 放宽至 `650`；`keymaps.lua` 新增 `M._classify_leader_chord()`，对已映射组合键直接派发执行，对单键合法前缀仅轻提示且不污染未匹配遥测。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 11:53

- [?] `#69` [2026-12-24 11:42] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 当AI分析启动时，光标无法正常移动和查看内容
  - **处理说明**：`telemetry.lua` 新增 `update_analyze_spinner_line()`：分析动画仅原地更新 spinner 单行文本与状态栏，不再每 100ms 重建整个 buffer 和重置光标。
- [?] `#68` [2026-12-24 11:41] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 弹出浮窗显示完整内容时，应注意光标当前所在位置，尽量不让浮窗覆盖光标所在行
  - **处理说明**：`ui.lua` 新增共享定位辅助 `M.place_preview_avoiding_cursor()`，Feedback 面板与 Org Agenda 详情浮窗均按光标屏幕行自动选择上方或下方弹出，严禁覆盖光标行。
- [?] `#67` [2026-12-24 11:32] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: open note的内容过长时，光标从其它行移动过去有时不会自动出现浮窗展示完整内容，需要将光标横向移动一格才会正常触发浮窗
  - **处理说明**：`telemetry.lua` 与 `org.lua` 收紧溢出判定为 `win_w - 4`，防抖缩短至 60ms，补充 `BufEnter`/`WinScrolled` 触发及浮窗更新后重置光标与 `redraw` 立即重绘。
- [?] `#66` [2026-12-24 11:26] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 添加编辑follow意见时，将之前的问题和处理记录也显示出来供参考
  - **处理说明**：`telemetry.lua` 新增 `open_followup_input()`：在 `f` 添加与 `E` 编辑补充意见时固定置顶 `原问题与处理记录参考` 浮窗并在其下方打开 `vim.ui.input`（期间不受 `BufLeave` 关闭）。
- [?] `#65` [2026-12-24 11:19] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): ai: 改进chat会话界面，可参考社交聊天软件，提问消息在右侧，回答消息在左侧，两侧的消息各自有最大宽度限制，避免长消息充满整个对话框；提问和回复内容可分别用不同背景色加强区分
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneChatUserBg/Header` 与 `InkstoneChatAssistantBg/Header`；`ai_chat.lua` 重构 `render_transcript()` 实现右对齐提问气泡、左对齐回答气泡、中文安全最大宽度换行与代码块保护。
- [?] `#64` [2026-12-24 11:18] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): ai: chat会话中频繁发送消息会导致会话错误，表现为ai不响应之前发送的所有消息
  - **处理说明**：`acp.lua` 新增 turn token、`cancelling_sessions` 与 per-session `pending_prompts` 队列；`ai_chat.lua` 改为 FIFO 排队发送并增加 `turn_seq` 与 `in_flight_turns` 保护，连发消息均依次获得回复。
- [?] `#63` [2026-12-24 11:16] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 正在编辑的note会由于鼠标点击消失掉，应该与没有实现modal模式相关
  - **处理说明**：`ui.lua` 移除 `vim.ui.input` 的破坏性 `BufLeave -> finish(nil)` 并接入 `modal_stack` 焦点锁，鼠标点出浮窗外不会丢失编辑中的笔记，仅 `<CR>` 提交或 `<Esc>`/`<C-c>` 取消。
- [?] `#62` [2026-12-24 11:15] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): 所有弹窗均没有正常表现为modal模式，鼠标操作会导致焦点回到底层界面，继而影响后续操作体验
  - **处理说明**：`ui.lua` 新增统一 `modal_stack`（`push_modal`/`pop_modal`/`WinEnter` 焦点回弹），已覆盖 `float_win`、`vim.ui.input`、`picker`、`ai.list`、`ai_chat` 主窗与会话/文件浮窗、`ai_context` Tray 及 `org.capture`。
- [?] `#56` [2026-12-23 22:58] (`ft=inkstone_help`, `model=gemini-helium-high`, `lsp=none`): 光标闪烁没有做出来渐变消失和出现的效果，此外插入模式下光标不够明显
  - **处理说明**：升级 `cursor.lua` 与 `colors/inkstone.lua`：默认静止 **5 秒** 后开始呼吸渐变（可配置 `vim.g.inkstone_cursor_breathe_idle_ms`）；Normal 峰值色调柔化为 `#7e92b8` 避免遮挡字符；插入模式升级为 `ver75` + 跨终端可见的 1 格高亮发光 extmark（`InkstoneCursorGlowInsert`，行尾叠加 `▌`），并在 `$TMUX` 下自动包裹 DCS passthrough 发送 OSC 12。
- [?] `#53` [2026-12-23 22:40] (`ft=inkstone_help`, `model=default`, `lsp=none`): org: ctrl-i会折叠当前子树，而不是正常跳转
  - **处理说明**：终端中 `<Tab>` 与 `<C-i>` 同为 `0x09`，`org.lua` 已将 Normal 模式 `<Tab>` 改为仅在表格行内切换单元格，其它行一律执行 `<C-i>zz` 前进跳转；折叠当前节改为 `<M-z>`（或原生 `za`）。
- [?] `#50` [2026-12-23 15:57] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 在agenda中支持通过I指定开始某个任务的消耗计时，O退出当前计时并提示是否标记为完成；通过I指定开始任务时，任务的状态自动切换为doing状态，如果1分钟内clock out则回退到之前状态
  - **处理说明**：`org.lua` 新增 `M.clock_in_entry()` 与 Agenda `I`/`O` 快捷键；`I` 自动切为 `DOING` 并记录 `prev_state`，`O` 结束计时时若不足 60 秒则自动回退原状态，否则写入 `@clock(...)` 并弹窗询问是否标为 `DONE`。
- [?] `#49` [2026-12-23 15:54] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: agenda中通过t将某个任务切换为done状态后无法undo
  - **处理说明**：`org.lua` 新增 `agenda_state.undo_stack`（上限 30 步），在 Agenda 活跃视图按 `u` 可撤回最近一次 `t`/`p`/`d` 修改并即时同步源文件与装饰。
- [?] `#48` [2026-12-23 15:51] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): fuzzy: ctrl-p搜索文件不支持绝对路径搜索，此外默认搜索库理应包含当前编辑文件所在目录
  - **处理说明**：`picker.lua` `M._parse_path_query` 补充支持 `./` 与 `../` 相对路径动态浏览（按 `cwd` 解析），保留原有 `~/`、`/`、`C:/` 绝对路径浏览与当前文件目录合并功能。
- [?] `#47` [2026-12-23 15:45] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: capture弹窗只需插入编辑即可，无需进入normal状态
  - **处理说明**：`org.lua` `capture()` 在 Insert 模式绑定 `<Esc>` 直接取消关闭弹窗（与 `<C-c>` 一致），保持纯插入编辑体验。
- [?] `#46` [2026-12-23 15:42] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 缺少写作笔记管理功能，无法归档和删除
  - **处理说明**：在 `<leader>fn`（`org.lua` `find_notes()`）中增加 `<C-a>`（移动归档至 `archive/`）与 `<C-d>`（确认后删除笔记文件），无需新增全局命令。
- [?] `#43` [2026-12-23 15:30] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 调整agenda中类别顺序，将active放置到第二，位于overdue之后
  - **处理说明**：`org.lua` `build_agenda_content()` 调整分类顺序为 `Overdue → Active → Today → Upcoming → Backlog`。
- [?] `#42` [2026-12-23 15:16] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: todo任务过了sched时间并处于doing状态时，在agenda中的active子类下未出现该任务
  - **处理说明**：`org.lua` `collect_agenda_items()` 调整分组判定：`DOING` 且仅 `@sched` 过期（无 `@due` 过期）的任务归入 `Active` 而非 `Overdue`。
- [?] `#41` [2026-12-23 15:09] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 待办任务的当前状态在命令缓冲区中展示时不要使用特殊背景色，只需使用醒目的字体风格即可，如颜色、加粗
  - **处理说明**：`colors/inkstone.lua` 将 `InkstoneOrgHintTodo/Doing/Wait/Done/Cancel` 改为 `bg = "NONE"` 并保留醒目前景色与加粗样式。
- [?] `#40` [2026-12-23 15:05] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org agenda和feedback面板中，当光标所在条目过长时，通过浮窗显示完整内容
  - **处理说明**：Feedback 面板与 Org Agenda 均已支持长行停留自动浮窗预览及 `K` 随时开关完整详情浮窗（Layer 2 配色，关闭主面板时自动清理）。
- [?] `#39` [2026-12-23 14:56] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): ai: 会话附加上下文内容支持通过ctrl-d指定整个目录（递归附加目录下所有文件）；当指定要附加的文件或目录路径时，默认文件库为当前工作的项目，亦可通过~/、/、c:/等方式指定绝对路径；输入路径时支持动态补全和展示可选项
  - **处理说明**：`ai_context.lua` 新增 `@dir:<path>`（及目录路径）递归展开（跳过二进制与忽略目录，上限 50 文件）与 `~/` 路径解析；`picker.lua` 新增 `M.directories()`；`ai_chat.lua` 新增 `<C-d>` 附加目录（`<C-x>` 与 `<C-d>` 均支持 `~/`、`/`、`C:/`、`./`、`../` 动态路径补全）。
- [?] `#38` [2026-12-23 14:39] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): ai: 改进F显示的注入文件列表，在上方给出文件数、token数汇总
  - **处理说明**：`ai_chat.lua` `render_files_viewer` 顶部汇总展示当前会话已注入文件总数与合计估算 Token 数。
- [?] `#37` [2026-12-23 14:35] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): ai: context tray支持通过A一键全选
  - **处理说明**：`ai_context.lua` 新增 `M.tray_select_all()` 并在 Context Tray 绑定 `A` 一键全选/清空（`statusline.lua` 同步补充提示），顺手应用 Layer 2 浮窗配色。
- [?] `#36` [2026-12-23 14:34] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): ai: 统计并显示会话的token使用量，当接近上下文上限时给出提示和建议处理方式；在会话列表中根据上下文大小用不同颜色显示会话，颜色越深表明越接近上下文上限，最上方可给出颜色图谱说明
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneTokenLow/Med/High/Crit` 四档热度色；`ai_chat.lua` 新增 `_session_token_stats()` 在标题栏展示 `~Xk/100k (YY%)`，达 `≥75%` 时在底部给出 `N 新建 / S→f 分叉 / F 检查文件` 建议；会话列表顶部展示颜色图谱并按使用率着色。
- [?] `#35` [2026-12-23 14:27] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): ai: 改善ai多会话，支持为各会话命名，支持搜索会话
  - **处理说明**：`ai_chat.lua` 支持 `custom_title` 持久化（防首轮提问覆盖），会话管理面板新增 `r` 重命名、`/` 关键词搜索与 `X` 清除筛选（`statusline.lua` 同步更新提示）。
- [?] `#33` [2026-12-23 14:20] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): org: <leader>n?弹出的全局快捷按键说明有误（或者实现也有问题），<leader>nU/no属于org编辑模式下的快捷键，不适合作为全局按键；此外<leader>ni应该仅适用于todo任务，目前未作合理限制；当clock out后没有在任务后方显示累计消耗时间，也没有弹窗提示是否要将任务状态切换为已完成
  - **处理说明**：将 `<leader>nU`/`<leader>ni`/`<leader>no` 移入 `attach_markdown_buffer`（buffer-local）；`clock_in()` 限制仅对 TODO/复选框行生效；`clock_out()` 通过 `org_parser.add_clock_on_line` 累计写入 `@clock(...)` 并交互询问是否标记 `DONE`；同步修正 `show_help()` 速查卡分组。
- [?] `#32` [2026-12-23 13:33] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): 增加命令搜索执行弹窗（参考sublime），通过contrl-shift-p弹出
  - **处理说明**：`picker.lua` 同时绑定 `<C-S-p>` 与 `<C-S-P>`（终端协议不支持 Ctrl+Shift 区分时可使用 `<leader>:`）；Command Palette 列表去掉前缀冒号，并自动忽略用户输入的开头冒号。
- [?] `#29` [2026-12-23 13:25] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 建立标签数据库，搜索标签和为标题添加标签时提供自动补全，通过冒号前缀明确表明是在搜索标签；fuzzy搜索org数据时同样支持标签搜索
  - **处理说明**：`org.lua` 新增 `M.collect_all_tags()` 汇总全部 `:tag:`；markdown Insert 模式输入 `:prefix` 按 `<Tab>` 自动补全标签；`<leader>fn` 与 Agenda `/` 支持 `:tag` 前缀按标签精确过滤。
- [?] `#28` [2026-12-23 13:22] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): org: 为todo任务编辑截止、计划日期时，通过tab提供自动补全功能
  - **处理说明**：`org_parser.lua` 新增 `date_candidates()`，`org.lua` 的 `set_deadline`/`set_schedule` 与 Agenda `d` 接入 `date_input_with_tab()` 支持 `<Tab>` 循环补全相对日期与 `YYYY-MM-DD`。
- [?] `#27` [2026-12-23 12:49] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): org: o/O/ret等方式添加新行时根据光标上下文自动填充模板内容，如新的todo任务/表格行/列表/链接/引用；在表格内敲击tab不应该再折叠当前子树，转而采用如下表现：tab会自动格式化表格（废弃<leader>n=快捷键）和切换同行下一个cell，如果位于最后一列则增加新列，shift-tab往反方向切换cell
  - **处理说明**：`org_parser.lua` 新增 `smart_newline_template()` 与 `table_cell_step()`；`org.lua` 在 markdown 下为 `o`/`O`/Insert `<CR>` 启用上下文模板，表格内 `<Tab>`/`<S-Tab>` 自动格式化并前后切列（末列自动加列），已移除 `<leader>n=`。

## 待处理 Bug

_暂无待处理 Bug。_

## 体验改进建议

_暂无待处理改进建议。_

## 随手体验笔记

_暂无待处理笔记（使用 `:InkstoneNote <一句话>` 记录）。_

## 关键使用指标摘要

- **启动耗时**：平均 `35ms` / 峰值 `47ms`（采样 20 次）
- **AI 调用**：analyze=15 · review=0 · chat=0 · cancel=0 · parse_fail=8 · acp_err=1（平均耗时 `14467ms` / 峰值 `47461ms`）
- **AI 建议采纳**：采纳 0 (0%) · 回退 0 (0%) · 忽略 2 (100%)
- **LSP**：attach=45 · 异常退出=0
- **高频未匹配 `<Space>` 组合**：`<Space>a`×3、`<Space>n`×3、`<Space>n|`×3、`<Space>:`×2、`<Space><Space>`×2、`<Space>ag`×2、`<Space>ao`×2、`<Space>f`×2、`<Space>？`×2、`<Space>aS`×1
- **模块错误分布**：`core`×15、`ai`×4、`cursor`×2、`git`×2
- **高频功能使用**：`ai_chat`×19、`ai_list`×8

## 已处理 / 暂不处理归档

### 已归档体验笔记

- [x] `#60` [2026-12-24 00:20] (`done`, 更新于 2026-12-24 00:38, `ft=inkstone_help`): feedback: A触发分析时，没有动画提示分析正在进行中
  - **处理说明**：`telemetry.lua` 在 `M.analyze()` 期间启动 100ms spinner 定时器，面板顶部显示 `⠋ 正在运行 AI 自我诊断分析，请稍候...` 并在底部状态栏显示 `Feedback ⠋ 分析中`，结束/报错/关闭时自动清理定时器。
- [x] `#59` [2026-12-24 00:18] (`done`, 更新于 2026-12-24 00:39, `ft=inkstone_help`): feedback: f按键只适用于待确认的条目，而不是所有条目都可追加意见
  - **处理说明**：`telemetry.lua` 的 `f` 快捷键与 `M.add_followup()` 均改为仅允许 `status == "review"`（`[?]` 待确认）条目使用；在其它状态条目上按 `f` 会友好提示且不改变状态。
- [x] `#58` [2026-12-24 00:17] (`done`, 更新于 2026-12-24 00:41, `ft=inkstone_help`): feedback: 追加修改意见导致条目重新进入open状态后，在该条目上按E应该是编辑修改追加的意见，而不是原始记录
  - **处理说明**：`telemetry.lua` 新增 `M.edit_followup()`，在 `status == "open"` 且已有 `followup`（补充意见）的条目上按 `E` 会打开编辑补充意见的 8 行宽框而非覆盖原始记录。
  - **补充意见**：hello
- [x] `#57` [2026-12-24 00:03] (`done`, 更新于 2026-12-24 11:24, `ft=inkstone_help`): ai: chat会话输入栏上方仍然有重复的快捷按键提示，状态栏里已经有了；normal模式下应该允许往上移动光标浏览历史聊天记录，方便拷贝使用生成的代码片段或者关键描述信息
  - **处理说明**：`ai_chat.lua` 精简输入栏标题为 `> Ask` / `> Ask [INSERT]`（移除重复提示）；Normal 模式下在输入栏按 `k`/`<Up>` 可直接进入历史记录底部自由滚动与拷贝，在历史底部按 `j`/`<Down>` 返回输入栏。
- [x] `#55` [2026-12-23 22:44] (`done`, 更新于 2026-12-23 23:56, `ft=inkstone_help`): feedback: 针对ai对问题的处理结果，可以提出进一步修改意见，而不是只能确认归档
  - **处理说明**：`telemetry.lua` 新增 `followup`（`**补充意见**`）字段与 `f` 快捷键（8 行宽框输入）：对 `[?]` 或任意条目提出意见后自动退回 `open` 待处理状态，保留原 `处理说明` 并在面板与浮窗中同步展示。
- [x] `#54` [2026-12-23 22:42] (`done`, 更新于 2026-12-23 23:57, `ft=inkstone_help`): 弹窗的多层叠加体验不好，没有采用不同的颜色，导致内容较多时难以做区分
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneFloatLayer2/3`、`InkstoneFloatBorder2/3`、`InkstoneFloatTitle2/3` 分层配色；`ui.lua` 提供 `float_depth()` 与 `float_winhighlight(layer)`，已在 `float_win`、`vim.ui.input`、`picker`、Feedback 详情浮窗、AI Chat 会话/文件浮窗及 Org Capture 中自动按层级区分背景与边框。
- [x] `#52` [2026-12-23 22:23] (`done`, 更新于 2026-12-24 00:08, `ft=inkstone_help`): 鉴于状态栏已经完整给出了当前光标所在面板支持的快捷按键，面板内头部无需再额外说明按键
  - **处理说明**：移除 Feedback 面板与 Org Agenda 顶部的 `Keys:` 快捷键说明行，以及 AI Chat 会话/文件管理浮窗底部的重复按键提示行，统一以底部状态栏为准。
- [x] `#51` [2026-12-23 16:12] (`done`, 更新于 2026-12-23 22:18, `ft=inkstone_help`): dev ai会话打开时，neovim退出耗时较长，怀疑与ai配额用光的状态有关系
  - **处理说明**：`agent_term.lua` 的 `VimLeavePre` 改为调用 `M.stop({ force = true })`，直接向进程组/PID 发送 `SIGKILL` 并跳过 `jobwait(250)`，避免退出时等待阻塞的 `agy` 会话或配额超时。
- [x] `#45` [2026-12-23 15:33] (`done`, 更新于 2026-12-23 22:19, `ft=inkstone_help`): feedback面板中的R键似乎没有效果
  - **处理说明**：修复 `telemetry.lua` 面板 `R` 键逻辑：始终强制重新解析 `FEEDBACK.md`（若不存在则自动生成）、刷新内存/磁盘状态与面板内容，并通过 `nvim_echo` 即时提示最新统计（待确认/待处理/已归档数量）。
- [x] `#31` [2026-12-23 13:31] (`done`, 更新于 2026-12-24 00:19, `ft=inkstone_help`): 修改Ai命令为全大写AI
  - **处理说明**：将用户命令 `:Ai` 统一重命名为 `:AI`（涉及 `ai.lua`、`statusline.lua`、`ui.lua`、`init.lua`、`README.md` 及测试），`:InkstoneReload` 会自动清理旧 `:Ai`。
- [x] `#30` [2026-12-23 13:29] (`done`, 更新于 2026-12-23 22:20, `ft=inkstone_help`): feedback: ai完成修复、改进工作后，应将相应的条目自动置为待确认状态，并附加针对其完成的检查、修复、改进工作（可在浮窗中展示说明），经确认后进入archived状态
  - **处理说明**：`telemetry.lua` 新增四态（`open`/`review`/`done`/`wontfix`）与 `resolution`（`**处理说明**`）字段；`FEEDBACK.md` 支持 `## 待确认验收` 与 `[?]` 标记，面板光标停留或按 `K` 可在浮窗查看完整处理说明，按 `x`/`<CR>` 确认后移入归档 `[x]`。同步更新 `AGENTS.md` 规范。
- [x] `#26` [2026-12-23 12:29] (`done`, 更新于 2026-12-23 22:44, `ft=inkstone_help`): feedback面板标题栏提示了支持的快捷键，该显示是冗余的，面板头部已经给了相对更详细的使用说明
  - **处理说明**：精简 `Inkstone Feedback` 浮窗标题为 `Inkstone Feedback`（归档视图为 `Inkstone Feedback [Archived]`），移除标题栏内重复的快捷键列表。
- [x] `#25` [2026-12-23 12:19] (`done`, 更新于 2026-12-23 22:46, `ft=inkstone_help`): feedback面板的y命令没什么用，FEEDBACK.md文件已经很容易查看了
  - **处理说明**：移除反馈面板内的 `y` 快捷键及 `yank_open_markdown` 实现，同步精简菜单与状态栏提示。
- [x] `#24` [2026-12-23 12:17] (`done`, 更新于 2026-12-23 22:46, `ft=inkstone_help`): feedback面板的export功能有点多余，FEEDBACK.md已经成为source of truth了，编辑修改后直接同步合并写入文件即可
  - **处理说明**：移除反馈面板 `e` 快捷键及 `:InkstoneFeedback export` 子命令（仅保留内部 `M.export_markdown` 自动写盘 `FEEDBACK.md`），同步更新命令补全与 `statusline.lua` 子命令提示。
- [x] `#23` [2026-12-23 12:11] (`done`, 更新于 2026-12-23 22:47, `ft=inkstone_help`): feedback面板中archived的内容应该独立切换展示（类似org），避免整个面板内容过于冗长
  - **处理说明**：反馈面板默认仅展示待确认与待处理条目（底部提示已归档数量），按 `a` 或 `<Tab>` 切换查看已归档（`done`/`wontfix`）视图。
- [x] `#22` [2026-12-23 12:09] (`done`, 更新于 2026-12-23 22:49, `ft=inkstone_help`): InkstoneNote中编辑文字时ctrl-n/ctrl-p没有正常表现为光标换行，且自动换行有时会提早发生导致出现大幅空白，严重影响编辑工作；此外将行数增加5行，进一步改善编辑体验
  - **处理说明**：`ui.lua` `install_ui_input` 在换行模式下关闭 `linebreak`/`breakindent`（修复中文早换行留白），并绑定 Insert/Normal 模式 `<C-n>`/`<C-p>`/`<Down>`/`<Up>` 按视觉行移动；`InkstoneNote` 与反馈面板 `n`/`E` 高度从 `3` 行增加至 `8` 行。
- [x] `#21` [2026-12-23 11:58] (`done`, 更新于 2026-12-23 22:50, `ft=inkstone_agent_term`): feedback面板中触发ai分析解决指定条目的g键用处不大可以删除（因为通常是全部一起分析和解决），今后在决定快捷按键时要注意按键冲突，尽量避免类似G/gg这样高频使用的光标跳转命令无法正常工作，其它面板如要支持光标自由移动也应该遵循该准则
  - **处理说明**：移除反馈面板 `g` 按键映射，审计确认其它可滚动面板未占用裸 `g`/`G`，并将“交互面板禁止占用裸 `g`/`G`”写入 `AGENTS.md` 与 `DESIGN.md`。
- [x] `#20` [2026-12-23 11:55] (`done`, 更新于 2026-12-23 22:52, `ft=inkstone_agent_term`): 代码工程的outline窗口内容不应该列举结构体内部字段，会导致整体太过冗长
  - **处理说明**：`outline.lua` 在 LSP `documentSymbol` 与 ctags 路径中过滤 `Field`/`Property`/`EnumMember` 及函数局部变量，仅保留可导航声明与方法。
- [x] `#19` [2026-12-23 11:54] (`done`, 更新于 2026-12-23 22:57, `ft=inkstone_agent_term`): ai会话窗口大小变化会严重卡顿，估计其根本原因是会话内容的重新排版计算消耗了大量时间
  - **处理说明**：`core/keymaps.lua` 在存在可见终端分屏时合并 `<A-Left>`/`<A-Right>` 调整（移动浮动竖线预览，停手 160ms 后单次 `nvim_win_set_width`），`agent_term.lua` 以 35ms 节流自动滚动；实测 10k scrollback 与 `agy` PTY 下避免了高频 `SIGWINCH` 重排。
- [x] `#18` [2026-12-23 11:53] (`done`, 更新于 2026-12-23 22:59, `ft=inkstone_agent_term`): 对光标进行闪烁，增加醒目性，闪烁频率和颜色渐变速度接近人体呼吸，避免过快干扰注意力；光标的移动增加easing过渡动画，提升交互体验
  - **处理说明**：新增 `cursor.lua`（已兼容 Neovim 0.10.4 的 `guicursor`），将全模式闪烁节奏调慢至呼吸感（`blinkwait1000-blinkoff1000-blinkon1400`），并为 Normal/Visual 大跨度跳转添加缓动拖尾动画（TUI 实际闪烁频率由宿主终端决定）。
- [x] `#17` [2026-12-23 11:51] (`done`, 更新于 2026-12-23 23:02, `ft=markdown`): 命令速查表中应给出配套的快捷按键，如果有的话
  - **处理说明**：在 `statusline.lua` `cmd_hints` 中补齐各子命令配套 `<leader>` 快捷键并在 `ui.lua` `<leader>?` Commands 标签页高亮展示；子命令提示与命令速查表共用同一份 SSOT 数据。
- [x] `#11` [2026-12-22 11:16] (`done`, 更新于 2026-12-22 11:52, `ft=inkstone_help`): InkstoreFeedback: 增加E快捷键支持再次编辑修改指定条目
- [x] `#9` [2026-12-22 11:12] (`done`, 更新于 2026-12-22 11:52, `ft=markdown`): InkstoneNote：编辑框太小了，建议加宽2倍，增加高度至可容纳3行文字，并自动换行
- [x] `#8` [2026-12-22 11:09] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: 没有地方能查看已归档内容，建议在agenda中增加特殊模式可切换查看已归档条目
- [x] `#7` [2026-12-22 11:06] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: 项目的todo似乎没有正常聚合到agenda中
- [x] `#6` [2026-12-22 11:05] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: agenda中当前生效的filter没有展示出来
- [x] `#5` [2026-12-22 11:02] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: u撤销归档操作没有随着撤回对archive.md的变动
- [x] `#4` [2026-12-22 10:53] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: <leader>nf的功能明显应属于fuzzy picker，按键更改为<leader>fn
- [x] `#3` [2026-12-22 10:40] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: M-j/M-k 移动子树时应注意与邻居子树保持空行间隔，现行做法是挤在一起
- [x] `#2` [2026-12-22 10:36] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: 编辑过程中的快捷按键提示不足，应根据光标所在行支持的状态切换操作对快捷键进行提示说明
- [x] `#1` [2026-12-22 10:34] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org：不同todo状态字符的含义不够清晰，只在x状态下标识了已办结

