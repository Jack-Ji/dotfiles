# Inkstone 体验反馈与改进清单

> 由 `inkstone.plugins.telemetry` 自动收集与分析生成（仅含脱敏元数据、错误信号与手动笔记，不含业务源码或对话正文）。

- **更新时间**：2026-12-24 15:53:24
- **累计会话**：58 次（上次 AI 分析：2026-12-24 15:53）
- **修复进度**：待处理 0（Bug 0 · 改进 0 · 笔记 0）｜待确认 40｜已修复 62｜暂不处理 0
- **自动分析阈值**：errors ≥ 3 · frictions ≥ 8 · notes ≥ 2 · sessions ≥ 5（冷却 1800s）

## 待确认验收

### [?] #27 [P1] `telemetry` AI 诊断与修复确认未关联 Notes，导致待确认条目大量重复
- **依据**：Note #80（'feedback: 经AI分析后，部分bug/improve项目与notes中有重复，在分析解决时应注意不要因此产生冗余的修复确认条目'）；FEEDBACK.md 当前 ## 待确认验收 含 42 条记录，存在大量同源成对条目（如 #8/#77、#9/#75、#10/#76、#13/#71/#72、...
- **原因分析**：telemetry.lua 的 build_diagnostic_prompt() 同时下发 open_notes 与含 review 状态的 existing_insights，但提示词仅要求跳过 done/wontfix，未约束避免与 open_notes 或 review 条目重复，也未提供 note_ids 关联字段；merge_insights() 仅按 kind|module|title 精确去重，无法关联用户笔记；mark_review() 与 export_markdown() 将 insight 与 note 独立渲染为 [?]，导致同一修复生成多条冗余确认项。
- **建议方案**：1) 在 build_diagnostic_prompt() 明确要求跳过 review/done/wontfix，且不要为已存在于 open_notes 的问题创建重复 insight（如需整合，增加可选 related_note_ids 字段）；2) 在 state.insights 支持 related_note_ids，在 merge_insights()/mark_review()/archive 流转时同步归档或折叠关联笔记，仅在 ## 待确认验收 展示一条主记录并附注来源 #note；3) 补充对应去重约定到诊断/修复流程。
- **处理说明**：`telemetry.lua` 新增 `related_note_ids` 关联与去重：诊断提示词要求跳过 `review`/`done`/`wontfix` 并用 `related_note_ids` 关联开放笔记；`M.mark_review()` 与归档流转会自动将关联笔记置为 `done`（`已合并至 #<id>`），`export_markdown()` 与面板同步折叠重复 `[?]` 笔记并持久化 `- **关联笔记**：`。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:34

### [?] #31 [P2] `keymaps` 高频未匹配组合 <Space>ng 缺少相似入口引导提示
- **依据**：stats.unmatched_leaders['<Space>ng']=4（recent_events 中 ts=1798087560 近期连续出现 3 次）；同时存在 '<Space>n|'=3
- **原因分析**：org.lua 的 <leader>n* 命名空间下并无 <leader>ng（全文搜索为 <leader>fn / <leader>fg，Git 同步为 <leader>ns，Git 状态为 <leader>gg）；keymaps.lua 的 on_leader_unmatched() 仅输出通用的 '[Leader] 未匹配的快捷键: <Space>ng'，未能提示相近的有效入口，导致用户重复误按。
- **建议方案**：遵循入口正交原则不新增重复别名，在 keymaps.lua 的 on_leader_unmatched() 中为高频误按组合增加轻量上下文建议映射（例如 <Space>ng 提示 '<leader>fn 搜笔记 / <leader>fg 全文搜索 / <leader>ns 同步 / <leader>gg Git 状态'）。
- **处理说明**：`keymaps.lua` 新增 `UNMATCHED_LEADER_HINTS` 与 `M._leader_hint()`，未匹配时对 `<Space>ng`、`<Space>n|`、`<Space>ag`、`<Space>ao`、`<Space>ni`、`<Space>nU` 给出相近有效入口提示而不新增冗余别名。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:34

### [?] #30 [P2] `ui` Keymaps 速查表未同步 Org 折叠与计时快捷键变更
- **依据**：ui.lua keymap_sections() 仍展示 '<leader>ni / no'（全局分组）与 'md: <M-z>/za fold'，与 org.lua 当前实现不一致（已移除 <M-z>，<leader>no 为全局键而 <leader>ni 仅限 markdown buffer）
- **原因分析**：org.lua 在近期的折叠与计时键位调整中移除了 <M-z> 并统一为 za/zA/<Right> 折叠，同时将 <leader>no 设为全局键、限制 <leader>ni 仅在 markdown 文档内生效；但 ui.lua 的 keymap_sections() 未同步更新，速查表会误导用户按出无效快捷键或在非 markdown buffer 触发未绑定键。
- **建议方案**：更新 ui.lua 中 keymap_sections() 的 Org & Notes 分组：将 <leader>no 单独列为全局键，将 <leader>ni 移入 md: 文档内提示行，并把 '<M-z>/za fold' 更新为 'za/zA/<Right> fold'。
- **处理说明**：`ui.lua` `keymap_sections()` 已同步 Org & Notes 分组：`<leader>no` 单独列为全局 `Clock out (global)`，`md:` 提示行更新为 `za/zA/<Right> fold · tbl <Tab> · <M-h/l/j/k> · gd · ni/nt/np/nd/nU`（移除已废弃 `<M-z>`）。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:34

### [?] #9 [P0] `org` Agenda 归档已打开文件时不刷新界面且缺少二次确认
- **依据**：Note #75: 'org: agenda中任务归档没有及时刷新界面，也没有进行二次确认'
- **原因分析**：org.lua 的 open_agenda() 中 'a' 键回调调用 archive_block_from_file(entry.file, lines, s, e, loaded_b) 后写死 return loaded_b == nil。当任务所属文件已在 buffer 中打开（loaded_b ~= nil）时回调返回 false，导致外层 mutate_agenda_item() 跳过 refresh_agenda()，已归档条目仍滞留在界面上；且归档前没有任何确认步骤。
- **建议方案**：在 Agenda 'a' 键处理中先弹出紧凑二次确认（确认/取消），确认后执行归档并在 loaded_b ~= nil 或 == nil 时都统一返回 true 或直接调用 refresh_agenda()，确保列表与进度即时同步。
- **处理说明**：`org.lua` Agenda `a` 键新增紧凑二次确认（归档/取消），并在文件是否已在 buffer 打开的所有分支均统一调用 `refresh_agenda()` 即时刷新界面。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #15 [P1] `telemetry` AI 分析 spinner 改写 buffer 且预览浮窗触发竞态闪烁
- **依据**：Note #67 followup: '问题依然存在'; Note #69 followup: '已经不影响光标移动了，但是仍然在影响完整内容的浮窗展示'
- **原因分析**：telemetry.lua 的 update_analyze_spinner_line() 每 100ms 对 panel.buf 调用 nvim_buf_set_lines() 刷新动画行并执行 redrawstatus。每次改写都会递增 changedtick，触发 ui.lua 的全局 decoration provider（checked_sig[win] ~= float_sig(win)），每 100ms 重新调度 sync_all_scrollbars() 与 nvim_win_set_config()，不断干扰/重绘 preview_win；同时 schedule_preview() 的 60ms 防抖在纵向移动经过空行/长行时与 redraw/spinner 竞态，导致浮窗有时不...
- **建议方案**：1) 将分析中 spinner 改为纯 extmark virt_text（或仅刷新状态栏且降频至 250ms），避免每 100ms 改写 buffer 与 bumped changedtick；2) 预览浮窗定位与更新增加行号/宽度签名校验，在 CursorMoved 与 BufEnter 时先清理旧 timer 并在打开后安全刷新（不依赖后续横向移动触发）。
- **处理说明**：`telemetry.lua` 将分析 spinner 改为纯 extmark `virt_text`（200ms 刷新，零 `changedtick` 增量，不触发装饰器重排）；`CursorMoved`/`BufEnter`/`WinScrolled` 同步评估长行预览并缓存签名防闪烁。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #14 [P1] `telemetry` open_followup_input 参考浮窗被未取消的预览定时器覆盖
- **依据**：Note #66 followup: '继续检查，经测试'原问题与处理意见'浮窗未出现'
- **原因分析**：telemetry.lua 的 open_followup_input() 调用 show_preview_for_cursor(true, { title = ' 原问题与处理记录参考 ', anchor_top = true }) 前未调用 stop_preview_timer()，若此前 CursorMoved 挂起的 60ms preview_timer 随后触发，会以无 popts 参数重新调用 show_preview_for_cursor(false)，将标题改回 '完整内容' 并重置窗口位置；同时 preview_win（zindex=120）与 vim.ui.input（默认 zindex=50）层级与行号未协同，且未加入 modal_stack，在...
- **建议方案**：在 show_preview_for_cursor() 入口无条件调用 stop_preview_timer()；在 open_followup_input() 中根据 vim.o.lines 严格计算参考浮窗与输入框互不重叠的 row/height，给参考浮窗和输入框显式分配递增 zindex 并统一受 modal/结束回调生命周期管理，确保在 f 与 E（含编辑补充意见）时稳定置顶可见。
- **处理说明**：`telemetry.lua` 的 `show_preview_for_cursor()` 入口无条件取消旧 timer 并跳过被 pinned 的参考浮窗；`open_followup_input()` 先 pin 再严格计算参考浮窗(`zindex=130`)与输入框(`zindex=140`)非重叠布局。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #13 [P1] `telemetry` 待确认条目允许 E 编辑原文且 D 删除无二次确认
- **依据**：Note #71: 'feedback: 不允许在待确认条目上敲击E并编辑原始意见'; Note #72: 'feedback: 删除应进行二次确认，否则没有回退机会'
- **原因分析**：telemetry.lua 的 open_panel() 中 'E' 键仅特判 status == 'open' 且 followup 非空，status == 'review'（待确认 [?]）的条目会直接落入 edit_note()/edit_insight() 修改原始文本；'D' 键则直接调用 delete_entry() 永久移除记录，没有任何二次确认或撤销机会。
- **建议方案**：在 'E' 键处理器开头拦截 entry.item.status == 'review' 并提示使用 'f' 提退回意见或 'x/<CR>' 确认归档；为 'D' 键增加二次确认（例如再按 D 确认、其他键取消，或紧凑确认浮窗），防止误删不可恢复。
- **处理说明**：`telemetry.lua` 拦截 `[?]` 待确认条目上的 `E` 编辑原文（提示使用 `f` 或 `x/<CR>`）；`D` 删除改为双击二次确认。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #12 [P1] `org` 子树折叠失效、提示缺 zA 且从行末按右键无法展开
- **依据**：Note #73: 'org: 子树折叠功能失效...不要M-z...建议只保留za/zA和向右移动光标，且打开后让光标总是位于首行；...从行末移动到折叠行时向右移动光标不...'；recent error 'v:errmsg: E315: ml_get: Invalid lnum: 6' (ts=1798089015)
- **原因分析**：org.lua 的 attach_markdown_buffer() 仅在 FileType 触发且当前窗口正好显示该 buffer 时才设置 foldmethod=expr/foldexpr，缺少 BufWinEnter 补绑，切换/分屏后折叠会失效；仍保留了多余的 <M-z> 绑定且 _line_hint() 未提示 zA；没有对 <Right> 做折叠行展开处理（从行末移动过来或位于折叠行上时默认 <Right> 不总是触发展开，且未把光标固定到首行）。另外 _foldexpr 缓存依赖 changedtick，buffer 行数缩减与折...
- **建议方案**：1) 在 BufWinEnter 中为 markdown buffer 补设 foldmethod/foldexpr/foldenable，并在 _foldexpr() 中校验 lnum 与行数组边界；2) 移除 <M-z>，更新 _line_hint() 与 show_help() 明确 za/zA 与 <Right>；3) 为 markdown Normal 模式映射 <Right>：若 foldclosed('.') ~= -1 则执行 normal! zo 并置光标到折叠首行（col 0），避免 <Left> 误开折叠。
- **处理说明**：`org.lua` 在 `BufWinEnter` 补设 `foldexpr`/`foldenable`，`_foldexpr()` 严格校验行号边界；移除 `<M-z>`，更新提示为 `za`/`zA`/`<Right>`，`<Right>` 从行末展开折叠并定位首行 col 0，`<Left>` 不再误开折叠。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #11 [P1] `org` <leader>no 未全局绑定导致高频未匹配且缺少计时态显示
- **依据**：Unmatched chord: <Space>no x4 (ts=1798090140); recent error '[Org] 当前行不是待办任务...'; Note #33 followup: '<leader>no应该属于全局按键，<leader>ni属于org编辑模式下按键；agenda面板和org编辑中均没有体现任务正处于计时模式'
- **原因分析**：org.lua 将 <leader>no 绑定在 buffer-local 的 attach_markdown_buffer() 内，而未放入全局 M.setup()，在非 markdown buffer 按 <Space>no 直接触发未匹配告警；同时 apply_buf_highlights() 和 build_agenda_content() 均未读取 clock_state.active 来标注当前正在计时的任务行。
- **建议方案**：将 <leader>no 移回 org.lua M.setup() 全局键位，保留 <leader>ni 为 markdown buffer-local，并同步更新 show_help()；在 apply_buf_highlights() 与 build_agenda_content() 中对比 clock_state.active 的 file+lnum（或标题兜底），为计时中任务渲染醒目的 virt_text/徽章（如 '⏱ 计时中'）。
- **处理说明**：`org.lua` 将 `<leader>no` 移回全局 `M.setup()`（保留 `<leader>ni` 为 markdown buffer-local），并在编辑器行尾 `virt_text` 与 Agenda 行中为计时中任务渲染 `⏱ 计时中` 徽章。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #26 [P2] `org_sync` Git 同步 SSH 鉴权失败缺少可操作提示
- **依据**：recent error: '[Org Sync] push failed: git@git.sr.ht: Permission denied (publickey,keyboard-interactive). | 致命错误：无法读取远程仓库...'
- **原因分析**：org_sync.lua 在 do_push() 收到非零退出码时直接原样转发 git stderr，未识别 Permission denied (publickey) 等常见 SSH 鉴权错误并给出排查建议，导致每次同步仅报通用错误。
- **建议方案**：在 org_sync.lua 失败处理中匹配 'Permission denied (publickey' 等模式，附加一行中文排查提示（如检查 ssh-add -l、~/.ssh/config 或改用 :Org sync init 更新远端地址），避免用户盲目重试。
- **处理说明**：`org_sync.lua` 新增 `M._format_sync_error()`，识别 SSH `Permission denied (publickey)` / `Could not read` / `Host key verification failed` 并附带排查建议。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #25 [P2] `cursor` 大跨度光标移动仅单格滑块，缺少多帧残影特效
- **依据**：Note #70: '光标移动增加残影特效，类似游戏恶魔城月下里alucard移动效果'
- **原因分析**：cursor.lua 目前在 dr >= 3 或 dc >= 12 时只维护单个 1x1 浮窗（st.win，winblend=20）沿 ease-out 轨迹移动，动画结束即隐藏，没有阶梯透明度的多段残影拖尾。
- **建议方案**：在 cursor.lua 复用轻量浮窗池（如 3-4 个 focusable=false、noautocmd=true 的 1x1 浮窗，配全局开关 vim.g.inkstone_cursor_trail），按插值历史位置设置递增 winblend（如 25/45/65/80）与渐变色阶，动画结束统一隐藏，保持零外部依赖与低开销。
- **处理说明**：`cursor.lua` 升级大跨度跳转为 4 格 Alucard 冷却蓝色系半透明残影池（`InkstoneCursorGhost1..4`，阶梯 `winblend = {15,38,60,78}`，支持 `vim.g.inkstone_cursor_trail` 开关）。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #24 [P2] `ai_chat` <C-d> 附加目录缺少文件清单与 token 估算预览
- **依据**：Note #39: 'ai: 会话附加上下文内容支持通过ctrl-d指定整个目录后直接整个退出了，且搜索界面未提供目录下将被附加的文件列表，及总token数量'
- **原因分析**：picker.lua 的 directories() 设置了 preview = false，无法展示选定目录下即将被 walk_dir_for_mention(abs, 50) 附加的文件列表、截断提醒及预估 token 总数；同时 ai_chat.lua 的 attach_dir_inline() 会先关闭双窗再打开 picker，若选中根目录时 relative_to(cwd, cwd) 返回空/nil 或异常退出，用户体验为直接退出。
- **建议方案**：为 picker.directories() 启用右侧预览栏，实时调用共享的目录扫描逻辑（上限 50 文件、过滤二进制与忽略目录）展示待附加文件清单与预估总 token；在 attach_dir_inline() 中妥善处理根目录/相对路径回退并确保确认或取消都能稳定回到 AI Chat 输入框。
- **处理说明**：`ai_context.lua` 导出 `preview_dir_files()`；`picker.lua` `M.directories()` 开启右侧预览栏展示待附加文件清单、截断提示及预估总 token；`ai_chat.lua` `attach_dir_inline()` 安全处理根目录并确保确认/取消均回到对话。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #23 [P2] `ai_chat` 会话热度图谱 ≥90% 排版拥挤且背景色突兀
- **依据**：Note #36 followup: '图谱说明的大于等于90%排版有问题，字符挤到一块了，且不需要特殊背景色，很突兀'
- **原因分析**：ai_chat.lua 第 1277 行 legend 使用东亚宽窄歧义字符 '≥'（部分终端按 1 列计宽、渲染占 2 列导致字符挤压），并且把带深红背景 #3a1f2b 的 InkstoneTokenCrit 直接套在了图谱文字上，在纯色列表中显得突兀。
- **建议方案**：将图谱文案中的 '≥90%' 替换为 ASCII 安全且宽度稳定的 '>=90%' 并增加间隔空格；新增无背景色的前景色高亮组（如 InkstoneTokenCritFg）用于图谱说明文字，仅在需要强调的会话行或百分比徽章上保留轻度着色。
- **处理说明**：`colors/inkstone.lua` 新增无背景色 `InkstoneTokenCritFg`；`ai_chat.lua` 会话热度图谱将 `≥90%` 改为 ASCII 安全 `>=90%` 并增加间隔空格。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #22 [P2] `org` <leader>fn 归档笔记缺少二次确认
- **依据**：Note #46 followup: '缺少二次确认'
- **原因分析**：org.lua 的 find_notes() 中 <C-d> 删除笔记已接入 vim.ui.select 二次确认，但 <C-a> 直接调用 archive_note_file(choice.path) 移动文件至 archive/，没有任何确认提示。
- **建议方案**：为 find_notes() 的 <C-a> 增加与 <C-d> 一致的紧凑二次确认（确认归档/取消），防止误按移走笔记文件。
- **处理说明**：`org.lua` `find_notes()` 的 `<C-a>` 归档笔记已接入与 `<C-d>` 一致的紧凑二次确认。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #21 [P2] `org` 退出计时弹窗缺取消续计项且选择框尺寸过大
- **依据**：Note #74: 'org: 退出任务计时给的选择列表中缺少取消项（即不修改任务状态，继续计时）；此外选择框太大了，没必要'
- **原因分析**：org.lua 的 clock_out() 在弹出 vim.ui.select 前已经清空 clock_state.active 并写入 @clock(...)，因此无法选择 '取消并继续计时'；同时 picker.select() 复用 M.open()，硬编码了 88% 宽 × 78% 高的超大弹窗，对于仅 2-3 个选项的确认列表过于臃肿。
- **建议方案**：1) 将 clock_out() 的选择弹窗前置（或新增 '取消（不改状态，继续计时）' 选项，选中后不停止计时也不写回 @clock）；2) 在 picker.select() 增加紧凑模式（根据选项数量与最大显示宽度自适应高度与宽度，无预览栏居中展示）。
- **处理说明**：`org.lua` `clock_out()` 将选择框前置并新增 `取消（继续计时，不修改状态）` 项；`picker.lua` 新增 `spec.compact` 自适应紧凑尺寸模式用于 `picker.select()`。
- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #20 [P2] `org` Agenda 过滤框不支持冒号前缀标签 Tab 补全
- **依据**：Note #29 followup: 'agenda中/通过冒号输入tag时，tab键不能进行自动补全'
- **原因分析**：org.lua 中 Agenda 的 '/' 过滤直接调用通用 vim.ui.input()，而 ui.lua 的 install_ui_input() 使用 lock_float_keys(buf, { mode = 'strict' }) 将 <Tab> 屏蔽为 <Nop>，未接入 M.collect_all_tags() 补全候选。
- **建议方案**：为 Agenda '/' 过滤提供轻量自定义输入回调或给 vim.ui.input 增加可选 complete 回调函数，当输入以 ':' 开头并按 <Tab> 时基于 M.collect_all_tags() 循环/弹出补全（与 markdown Insert 标签补全共用同一数据源）。
- **处理说明**：`ui.lua` `install_ui_input()` 支持可选 `on_tab` 回调；`org.lua` Agenda `/` 过滤框接入 `M.collect_all_tags()` 实现 `:prefix` `<Tab>` 自动补全。
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 14:02

### [?] #2 [P0] `ui` 弹窗缺少 Modal 焦点锁，鼠标点击导致焦点泄露且编辑中笔记丢失
- **依据**：note #62; note #63; options.lua 设置 `opt.mouse = "a"`
- **处理说明**：`ui.lua` 新增全屏半透明 modal backdrop 遮罩（`zindex=40`，`winblend=78`）物理拦截所有浮窗外鼠标点击/拖拽/滚轮，彻底隔绝底层窗口交互。
- **补充意见**：屏蔽不够完美，鼠标仍可指向后方界面进行滚动和左右键点击
- **状态**：`review` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:20

- [?] `#81` [2026-12-24 15:14] (`ft=inkstone_help`, `model=default`, `lsp=none`): org: agenda中的a、O按键失效，光标错误进入了插入状态；clock-out提供的任务状态切换确定窗口无需编辑输入区，只需在可选项里选择回车即可
  - **处理说明**：`picker.lua` 的 `M.open()` 补齐 `zindex = 50 + layer * 10` 防止弹窗被 Agenda 遮挡；`picker.select()` 对 `<= 12` 项（或 `no_prompt = true`）改用无输入区的单窗 Normal 选择菜单（`j/k`/`1-9`/`<CR>`/`<Esc>`）。
- [?] `#79` [2026-12-24 14:04] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 按照处理的顺序排列条目，而不是按照id编号进行排序
  - **处理说明**：`telemetry.lua` 新增 `sort_notes()` 并更新 `sort_insights()`，所有面板分组与 Markdown 导出统一按 `updated_at` 处理顺序倒序排列（不再按 ID 排序）。
- [?] `#78` [2026-12-24 14:03] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 待确认的条目被错误归档后，回退回来应仍然位于待确认列表中
  - **处理说明**：`telemetry.lua` 归档时记录 `prev_status` 并新增 `restore_target_status()`；归档视图按 `u` 或循环恢复时，`[?]` 来源条目自动回退至待确认 `[?]`。
- [?] `#77` [2026-12-24 13:53] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 打开note编辑窗口后，在弹窗外反复点击鼠标会触发严重错误
  - **处理说明**：同 `#8`：`ui.lua` 合并去抖 `bounce_to_modal()` 并保护 `cmdwin`/`c` 模式与 `WinClosed` 幂等清理。
- [?] `#76` [2026-12-24 13:51] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: <leader>nU功能存在问题，同一次归档可以反复多次回退
  - **处理说明**：同 `#10`：`org.lua` `unarchive_last()` 仅在 `archive.md` 命中并删除记录后才还原源 buffer。
- [?] `#75` [2026-12-24 13:48] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: agenda中任务归档没有及时刷新界面，也没有进行二次确认
  - **处理说明**：同 `#9`：`org.lua` Agenda `a` 键新增二次确认并在所有分支强制刷新界面。
- [?] `#74` [2026-12-24 13:45] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 退出任务计时给的选择列表中缺少取消项（即不修改任务状态，继续计时）；此外选择框太大了，没必要
  - **处理说明**：同 `#21`：`org.lua` `clock_out()` 选择框前置支持取消续计，`picker.select()` 启用紧凑自适应尺寸。
- [?] `#73` [2026-12-24 13:08] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 子树折叠功能失效，且命令缓冲区对折叠快捷键提示不完整（没有zA）；折叠方式太多，不要M-z；折叠后的打开方式太多，既可以向左/向右移动光标打开，也可以za/zA打开，建议只保留za/zA和向右移动光标，且打开后让光标总是位于首行；另外有个bug是当光标从行末移动到折叠行时，向右移动光标不...
  - **处理说明**：同 `#12`：`org.lua` `BufWinEnter` 补设折叠、移除 `<M-z>`、更新提示含 `zA`、`<Right>` 行末展开定位首行 col 0、`<Left>` 保持折叠。
- [?] `#72` [2026-12-24 12:23] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 删除应进行二次确认，否则没有回退机会
  - **处理说明**：同 `#13`：`telemetry.lua` `D` 删除改为双击二次确认。
- [?] `#71` [2026-12-24 12:09] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 不允许在待确认条目上敲击E并编辑原始意见
  - **处理说明**：同 `#13`：`telemetry.lua` 禁止在待确认 `[?]` 条目上按 `E` 编辑原文。
- [?] `#70` [2026-12-24 12:02] (`ft=inkstone_help`, `model=default`, `lsp=none`): 光标移动增加残影特效，类似游戏恶魔城月下里alucard移动效果
  - **处理说明**：同 `#25`：`cursor.lua` 升级为 4 格 Alucard 半透明残影拖尾特效。
- [?] `#69` [2026-12-24 11:42] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 当AI分析启动时，光标无法正常移动和查看内容
  - **处理说明**：同 `#15`：`telemetry.lua` spinner 改为纯 extmark `virt_text`（200ms 刷新，零 `changedtick` 增量）。
  - **补充意见**：已经不影响光标移动了，但是仍然在影响完整内容的浮窗展示
- [?] `#67` [2026-12-24 11:32] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: open note的内容过长时，光标从其它行移动过去有时不会自动出现浮窗展示完整内容，需要将光标横向移动一格才会正常触发浮窗
  - **处理说明**：同 `#15`：`telemetry.lua` 在 `CursorMoved`/`BufEnter`/`WinScrolled` 同步评估长行预览并缓存签名。
  - **补充意见**：问题依然存在
- [?] `#66` [2026-12-24 11:26] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): feedback: 添加编辑follow意见时，将之前的问题和处理记录也显示出来供参考
  - **处理说明**：同 `#14`：`telemetry.lua` `open_followup_input()` 先取消 timer 并 pin 置顶参考浮窗(`zindex=130`)与输入框(`zindex=140`)。
  - **补充意见**：继续检查，经测试'原问题与处理意见'浮窗未出现
- [?] `#56` [2026-12-23 22:58] (`ft=inkstone_help`, `model=gemini-helium-high`, `lsp=none`): 光标闪烁没有做出来渐变消失和出现的效果，此外插入模式下光标不够明显
  - **处理说明**：同 `#18`：`cursor.lua` 移除冲突的 `update_glow()` extmark 叠加层，统一干净插入光标与常驻慢呼吸原生 blink。
  - **补充意见**：插入模式下的光标风格比较怪异，有时是背景块叠加竖条，有时则仅有竖条；此外当光标位于某些特殊符号上（如小括号），光标闪烁效果会一直不出现
- [?] `#46` [2026-12-23 15:42] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 缺少写作笔记管理功能，无法归档和删除
  - **处理说明**：同 `#22`：`org.lua` `<leader>fn` `<C-a>` 归档笔记增加紧凑二次确认。
  - **补充意见**：缺少二次确认
- [?] `#39` [2026-12-23 14:56] (`ft=inkstone_help`, `model=default`, `lsp=none`): ai: 会话附加上下文内容支持通过ctrl-d指定整个目录后直接整个退出了，且搜索界面未提供目录下将被附加的文件列表，及总token数量
  - **处理说明**：同 `#24`：`picker.directories()` 新增待附加文件与 token 估算预览，`attach_dir_inline()` 安全回到对话。
- [?] `#36` [2026-12-23 14:34] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): ai: 统计并显示会话的token使用量，当接近上下文上限时给出提示和建议处理方式；在会话列表中根据上下文大小用不同颜色显示会话，颜色越深表明越接近上下文上限，最上方可给出颜色图谱说明
  - **处理说明**：同 `#23`：`ai_chat.lua` 图谱 `>=90%` 改为 ASCII 安全并改用无背景色 `InkstoneTokenCritFg`。
  - **补充意见**：图谱说明的大于等于90%排版有问题，字符挤到一块了，且不需要特殊背景色，很突兀
- [?] `#33` [2026-12-23 14:20] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): org: <leader>n?弹出的全局快捷按键说明有误（或者实现也有问题），<leader>nU/no属于org编辑模式下的快捷键，不适合作为全局按键；此外<leader>ni应该仅适用于todo任务，目前未作合理限制；当clock out后没有在任务后方显示累计消耗时间，也没有弹窗提示是否要将任务状态切换为已完成
  - **处理说明**：同 `#11`：`<leader>no` 恢复为全局按键，编辑器与 Agenda 均渲染 `⏱ 计时中` 徽章。
  - **补充意见**：原始问题描述有误，<leader>no应该属于全局按键，<leader>ni属于org编辑模式下按键；agenda面板和org编辑中均没有体现任务正处于计时模式
- [?] `#32` [2026-12-23 13:33] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): 增加命令搜索执行弹窗（参考sublime），通过contrl-shift-p弹出
  - **处理说明**：同 `#19`：命令面板仅保留 Inkstone 自有命令，速查表明确 `<leader>:` 主入口（CSI-u 下可用 `<C-S-p>`）。
  - **补充意见**：c-s-p无法生效；命令列表只需支持inkstone内置的即可，无需支持所有nvim指令
- [?] `#29` [2026-12-23 13:25] (`ft=inkstone_help`, `model=gemini-4-neon-high`, `lsp=none`): org: 建立标签数据库，搜索标签和为标题添加标签时提供自动补全，通过冒号前缀明确表明是在搜索标签；fuzzy搜索org数据时同样支持标签搜索
  - **处理说明**：同 `#20`：Agenda `/` 过滤框支持 `:tag` 前缀 `<Tab>` 自动补全。
  - **补充意见**：agenda中/通过冒号输入tag时，tab键不能进行自动补全
- [?] `#28` [2026-12-23 13:22] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): org: 为todo任务编辑截止、计划日期时，通过tab提供自动补全功能
  - **处理说明**：同 `#17`：日期输入改为 `date_input_validated()` 实时合法性校验，非法拒绝提交。
  - **补充意见**：实现较为生硬，不要补全了，改为对输入串的合法性进行实时校验
- [?] `#27` [2026-12-23 12:49] (`ft=markdown`, `model=gemini-4-neon-high`, `lsp=none`): org: o/O/ret等方式添加新行时根据光标上下文自动填充模板内容，如新的todo任务/表格行/列表/链接/引用；在表格内敲击tab不应该再折叠当前子树，转而采用如下表现：tab会自动格式化表格（废弃<leader>n=快捷键）和切换同行下一个cell，如果位于最后一列则增加新列，shift-tab往反方向切换cell
  - **处理说明**：同 `#16`：任务标题下新增行生成 `- [ ] `，表头下新增行跳过分隔行插入数据区。
  - **补充意见**：基本功能有了，但仍然有缺陷：1)在任务标题下新增行应该添加的是具体任务，而不是新的任务标题；2)在表格头下新增行应该自动在数据区添加新一行数据，而不是多了一行头部

## 待处理 Bug

_暂无待处理 Bug。_

## 体验改进建议

_暂无待处理改进建议。_

## 随手体验笔记

_暂无待处理笔记（使用 `:InkstoneNote <一句话>` 记录）。_

## 关键使用指标摘要

- **启动耗时**：平均 `39ms` / 峰值 `54ms`（采样 20 次）
- **AI 调用**：analyze=15 · review=0 · chat=6 · cancel=0 · parse_fail=8 · acp_err=1（平均耗时 `13743ms` / 峰值 `47461ms`）
- **AI 建议采纳**：采纳 0 (0%) · 回退 0 (0%) · 忽略 2 (100%)
- **LSP**：attach=50 · 异常退出=0
- **高频未匹配 `<Space>` 组合**：`<Space>ng`×4、`<Space>no`×4、`<Space>a`×3、`<Space>n`×3、`<Space>n|`×3、`<Space>:`×2、`<Space><Space>`×2、`<Space>ag`×2、`<Space>ao`×2、`<Space>f`×2
- **模块错误分布**：`core`×19、`ui`×7、`ai`×4、`git`×3、`lsp`×3、`cursor`×2
- **高频功能使用**：`ai_chat`×31、`ai_list`×8

## 已处理 / 暂不处理归档

### [x] #16 [P1] `org` smart_newline_template 在任务标题与表头下生成错误模板
- **依据**：Note #27 followup: '1)在任务标题下新增行应该添加的是具体任务，而不是新的任务标题；2)在表格头下新增行应该自动在数据区添加新一行数据，而不是多了一行头部'
- **原因分析**：org_parser.lua 的 smart_newline_template() 对匹配 '^(#+)%s+[A-Z]+%s+' 的任务标题固定返回 h .. ' TODO '（又新建了一个任务标题而非具体子任务）；对表格行只按 '|' 数量返回空行，未判断下一行是否为分隔行（| --- |），导致在表头下按 o/<CR> 时把新行插在表头与分隔行之间，破坏表格结构。
- **建议方案**：1) 当光标行是任务标题（含 TODO/DOING/WAIT/DONE/CANCEL）时，smart_newline_template() 返回 '- [ ] ' 作为具体任务项；2) 在 org.lua 的 o/Insert <CR> 与 smart_newline_template() 中传入上下文 lines/lnum，若当前行是表头且下一行是分隔行（is_sep_row），自动将新数据行插入分隔行之后并把光标定位到首个数据单元格。
- **处理说明**：`org_parser.lua` `smart_newline_template()` 在任务标题下返回 `- [ ] ` 并导出 `is_table_sep_line()`；`org.lua` `o`/Insert `<CR>` 在表头行下自动跳过分隔行将新数据行插入数据区。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:35

### [x] #17 [P1] `org` 日期输入补全含非法候选且未改为实时合法性校验
- **依据**：Note #28 followup: '实现较为生硬，不要补全了，改为对输入串的合法性进行实时校验'; recent error '[Org] invalid date (use YYYY-MM-DD, today, tomorrow, +3d, +1w, or empty to clear)' (ts=1798087407)
- **原因分析**：org.lua 仍使用 date_input_with_tab() 通过 <Tab> 硬循环补全日期；且 org_parser.date_candidates() 返回了 '+1m'、'mon'..'sun' 等候选项，而 resolve_date_input() 根本不支持这些格式，直接触发 invalid date 错误。
- **建议方案**：移除 date_input_with_tab() 的 <Tab> 循环补全，改为带 TextChangedI/TextChanged 实时校验的输入浮窗：每次按键调用 resolve_date_input() 校验并在标题或 footer/virt_text 实时显示解析后的 YYYY-MM-DD 或具体错误原因（非法时高亮警告且阻止回车提交错误值）。
- **处理说明**：`org.lua` 以 `date_input_validated()` 实时校验浮窗替代 `<Tab>` 硬补全（`TextChangedI` 实时更新合法性 footer，非法拒绝回车提交）；`org_parser.date_candidates()` 移除不受支持的 `+1m`/`mon..sun`。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:34

### [x] #18 [P1] `cursor` 插入模式光标背景块叠加竖条且括号处闪烁失效
- **依据**：Note #56 followup: '插入模式下的光标风格比较怪异，有时是背景块叠加竖条，有时则仅有竖条；此外当光标位于某些特殊符号上（如小括号），光标闪烁效果会一直不出现'
- **原因分析**：cursor.lua 同时把 guicursor 设为 ver75-InkstoneCursorInsert，又在 update_glow() 中给 col < #line 的字符叠加整格高亮背景 extmark（InkstoneCursorGlowInsert, priority=200），行尾则叠加 '▌'，导致行内呈现背景块+竖条双层怪异外观、行尾仅有竖条；此外 can_osc12() 为真时去掉了 guicursor 原生 blink 尾缀，完全依赖 OSC 12 与 extmark，当光标落在括号上时 Neovim 内置 matchparen（MatchParen）与 glow extmark 冲突覆盖背...
- **建议方案**：统一插入模式光标表现（例如仅用单一干净的 block 或 ver/hor 配合 OSC 12/原生 blinkwait-blinkoff-blinkon，不再同时叠加整格 bg extmark 与 ver75 竖条）；若保留空闲呼吸效果，确保不与 MatchParen 抢占高亮且在终端不支持/未确认 OSC 12 生效时保留原生 blink 兜底。
- **处理说明**：`cursor.lua` 移除与 `MatchParen`/竖条冲突的 `update_glow()` extmark 叠加层，统一干净插入模式 `ver35` 光标并在 `guicursor` 中常驻慢呼吸原生 blink 尾缀。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:31

### [x] #19 [P1] `picker` <C-S-p> 终端不可区分且命令面板混入全部 Ex 命令
- **依据**：Note #32 followup: 'c-s-p无法生效；命令列表只需支持inkstone内置的即可，无需支持所有nvim指令'
- **原因分析**：picker.lua 绑定了 <C-S-p>/<C-S-P>，但在未启用 Kitty/CSI-u 键盘协议的终端（含多数 tmux/macOS 终端）中 Ctrl+Shift+P 与 <C-p> 发送相同字节序列，会直接命中文件搜索而非命令面板；同时 _build_command_palette_items() 在 Inkstone SSOT 之后又拼接了全部 nvim_get_commands({}) 与 vim.fn.getcompletion('', 'command') 的内置 Ex 命令，噪音过大。
- **建议方案**：1) _build_command_palette_items() 仅收录 Inkstone 自有命令与子命令（来自 statusline.get_command_hints() SSOT）；2) 保留 <leader>: 作为跨终端主入口，并在 README/Keymaps 明确说明非 CSI-u 终端下 <C-S-p> 会被终端折叠为 <C-p>（避免误导绑定），如仅需单键入口可引导使用 <leader>:。
- **处理说明**：`picker.lua` `_build_command_palette_items()` 收敛为仅收录 Inkstone 自有命令与子命令（来自 `statusline.get_command_hints()` SSOT）；`ui.lua` 速查表明确主入口 `<leader>:`（CSI-u 终端支持 `<C-S-p>`）。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:29

### [x] #8 [P0] `ui` 笔记编辑弹窗外反复点击鼠标触发严重错误
- **依据**：Note #77: 'feedback: 打开note编辑窗口后，在弹窗外反复点击鼠标会触发严重错误'；相关历史 insight 仍为 open
- **原因分析**：ui.lua 的 install_ui_input() 与 bounce_to_modal() 在 WinEnter 内通过 vim.schedule 强制 nvim_set_current_win(primary_win) 并立即执行 vim.cmd.startinsert({ bang = true })。反复点击弹窗外窗口（包括同栈下层 panel.win）会连续排队 bounce 回调，并与鼠标点击/拖拽状态、panel.win 的 BufLeave/CursorMoved 预览定时器及 Insert 模式切换竞态；且弹窗被外部关闭时 WinClosed 未触发 on_confirm(nil)，容易引发错误和状态错乱。
- **建议方案**：在 ui.lua 的 bounce_to_modal() 中增加去抖合并（仅保留一次 pending schedule）、校验当前未处于 mouse/cmdwin/textlock 状态且仅当窗口仍有效时安全切回；在 install_ui_input() 的 WinClosed 中补齐 finished/on_confirm(nil) 清理与 modal_id 幂等弹栈；为下层模态窗口点击提供安静吞掉/提示策略，避免高频切入/退出 Insert。
- **处理说明**：`ui.lua` 的 `bounce_to_modal()` 新增 `modal_bounce_pending` 合并去抖及 `cmdwin`/`c` 模式保护，并在 `install_ui_input()` 的 `WinClosed` 中幂等完成 `finished` 与 `on_confirm(nil)` 清理。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:27

### [x] #10 [P0] `org` <leader>nU 归档撤销在未匹配源记录时仍重复插入原文
- **依据**：Note #76: 'org: <leader>nU功能存在问题，同一次归档可以反复多次回退'
- **原因分析**：org.lua 的 unarchive_last() 虽然会从 archive_undo_stack pop 记录，但在 archive.md 中未找到匹配标题（rem_s/rem_e 为 nil）时，仍会继续执行后续分支把 rec.orig_lines 无条件插回源 buffer；再叠加 Note #75 中 Agenda 归档不刷新界面导致用户容易在同一位置重复触发归档压入多条相同记录，表现为同一次归档可反复回退并产生重复任务。
- **建议方案**：1) 在 unarchive_last() 中仅当确认从 archive.md 成功移除对应块（rem_s and rem_e）时才写回源文件，否则提示归档记录已不存在并中止；2) 修复 Note #75 防止重复归档入栈；3) archive_block_from_file 写入 archive.md 时确保去重或持久化标记，必要时在撤销后立即刷新目标与当前 buffer。
- **处理说明**：`org.lua` `unarchive_last()` 改为仅当在 `archive.md` 实际命中并移除归档记录后才写回源 buffer，否则提示跳过重复回退。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:21

### [x] #28 [P1] `telemetry` notify 钩子将 WARN 校验提示误记为 core 错误并污染计数
- **依据**：module_errors.core=19；recent_events 中 level=error、module=core 包含两条正常校验警告：'[Org] 当前行不是待办任务，请将光标移到 TODO/复选框行后再开始计时' (ts=1798089649) 与 '[Org] invalid date (use YYYY-MM-DD, today, tomorrow, +3d, +1w, or empty to clear)' (t...
- **原因分析**：telemetry.lua 的 install_notify_hook() 拦截所有 level >= vim.log.levels.WARN 的通知并一律调用 M.record_error()，硬编码写入 level='error'、kind='error' 并累加 module_errors 与 new_errors_since；同时 infer_module() 未识别 [Org]/[Org Sync]/org/cursor/ui/telemetry 等模块标识，导致大量 Org 用户输入提示被错误计入 core，虚高错误数并误触发自动诊断。
- **建议方案**：1) install_notify_hook() 按级别分流：仅 ERROR 调用 record_error() 计入 module_errors 与 new_errors_since，WARN 仅记为低权重 friction 或忽略明确的输入校验提示；2) 扩展 infer_module()，优先解析消息前缀（如 [Org]/[Org Sync] -> org/org_sync）并补齐 cursor、ui、telemetry、picker 等关键字映射。
- **处理说明**：`telemetry.lua` `install_notify_hook()` 将 `ERROR` 与 `WARN` 分流（仅 `ERROR` 计入 `module_errors` / `new_errors_since`，`WARN` 记为 `notify_warn` friction）；扩展 `infer_module()` 优先识别 `inkstone/plugins|core/*.lua` 帧路径、`[Org]`/`[Org Sync]`/`[Feedback]` 等前缀及更多模块关键字，并新增运行期 `:messages` + `v:errmsg` 增量轮询与去重。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:20

### [x] #29 [P1] `ui` 浮窗滚动条在 buffer 缩减时未钳制 w0，易触发 E315 ml_get 错误
- **依据**：recent_events: 'v:errmsg: E315: ml_get: Invalid lnum: 6'（level=error, count=2, ts=1798093708, module=core，发生在 14:02 批量修复之后）
- **原因分析**：ui.lua 的 visual_line_metrics() 在 wrap=true 时直接将 top_line - 2（来自 vim.fn.line('w0', win)）作为 end_row 传入 vim.api.nvim_win_text_height(win, { start_row = 0, end_row = top_line - 2 })，未按 vim.api.nvim_buf_line_count(buf) - 1 做边界钳制；当浮窗内容行数骤减但 w0 仍停留在旧行号时，底层仍可能产生 E315 ml_get 并写入 v:errmsg。同时 telemetry.lua 的 show_preview_for_cursor() 在 CursorMoved 内同步调用 vim.cmd('redraw')，放大了...
- **建议方案**：1) 在 ui.lua 的 visual_line_metrics() 中获取 line_count 并严格钳制 top_line 与 end_row = math.min(top_line - 2, line_count - 1)，空 buffer 或 end_row < 0 时直接跳过文本高度查询；2) 在 telemetry.lua 的 refresh_panel() 中于 nvim_buf_set_lines() 后确保光标合法且将 show_preview_for_cursor() 的同步 redraw 改为 vim.schedule 或仅在几何变化时触发。
- **处理说明**：`ui.lua` 的 `visual_line_metrics()` 校验 `buf` 有效性与 `line_count > 0`，钳制 `top_line` 及 `end_row = math.min(top_line - 2, line_count - 1)` 仅在 `end_row >= 0` 时调用 `nvim_win_text_height()`；`telemetry.lua` `show_preview_for_cursor()` 移除 `CursorMoved` 内同步 `vim.cmd('redraw')`。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 15:19

### [x] #6 [P1] `telemetry` Chat 调用遥测漏记且 v:errmsg 噪音污染 core 错误计数
- **依据**：stats.feature_usage.ai_chat=19 但 chats=0, cancels=0; module_errors.core=15 含 E486/E21/E444
- **处理说明**：`ai_chat.lua` 在 `M.send()`/`M.cancel()` 补齐 `telemetry.record_ai_call("chat"/"cancel", ...)`；`telemetry.lua` 在 `VimLeavePre` 通过 `_is_benign_vim_errmsg()` 过滤 `E20/E21/E31/E37/E42/E353/E384/E385/E444/E486` 等交互级提示。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:23

### [x] #7 [P2] `keymaps` Leader 超时守卫误拦截已映射组合键与合法前缀
- **依据**：stats.unmatched_leaders 含 `<Space>a`/`<Space>n`/`<Space>f`/`<Space>:`/`<Space>？`
- **处理说明**：`options.lua` 将 `timeoutlen` 放宽至 `650`；`keymaps.lua` 新增 `M._classify_leader_chord()`，对已映射组合键直接派发执行，对单键合法前缀仅轻提示且不污染未匹配遥测。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 12:23

### [x] #3 [P0] `ai` AI 实时分析 JSON 解析失败率高达 53% 且尾部耗时达 47 秒
- **依据**：stats.ai: analyses=15, parse_failures=8 (53.3%), latency_ms 峰值 47461ms
- **处理说明**：`ai.lua` 检查 `res.stopReason == "cancelled"` 正确归类为取消；`M._parse_findings()` 支持去尾逗号并优先取最后一个合法 JSON 数组；遥测补充脱敏失败元数据；自动后台分析收紧窗口至默认 600 行以降低尾延迟。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:20

### [x] #4 [P1] `ai_chat` AI Chat 消息视图升级为左右分栏气泡与差异化背景
- **依据**：note #65
- **处理说明**：`colors/inkstone.lua` 与 `ai_chat.lua` 协同升级聊天视图为右对齐提问气泡、左对齐回答气泡，具备独立背景/标题色、中文安全最大宽度换行及代码块语法/复制保护。
- **状态**：`done` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 12:20

### [x] #1 [P0] `ai_chat` AI 会话与分析取消竞态导致消息无响应及 ACP 错误
- **依据**：note #64; recent_events: "AI analyze error: Can't add this prompt to session ...: the running prompt is being cancelled"
- **处理说明**：`acp.lua` 按 session 维护 turn token、`cancelling_sessions` 与待发队列（`ai.lua` 分析使用 `replace_queued = true` 仅保留最新快照，`ai_chat.lua` 使用 FIFO 队列），消除 cancel/prompt 竞态与旧回调误清状态。
- **状态**：`done` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 12:15

### 已归档体验笔记

- [x] `#9` [2026-12-22 11:12] (`done`, 更新于 2026-12-22 11:52, `ft=markdown`): InkstoneNote：编辑框太小了，建议加宽2倍，增加高度至可容纳3行文字，并自动换行
- [x] `#11` [2026-12-22 11:16] (`done`, 更新于 2026-12-22 11:52, `ft=inkstone_help`): InkstoreFeedback: 增加E快捷键支持再次编辑修改指定条目
- [x] `#1` [2026-12-22 10:34] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org：不同todo状态字符的含义不够清晰，只在x状态下标识了已办结
- [x] `#2` [2026-12-22 10:36] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: 编辑过程中的快捷按键提示不足，应根据光标所在行支持的状态切换操作对快捷键进行提示说明
- [x] `#3` [2026-12-22 10:40] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: M-j/M-k 移动子树时应注意与邻居子树保持空行间隔，现行做法是挤在一起
- [x] `#4` [2026-12-22 10:53] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: <leader>nf的功能明显应属于fuzzy picker，按键更改为<leader>fn
- [x] `#5` [2026-12-22 11:02] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: u撤销归档操作没有随着撤回对archive.md的变动
- [x] `#6` [2026-12-22 11:05] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: agenda中当前生效的filter没有展示出来
- [x] `#7` [2026-12-22 11:06] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: 项目的todo似乎没有正常聚合到agenda中
- [x] `#8` [2026-12-22 11:09] (`done`, 更新于 2026-12-22 11:53, `ft=markdown`): org: 没有地方能查看已归档内容，建议在agenda中增加特殊模式可切换查看已归档条目
- [x] `#51` [2026-12-23 16:12] (`done`, 更新于 2026-12-23 22:18, `ft=inkstone_help`): dev ai会话打开时，neovim退出耗时较长，怀疑与ai配额用光的状态有关系
  - **处理说明**：`agent_term.lua` 的 `VimLeavePre` 改为调用 `M.stop({ force = true })`，直接向进程组/PID 发送 `SIGKILL` 并跳过 `jobwait(250)`，避免退出时等待阻塞的 `agy` 会话或配额超时。
- [x] `#45` [2026-12-23 15:33] (`done`, 更新于 2026-12-23 22:19, `ft=inkstone_help`): feedback面板中的R键似乎没有效果
  - **处理说明**：修复 `telemetry.lua` 面板 `R` 键逻辑：始终强制重新解析 `FEEDBACK.md`（若不存在则自动生成）、刷新内存/磁盘状态与面板内容，并通过 `nvim_echo` 即时提示最新统计（待确认/待处理/已归档数量）。
- [x] `#30` [2026-12-23 13:29] (`done`, 更新于 2026-12-23 22:20, `ft=inkstone_help`): feedback: ai完成修复、改进工作后，应将相应的条目自动置为待确认状态，并附加针对其完成的检查、修复、改进工作（可在浮窗中展示说明），经确认后进入archived状态
  - **处理说明**：`telemetry.lua` 新增四态（`open`/`review`/`done`/`wontfix`）与 `resolution`（`**处理说明**`）字段；`FEEDBACK.md` 支持 `## 待确认验收` 与 `[?]` 标记，面板光标停留或按 `K` 可在浮窗查看完整处理说明，按 `x`/`<CR>` 确认后移入归档 `[x]`。同步更新 `AGENTS.md` 规范。
- [x] `#26` [2026-12-23 12:29] (`done`, 更新于 2026-12-23 22:44, `ft=inkstone_help`): feedback面板标题栏提示了支持的快捷键，该显示是冗余的，面板头部已经给了相对更详细的使用说明
  - **处理说明**：精简 `Inkstone Feedback` 浮窗标题为 `Inkstone Feedback`（归档视图为 `Inkstone Feedback [Archived]`），移除标题栏内重复的快捷键列表。
- [x] `#24` [2026-12-23 12:17] (`done`, 更新于 2026-12-23 22:46, `ft=inkstone_help`): feedback面板的export功能有点多余，FEEDBACK.md已经成为source of truth了，编辑修改后直接同步合并写入文件即可
  - **处理说明**：移除反馈面板 `e` 快捷键及 `:InkstoneFeedback export` 子命令（仅保留内部 `M.export_markdown` 自动写盘 `FEEDBACK.md`），同步更新命令补全与 `statusline.lua` 子命令提示。
- [x] `#25` [2026-12-23 12:19] (`done`, 更新于 2026-12-23 22:46, `ft=inkstone_help`): feedback面板的y命令没什么用，FEEDBACK.md文件已经很容易查看了
  - **处理说明**：移除反馈面板内的 `y` 快捷键及 `yank_open_markdown` 实现，同步精简菜单与状态栏提示。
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
- [x] `#55` [2026-12-23 22:44] (`done`, 更新于 2026-12-23 23:56, `ft=inkstone_help`): feedback: 针对ai对问题的处理结果，可以提出进一步修改意见，而不是只能确认归档
  - **处理说明**：`telemetry.lua` 新增 `followup`（`**补充意见**`）字段与 `f` 快捷键（8 行宽框输入）：对 `[?]` 或任意条目提出意见后自动退回 `open` 待处理状态，保留原 `处理说明` 并在面板与浮窗中同步展示。
- [x] `#54` [2026-12-23 22:42] (`done`, 更新于 2026-12-23 23:57, `ft=inkstone_help`): 弹窗的多层叠加体验不好，没有采用不同的颜色，导致内容较多时难以做区分
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneFloatLayer2/3`、`InkstoneFloatBorder2/3`、`InkstoneFloatTitle2/3` 分层配色；`ui.lua` 提供 `float_depth()` 与 `float_winhighlight(layer)`，已在 `float_win`、`vim.ui.input`、`picker`、Feedback 详情浮窗、AI Chat 会话/文件浮窗及 Org Capture 中自动按层级区分背景与边框。
- [x] `#52` [2026-12-23 22:23] (`done`, 更新于 2026-12-24 00:08, `ft=inkstone_help`): 鉴于状态栏已经完整给出了当前光标所在面板支持的快捷按键，面板内头部无需再额外说明按键
  - **处理说明**：移除 Feedback 面板与 Org Agenda 顶部的 `Keys:` 快捷键说明行，以及 AI Chat 会话/文件管理浮窗底部的重复按键提示行，统一以底部状态栏为准。
- [x] `#31` [2026-12-23 13:31] (`done`, 更新于 2026-12-24 00:19, `ft=inkstone_help`): 修改Ai命令为全大写AI
  - **处理说明**：将用户命令 `:Ai` 统一重命名为 `:AI`（涉及 `ai.lua`、`statusline.lua`、`ui.lua`、`init.lua`、`README.md` 及测试），`:InkstoneReload` 会自动清理旧 `:Ai`。
- [x] `#60` [2026-12-24 00:20] (`done`, 更新于 2026-12-24 00:38, `ft=inkstone_help`): feedback: A触发分析时，没有动画提示分析正在进行中
  - **处理说明**：`telemetry.lua` 在 `M.analyze()` 期间启动 100ms spinner 定时器，面板顶部显示 `⠋ 正在运行 AI 自我诊断分析，请稍候...` 并在底部状态栏显示 `Feedback ⠋ 分析中`，结束/报错/关闭时自动清理定时器。
- [x] `#59` [2026-12-24 00:18] (`done`, 更新于 2026-12-24 00:39, `ft=inkstone_help`): feedback: f按键只适用于待确认的条目，而不是所有条目都可追加意见
  - **处理说明**：`telemetry.lua` 的 `f` 快捷键与 `M.add_followup()` 均改为仅允许 `status == "review"`（`[?]` 待确认）条目使用；在其它状态条目上按 `f` 会友好提示且不改变状态。
- [x] `#58` [2026-12-24 00:17] (`done`, 更新于 2026-12-24 00:41, `ft=inkstone_help`): feedback: 追加修改意见导致条目重新进入open状态后，在该条目上按E应该是编辑修改追加的意见，而不是原始记录
  - **处理说明**：`telemetry.lua` 新增 `M.edit_followup()`，在 `status == "open"` 且已有 `followup`（补充意见）的条目上按 `E` 会打开编辑补充意见的 8 行宽框而非覆盖原始记录。
  - **补充意见**：hello
- [x] `#57` [2026-12-24 00:03] (`done`, 更新于 2026-12-24 11:24, `ft=inkstone_help`): ai: chat会话输入栏上方仍然有重复的快捷按键提示，状态栏里已经有了；normal模式下应该允许往上移动光标浏览历史聊天记录，方便拷贝使用生成的代码片段或者关键描述信息
  - **处理说明**：`ai_chat.lua` 精简输入栏标题为 `> Ask` / `> Ask [INSERT]`（移除重复提示）；Normal 模式下在输入栏按 `k`/`<Up>` 可直接进入历史记录底部自由滚动与拷贝，在历史底部按 `j`/`<Down>` 返回输入栏。
- [x] `#68` [2026-12-24 11:41] (`done`, 更新于 2026-12-24 12:25, `ft=inkstone_help`): feedback: 弹出浮窗显示完整内容时，应注意光标当前所在位置，尽量不让浮窗覆盖光标所在行
  - **处理说明**：`ui.lua` 新增共享定位辅助 `M.place_preview_avoiding_cursor()`，Feedback 面板与 Org Agenda 详情浮窗均按光标屏幕行自动选择上方或下方弹出，严禁覆盖光标行。
- [x] `#65` [2026-12-24 11:19] (`done`, 更新于 2026-12-24 12:28, `ft=inkstone_help`): ai: 改进chat会话界面，可参考社交聊天软件，提问消息在右侧，回答消息在左侧，两侧的消息各自有最大宽度限制，避免长消息充满整个对话框；提问和回复内容可分别用不同背景色加强区分
  - **处理说明**：`colors/inkstone.lua` 新增 `InkstoneChatUserBg/Header` 与 `InkstoneChatAssistantBg/Header`；`ai_chat.lua` 重构 `render_transcript()` 实现右对齐提问气泡、左对齐回答气泡、中文安全最大宽度换行与代码块保护。
- [x] `#64` [2026-12-24 11:18] (`done`, 更新于 2026-12-24 12:29, `ft=inkstone_help`): ai: chat会话中频繁发送消息会导致会话错误，表现为ai不响应之前发送的所有消息
  - **处理说明**：`acp.lua` 新增 turn token、`cancelling_sessions` 与 per-session `pending_prompts` 队列；`ai_chat.lua` 改为 FIFO 排队发送并增加 `turn_seq` 与 `in_flight_turns` 保护，连发消息均依次获得回复。
- [x] `#63` [2026-12-24 11:16] (`done`, 更新于 2026-12-24 12:30, `ft=inkstone_help`): feedback: 正在编辑的note会由于鼠标点击消失掉，应该与没有实现modal模式相关
  - **处理说明**：`ui.lua` 移除 `vim.ui.input` 的破坏性 `BufLeave -> finish(nil)` 并接入 `modal_stack` 焦点锁，鼠标点出浮窗外不会丢失编辑中的笔记，仅 `<CR>` 提交或 `<Esc>`/`<C-c>` 取消。
- [x] `#35` [2026-12-23 14:27] (`done`, 更新于 2026-12-24 13:33, `ft=markdown`): ai: 改善ai多会话，支持为各会话命名，支持搜索会话
  - **处理说明**：`ai_chat.lua` 支持 `custom_title` 持久化（防首轮提问覆盖），会话管理面板新增 `r` 重命名、`/` 关键词搜索与 `X` 清除筛选（`statusline.lua` 同步更新提示）。
- [x] `#37` [2026-12-23 14:35] (`done`, 更新于 2026-12-24 13:35, `ft=markdown`): ai: context tray支持通过A一键全选
  - **处理说明**：`ai_context.lua` 新增 `M.tray_select_all()` 并在 Context Tray 绑定 `A` 一键全选/清空（`statusline.lua` 同步补充提示），顺手应用 Layer 2 浮窗配色。
- [x] `#38` [2026-12-23 14:39] (`done`, 更新于 2026-12-24 13:37, `ft=inkstone_help`): ai: 改进F显示的注入文件列表，在上方给出文件数、token数汇总
  - **处理说明**：`ai_chat.lua` `render_files_viewer` 顶部汇总展示当前会话已注入文件总数与合计估算 Token 数。
- [x] `#40` [2026-12-23 15:05] (`done`, 更新于 2026-12-24 13:47, `ft=inkstone_help`): org agenda和feedback面板中，当光标所在条目过长时，通过浮窗显示完整内容
  - **处理说明**：Feedback 面板与 Org Agenda 均已支持长行停留自动浮窗预览及 `K` 随时开关完整详情浮窗（Layer 2 配色，关闭主面板时自动清理）。
- [x] `#41` [2026-12-23 15:09] (`done`, 更新于 2026-12-24 13:51, `ft=inkstone_help`): org: 待办任务的当前状态在命令缓冲区中展示时不要使用特殊背景色，只需使用醒目的字体风格即可，如颜色、加粗
  - **处理说明**：`colors/inkstone.lua` 将 `InkstoneOrgHintTodo/Doing/Wait/Done/Cancel` 改为 `bg = "NONE"` 并保留醒目前景色与加粗样式。
- [x] `#62` [2026-12-24 11:15] (`done`, 更新于 2026-12-24 13:53, `ft=inkstone_help`): 所有弹窗均没有正常表现为modal模式，鼠标操作会导致焦点回到底层界面，继而影响后续操作体验
  - **处理说明**：`ui.lua` 新增统一 `modal_stack`（`push_modal`/`pop_modal`/`WinEnter` 焦点回弹），已覆盖 `float_win`、`vim.ui.input`、`picker`、`ai.list`、`ai_chat` 主窗与会话/文件浮窗、`ai_context` Tray 及 `org.capture`。
- [x] `#50` [2026-12-23 15:57] (`done`, 更新于 2026-12-24 13:54, `ft=inkstone_help`): org: 在agenda中支持通过I指定开始某个任务的消耗计时，O退出当前计时并提示是否标记为完成；通过I指定开始任务时，任务的状态自动切换为doing状态，如果1分钟内clock out则回退到之前状态
  - **处理说明**：`org.lua` 新增 `M.clock_in_entry()` 与 Agenda `I`/`O` 快捷键；`I` 自动切为 `DOING` 并记录 `prev_state`，`O` 结束计时时若不足 60 秒则自动回退原状态，否则写入 `@clock(...)` 并弹窗询问是否标为 `DONE`。
- [x] `#53` [2026-12-23 22:40] (`done`, 更新于 2026-12-24 13:54, `ft=inkstone_help`): org: ctrl-i会折叠当前子树，而不是正常跳转
  - **处理说明**：终端中 `<Tab>` 与 `<C-i>` 同为 `0x09`，`org.lua` 已将 Normal 模式 `<Tab>` 改为仅在表格行内切换单元格，其它行一律执行 `<C-i>zz` 前进跳转；折叠当前节改为 `<M-z>`（或原生 `za`）。
- [x] `#48` [2026-12-23 15:51] (`done`, 更新于 2026-12-24 13:56, `ft=inkstone_help`): fuzzy: ctrl-p搜索文件不支持绝对路径搜索，此外默认搜索库理应包含当前编辑文件所在目录
  - **处理说明**：`picker.lua` `M._parse_path_query` 补充支持 `./` 与 `../` 相对路径动态浏览（按 `cwd` 解析），保留原有 `~/`、`/`、`C:/` 绝对路径浏览与当前文件目录合并功能。
- [x] `#49` [2026-12-23 15:54] (`done`, 更新于 2026-12-24 13:56, `ft=inkstone_help`): org: agenda中通过t将某个任务切换为done状态后无法undo
  - **处理说明**：`org.lua` 新增 `agenda_state.undo_stack`（上限 30 步），在 Agenda 活跃视图按 `u` 可撤回最近一次 `t`/`p`/`d` 修改并即时同步源文件与装饰。
- [x] `#47` [2026-12-23 15:45] (`done`, 更新于 2026-12-24 13:57, `ft=inkstone_help`): org: capture弹窗只需插入编辑即可，无需进入normal状态
  - **处理说明**：`org.lua` `capture()` 在 Insert 模式绑定 `<Esc>` 直接取消关闭弹窗（与 `<C-c>` 一致），保持纯插入编辑体验。
- [x] `#43` [2026-12-23 15:30] (`done`, 更新于 2026-12-24 13:59, `ft=inkstone_help`): org: 调整agenda中类别顺序，将active放置到第二，位于overdue之后
  - **处理说明**：`org.lua` `build_agenda_content()` 调整分类顺序为 `Overdue → Active → Today → Upcoming → Backlog`。
- [x] `#42` [2026-12-23 15:16] (`done`, 更新于 2026-12-24 14:00, `ft=inkstone_help`): org: todo任务过了sched时间并处于doing状态时，在agenda中的active子类下未出现该任务
  - **处理说明**：`org.lua` `collect_agenda_items()` 调整分组判定：`DOING` 且仅 `@sched` 过期（无 `@due` 过期）的任务归入 `Active` 而非 `Overdue`。
- [x] `#80` [2026-12-24 14:27] (`done`, 更新于 2026-12-24 14:27, `ft=inkstone_help`): feedback: 经AI分析后，部分bug/improve/notes中有重复，在分析解决时应注意不要因此产生冗余的修复确认条目
  - **处理说明**：已合并至 #27

