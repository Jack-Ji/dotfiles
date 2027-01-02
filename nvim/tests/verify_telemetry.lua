local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local tel = require("inkstone.plugins.telemetry")
local acp = require("inkstone.plugins.acp")

local helpers = dofile(tests_dir .. "/test_helpers.lua")
local tmp_dir = helpers.tempdir()
local fb_path = tmp_dir .. "/FEEDBACK.md"

vim.g.inkstone_acp_cmd = helpers.mock_acp_cmd(tests_dir)
vim.g.inkstone_telemetry_headless = true
vim.g.inkstone_telemetry_enabled = true
vim.g.inkstone_telemetry_auto_analyze = true
vim.g.inkstone_telemetry_idle_ms = 80
vim.g.inkstone_telemetry_cooldown_sec = 0
vim.g.inkstone_telemetry_error_threshold = 2
vim.g.inkstone_telemetry_friction_threshold = 8
vim.g.inkstone_telemetry_note_threshold = 2
vim.g.inkstone_feedback_path = fb_path

tel.clear(true)

-- 1. Consolidated :InkstoneFeedback & :InkstoneNote registered
check(vim.fn.exists(":InkstoneFeedback") == 2 and vim.fn.exists(":InkstoneNote") == 2,
  "consolidated :InkstoneFeedback and :InkstoneNote commands registered")

-- 2. Signal capture, vim.notify hook (no recursion), diagnostic detail, and context snapshot
local home = vim.env.HOME or vim.fn.expand("~")
vim.notify("AI simulated error at " .. home .. "/secret/app.lua", vim.log.levels.ERROR)
vim.wait(10, function() return false end)
local st = tel._state()
check(st.meta.new_errors_since == 1, "vim.notify ERROR captured without recursion (got " .. st.meta.new_errors_since .. ")")

local evs = tel._events()
check(evs[#evs].msg:find(home .. "/secret/app.lua", 1, true) and evs[#evs].meta.source == "vim.notify"
  and evs[#evs].meta.traceback:find("verify_telemetry.lua", 1, true), "notify preserves full path and calling stack (#123)")

tel.record_unmatched_leader("<Space>zk")
tel.record_ai_feedback("applied", { category = "bug", title = "A" }, "lua")
tel.record_ai_feedback("reverted", { category = "refactor", title = "B" }, "c")
tel.record_ai_feedback("dismissed", { category = "perf", title = "C" }, "go")
tel.add_note("光标跳转有点卡")
st = tel._state()
check(st.stats.unmatched_leaders["<Space>zk"] == 1, "unmatched leader chord recorded")
check(st.stats.ai.applied == 1 and st.stats.ai.reverted == 1 and st.stats.ai.dismissed == 1,
  "AI apply/revert/dismiss feedback stats recorded")
check(#st.notes == 1 and st.notes[1].text == "光标跳转有点卡" and type(st.notes[1].recent_events) == "table",
  "InkstoneNote captured note with context snapshot")

-- Verify storage dir exists with mode 0755
local sdir = tel._store_dir()
check(vim.fn.isdirectory(sdir) == 1 and helpers.check_dir_mode_0755(sdir),
  "inkstone_telemetry dir mode is 0755 (got " .. vim.fn.getfperm(sdir) .. ")")

-- 3. Trigger threshold-driven idle background auto-analysis -> auto-generates FEEDBACK.md!
vim.notify("Completion simulated failure #2", vim.log.levels.ERROR)
check(tel.should_auto_analyze(), "should_auto_analyze() returned true after crossing error threshold")

local auto_ok = vim.wait(5000, function()
  local cur = tel._state()
  return #cur.insights == 2 and cur.meta.new_errors_since == 0 and vim.fn.filereadable(fb_path) == 1
end, 40)
check(auto_ok, string.format(
  "idle background auto-analysis ran, populated 2 insights, reset counters & wrote FEEDBACK.md (mode=%q acp=%s err=%s stderr=%s insights=%d new_err=%d last_auto=%d fb=%d)",
  vim.fn.mode(1), acp.status().state, tostring(acp.status().last_error),
  table.concat(acp.status().stderr_tail or {}, " | "),
  #tel._state().insights, tel._state().meta.new_errors_since, tel._state().meta.last_auto_attempt_at,
  vim.fn.filereadable(fb_path)
))

local md_text = vim.fn.filereadable(fb_path) == 1 and table.concat(vim.fn.readfile(fb_path), "\n") or ""
check(md_text:find("## 待处理 Bug", 1, true) ~= nil
  and md_text:find("模拟补全弹窗异常", 1, true) ~= nil
  and md_text:find("## 体验改进建议", 1, true) ~= nil
  and md_text:find("优化误触快捷键提示", 1, true) ~= nil
  and md_text:find("## 随手体验笔记", 1, true) ~= nil
  and md_text:find("光标跳转有点卡", 1, true) ~= nil
  and md_text:find("## 关键使用指标摘要", 1, true) ~= nil
  and md_text:find("leader=1", 1, true) ~= nil
  and md_text:find("revert=1", 1, true) ~= nil
  and md_text:find("note=1", 1, true) ~= nil,
  "FEEDBACK.md contains Bug, Improvement, Note, Metrics, and verified evidence flags")

-- 4. Open :InkstoneFeedback panel, verify semantic colors, cycle status to done ('x'), verify FEEDBACK.md archive & dedup!
for _, hg in ipairs({
  "InkstoneFeedbackHeader",
  "InkstoneFeedbackMenuKey",
  "InkstoneFeedbackMenuDesc",
  "InkstoneFeedbackBugTitle",
  "InkstoneFeedbackImpTitle",
  "InkstoneFeedbackNoteTitle",
  "InkstoneFeedbackArchiveTitle",
  "InkstoneFeedbackMetricsTitle",
  "InkstoneFeedbackModule",
  "InkstoneFeedbackDetail",
  "InkstoneFeedbackMuted",
}) do
  local info = vim.api.nvim_get_hl(0, { name = hg, link = false })
  check(type(info) == "table" and (info.fg ~= nil or info.ctermfg ~= nil),
    "highlight group defined: " .. hg)
end

local function round_colors(buf)
  local rows = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, tel._panel_ns, 0, -1, { details = true })) do
    local name = mark[4].line_hl_group
    if name then rows[mark[2] + 1] = name end
  end
  return rows
end

local function collect_panel_hls(buf)
  local seen = {}
  local marks = vim.api.nvim_buf_get_extmarks(buf, tel._panel_ns, 0, -1, { details = true })
  for _, m in ipairs(marks) do
    local hg = m[4] and m[4].hl_group
    if hg then seen[hg] = true end
  end
  return seen
end

tel.open_panel()
local pbuf = tel._panel_buf()
local pwin = tel._panel_win()
check(pbuf ~= nil and pwin ~= nil and vim.api.nvim_win_is_valid(pwin), "InkstoneFeedback panel opened")

local hls_open = collect_panel_hls(pbuf)
for _, req_hg in ipairs({
  "InkstoneFeedbackHeader",
  "InkstoneFeedbackMenuDesc",
  "InkstoneFeedbackBugTitle",
  "InkstoneFeedbackImpTitle",
  "InkstoneFeedbackNoteTitle",
  "InkstoneFeedbackMetricsTitle",
  "InkstoneFeedbackModule",
  "InkstoneFeedbackDetail",
  "DiagnosticOk",
}) do
  check(hls_open[req_hg] == true, "panel applied highlight: " .. req_hg)
end

local panel_text = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
check(panel_text:find("Progress: Open 3 (bug 1 · imp 1 · note 1) | Review 0 | Done 0 (0% resolved)", 1, true) ~= nil
  and panel_text:find("Wontfix", 1, true) == nil,
  "panel displays Progress repair-progress summary line without Wontfix (#164)")
check(panel_text:find("Keys:", 1, true) == nil, "panel omits redundant header Keys: line (#52)")
check(panel_text:find("+ Open Notes (1)", 1, true) ~= nil and panel_text:find("[ ] #1 ", 1, true) ~= nil,
  "panel displays open note with [ ] checkbox")
-- Clean title (#26) & removed g/e/y bindings (#21/#24/#25)
local ptitle = vim.api.nvim_win_get_config(pwin).title
if type(ptitle) == "table" then ptitle = ptitle[1][1] end
check(vim.trim(tostring(ptitle or "")) == "Inkstone Feedback",
  "panel title is concise without hotkeys (got '" .. tostring(ptitle) .. "')")
check(vim.fn.maparg("g", "n", false, true).callback == nil
  and vim.fn.maparg("e", "n", false, true).callback == nil
  and vim.fn.maparg("y", "n", false, true).callback == nil,
  "panel does not bind g, e, or y")

local bug_row = nil
for i, line in ipairs(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)) do
  if line:find("模拟补全弹窗异常", 1, true) then
    bug_row = i
    break
  end
end
check(bug_row ~= nil, "found bug insight row in panel")
if bug_row then
  vim.api.nvim_win_set_cursor(pwin, { bug_row, 0 })
  vim.api.nvim_feedkeys("x2", "tx", false)
end

-- Archived items are hidden in default view (#23); press 'a' to toggle archived view!
local active_after_bug = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
check(tel._show_archived() == false
  and active_after_bug:find("模拟补全弹窗异常", 1, true) == nil
  and active_after_bug:find("Archived: 1 items hidden", 1, true) ~= nil,
  "default panel hides archived bug and shows toggle hint")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
check(tel._show_archived() == true, "pressing <Tab> switches panel to archived view (#98)")
local hls_done = collect_panel_hls(pbuf)
check(hls_done["InkstoneFeedbackArchiveTitle"] == true, "archived view applied InkstoneFeedbackArchiveTitle")
-- Toggle back to active view with <Tab>
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
check(tel._show_archived() == false, "pressing <Tab> switches panel back to active view")

local done_bug = nil
for _, it in ipairs(tel._state().insights) do
  if it.kind == "bug" then done_bug = it end
end
check(done_bug ~= nil and done_bug.status == "done", "pressing 'x' in panel marked bug insight as done")

local md_after_done = vim.fn.filereadable(fb_path) == 1 and table.concat(vim.fn.readfile(fb_path), "\n") or ""
check(md_after_done:find("## 已处理归档", 1, true) ~= nil
  and md_after_done:find("### [x]", 1, true) ~= nil,
  "FEEDBACK.md updated automatically to archive done bug")

-- 4b. Pending review workflow (#30): [?] + resolution + float preview (#40) -> 'x' confirms to done
check(tel.mark_review("note", 1, "已优化跳转防抖并验证通过"), "mark_review moved note #1 to review with resolution")
local md_review = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_review:find("## 待确认验收", 1, true) ~= nil
  and md_review:find("- [?] `#1`", 1, true) ~= nil
  and md_review:find("处理说明**：已优化跳转防抖并验证通过", 1, true) ~= nil
  and md_review:find("待确认 1", 1, true) ~= nil,
  "FEEDBACK.md wrote Pending Review section with [?] and resolution")

local function find_panel_row(needle)
  for i, line in ipairs(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)) do
    if line:find(needle, 1, true) then
      return i, line
    end
  end
  return nil, nil
end

local rv_row, rv_line = find_panel_row("光标跳转有点卡")
check(rv_row ~= nil and rv_line and rv_line:find("[?] #1 ", 1, true) ~= nil,
  "panel renders pending review note with [?] badge")
vim.api.nvim_win_set_cursor(pwin, { rv_row, 0 })
vim.api.nvim_feedkeys("K", "tx", false)
local prev_win = tel._preview_win()
local prev_txt = prev_win and table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(prev_win), 0, -1, false), "\n") or ""
check(prev_win ~= nil and prev_txt:find("已优化跳转防抖并验证通过", 1, true) ~= nil,
  "detail preview float shows full resolution text")


-- Follow-up comment (#55, #58, #59): restricted to [?] review items, edits followup on E
check(tel.add_followup("note", 1, "还希望保留上次光标位置"), "add_followup reopened note #1 with comment")
check(tel.add_followup("note", 1, "非待确认不可再追加") == false, "add_followup rejected non-review item (#59)")
local md_fu = table.concat(vim.fn.readfile(fb_path), "\n")
check(tel._state().notes[1].status == "open"
  and md_fu:find("**追问** [ ] #F1", 1, true) ~= nil
  and md_fu:find("还希望保留上次光标位置", 1, true) ~= nil,
  "add_followup wrote independent **追问** entry to FEEDBACK.md and reopened status to open (#91)")
check(tel.edit_followup("note", 1, "已修改的补充意见"), "edit_followup updated active followup text (#58/#91)")
check(table.concat(vim.fn.readfile(fb_path), "\n"):find("已修改的补充意见", 1, true) ~= nil,
  "edit_followup persisted updated followup to FEEDBACK.md (#58/#91)")
-- Re-mark review before testing confirm -> done
check(tel.mark_review("note", 1, "已优化跳转防抖并验证通过"), "re-marked note #1 review")
rv_row = find_panel_row("光标跳转有点卡")
vim.api.nvim_win_set_cursor(pwin, { rv_row, 0 })

-- Confirm [?] -> done with 'x' (default Cancel via <CR>, '2' confirms)
vim.api.nvim_feedkeys("x", "tx", false)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
check(tel._state().notes[1].status == "review", "pressing 'x' + <CR> cancels archiving by default")
vim.api.nvim_feedkeys("x2", "tx", false)
check(tel._state().notes[1].status == "done", "pressing 'x' + '2' on review note confirmed it to done")
local md_note_done = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_note_done:find("### 已归档体验笔记", 1, true) ~= nil
  and md_note_done:find("- [x] `#1`", 1, true) ~= nil
  and md_note_done:find("已修复 2", 1, true) ~= nil
  and md_note_done:find("已优化跳转防抖并验证通过", 1, true) ~= nil,
  "FEEDBACK.md archived confirmed note with [x], progress count, and kept resolution")

-- Re-run analyze while note #1 is done: done note MUST be omitted from diagnostic prompt (note=0)!
local re_done = false
tel.analyze({ force = true, manual = true, on_done = function() re_done = true end })
vim.wait(4000, function() return re_done end, 40)
local bug_after, imp_after = nil, nil
for _, it in ipairs(tel._state().insights) do
  if it.kind == "bug" then bug_after = it else imp_after = it end
end
check(bug_after and bug_after.status == "done" and (bug_after.seen_count or 1) == 1,
  "re-analyze did NOT reopen done insight")
check(imp_after and imp_after.status == "open" and (imp_after.seen_count or 1) == 2,
  "re-analyze incremented seen_count on existing open insight (got " .. tostring(imp_after and imp_after.seen_count) .. ")")
check(imp_after and imp_after.evidence:find("note=0", 1, true) ~= nil,
  "re-analyze skipped done note in diagnostic prompt (evidence=" .. tostring(imp_after and imp_after.evidence) .. ")")

-- Switch to archived view: pressing 'x' directly reopens done -> review/open (#164/#78)
check(tel.set_note_status(1, "wontfix") == false, "set_note_status rejects removed wontfix status (#164)")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
local nrow_done = find_panel_row("光标跳转有点卡")
vim.api.nvim_win_set_cursor(pwin, { nrow_done, 0 })
vim.api.nvim_feedkeys("x2", "tx", false)
check(tel._state().notes[1].status == "review", "pressing 'x' on archived note with resolution restored it directly to review (#164/#78)")

-- Switch back to active view and mark note done again before persistence test
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
local nrow_re, line_reopen = find_panel_row("光标跳转有点卡")
check(nrow_re ~= nil and line_reopen and line_reopen:find("[?] #1 ", 1, true) ~= nil,
  "reopened review note appears in active view with [?] (#78)")
vim.api.nvim_win_set_cursor(pwin, { nrow_re, 0 })
vim.api.nvim_feedkeys("x2", "tx", false)
check(tel._state().notes[1].status == "done", "re-marked note done before persistence test")

-- 5. Edit (#11), wider 8-line wrapped note input (#22), R sync (#45), delete ('D'), close ('q')
local edited_note = tel.edit_note(1, "已修改的体验笔记")
check(edited_note and tel._state().notes[1].text == "已修改的体验笔记", "feedback #11: edit_note updated note text")
local md_after_edit = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_after_edit:find("已修改的体验笔记", 1, true) ~= nil, "feedback #11: FEEDBACK.md updated after edit_note")
local edited_ins = tel.edit_insight(2, "优化快捷键提示文案")
check(edited_ins and table.concat(vim.fn.readfile(fb_path), "\n"):find("优化快捷键提示文案", 1, true) ~= nil,
  "feedback #11: edit_insight updated insight and FEEDBACK.md")

-- Check wider 8-line wrapped vim.ui.input (#22)
vim.o.columns = 120
vim.ui.input({ prompt = "Note", width = 84, height = 8, wrap = true }, function() end)
local iw = vim.api.nvim_get_current_win()
local ib = vim.api.nvim_win_get_buf(iw)
local icfg = vim.api.nvim_win_get_config(iw)
check(icfg.height == 8 and icfg.width >= 80 and vim.wo[iw].wrap == true and vim.wo[iw].linebreak == false,
  string.format("feedback #22: wrapped vim.ui.input opened 8-line wide float without linebreak (w=%s h=%s)", tostring(icfg.width), tostring(icfg.height)))
check(vim.fn.maparg("<C-n>", "i", false, true).rhs == "<C-o>gj"
  and vim.fn.maparg("<C-p>", "i", false, true).rhs == "<C-o>gk",
  "feedback #22: wrapped vim.ui.input maps <C-n>/<C-p> to visual line movement")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
vim.wait(40, function() return false end)

-- Verify cold reload preserves note status BEFORE deleting note
tel.flush()
tel._reset_for_test()
tel.load({ reload = true })
check(#tel._state().notes == 1 and tel._state().notes[1].status == "done",
  "cold reload restored note status 'done' from disk")

-- Reopen panel after reload, verify R sync (#45) and delete note with 'D' in archived view
tel.open_panel()
pbuf = tel._panel_buf()
pwin = tel._panel_win()
local ext_lines = vim.fn.readfile(fb_path)
for i, l in ipairs(ext_lines) do
  if l:find("## 随手体验笔记", 1, true) then
    table.insert(ext_lines, i + 2, "- R键外部同步测试")
    break
  end
end
vim.fn.writefile(ext_lines, fb_path)
vim.api.nvim_feedkeys("R", "tx", false)
local after_r = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
check(after_r:find("R键外部同步测试", 1, true) ~= nil, "feedback #45: pressing R synced external FEEDBACK.md edit")
-- Delete the synced temp note and archived note #1 (ui.confirm default Cancel, '2' confirms, #13/#38)
local r_row = find_panel_row("R键外部同步测试")
if r_row then
  vim.api.nvim_win_set_cursor(pwin, { r_row, 0 })
  vim.api.nvim_feedkeys("D2", "tx", false)
end
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
local note_row = find_panel_row("已修改的体验笔记")
if note_row then
  vim.api.nvim_win_set_cursor(pwin, { note_row, 0 })
  vim.api.nvim_feedkeys("D", "tx", false)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  check(#tel._state().notes == 1, "D + <CR> cancels deletion by default (#13/#38)")
  vim.api.nvim_feedkeys("D2", "tx", false)
end
check(#tel._state().notes == 0, "second 'D' on same note row confirmed deletion (#13/#72)")
vim.api.nvim_feedkeys("q", "tx", false)
check(tel._panel_win() == nil and tel._preview_win() == nil, "pressing 'q' closed feedback panel and preview float")

-- 6. Persistence across cold reload
tel.flush()
tel._reset_for_test()
check(#tel._state().insights == 0, "reset_for_test cleared in-memory insights")
tel.load({ reload = true })
check(#tel._state().insights == 2 and tel._state().stats.unmatched_leaders["<Space>zk"] == 1,
  "cold reload restored insights and telemetry stats from disk")

-- 7. SSOT checks: FEEDBACK.md is authoritative (instant write, bare note import, external [x] sync, archived bug kind)
tel.add_note("即时落盘测试")
local md_instant = vim.fn.filereadable(fb_path) == 1 and table.concat(vim.fn.readfile(fb_path), "\n") or ""
check(md_instant:find("即时落盘测试", 1, true) ~= nil, "SSOT: add_note immediately writes to FEEDBACK.md")

-- Append a bare hand-written note and manually tick an existing open improvement's checkbox in FEEDBACK.md
local md_lines = vim.fn.readfile(fb_path)
local ticked_imp = false
local inserted_bare = false
for i, l in ipairs(md_lines) do
  if not ticked_imp and l:find("^### %[ %] #2 ") then
    md_lines[i] = l:gsub("^### %[ %]", "### [x]")
    ticked_imp = true
  end
  if not inserted_bare and l:find("^## 随手体验笔记") then
    table.insert(md_lines, i + 2, "- [ ] 手写的新想法")
    inserted_bare = true
  end
end
vim.fn.writefile(md_lines, fb_path)
check(ticked_imp and inserted_bare, "SSOT: prepared external edits directly in FEEDBACK.md")

-- Wipe in-memory state and sync solely from FEEDBACK.md
tel._reset_for_test()
check(tel.sync_from_markdown({ force = true }), "SSOT: sync_from_markdown loaded edited FEEDBACK.md")
local synced_bug, synced_imp, saw_bare = nil, nil, false
for _, it in ipairs(tel._state().insights) do
  if it.id == 1 then synced_bug = it end
  if it.id == 2 then synced_imp = it end
end
for _, n in ipairs(tel._state().notes) do
  if n.text == "手写的新想法" and n.id and n.status == "open" then saw_bare = true end
end
check(synced_bug ~= nil and synced_bug.kind == "bug" and synced_bug.status == "done",
  "SSOT: archived bug preserved kind='bug' and status='done' across Markdown round-trip")
check(synced_imp ~= nil and synced_imp.status == "done",
  "SSOT: externally ticked [x] insight updated status to 'done'")
check(saw_bare, "SSOT: hand-written bare note imported with auto-assigned #id")
local md_norm = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_norm:find("`#%d+`.-手写的新想法") ~= nil, "SSOT: bare note normalized back into FEEDBACK.md with #id")

-- 7b. Regression checks: benign v:errmsg filter (#6), spinner cursor stability (#69),
-- long note vertical preview (#67/#68), and follow-up pinned reference preview (#5/#66).
check(tel._is_benign_vim_errmsg("E486: Pattern not found: foo") == true, "benign v:errmsg filters E486")
check(tel._is_benign_vim_errmsg("E21: Cannot make changes, 'modifiable' is off") == true, "benign v:errmsg filters E21")
check(tel._is_benign_vim_errmsg("E444: Cannot close last window") == true, "benign v:errmsg filters E444")
check(tel._is_benign_vim_errmsg("E5108: Error executing lua boom.lua:10") == false, "real Lua error E5108 is NOT filtered")

local long_note_text = string.rep("非常长的体验笔记内容用于测试纵向移动自动浮窗预览。", 6)
tel.add_note(long_note_text)
local nid_long = tel._state().notes[#tel._state().notes].id
tel.mark_review("note", nid_long, "已修复长笔记自动预览与位置避让")
tel.open_panel()
local pw2 = tel._panel_win()
local pb2 = tel._panel_buf()
local function find_row_in(buf, needle)
  local ls = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, l in ipairs(ls) do
    if l:find(needle, 1, true) then return i end
  end
  return nil
end
local target_r = find_row_in(pb2, "非常长的体验笔记内容")
check(pw2 ~= nil and target_r ~= nil, "opened feedback panel with long review note")
if pw2 and target_r then
  -- #95: Moving cursor onto long note does NOT auto-open preview; K opens it explicitly
  vim.api.nvim_win_set_cursor(pw2, { 1, 0 })
  vim.api.nvim_win_set_cursor(pw2, { target_r, 0 })
  vim.cmd("doautocmd CursorMoved")
  vim.wait(120, function() return false end)
  check(tel._preview_win() == nil, "moving cursor onto long note does NOT auto-open preview (#95)")

  vim.api.nvim_feedkeys("K", "tx", false)
  local pv = tel._preview_win()
  check(pv ~= nil and vim.api.nvim_win_is_valid(pv), "pressing K opens detail preview float (#95)")
  if pv and vim.api.nvim_win_is_valid(pv) then
    local pv_pos = vim.api.nvim_win_get_position(pv)
    local pv_h = vim.api.nvim_win_get_height(pv)
    local pw_pos = vim.api.nvim_win_get_position(pw2)
    local sp = vim.fn.screenpos(pw2, target_r, 1)
    local cur_sr = (sp and sp.row and sp.row > 0) and (sp.row - 1) or (pw_pos[1] + 1 + (target_r - vim.fn.line("w0", pw2)))
    check(cur_sr < pv_pos[1] or cur_sr > (pv_pos[1] + pv_h + 1),
      "K detail preview float does not cover cursor screen row (#68/#92)")
    check(vim.w[pv].inkstone_scroll_hint == "<M-h/j/k/l>",
      "K detail preview float uses <M-h/j/k/l> scroll hint (#93/#94/#151)")
    local k_txt = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(pv), 0, -1, false), "\n")
    check(k_txt:find("按 x / <CR> 确认归档", 1, true) == nil,
      "K detail preview float omits inapplicable archive/followup footer (#95 #F1)")
    local mj_map = vim.fn.maparg("<M-j>", "n", false, true)
    local mk_map = vim.fn.maparg("<M-k>", "n", false, true)
    check(mj_map ~= nil and mj_map.buffer == 1 and mk_map ~= nil and mk_map.buffer == 1,
      "Feedback panel binds <M-j>/<M-k> for scrolling detail float (#93)")
  end

  -- #95 #F1/#F2: <Esc> and q close detail float first without closing Feedback panel
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
  check(tel._preview_win() == nil and tel._panel_win() ~= nil and vim.api.nvim_win_is_valid(tel._panel_win()),
    "<Esc> closes Feedback detail float without exiting panel (#95 #F1)")
  vim.api.nvim_feedkeys("K", "tx", false)
  check(tel._preview_win() ~= nil, "re-opened K preview before testing q (#95 #F2)")
  vim.api.nvim_feedkeys("q", "tx", false)
  check(tel._preview_win() == nil and tel._panel_win() ~= nil and vim.api.nvim_win_is_valid(tel._panel_win()),
    "q closes Feedback detail float without exiting panel (#95 #F2)")

  -- Re-open K and verify moving to a different row closes manual K preview (#95)
  vim.api.nvim_feedkeys("K", "tx", false)
  check(tel._preview_win() ~= nil, "re-opened K preview before row move (#95)")
  vim.api.nvim_win_set_cursor(pw2, { 1, 0 })
  vim.cmd("doautocmd CursorMoved")
  check(tel._preview_win() == nil, "moving cursor to another row closes K preview (#95)")
  vim.api.nvim_win_set_cursor(pw2, { target_r, 0 })

  -- Test follow-up input pins original issue + resolution preview (#5/#66) without <C-f>/<C-b> hint (#94)
  vim.api.nvim_feedkeys("f", "tx", false)
  vim.wait(100, function() return tel._preview_pinned() end, 10)
  local pv_pinned = tel._preview_win()
  local pv_txt = ""
  local pv_title = ""
  if pv_pinned and vim.api.nvim_win_is_valid(pv_pinned) then
    pv_txt = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(pv_pinned), 0, -1, false), "\n")
    local cfg = vim.api.nvim_win_get_config(pv_pinned)
    if type(cfg.title) == "string" then
      pv_title = cfg.title
    elseif type(cfg.title) == "table" then
      local parts = {}
      for _, ch in ipairs(cfg.title) do parts[#parts + 1] = type(ch) == "table" and (ch[1] or "") or tostring(ch) end
      pv_title = table.concat(parts, "")
    end
  end
  check(tel._preview_pinned() and pv_pinned ~= nil and pv_txt:find("已修复长笔记自动预览与位置避让", 1, true) ~= nil,
    "pressing f pins reference preview showing original issue and resolution (#5/#66)")
  check(pv_pinned ~= nil and vim.w[pv_pinned].inkstone_scroll_hint == "<M-h/j/k/l>" and pv_title:find("<C-f>/<C-b>", 1, true) == nil,
    "follow-up reference float omits spurious <C-f>/<C-b> hint (#94, title=" .. vim.inspect(pv_title) .. ")")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
  vim.wait(100, function() return not tel._preview_pinned() end, 10)
  check(not tel._preview_pinned() and tel._preview_win() == nil, "cancelling follow-up input unpins and closes preview (#95)")

  -- Test spinner updates purely via extmark without bumping changedtick or moving cursor (#15/#69)
  vim.api.nvim_win_set_cursor(pw2, { target_r, 0 })
  tel._set_analyzing_for_test(true)
  local spin_before = tel._spinner_line_idx()
  if spin_before == nil then
    vim.api.nvim_feedkeys("R", "tx", false)
    vim.api.nvim_win_set_cursor(pw2, { target_r, 0 })
    spin_before = tel._spinner_line_idx()
  end
  local tick_before = vim.b[pb2].changedtick
  tel._update_spinner_line()
  local tick_after = vim.b[pb2].changedtick
  local cur_after = vim.api.nvim_win_get_cursor(pw2)[1]
  local hints_during = vim.b[pb2].inkstone_status_hints
  local spin_ns_id = vim.api.nvim_get_namespaces().InkstoneTelemetrySpinner
  local spin_marks = spin_ns_id and vim.api.nvim_buf_get_extmarks(pb2, spin_ns_id, 0, -1, { details = true }) or {}
  local spin_hl = spin_marks[1] and spin_marks[1][4] and spin_marks[1][4].virt_text and spin_marks[1][4].virt_text[1] and spin_marks[1][4].virt_text[1][2]
  tel._set_analyzing_for_test(false)
  check(spin_before ~= nil and cur_after == target_r and tick_after == tick_before,
    "extmark-only spinner tick preserved cursor row and changedtick during AI analysis (#15/#69)")
  check(hints_during and hints_during.label == "Feedback 分析中" and spin_hl == "InkstoneFeedbackDetail",
    string.format("Feedback analysis uses static context label and calm InkstoneFeedbackDetail extmark (label=%s hl=%s) (#141)",
      tostring(hints_during and hints_during.label), tostring(spin_hl)))

  -- Test E is blocked on [?] review items (#13/#71)
  vim.api.nvim_feedkeys("R", "tx", false)
  local rv_r = find_row_in(pb2, "非常长的体验笔记内容")
  if rv_r then
    vim.api.nvim_win_set_cursor(pw2, { rv_r, 0 })
    local prev_win = vim.api.nvim_get_current_win()
    vim.api.nvim_feedkeys("E", "tx", false)
    check(vim.api.nvim_get_current_win() == prev_win, "pressing E on [?] review item is blocked (#13/#71)")
    -- Archive review item, switch to archive view, press u -> must return to 'review' [?] (#78)
    vim.api.nvim_feedkeys("x2", "tx", false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
    local ar_r = find_row_in(pb2, "非常长的体验笔记内容")
    if ar_r then
      vim.api.nvim_win_set_cursor(pw2, { ar_r, 0 })
      vim.api.nvim_feedkeys("u2", "tx", false)
      local restored_item = nil
      for _, n in ipairs(tel._state().notes) do
        if n.id == nid_long then restored_item = n end
      end
      check(restored_item ~= nil and restored_item.status == "review",
        "restoring archived [?] item via 'u' returns it to 'review' (#78)")
    end
  end
  vim.api.nvim_feedkeys("q", "tx", false)
end

-- 8. Runtime :messages error harvesting, module inference, dedup, and WARN/ERROR split (#28)
local saved_auto = vim.g.inkstone_telemetry_auto_analyze
vim.g.inkstone_telemetry_auto_analyze = false
tel._reset_for_test()
local sample_msgs = table.concat({
  "Normal echo message",
  "E486: Pattern not found: nonexistent",
  "E21: Cannot make changes, 'modifiable' is off",
  "Error executing vim.schedule lua callback: /home/u/dev/nvim/lua/inkstone/plugins/ui.lua:449: E315: ml_get: Invalid lnum: 6",
  "stack traceback:",
  "\t[C]: in function 'nvim_win_text_height'",
  "\t/home/u/dev/nvim/lua/inkstone/plugins/ui.lua:449: in function 'visual_line_metrics'",
  "",
  "Error detected while processing BufEnter Autocommands for \"*\":",
  "E5108: Error executing lua /home/u/dev/nvim/lua/inkstone/plugins/org.lua:120: attempt to index nil value",
  "stack traceback:",
  "\t/home/u/dev/nvim/lua/inkstone/plugins/org.lua:120: in function 'refresh_agenda'",
}, "\n")
local extracted = tel._extract_message_errors(sample_msgs)
check(#extracted == 2, "extracted 2 serious errors and skipped benign E486/E21 (got " .. #extracted .. ")")
check(extracted[1] and extracted[1].module == "ui" and extracted[1].code == "E315"
  and extracted[1].msg:find("inkstone/plugins/ui.lua:449", 1, true) ~= nil,
  "first message error inferred module=ui, code=E315, and kept stack frame")
check(extracted[2] and extracted[2].module == "org"
  and extracted[2].msg:find("inkstone/plugins/org.lua:120", 1, true) ~= nil,
  "second message error grouped autocmd header and inferred module=org")

local sample_013_msgs = table.concat({
  "Error in command line:",
  "Lua: /home/u/dev/nvim/lua/inkstone/plugins/picker.lua:99: attempt to index nil",
  "stack traceback:",
  "\t/home/u/dev/nvim/lua/inkstone/plugins/picker.lua:99: in function 'open'",
  "",
  "Error in command line:",
  "E486: Pattern not found: nope",
}, "\n")
local ext_013 = tel._extract_message_errors(sample_013_msgs)
check(#ext_013 == 1 and ext_013[1].module == "picker"
  and ext_013[1].msg:find("inkstone/plugins/picker.lua:99", 1, true) ~= nil,
  "extracted Neovim 0.13 concise 'Error in'/'Lua:' error and skipped benign E486")

-- Verify benign tag-stack navigation errors (E73/E426/E433/E555/E556) are filtered (#45)
local benign_tag_msgs = {
  "E73: Tag stack empty",
  "E426: tag not found: foo",
  "E433: No tags file",
  "E555: At bottom of tag stack",
  "E556: At top of tag stack",
}
for _, bm in ipairs(benign_tag_msgs) do
  check(tel._is_benign_vim_errmsg(bm) == true, "benign tag-stack error filtered: " .. bm .. " (#45)")
end
local tag_batch = table.concat({
  "E73: Tag stack empty",
  "Error detected while processing function <SNR>1_foo:",
  "E555: At bottom of tag stack",
  "E426: tag not found: bar",
}, "\n")
local tag_extracted = tel._extract_message_errors(tag_batch)
check(#tag_extracted == 0, "tag-stack errors excluded from _extract_message_errors (got " .. #tag_extracted .. ") (#45)")

-- Verify WARN notify goes to friction, not module_errors, and ERROR goes to module_errors (#28)
local st_before = tel._state()
local err_before = st_before.meta.new_errors_since
local fric_before = st_before.meta.new_frictions_since
vim.notify("[Org] 当前行不是待办任务，请将光标移到 TODO/复选框行后再开始计时", vim.log.levels.WARN)
vim.wait(10, function() return false end)
local st_warn = tel._state()
check(st_warn.meta.new_errors_since == err_before
  and st_warn.meta.new_frictions_since == fric_before + 1
  and (st_warn.stats.module_errors.core or 0) == 0
  and (st_warn.stats.module_errors.org or 0) == 0,
  "vim.notify WARN recorded as friction instead of module_errors (#28)")
vim.notify("[Org Sync] unexpected failure", vim.log.levels.ERROR)
vim.wait(10, function() return false end)
local st_err = tel._state()
check(st_err.meta.new_errors_since == err_before + 1
  and st_err.stats.module_errors.org_sync == 1,
  "vim.notify ERROR inferred module=org_sync and incremented module_errors (#28)")

-- Verify incremental poll_runtime_errors() watermark & dedup via live :messages
tel._reset_for_test()
pcall(vim.cmd, "messages clear")
vim.v.errmsg = ""
local function emit_msg_err(txt)
  vim.api.nvim_echo({ { txt, "ErrorMsg" } }, true, {})
end
emit_msg_err("E117: Unknown function: inkstone_probe_missing_a")
local r1 = tel.poll_runtime_errors()
local r2 = tel.poll_runtime_errors()
emit_msg_err("E117: Unknown function: inkstone_probe_missing_a")
local r3 = tel.poll_runtime_errors()
emit_msg_err("E117: Unknown function: inkstone_probe_missing_b")
local r4 = tel.poll_runtime_errors()
check(r1 == 1 and r2 == 0 and r3 == 0 and r4 == 1,
  string.format("poll_runtime_errors incremental watermark & dedup works (r1=%d r2=%d r3=%d r4=%d)", r1, r2, r3, r4))

-- Verify Recent Runtime Errors appears in feedback panel Metrics Summary
tel.open_panel()
local pb_rt = tel._panel_buf()
local rt_text = pb_rt and table.concat(vim.api.nvim_buf_get_lines(pb_rt, 0, -1, false), "\n") or ""
check(rt_text:find("Recent Runtime Errors:", 1, true) ~= nil
  and rt_text:find("inkstone_probe_missing_b", 1, true) ~= nil,
  "feedback panel Metrics Summary displays Recent Runtime Errors")
vim.api.nvim_feedkeys("q", "tx", false)
vim.g.inkstone_telemetry_auto_analyze = saved_auto

-- Verify related_note_ids linking & deduplication in prompt, merge, mark_review, and markdown round-trip (#27/#80)
tel._reset_for_test()
local saved_auto2 = vim.g.inkstone_telemetry_auto_analyze
vim.g.inkstone_telemetry_auto_analyze = false
vim.fn.writefile({ "# Inkstone 体验反馈与改进清单", "" }, fb_path)
local linked_note_obj = tel.add_note("测试重复关联问题")
local linked_nid = linked_note_obj and linked_note_obj.id
local prompt_txt = tel._build_diagnostic_prompt()
check(prompt_txt:find("review or done", 1, true) ~= nil
  and prompt_txt:find("related_note_ids", 1, true) ~= nil,
  "diagnostic prompt instructs skipping review/done and using related_note_ids (#27/#164)")
local parsed_rel, ok_rel = tel._parse_insights(vim.json.encode({
  {
    kind = "improvement",
    priority = "P1",
    module = "telemetry",
    title = "关联去重测试项",
    evidence = "Note #" .. tostring(linked_nid),
    detail = "root cause",
    suggestion = "link note",
    related_note_ids = { linked_nid },
  },
}))
check(ok_rel and #parsed_rel == 1 and parsed_rel[1].related_note_ids[1] == linked_nid,
  "M._parse_insights extracts related_note_ids (#27)")
tel._merge_insights(parsed_rel)
local ins_id = nil
for _, it in ipairs(tel._state().insights) do
  if it.title == "关联去重测试项" then ins_id = it.id end
end
tel.mark_review("insight", ins_id, "已关联修复")
local linked_note = nil
for _, n in ipairs(tel._state().notes) do
  if n.id == linked_nid then linked_note = n end
end
check(linked_note and linked_note.status == "open" and (linked_note.resolution or "") == "",
  "marking an insight for review leaves its note open")
tel.mark_review("note", linked_nid, "笔记单独验收")
local rt_md = table.concat(vim.fn.readfile(fb_path), "\n")
local rev_section = rt_md:match("## 待确认验收\n(.-)\n## 待处理 Bug") or ""
check(rev_section:find("- **关联笔记**：#" .. linked_nid, 1, true)
  and rev_section:find("- [?] `#" .. linked_nid .. "`", 1, true)
  and rt_md:find("待确认 2", 1, true) and tel.pending_review_count() == 2,
  "linked items remain independently reviewable in Markdown and statusline")
tel.open_panel()
local linked_panel = table.concat(vim.api.nvim_buf_get_lines(tel._panel_buf(), 0, -1, false), "\n")
check(linked_panel:find("测试重复关联问题", 1, true) and linked_panel:find("关联去重测试项", 1, true),
  "feedback panel exposes both linked review entries")
vim.api.nvim_feedkeys("q", "tx", false)
tel.set_note_status(linked_nid, "done")
tel.sync_from_markdown({ force = true })
local synced_ins = nil
for _, it in ipairs(tel._state().insights) do
  if it.id == ins_id or it.title == "关联去重测试项" then synced_ins = it end
end
check(synced_ins and synced_ins.status == "review" and synced_ins.related_note_ids and synced_ins.related_note_ids[1] == linked_nid,
  "sync_from_markdown round-trips related_note_ids (#27)")

-- #193: Bidirectional Note -> Insight reconciliation, evidence fallback, safeguards, handled_notes & merge skip
do
  tel._reset_for_test()
  local saved_auto_193 = vim.g.inkstone_telemetry_auto_analyze
  vim.g.inkstone_telemetry_auto_analyze = false

  -- 1) Review and confirmation only affect the selected item.
  local n_fix = tel.add_note("重复关联待修复问题")
  tel._merge_insights({
    {
      kind = "bug", priority = "P1", module = "org",
      title = "重复待处理 Bug", evidence = "Note #" .. tostring(n_fix.id),
      detail = "dup", suggestion = "dup", related_note_ids = { n_fix.id },
    },
  })
  tel.mark_review("note", n_fix.id, "已修复笔记")
  local md_193 = table.concat(vim.fn.readfile(fb_path), "\n")
  local rev_193 = md_193:match("## 待确认验收\n(.-)\n## 待处理 Bug") or ""
  local bug_193 = md_193:match("## 待处理 Bug\n(.-)\n## 体验改进建议") or ""
  local dup_ins = nil
  for _, it in ipairs(tel._state().insights) do
    if it.title == "重复待处理 Bug" then dup_ins = it end
  end
  check(dup_ins ~= nil and dup_ins.status == "open"
    and (dup_ins.resolution or "") == ""
    and rev_193:find("`#" .. tostring(n_fix.id) .. "`", 1, true) ~= nil
    and bug_193:find("重复待处理 Bug", 1, true) ~= nil,
    "reviewing a note keeps its linked bug open")

  -- 2) build_diagnostic_prompt includes handled_notes; merge_insights skips already-handled note refs without open_note_ids_at_start
  local p_193 = tel._build_diagnostic_prompt()
  check(p_193:find("handled_notes", 1, true) ~= nil and p_193:find("重复关联待修复问题", 1, true) ~= nil,
    "diagnostic prompt includes handled_notes with review note (#193)")
  tel._merge_insights({
    {
      kind = "improvement", priority = "P2", module = "ui",
      title = "不应再新增的已处理建议", evidence = "笔记 #" .. tostring(n_fix.id),
      detail = "dup2", suggestion = "dup2",
    },
  })
  local skipped_193 = true
  for _, it in ipairs(tel._state().insights) do
    if it.title == "不应再新增的已处理建议" then skipped_193 = false end
  end
  check(skipped_193, "merge_insights skips candidate referencing already-review note via evidence fallback (#193)")

  -- 3) sync_from_markdown reconciles disk FEEDBACK.md (explicit link + evidence fallback) & preserves safeguards
  local disk_md_193 = {
    "# Inkstone 体验反馈与改进清单",
    "",
    "## 待确认验收",
    "",
    "### [?] #141 [P2] `ui` 已在待确认的改进项",
    "- **依据**：关联已归档笔记 #191",
    "  - **处理说明**：保持待确认",
    "- **关联笔记**：#191",
    "- **状态**：`review` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 13:50:00",
    "",
    "- [?] `#192` [2027-01-01 12:44:56] (`ft=org`, `model=test`, `lsp=none`): Ctrl-A 行首问题",
    "  - **处理说明**：已修复",
    "",
    "## 待处理 Bug",
    "",
    "### [ ] #140 [P1] `org` 重复 Ctrl-A Bug",
    "- **依据**：笔记 #192 反馈",
    "- **关联笔记**：#192",
    "- **状态**：`open` · 类型 `bug` · 出现 1 次 · 更新于 2027-01-01 12:50:29",
    "",
    "### [ ] #142 [P1] `org` 仅通过依据引用 #192",
    "- **依据**：笔记 #192 同样提及",
    "- **状态**：`open` · 类型 `bug` · 出现 1 次 · 更新于 2027-01-01 12:50:29",
    "",
    "### [ ] #143 [P2] `org` 同时关联未处理笔记",
    "- **依据**：涵盖两项",
    "- **关联笔记**：#192, #195",
    "- **状态**：`open` · 类型 `improvement` · 出现 1 次 · 更新于 2027-01-01 12:50:29",
    "",
    "### [ ] #144 [P1] `org` 有独立开放追问",
    "- **依据**：关联已归档笔记",
    "- **关联笔记**：#191",
    "- **追问记录**：",
    "  - [ ] #F1 [2027-01-01 13:00:00] 仍有独立问题待处理",
    "- **状态**：`open` · 类型 `bug` · 出现 1 次 · 更新于 2027-01-01 13:00:00",
    "",
    "## 随手体验笔记",
    "",
    "- [ ] `#195` [2027-01-01 13:05:00] (`ft=org`, `model=test`, `lsp=none`): 仍待处理的兄弟笔记",
    "",
    "## 已处理归档",
    "",
    "- [x] `#191` [2027-01-01 12:00:00] (`done`, 更新于 2027-01-01 12:30:00, `ft=none`): 已归档视觉复盘",
  }
  vim.fn.writefile(disk_md_193, fb_path)
  tel.sync_from_markdown({ force = true })
  local by_id = {}
  for _, it in ipairs(tel._state().insights) do by_id[it.id] = it end
  check(vim.deep_equal(vim.fn.readfile(fb_path), disk_md_193), "link inference does not rewrite the source file")
  tel.export_markdown()
  local norm_md = table.concat(vim.fn.readfile(fb_path), "\n")
  local norm_bugs = norm_md:match("## 待处理 Bug\n(.-)\n## 体验改进建议") or ""
  check(by_id[140] and by_id[140].status == "open" and norm_bugs:find("#140", 1, true) ~= nil,
    "sync preserves open bug with explicit link to a review note")
  check(by_id[142] and by_id[142].status == "open" and norm_bugs:find("#142", 1, true) ~= nil,
    "sync preserves open bug with evidence-only link to a review note")
  check(by_id[141] and by_id[141].status == "review",
    "sync_from_markdown keeps review insight #141 in review even when linked note #191 is done (#193)")
  check(by_id[143] and by_id[143].status == "open",
    "sync_from_markdown keeps open insight #143 when sibling note #195 is still open (#193)")
  check(by_id[144] and by_id[144].status == "open",
    "sync_from_markdown keeps open insight #144 when it has its own active followup (#193)")

  -- A diagnostic may describe an existing improvement's follow-up as a new bug.
  local parent = by_id[144]
  local prompt = tel._build_diagnostic_prompt()
  local payload = vim.json.decode(prompt:match("Telemetry Summary %(JSON%) %-%-%-\n(.*)$"))
  local found = false
  for _, item in ipairs(payload.existing_insights) do
    if item.id == parent.id and item.followups[1].id == 1 then found = true end
  end
  check(found and prompt:find("related_followup_id", 1, true), "diagnosis exposes parent and follow-up IDs")
  local function diagnose(fields)
    local candidate = vim.tbl_extend("force", {
      kind = "improvement", module = "org", title = "不同标题", evidence = "构建错误 128",
      detail = "new diagnosis", suggestion = "new suggestion",
    }, fields)
    local items = tel._parse_insights(vim.json.encode({ candidate }))
    return tel._merge_insights(items)
  end
  local ref = { related_insight_id = parent.id, related_followup_id = 1 }
  local original = vim.deepcopy(parent)
  local added, updated = diagnose(ref)
  check(added == 0 and updated == 1 and parent.title == original.title and parent.kind == original.kind
    and parent.detail == original.detail and parent.evidence:find(original.evidence, 1, true)
    and parent.evidence:find("#F1", 1, true) and parent.evidence:find("构建错误 128", 1, true)
    and vim.deep_equal(parent.followups, original.followups), "linked evidence preserves parent and follow-up")
  local count = parent.seen_count
  check(diagnose(ref) == 0 and parent.seen_count == count, "replaying linked evidence is idempotent")
  local quoted = { evidence = "新的错误，追问 #F1「仍有独立问题待处理」。" }
  check(diagnose(quoted) == 0 and parent.evidence:find("新的错误", 1, true), "unique quoted follow-up matches without explicit IDs")
  tel.export_markdown()
  tel.sync_from_markdown({ force = true })
  for _, item in ipairs(tel._state().insights) do if item.id == 144 then parent = item end end
  check(parent.evidence:find("构建错误 128", 1, true) and parent.followups[1].status == "open",
    "linked evidence survives feedback round trip")
  check(diagnose({ related_insight_id = 143, evidence = "补充父项依据" }) == 0, "parent-only reference updates the existing insight")
  check(diagnose({ related_insight_id = 144, related_followup_id = 99, title = "失效追问" }) == 1
    and diagnose({ related_insight_id = 144, module = "ai", title = "跨模块" }) == 1,
    "invalid or cross-module references cannot swallow an independent issue")
  local sibling = tel._state().insights[#tel._state().insights - 1]
  sibling.followups = vim.deepcopy(parent.followups)
  check(diagnose(quoted) == 1, "ambiguous follow-up references stay separate")
  parent.status, parent.followups[1].status = "review", "review"
  local reviewed = vim.deepcopy(parent)
  check(diagnose(vim.tbl_extend("force", ref, { evidence = "迟到的证据", title = "迟到的分析" })) == 0
    and vim.deep_equal(parent, reviewed), "late analysis cannot reopen a reviewed follow-up")

  tel.set_note_status(192, "done")
  tel.sync_from_markdown({ force = true })
  local still_open = {}
  for _, it in ipairs(tel._state().insights) do
    if it.status == "open" then still_open[it.id] = true end
  end
  check(still_open[140] and still_open[142], "confirming a note cannot archive linked bugs on reload")
  vim.g.inkstone_telemetry_auto_analyze = saved_auto_193
  tel._reset_for_test()
end

-- Verify #40 benign man.lua filter, #39 same-minute archive ordering, #42 multi-round history + ref float survival, #88 <C-n>
check(tel._is_benign_vim_errmsg("man.lua: no manual entry for odin") == true,
  "man.lua missing entry treated as benign (#40)")

local saved_auto3 = vim.g.inkstone_telemetry_auto_analyze
vim.g.inkstone_telemetry_auto_analyze = false
local na = tel.add_note("同分钟归档A")
local nb = tel.add_note("同分钟归档B")
tel.set_note_status(na.id, "done")
vim.wait(1100, function() return false end)
tel.set_note_status(nb.id, "done")
tel.export_markdown()
tel.sync_from_markdown({ force = true })
local arch_md = table.concat(vim.fn.readfile(fb_path), "\n")
local pos_b = arch_md:find("同分钟归档B", 1, true)
local pos_a = arch_md:find("同分钟归档A", 1, true)
check(pos_b ~= nil and pos_a ~= nil and pos_b < pos_a,
  "newest archived note appears FIRST in FEEDBACK.md after round-trip (#39/#86)")

-- Multi-round independent follow-ups across mark_review -> add_followup -> mark_review -> add_followup (#42/#66/#87/#91)
local nh = tel.add_note("多轮历史测试笔记")
tel.mark_review("note", nh.id, "第一轮修复")
tel.add_followup("note", nh.id, "意见一：补充列表")
tel.mark_review("note", nh.id, "修复一：已加列表")
tel.add_followup("note", nh.id, "意见二：支持多选")
tel.edit_followup("note", nh.id, "意见二：支持空格多选")
tel.export_markdown()
local nh_md = table.concat(vim.fn.readfile(fb_path), "\n")
check(nh_md:find("意见一：补充列表 ; 意见二", 1, true) == nil,
  "followups are NOT concatenated with ' ; ' in FEEDBACK.md (#91)")
tel.sync_from_markdown({ force = true })
local nh_rt = nil
for _, n in ipairs(tel._state().notes) do
  if n.id == nh.id then nh_rt = n end
end
check(nh_rt ~= nil
  and type(nh_rt.followups) == "table" and #nh_rt.followups == 2
  and nh_rt.followups[1].text == "意见一：补充列表"
  and nh_rt.followups[1].resolution == "修复一：已加列表"
  and nh_rt.followups[1].status == "done"
  and nh_rt.followups[2].text == "意见二：支持空格多选"
  and nh_rt.followups[2].status == "open"
  and nh_rt.followups[2].resolution == ""
  and nh_rt.followup == "意见二：支持空格多选",
  "independent followups preserve per-entry status, resolution, and edit isolation across round-trip (#91)")
check(nh_rt ~= nil and type(nh_rt.history) == "table" and #nh_rt.history >= 4,
  "multi-round history timeline preserved across FEEDBACK.md round-trip (#42/#87, len=" .. tostring(nh_rt and nh_rt.history and #nh_rt.history) .. ")")

-- Legacy ' ; ' followup migration on markdown parse (#91)
local legacy_md = {
  "# Inkstone 体验反馈与改进清单",
  "",
  "## 待处理 Bug",
  "",
  "### [ ] #77 [P2] `org` 旧格式追问迁移测试",
  "- **补充意见**：老意见A ; 老意见B",
  "- **状态**：`open` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 17:00:00",
  "",
}
local legacy_path = tmp_dir .. "/legacy_fb.md"
vim.fn.writefile(legacy_md, legacy_path)
local orig_fb = vim.g.inkstone_feedback_path
vim.g.inkstone_feedback_path = legacy_path
tel.sync_from_markdown({ force = true, normalize = false })
local leg_it = tel._state().insights[1]
check(leg_it ~= nil and type(leg_it.followups) == "table" and #leg_it.followups == 2
  and leg_it.followups[1].text == "老意见A" and leg_it.followups[1].status == "done"
  and leg_it.followups[2].text == "老意见B" and leg_it.followups[2].status == "open",
  "legacy ' ; ' followup string migrated to independent followup entries (#91)")
vim.g.inkstone_feedback_path = orig_fb
tel.sync_from_markdown({ force = true, normalize = false })
tel.export_markdown()
tel.sync_from_markdown({ force = true })

-- Feedback panel uses <C-n> (not n) for new note & reference float survives sweep_orphaned_scrollbars (#42/#88)
tel.mark_review("note", nh.id, "修复二：已支持空格多选")
tel.open_panel()
local pb_n = tel._panel_buf()
local pw_n = tel._panel_win()
local map_n = vim.fn.maparg("n", "n", false, true)
local map_cn = vim.fn.maparg("<C-n>", "n", false, true)
check((map_n == nil or map_n.buffer == 0 or map_n.rhs == nil or map_n.callback == nil) and map_cn ~= nil and map_cn.buffer == 1,
  "feedback panel maps <C-n> for new note and frees 'n' for search (#88)")
local nh_row = find_row_in(pb_n, "多轮历史测试笔记")
if nh_row then
  vim.api.nvim_win_set_cursor(pw_n, { nh_row, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = pb_n })
  local selected = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(pb_n, tel._panel_active_ns, 0, -1, { details = true })) do
    selected[mark[2] + 1] = mark[4].line_hl_group
  end
  check(not next(round_colors(pb_n)) and selected[nh_row] == "InkstonePanelActiveItem"
    and selected[find_row_in(pb_n, "意见一：补充列表")] == selected[nh_row]
    and selected[find_row_in(pb_n, "修复二：已支持空格多选")] == selected[nh_row],
    "#188 F2: only the active item shades the main panel, including every followup and reply")
  vim.api.nvim_feedkeys("f", "tx", false)
  local ref_w = tel._preview_win()
  pcall(require("inkstone.plugins.ui")._sweep_orphaned_scrollbars)
  local ref_alive = ref_w ~= nil and vim.api.nvim_win_is_valid(ref_w)
  check(ref_alive, "followup reference float survives sweep_orphaned_scrollbars (#42/#66)")
  if ref_alive then
    local buf = vim.api.nvim_win_get_buf(ref_w)
    local rows = round_colors(buf)
    local a, b = rows[find_row_in(buf, "意见一：补充列表")], rows[find_row_in(buf, "意见二：支持空格多选")]
    local function bg(name)
      local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
      return hl.bg or hl.ctermbg
    end
    check(a and b and a == rows[find_row_in(buf, "修复一：已加列表")]
      and b == rows[find_row_in(buf, "修复二：已支持空格多选")] and bg(a) and bg(b) and bg(a) ~= bg(b),
      "#188: each question and reply share a background and adjacent rounds alternate")
    local ref_lc = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(ref_w))
    local ref_bot = 0
    vim.api.nvim_win_call(ref_w, function() ref_bot = vim.fn.line("w$") end)
    check(ref_bot == ref_lc, string.format("follow-up reference float auto-scrolls to bottom (w$=%d lc=%d) (#95 #F3)", ref_bot, ref_lc))
  end
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
  vim.wait(40, function() return false end)
end
vim.api.nvim_feedkeys("q", "tx", false)
vim.g.inkstone_telemetry_auto_analyze = saved_auto3
vim.g.inkstone_telemetry_auto_analyze = saved_auto2

-- Unmatched <Space> metrics line avoids EAW=A '×' and separates entries cleanly
tel.record_unmatched_leader("<Space>zk")
tel.record_unmatched_leader("<Space>ng")
tel.open_panel()
local pb_u = tel._panel_buf()
local um_line = nil
for _, l in ipairs(vim.api.nvim_buf_get_lines(pb_u, 0, -1, false)) do
  if l:find("^  Unmatched <Space>: ") then
    um_line = l
    break
  end
end
check(um_line ~= nil
  and um_line:find("<Space>zk (x", 1, true) ~= nil
  and um_line:find("<Space>ng (x", 1, true) ~= nil
  and um_line:find(", ", 1, true) ~= nil
  and um_line:find("×", 1, true) == nil,
  "feedback panel Unmatched <Space> line uses ASCII (xN) without '×' overlap (got " .. tostring(um_line) .. ")")
vim.api.nvim_feedkeys("q", "tx", false)

-- Statusline blinking reminder for pending review ([?]) items until all confirmed
do
  local statusline = require("inkstone.plugins.statusline")
  local r_hl = vim.api.nvim_get_hl(0, { name = "InkstoneFeedbackReviewNotify", link = false })
  local rd_hl = vim.api.nvim_get_hl(0, { name = "InkstoneFeedbackReviewNotifyDim", link = false })
  check(type(r_hl) == "table" and next(r_hl) ~= nil, "highlight group defined: InkstoneFeedbackReviewNotify")
  check(type(rd_hl) == "table" and next(rd_hl) ~= nil, "highlight group defined: InkstoneFeedbackReviewNotifyDim")

  local saved_auto_az = vim.g.inkstone_telemetry_auto_analyze
  vim.g.inkstone_telemetry_auto_analyze = false
  local saved_blink_ms = vim.g.inkstone_notify_blink_ms
  vim.g.inkstone_notify_blink_ms = 60
  tel._reset_for_test()
  vim.fn.writefile({ "# Inkstone 体验反馈与改进清单", "" }, tel._feedback_path())
  check(tel.pending_review_count() == 0 and not statusline._blink_running(),
    "review blink idle when no pending [?] items")

  local rn1 = tel.add_note("待确认测试一")
  local rn2 = tel.add_note("待确认测试二")
  tel.mark_review("note", rn1.id, "fix 1")
  tel.mark_review("note", rn2.id, "fix 2")
  local stl_r1 = statusline.render()
  check(tel.pending_review_count() == 2
    and statusline._blink_running()
    and stl_r1:find("? 待确认:2", 1, true) ~= nil
    and stl_r1:find("InkstoneFeedbackReviewNotify", 1, true) ~= nil,
    "statusline shows '? 待确认:2' with blink timer running (got " .. stl_r1 .. ")")

  local blinked_dim = vim.wait(400, function()
    return statusline.render():find("InkstoneFeedbackReviewNotifyDim", 1, true) ~= nil
  end, 20)
  check(blinked_dim, "review notification blinks to InkstoneFeedbackReviewNotifyDim")

  -- Other contextual panels still display '? 待确认:2', while Feedback panel itself suppresses it (#120)
  local cur_b = vim.api.nvim_get_current_buf()
  local prev_hints = vim.b[cur_b].inkstone_status_hints
  vim.b[cur_b].inkstone_status_hints = { label = "MockPanel", hints = { { "q", "关" } } }
  local stl_other_ctx = statusline.render()
  vim.b[cur_b].inkstone_status_hints = prev_hints
  check(stl_other_ctx:find("? 待确认:2", 1, true) ~= nil,
    "contextual statusline outside Feedback panel also shows '? 待确认:2'")

  tel.open_panel()
  local pb_r = tel._panel_buf()
  local pw_r = tel._panel_win()
  check(statusline.render():find("? 待确认:", 1, true) == nil,
    "Feedback panel suppresses redundant '? 待确认' pill while open (#120)")

  local row1 = find_row_in(pb_r, "待确认测试一")
  if row1 then
    vim.api.nvim_win_set_cursor(pw_r, { row1, 0 })
    vim.api.nvim_feedkeys("x2", "tx", false)
  end
  vim.api.nvim_feedkeys("q", "tx", false)
  vim.wait(30, function() return false end)
  check(tel.pending_review_count() == 1
    and statusline._blink_running()
    and statusline.render():find("? 待确认:1", 1, true) ~= nil,
    "confirming first [?] keeps blinking with '? 待确认:1' after closing panel")

  tel.open_panel()
  pb_r = tel._panel_buf()
  pw_r = tel._panel_win()
  local row2 = find_row_in(pb_r, "待确认测试二")
  if row2 then
    vim.api.nvim_win_set_cursor(pw_r, { row2, 0 })
    vim.api.nvim_feedkeys("x2", "tx", false)
  end
  vim.api.nvim_feedkeys("q", "tx", false)
  vim.wait(30, function() return false end)
  check(tel.pending_review_count() == 0
    and statusline.render():find("待确认", 1, true) == nil
    and not statusline._blink_running(),
    "confirming last [?] clears reminder and stops blink timer")

  -- External FEEDBACK.md edit with [?] lights up reminder on sync
  local ext_md = {
    "# Inkstone 体验反馈与改进清单",
    "",
    "## 待确认验收",
    "",
    "- [?] `#99` [2026-12-24 22:00:00] (`ft=lua`, `model=default`, `lsp=none`): 外部写入的待确认项",
    "  - **处理说明**：已修复待验收",
    "",
  }
  vim.fn.writefile(ext_md, tel._feedback_path())
  tel.sync_from_markdown({ force = true })
  check(tel.pending_review_count() == 1 and statusline._blink_running(),
    "external FEEDBACK.md [?] entry activates blinking reminder after sync")

  -- Feedback analysis spinner (Feedback) & open bug/improvement blinking reminder
  local fb_b_hl = vim.api.nvim_get_hl(0, { name = "InkstoneFeedbackBusy", link = false })
  local fo_hl = vim.api.nvim_get_hl(0, { name = "InkstoneFeedbackOpenNotify", link = false })
  local fod_hl = vim.api.nvim_get_hl(0, { name = "InkstoneFeedbackOpenNotifyDim", link = false })
  check(type(fb_b_hl) == "table" and next(fb_b_hl) ~= nil, "highlight group defined: InkstoneFeedbackBusy")
  check(type(fo_hl) == "table" and next(fo_hl) ~= nil, "highlight group defined: InkstoneFeedbackOpenNotify")
  check(type(fod_hl) == "table" and next(fod_hl) ~= nil, "highlight group defined: InkstoneFeedbackOpenNotifyDim")

  tel._set_analyzing_for_test(true)
  local fb_spin_stl = statusline.render()
  local ai_badge = require("inkstone.plugins.ai").status_badge(0)
  check(tel.is_analyzing()
    and _G._inkstone_telemetry_analyzing == true
    and statusline._spinner_running()
    and fb_spin_stl:find("InkstoneFeedbackBusy", 1, true) ~= nil
    and fb_spin_stl:find("Feedback", 1, true) ~= nil
    and not (ai_badge and ai_badge.text:find("ACP:", 1, true)),
    "statusline shows InkstoneFeedbackBusy Feedback spinner with reload-persisted flag and no ACP:* badge")
  tel._set_analyzing_for_test(false)
  check(not tel.is_analyzing()
    and _G._inkstone_telemetry_analyzing == false
    and not statusline._spinner_running(),
    "Feedback spinner stops cleanly and clears reload-persisted flag")

  local open_md = {
    "# Inkstone 体验反馈与改进清单",
    "",
    "## 待处理 Bug",
    "",
    "### [ ] #1 [P1] `core` 示例 Bug",
    "- **状态**：`open` · 类型 `bug` · 出现 1 次 · 更新于 2026-12-24 22:00:00",
    "",
    "## 体验改进建议",
    "",
    "### [ ] #2 [P2] `ui` 示例改进一",
    "- **状态**：`open` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 22:00:00",
    "",
    "### [ ] #3 [P2] `ui` 示例改进二",
    "- **状态**：`open` · 类型 `improvement` · 出现 1 次 · 更新于 2026-12-24 22:00:00",
    "",
  }
  vim.fn.writefile(open_md, tel._feedback_path())
  tel.sync_from_markdown({ force = true })
  local ob, oi = tel.open_insight_counts()
  local open_stl = statusline.render()
  check(ob == 1 and oi == 2
    and statusline._blink_running()
    and open_stl:find("! Bug:1 改进:2", 1, true) ~= nil
    and open_stl:find("InkstoneFeedbackOpenNotify", 1, true) ~= nil,
    "statusline shows blinking '! Bug:1 改进:2' for collected open insights (got " .. open_stl .. ")")

  local open_dim = vim.wait(400, function()
    return statusline.render():find("InkstoneFeedbackOpenNotifyDim", 1, true) ~= nil
  end, 20)
  check(open_dim, "open insight notification blinks to InkstoneFeedbackOpenNotifyDim")

  local cur_b2 = vim.api.nvim_get_current_buf()
  local prev_hints2 = vim.b[cur_b2].inkstone_status_hints
  vim.b[cur_b2].inkstone_status_hints = { label = "MockPanel", hints = { { "q", "关" } } }
  local open_ctx_stl = statusline.render()
  vim.b[cur_b2].inkstone_status_hints = prev_hints2
  check(open_ctx_stl:find("! Bug:1 改进:2", 1, true) ~= nil,
    "contextual statusline outside Feedback panel also shows '! Bug:1 改进:2'")
  tel.open_panel()
  check(statusline.render():find("Bug:", 1, true) == nil,
    "Feedback panel suppresses redundant '! Bug/改进' pill while open (#120)")
  vim.api.nvim_feedkeys("q", "tx", false)
  vim.wait(30, function() return false end)

  tel.mark_review("insight", 1, "已修复示例 Bug")
  local mixed_stl = statusline.render()
  check(mixed_stl:find("! 改进:2", 1, true) ~= nil
    and mixed_stl:find("? 待确认:1", 1, true) ~= nil
    and statusline._blink_running(),
    "statusline displays both '! 改进:2' and '? 待确认:1' side by side (got " .. mixed_stl .. ")")

  vim.fn.writefile({ "# Inkstone 体验反馈与改进清单", "" }, tel._feedback_path())
  tel.sync_from_markdown({ force = true })
  check(statusline.render():find("Bug:", 1, true) == nil
    and statusline.render():find("改进:", 1, true) == nil
    and statusline.render():find("待确认", 1, true) == nil
    and not statusline._blink_running(),
    "clearing all open/review insights stops blink timer and removes pills")

  -- Context window & L1 turn-rotation telemetry + diagnostic prompt evaluation
  local fric_pre = tel._state().meta.new_frictions_since
  tel.record_ai_call("analyze", 1420, { session_turn = 8, rotated = true, input_tokens = 5200, cache_read_tokens = 4100 })
  tel.record_ai_call("chat", 980, { chat_ctx_tokens = 92000, chat_ctx_limit = 100000, chat_ctx_pct = 92, chat_turns = 12 })
  local st_ctx = tel._state()
  check(st_ctx.stats.ai.l1_rotations >= 1
    and #st_ctx.stats.ai.l1_turn_latency >= 1
    and st_ctx.stats.ai.l1_turn_latency[#st_ctx.stats.ai.l1_turn_latency].cache_read == 4100,
    "telemetry records L1 rotation count, turn latency, and cache_read tokens")
  check(st_ctx.stats.ai.chat_ctx_max_pct >= 92
    and st_ctx.stats.ai.chat_ctx_high_hits >= 1
    and st_ctx.stats.ai.chat_ctx_crit_hits >= 1
    and st_ctx.meta.new_frictions_since > fric_pre,
    "telemetry records chat context utilization and emits friction at >= 90%")
  tel.record_ai_call("analyze", 1500, { session_turn = 1, input_tokens = 0, cache_read_tokens = 0 })
  tel.record_ai_call("analyze", 1500, { session_turn = 2 })
  local samples = vim.json.decode(vim.json.encode(st_ctx.stats.ai.l1_turn_latency))
  check(samples[#samples - 1].input == 0 and samples[#samples - 1].cache_read == 0
    and samples[#samples].input == nil and samples[#samples].cache_read == nil,
    "L1 JSON distinguishes reported zero and unavailable usage (#112)")
  local dp = tel._build_diagnostic_prompt()
  check(dp:find("runtime_config", 1, true) ~= nil
    and dp:find("l1_max_turns", 1, true) ~= nil
    and dp:find("chat_session_token_limit", 1, true) ~= nil,
    "diagnostic prompt includes runtime_config for L1 turns & chat context tuning")

  vim.g.inkstone_telemetry_auto_analyze = saved_auto_az
  vim.g.inkstone_notify_blink_ms = saved_blink_ms
end

-- 8a2. #141: finite unread blink cycles settle steady ON, and reduced motion suppresses blinking.
do
  local statusline = require("inkstone.plugins.statusline")
  local saved_auto_az = vim.g.inkstone_telemetry_auto_analyze
  local saved_blink_ms = vim.g.inkstone_notify_blink_ms
  local saved_cycles = vim.g.inkstone_notify_blink_cycles
  local saved_rm = vim.g.inkstone_reduced_motion
  vim.g.inkstone_telemetry_auto_analyze = false
  vim.g.inkstone_notify_blink_ms = 40
  vim.g.inkstone_notify_blink_cycles = 2
  vim.g.inkstone_reduced_motion = nil

  tel._reset_for_test()
  vim.fn.writefile({ "# Inkstone 体验反馈与改进清单", "" }, tel._feedback_path())
  local fn1 = tel.add_note("有限闪烁测试")
  tel.mark_review("note", fn1.id, "fixed")
  local saw_dim = vim.wait(400, function()
    return statusline.render():find("InkstoneFeedbackReviewNotifyDim", 1, true) ~= nil
  end, 15)
  local settled = vim.wait(600, function()
    return not statusline._blink_running()
      and statusline.render():find("InkstoneFeedbackReviewNotify", 1, true) ~= nil
      and statusline.render():find("InkstoneFeedbackReviewNotifyDim", 1, true) == nil
  end, 20)
  check(saw_dim and settled, "finite unread blink cycles transition through dim and settle steady ON (#141)")

  -- Dev unread, open improvement and pending review share one pulse.
  vim.g.inkstone_notify_blink_cycles = nil
  local dev = require("inkstone.plugins.agent_term")
  local unread = dev.has_unread_reply
  dev.has_unread_reply = function() return true end
  tel.upsert_insight({ title = "同时显示三条提醒", module = "ui", kind = "improvement" })
  statusline.notify_activity_change()
  local function three_reminders(dim)
    local line = statusline.render()
    local suffix = dim and "Dim#" or "#"
    return line:find("Dev新回复", 1, true) and line:find("改进:1", 1, true) and line:find("待确认:1", 1, true)
      and line:find("InkstoneAiNotify" .. suffix, 1, true)
      and line:find("InkstoneFeedbackOpenNotify" .. suffix, 1, true)
      and line:find("InkstoneFeedbackReviewNotify" .. suffix, 1, true) ~= nil
  end
  check(vim.wait(600, function() return three_reminders(true) end, 10)
    and vim.wait(900, function() return not statusline._blink_running() and three_reminders(false) end, 10),
    "three status reminders pulse together then settle bright by default (#201 #F1)")
  statusline.notify_activity_change()
  check(not statusline._blink_running(), "unchanged reminders stay settled")
  tel.upsert_insight({ title = "新改进重新触发提醒", module = "ui", kind = "improvement" })
  check(statusline._blink_running(), "new improvement restarts the shared reminder timer")
  local analyzing = tel.is_analyzing
  tel.is_analyzing = function() return true end
  statusline.notify_activity_change()
  check(statusline._spinner_running() and vim.wait(800, function()
    return statusline.render():find("InkstoneAiNotifyDim", 1, true) ~= nil
  end, 10), "Dev unread still pulses while the feedback spinner runs")
  tel.is_analyzing = analyzing
  statusline.notify_activity_change()
  check(statusline._blink_running() and not statusline._spinner_running(), "reminders resume their timer when the spinner stops")
  dev.has_unread_reply = unread
  vim.g.inkstone_notify_blink_cycles = 0
  statusline.notify_activity_change()
  check(not statusline._blink_running() and not statusline.render():find("InkstoneFeedbackReviewNotifyDim", 1, true),
    "zero cycles leaves remaining reminders steady without a timer")
  vim.g.inkstone_notify_blink_cycles = nil

  -- Reduced motion keeps unread pill steady ON without starting a blink timer.
  vim.g.inkstone_reduced_motion = true
  tel._reset_for_test()
  vim.fn.writefile({ "# Inkstone 体验反馈与改进清单", "" }, tel._feedback_path())
  local rm1 = tel.add_note("减少动态效果测试")
  tel.mark_review("note", rm1.id, "fixed")
  local stl_rm = statusline.render()
  check(not statusline._blink_running()
    and stl_rm:find("InkstoneFeedbackReviewNotify", 1, true) ~= nil
    and stl_rm:find("InkstoneFeedbackReviewNotifyDim", 1, true) == nil,
    "inkstone_reduced_motion keeps review pill steady ON with no blink timer (#141)")

  vim.g.inkstone_telemetry_auto_analyze = saved_auto_az
  vim.g.inkstone_notify_blink_ms = saved_blink_ms
  vim.g.inkstone_notify_blink_cycles = saved_cycles
  vim.g.inkstone_reduced_motion = saved_rm
  tel._reset_for_test()
end

-- 8b. #58 (per-view cursor on <Tab>) & #120 (suppress statusline badges while Feedback panel is open)
do
  local sl_mod = require("inkstone.plugins.statusline")
  tel.add_note("panel_cursor_test_a")
  tel.add_note("panel_cursor_test_b")
  tel.open_panel()
  local fw = vim.api.nvim_get_current_win()
  local fb = vim.api.nvim_get_current_buf()
  local open_stl = sl_mod.render()
  check(tel.is_panel_open()
    and open_stl:find("? 待确认:", 1, true) == nil
    and open_stl:find("! Bug:", 1, true) == nil,
    "open Feedback panel suppresses redundant statusline review/open pills (#120)")
  local function entries()
    local rows = {}
    for i, text in ipairs(vim.api.nvim_buf_get_lines(fb, 0, -1, false)) do
      if text:match("^  %[.-%] #%d+") or text:match("^  %(none") or text:match("^  %(no archived items") then rows[#rows + 1] = i end
    end
    return rows
  end
  local function jump(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
    return vim.api.nvim_win_get_cursor(fw)[1]
  end
  local rows = entries()
  check(#rows >= 2 and vim.api.nvim_win_get_cursor(fw)[1] == rows[1]
    and jump("k") == rows[1] and jump("<Down>") == rows[2] and jump("<Up>") == rows[1]
    and jump("999j") == rows[#rows] and jump("j") == rows[#rows], "telemetry navigation skips non-item rows and clamps (#111)")
  check(jump("gg") == rows[1] and jump("G") == rows[#rows] and jump("Gk") == rows[#rows - 1],
    "gg/G target logical entries before the next key (#111 F1)")
  local pick = jump("ggj")
  local archived = jump("<Tab>")
  local first_archive = entries()[1] or 1
  check(vim.api.nvim_get_current_line():match("^  %(no archived items") and jump("x<CR>") == first_archive,
    "empty Feedback archive supports navigation without toggling status (#111 F1)")
  local back = jump("<Tab>")
  check(pick == rows[2] and archived == first_archive and back == pick,
    string.format("telemetry <Tab> restores selected item (arch=%d back=%d want=%d) (#58)", archived, back, pick))
  pcall(vim.api.nvim_win_close, fw, true)
  vim.wait(30, function() return false end)
  check(not tel.is_panel_open(), "closing Feedback panel updates is_panel_open() (#120)")
end

-- 8c. #61 (note draft persistence across cancel/reopen) & #48 #F1 (multiline note/followup round-trip + preview)
do
  tel._note_draft("")
  tel.open_note_input()
  local nb = vim.api.nvim_get_current_buf()
  local nw = vim.api.nvim_get_current_win()
  vim.api.nvim_buf_set_lines(nb, 0, -1, false, { "draft line 1", "draft line 2" })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "mx", false)
  vim.wait(40, function() return tel._note_draft() ~= "" end, 10)
  check(tel._note_draft() == "draft line 1\ndraft line 2",
    "cancelling :InkstoneNote preserves multiline draft (#61)")
  tel.open_note_input()
  local nb2 = vim.api.nvim_get_current_buf()
  local restored = table.concat(vim.api.nvim_buf_get_lines(nb2, 0, -1, false), "\n")
  check(restored == "draft line 1\ndraft line 2",
    "reopening :InkstoneNote restores saved draft (#61)")
  pcall(vim.api.nvim_win_close, vim.api.nvim_get_current_win(), true)
  tel._note_draft("")

  local mn = tel.add_note("第一行问题\n第二行补充")
  tel.mark_review("note", mn.id, "修复说明")
  tel.add_followup("note", mn.id, "追问第一行\n追问第二行")
  tel.sync_from_markdown({ force = true })
  local found_mn = nil
  for _, n in ipairs(tel._state().notes) do
    if n.id == mn.id then found_mn = n break end
  end
  check(found_mn ~= nil
    and found_mn.text == "第一行问题\n第二行补充"
    and found_mn.followups[1].text == "追问第一行\n追问第二行",
    "multiline note & followup round-trip cleanly via FEEDBACK.md <br> (#48 #F1)")
  tel.open_panel()
  local pbuf = tel._panel_buf()
  local pwin = tel._panel_win()
  local row_mn = find_row_in(pbuf, "第一行问题")
  if row_mn then
    vim.api.nvim_win_set_cursor(pwin, { row_mn, 0 })
    vim.api.nvim_feedkeys("K", "mx", false)
  end
  check(tel._preview_win() ~= nil, "opening K preview for multiline note/followup succeeds without buffer error (#48 #F1)")
  local wh = vim.wo[tel._preview_win()].winhighlight
  local function palette(group)
    return vim.api.nvim_get_hl(0, { name = group, link = false })
  end
  local layer, border = palette("InkstoneFeedbackPreview"), palette("InkstoneFeedbackPreviewBorder")
  check(wh:find("NormalFloat:InkstoneFeedbackPreview,", 1, true)
    and wh:find("FloatBorder:InkstoneFeedbackPreviewBorder", 1, true)
    and layer.bg and layer.bg ~= palette("NormalFloat").bg and layer.ctermbg ~= palette("NormalFloat").ctermbg
    and border.bg == layer.bg and border.fg ~= palette("FloatBorder").fg,
    "#139: K preview has its own contrasting surface and border")
  -- Measure linear sRGB lightness, including the muted evidence and cause labels.
  local function luminance(rgb)
    local function channel(shift)
      local c = bit.band(bit.rshift(rgb, shift), 255) / 255
      return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
    end
    return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
  end
  local function contrast(fg, bg)
    return (luminance(fg) + 0.05) / (luminance(bg) + 0.05)
  end
  local a, b = palette("InkstoneFeedbackRoundA"), palette("InkstoneFeedbackRoundB")
  local panel_lum = luminance(palette("NormalFloat").bg)
  check(luminance(layer.bg) <= panel_lum and math.max(luminance(a.bg), luminance(b.bg)) <= panel_lum
    and a.bg ~= b.bg and a.ctermbg ~= b.ctermbg and math.abs(luminance(a.bg) - luminance(b.bg)) < 0.005,
    "#188 F3: history bands stay distinct without brightening the detail float")
  check(contrast(layer.fg, layer.bg) >= 7 and contrast(layer.fg, a.bg) >= 7 and contrast(layer.fg, b.bg) >= 7
    and contrast(palette("InkstoneFeedbackDetail").fg, layer.bg) >= 4.5 and contrast(border.fg, layer.bg) >= 4.5,
    "#188 F3: readable body, muted labels and border on dark backgrounds")
  local preview = vim.api.nvim_win_get_buf(tel._preview_win())
  local rows = round_colors(preview)
  local first = find_row_in(preview, "追问第一行")
  check(first and rows[first] and rows[first] == rows[first + 1],
    "#188: multiline follow-ups keep the same full-line background")
  pcall(vim.api.nvim_win_close, pwin, true)
  vim.wait(30, function() return false end)
end

-- 8b. Concurrent AI analysis merge safety, :InkstoneReload zombie isolation, and last_analyzed_at sync
do
  tel._reset_for_test()
  pcall(vim.fn.delete, fb_path)
  local now_ts = os.time()
  local st8 = tel._state()
  st8.insights = {
    {
      id = 1, kind = "bug", priority = "P1", module = "core",
      title = "并发确认项A", evidence = "e1", detail = "d1", suggestion = "s1",
      resolution = "fixed A", status = "review", created_at = now_ts, updated_at = now_ts, seen_count = 1,
    },
    {
      id = 2, kind = "improvement", priority = "P1", module = "ui",
      title = "并发追问项B", evidence = "e2", detail = "d2", suggestion = "s2",
      resolution = "fixed B", status = "review", created_at = now_ts, updated_at = now_ts, seen_count = 1,
    },
  }
  st8.next_insight_id = 3
  tel.export_markdown()
  local note_n = tel.add_note("并发分析期间确认的笔记N")
  tel.export_markdown()

  -- Simulate user confirming #1 -> done, adding follow-up on #2 -> open, and confirming note_n -> done.
  -- Snapshot pre-edit markdown first, apply edits to FEEDBACK.md, then revert in-memory state to stale pre-edit snapshot!
  local saved_disk_md
  do
    local cur_state = tel._state()
    cur_state.insights[1].status = "done"
    cur_state.insights[1].updated_at = now_ts + 5
    tel.export_markdown()
    tel.add_followup("insight", 2, "需要保留的并发追问内容")
    tel.set_note_status(note_n.id, "done")
    saved_disk_md = vim.fn.readfile(fb_path)
  end
  -- Revert in-memory state back to stale pre-edit snapshot (as if analysis started before user edits).
  local stale_st = tel._state()
  stale_st.insights = {
    {
      id = 1, kind = "bug", priority = "P1", module = "core",
      title = "并发确认项A", evidence = "e1", detail = "d1", suggestion = "s1",
      resolution = "fixed A", status = "review", created_at = now_ts, updated_at = now_ts, seen_count = 1,
    },
    {
      id = 2, kind = "improvement", priority = "P1", module = "ui",
      title = "并发追问项B", evidence = "e2", detail = "d2", suggestion = "s2",
      resolution = "fixed B", status = "review", created_at = now_ts, updated_at = now_ts, seen_count = 1,
    },
  }
  stale_st.notes = {
    {
      id = note_n.id, ts = now_ts, updated_at = now_ts, status = "open",
      text = "并发分析期间确认的笔记N", ft = "none", model = "default", lsp = {}, recent_events = {},
    },
  }
  vim.fn.writefile(saved_disk_md, fb_path)

  local ai_payload = vim.json.encode({
    {
      kind = "bug", priority = "P1", module = "core",
      title = "并发确认项A", evidence = "stale", detail = "stale", suggestion = "stale",
    },
    {
      kind = "improvement", priority = "P2", module = "telemetry",
      title = "引用已确认笔记N的旧建议", evidence = "note", detail = "note", suggestion = "note",
      related_note_ids = { note_n.id },
    },
    {
      kind = "bug", priority = "P1", module = "org",
      title = "真正新增的问题NEW", evidence = "new", detail = "new", suggestion = "new",
    },
  })
  tel._apply_analysis_result(nil, ai_payload, { open_note_ids_at_start = { [note_n.id] = true } })

  local after = tel._state()
  local by_id = {}
  for _, it in ipairs(after.insights) do by_id[it.id] = it end
  local found_new, found_resurrected = nil, nil
  for _, it in ipairs(after.insights) do
    if it.title == "真正新增的问题NEW" then found_new = it end
    if it.title == "引用已确认笔记N的旧建议" then found_resurrected = it end
  end
  local note_after = nil
  for _, n in ipairs(after.notes) do
    if n.id == note_n.id then note_after = n end
  end
  check(by_id[1] ~= nil and by_id[1].status == "done",
    "AI merge preserves user-confirmed [x] insight instead of reverting to [?]")
  check(by_id[2] ~= nil and by_id[2].status == "open"
    and type(by_id[2].followups) == "table" and #by_id[2].followups == 1
    and by_id[2].followups[1].text == "需要保留的并发追问内容",
    "AI merge preserves user follow-up comment and open status")
  check(note_after ~= nil and note_after.status == "done",
    "AI merge preserves user-confirmed note status")
  check(found_resurrected == nil,
    "AI merge skips stale insight referencing note resolved during analysis")
  check(found_new ~= nil and found_new.status == "open",
    "AI merge still appends brand-new insight alongside preserved user edits")

  -- Verify last_analyzed_at header round-trips monotonically from FEEDBACK.md
  local expected_la = after.meta.last_analyzed_at
  check(expected_la and expected_la > 0, "last_analyzed_at populated after AI merge")
  after.meta.last_analyzed_at = 0
  tel.sync_from_markdown({ force = true })
  check(tel._state().meta.last_analyzed_at == expected_la,
    string.format("sync_from_markdown restores last_analyzed_at from header (want %d got %d)",
      expected_la, tel._state().meta.last_analyzed_at))

  -- Verify multiline resolution/history round-trip through <br>
  local ml_ins = tel._state().insights[1]
  tel.mark_review("insight", ml_ins.id, "修复第一行\n修复第二行")
  tel.sync_from_markdown({ force = true })
  local ml_after = nil
  for _, it in ipairs(tel._state().insights) do
    if it.id == ml_ins.id then ml_after = it break end
  end
  check(ml_after ~= nil and ml_after.resolution == "修复第一行\n修复第二行",
    "multiline insight resolution round-trips cleanly via FEEDBACK.md <br>")

  -- Verify :InkstoneReload advances module generation, avoids duplicate vim.notify hooks, and hands off in-flight AI result
  local old_tel = tel
  local old_gen = _G._inkstone_telemetry_gen
  package.loaded["inkstone.plugins.telemetry"] = nil
  local new_tel = require("inkstone.plugins.telemetry")
  new_tel.setup()
  check(_G._inkstone_telemetry_gen == old_gen + 1,
    "reloading telemetry increments _G._inkstone_telemetry_gen")

  local err_before = new_tel._state().meta.new_errors_since or 0
  vim.notify("Reload single count error", vim.log.levels.ERROR)
  local err_after = new_tel._state().meta.new_errors_since or 0
  check(err_after == err_before + 1,
    string.format("reloaded telemetry does not stack vim.notify hooks (delta=%d)", err_after - err_before))

  -- User confirms the newly added insight on new_tel, then stale old_tel finishes an in-flight analysis
  local target_new_id = nil
  for _, it in ipairs(new_tel._state().insights) do
    if it.title == "真正新增的问题NEW" then target_new_id = it.id break end
  end
  check(target_new_id ~= nil, "new_tel sees newly added insight after reload")
  if target_new_id then
    new_tel.mark_review("insight", target_new_id, "reloaded review")
    local handoff_payload = vim.json.encode({
      {
        kind = "improvement", priority = "P2", module = "core",
        title = "重载交接新增建议", evidence = "handoff", detail = "handoff", suggestion = "handoff",
      },
    })
    old_tel._apply_analysis_result(nil, handoff_payload, {})
    local post_handoff = new_tel._state()
    local kept_review, got_handoff = false, false
    for _, it in ipairs(post_handoff.insights) do
      if it.id == target_new_id and it.status == "review" then kept_review = true end
      if it.title == "重载交接新增建议" then got_handoff = true end
    end
    check(kept_review and got_handoff,
      "stale generation delegates AI result to active telemetry without reverting edits")
  end

  -- Rebind tel to the active generation for section 9 cleanup.
  tel = new_tel
end

-- #65: E349 and benign cursor/navigation errors are filtered
do
  for _, emsg in ipairs({
    "E348: No string under cursor",
    "E349: No identifier under cursor",
    "E380: At bottom of quickfix stack",
    "E381: At top of quickfix stack",
    "E446: No file name under cursor",
    "E447: Can't find file \"foo\" in path",
    "E490: No fold found",
    "E553: No more items",
    "E776: No location list",
  }) do
    check(tel._is_benign_vim_errmsg(emsg), "benign Vim error filtered: " .. emsg .. " (#65)")
  end
  -- Drain any prior :messages lines from earlier sections on the freshly reloaded module first.
  tel.poll_runtime_errors()
  local st_pre = tel._state()
  local err_pre = st_pre.meta.new_errors_since or 0
  vim.v.errmsg = "E349: No identifier under cursor"
  tel.poll_runtime_errors()
  vim.v.errmsg = ""
  local st_post = tel._state()
  check((st_post.meta.new_errors_since or 0) == err_pre,
    string.format("E349 does not increment new_errors_since (err %d->%d) (#65)",
      err_pre, st_post.meta.new_errors_since or 0))
end

-- 8c. Resilient _parse_insights() & stale feedback_session auto-recovery / turn rotation
do
  local noisy = '分析引用了笔记 [1] 与级别 [P1]，结论如下：\n'
    .. '[{"kind":"bug","priority":"P1","module":"telemetry","title":"解析容错测试","evidence":"e","detail":"第一行\n第二行","suggestion":"s",},]'
  local parsed_n, ok_n = tel._parse_insights(noisy)
  check(ok_n and #parsed_n == 1 and parsed_n[1].title == "解析容错测试",
    "_parse_insights skips prose [1]/[P1], handles raw newline & trailing commas")
  local empty_sl, ok_sl = tel._parse_insights("```json [] ```")
  check(ok_sl and #empty_sl == 0,
    "_parse_insights accepts single-line fenced empty array")

  -- Simulate stale reused ACP session failing once -> auto-retries with fresh session and succeeds.
  local orig_prompt = acp.prompt
  local orig_new_session = acp.new_session
  local orig_status = acp.status
  local orig_is_avail = acp.is_available
  local orig_set_policy = acp.set_session_policy
  local orig_models = acp.models
  local orig_sess_model = acp.session_model
  local new_sess_calls = 0
  local prompt_sids = {}
  local done_err = "not-called"
  acp.is_available = function() return true end
  acp.status = function() return { state = "ready" } end
  acp.set_session_policy = function() end
  acp.models = function() return { available = {} } end
  acp.session_model = function() return nil end
  acp.new_session = function(_, cb)
    new_sess_calls = new_sess_calls + 1
    cb(nil, "fresh-sid-" .. tostring(new_sess_calls))
  end
  acp.prompt = function(sid, _, opts)
    prompt_sids[#prompt_sids + 1] = sid
    if sid == "stale-dead-sid" then
      opts.on_done({ message = "Session not found" }, nil)
    else
      opts.on_done(nil, "[]")
    end
  end
  tel._set_feedback_session_for_test({ cwd = tel._inkstone_root(), sid = "stale-dead-sid", turns = 1 })
  tel.analyze({ manual = false, on_done = function(e) done_err = e end })
  vim.wait(300, function() return done_err ~= "not-called" end, 10)
  check(done_err == nil and new_sess_calls == 1 and prompt_sids[1] == "stale-dead-sid" and prompt_sids[2] == "fresh-sid-1",
    string.format("analyze() retries once with fresh session when reused sid fails (calls=%d sids=%s err=%s)",
      new_sess_calls, vim.inspect(prompt_sids), tostring(done_err)))

  -- Verify turn rotation forces a new session once turns >= 4.
  tel._set_feedback_session_for_test({ cwd = tel._inkstone_root(), sid = "old-4turn-sid", turns = 4 })
  done_err = "not-called"
  tel.analyze({ manual = false, on_done = function(e) done_err = e end })
  vim.wait(300, function() return done_err ~= "not-called" end, 10)
  check(done_err == nil and new_sess_calls == 2 and prompt_sids[3] == "fresh-sid-2",
    "analyze() rotates feedback_session after reaching max turn cap")

  acp.prompt = orig_prompt
  acp.new_session = orig_new_session
  acp.status = orig_status
  acp.is_available = orig_is_avail
  acp.set_session_policy = orig_set_policy
  acp.models = orig_models
  acp.session_model = orig_sess_model
end

-- 8c. Non-destructive rolling archive (no silent deletion past 100 notes) & atomic JSON flush
;(function()
  vim.cmd("InkstoneFeedback! clear")
  vim.api.nvim_feedkeys("2", "tx", false)
  pcall(vim.fn.delete, fb_path)
  tel._reset_for_test()
  local prev_limit = vim.g.inkstone_feedback_archive_roll_limit
  vim.g.inkstone_feedback_archive_roll_limit = nil

  for i = 1, 105 do
    tel.add_note("open note #" .. i)
  end
  local st1 = tel._state()
  check(#st1.notes == 105 and st1.notes[1].text == "open note #1",
    "open notes past 100 are NEVER silently dropped (got " .. #st1.notes .. ")")

  -- Rolling archive moves ONLY oldest resolved entries to FEEDBACK_ARCHIVE.md (alongside FEEDBACK.md)
  vim.g.inkstone_feedback_archive_roll_limit = 20
  local st2 = tel._state()
  st2.notes = {}
  for i = 1, 25 do
    st2.notes[#st2.notes + 1] = {
      id = i, ts = os.time() - (100 - i), updated_at = os.time(),
      status = "done", text = "resolved #" .. i, resolution = "fixed note " .. i,
    }
  end
  for i = 26, 30 do
    st2.notes[#st2.notes + 1] = {
      id = i, ts = os.time(), updated_at = os.time(),
      status = "open", text = "active #" .. i,
    }
  end
  local arch_path = tel._feedback_archive_path()
  local same_dir = vim.fn.fnamemodify(arch_path, ":h") == vim.fn.fnamemodify(fb_path, ":h")
    and vim.fn.fnamemodify(arch_path, ":t") == "FEEDBACK_ARCHIVE.md"
  check(same_dir, "rolling archive targets FEEDBACK_ARCHIVE.md alongside FEEDBACK.md (got " .. tostring(arch_path) .. ")")

  local rolled = tel._roll_archived_entries(st2.notes, "note")
  local arch_txt = vim.fn.filereadable(arch_path) == 1 and table.concat(vim.fn.readfile(arch_path), "\n") or ""
  local open_kept = 0
  for _, n in ipairs(st2.notes) do
    if n.status == "open" then open_kept = open_kept + 1 end
  end
  check(rolled == 10 and #st2.notes == 20 and open_kept == 5
    and arch_txt:find("## 已归档体验笔记", 1, true) ~= nil
    and arch_txt:find("resolved #1", 1, true) ~= nil
    and arch_txt:find("resolved #10", 1, true) ~= nil,
    string.format("rolling archive moved 10 resolved notes to FEEDBACK_ARCHIVE.md without dropping open notes (rolled=%d mem=%d open=%d)",
      rolled, #st2.notes, open_kept))

  -- Rolling resolved insights appends under ## 已归档 Bug / 改进建议
  st2.insights = {}
  for i = 1, 22 do
    st2.insights[#st2.insights + 1] = {
      id = i, kind = "bug", priority = "P1", module = "core",
      title = "archived insight #" .. i, status = "done",
      evidence = "ev", detail = "dt", suggestion = "sg", resolution = "res",
      created_at = os.time(), updated_at = os.time(), seen_count = 1,
    }
  end
  for i = 23, 25 do
    st2.insights[#st2.insights + 1] = {
      id = i, kind = "improvement", priority = "P2", module = "ui",
      title = "open insight #" .. i, status = "open",
      evidence = "", detail = "", suggestion = "", resolution = "",
      created_at = os.time(), updated_at = os.time(), seen_count = 1,
    }
  end
  local rolled_ins = tel._roll_archived_entries(st2.insights, "insight")
  local arch_txt2 = vim.fn.filereadable(arch_path) == 1 and table.concat(vim.fn.readfile(arch_path), "\n") or ""
  check(rolled_ins == 5 and #st2.insights == 20
    and arch_txt2:find("## 已归档 Bug / 改进建议", 1, true) ~= nil
    and arch_txt2:find("archived insight #1", 1, true) ~= nil
    and arch_txt2:find("archived insight #5", 1, true) ~= nil
    and arch_txt2:find("open insight #23", 1, true) == nil,
    "rolling archive moved 5 resolved insights to FEEDBACK_ARCHIVE.md while keeping open insights")

  -- Atomic flush leaves no .tmp.* files behind
  tel.flush()
  local sdir = vim.fn.fnamemodify(vim.fn.stdpath("state") .. "/inkstone_telemetry/state.json", ":h")
  local adir = vim.fn.fnamemodify(arch_path, ":h")
  local leftover_tmp = vim.fn.glob(sdir .. "/*.tmp.*") .. vim.fn.glob(adir .. "/*.tmp.*")
  check(leftover_tmp == "", "atomic writes leave no .tmp.* files (got '" .. leftover_tmp .. "')")

  vim.g.inkstone_feedback_archive_roll_limit = prev_limit
end)()

-- 8b. Multi-line active item background highlight in Feedback panel
do
  local active_hl = vim.api.nvim_get_hl(0, { name = "InkstonePanelActiveItem", link = false })
  local bracket_hl = vim.api.nvim_get_hl(0, { name = "InkstoneFeedbackBracket", link = false })
  check(type(active_hl) == "table" and active_hl.bg ~= nil,
    "InkstonePanelActiveItem highlight group defined with bg")
  check(type(bracket_hl) == "table" and bracket_hl.bg == nil,
    "InkstoneFeedbackBracket highlight group defined with transparent bg")

  local st = tel._state()
  st.insights[#st.insights + 1] = {
    id = 9001, kind = "bug", priority = "P1", module = "ui",
    title = "MultiLineHighlightProbe", status = "open",
    evidence = "probe evidence line", detail = "", suggestion = "probe fix line",
    resolution = "", created_at = os.time(), updated_at = os.time(), seen_count = 1,
  }
  tel.flush()
  tel.export_markdown()
  tel.open_panel()
  local pbuf = tel._panel_buf()
  local pwin = tel._panel_win()
  local ans = tel._panel_active_ns
  local pns = vim.api.nvim_get_namespaces().InkstoneTelemetryPanel
  check(pbuf ~= nil and pwin ~= nil and vim.wo[pwin].cursorline == false,
    "feedback panel disables dark cursorline in favor of active item highlight")

  local lines = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
  local title_row, fix_row = nil, nil
  for i, l in ipairs(lines) do
    if l:find("MultiLineHighlightProbe", 1, true) then title_row = i end
    if l:find("probe fix line", 1, true) then fix_row = i end
  end
  check(title_row ~= nil and fix_row ~= nil, "found multi-line insight title and fix rows in feedback panel")
  if title_row and fix_row then
    vim.api.nvim_win_set_cursor(pwin, { title_row, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = pbuf })
    local em_t = vim.api.nvim_buf_get_extmarks(pbuf, ans, 0, -1, { details = true })
    check(#em_t >= 3, "feedback active highlight covers all rows of multi-line item from title (got " .. #em_t .. ")")
    local all_ok = true
    for _, em in ipairs(em_t) do
      if not (em[4] and em[4].line_hl_group == "InkstonePanelActiveItem") then
        all_ok = false
      end
    end
    check(all_ok, "feedback active extmarks all use InkstonePanelActiveItem")

    vim.api.nvim_win_set_cursor(pwin, { fix_row, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = pbuf })
    local em_f = vim.api.nvim_buf_get_extmarks(pbuf, ans, 0, -1, { details = true })
    check(#em_f == #em_t, "feedback active highlight covers same block when cursor is on fix sub-row")

    vim.api.nvim_feedkeys("j", "mx", false)
    local next_row = vim.api.nvim_win_get_cursor(pwin)[1]
    vim.api.nvim_feedkeys(vim.keycode("<Up>"), "mx", false)
    check(next_row > fix_row and lines[next_row]:match("^  %[.-%] #%d+")
      and vim.api.nvim_win_get_cursor(pwin)[1] == title_row, "Feedback moves by owner from detail rows (#111)")

    local bad_bg_hl = false
    for r = title_row - 1, fix_row - 1 do
      local row_em = vim.api.nvim_buf_get_extmarks(pbuf, pns, { r, 0 }, { r, -1 }, { details = true })
      for _, em in ipairs(row_em) do
        local g = em[4] and em[4].hl_group
        if g == "NormalFloat" or g == "FloatBorder" then
          bad_bg_hl = true
        end
      end
    end
    check(not bad_bg_hl, "feedback item rows contain no opaque NormalFloat/FloatBorder extmarks")

    vim.api.nvim_win_set_cursor(pwin, { 1, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = pbuf })
    local em_clear = vim.api.nvim_buf_get_extmarks(pbuf, ans, 0, -1, { details = true })
    check(#em_clear == 0, "feedback active highlight cleared on non-item header row")
  end
  if pwin and vim.api.nvim_win_is_valid(pwin) then
    vim.api.nvim_win_close(pwin, true)
  end
end

do
  vim.g.inkstone_telemetry_auto_analyze = false
  local finding = { l1_session = "analysis-a", l1_turn = 2, title = "检查边界", category = "bug", file = home .. "/src/main.odin", line = 17 }
  tel.record_ai_feedback("applied", finding, "odin", "panel")
  finding.applied_at = os.time() - 12
  tel.record_ai_feedback("reverted", finding, "odin", "undo")
  tel.record_ai_feedback("dismissed", finding, "odin")
  local err = tel._extract_message_errors(sample_msgs)[2]
  tel.record_error("org", err.msg, { source = "messages" })
  tel.record_error("org", "same message", { traceback = "org.lua:42", source = "setup" })
  tel.record_error("org", "same message", { traceback = "org.lua:51", source = "setup" })
  tel.record_error("org", "different fault", { source = "messages" })
  tel.record_error("org", err.msg, { source = "messages" })
  tel.record_ai_call("review", 20, { err = "original ACP reason" })
  check(tel.flush(), "persist detailed telemetry (#123)")
  tel.load({ reload = true })
  local payload = vim.json.decode(tel._build_diagnostic_prompt():match("Telemetry Summary %(JSON%) %-%-%-\n(.*)$"))
  local by_kind, frames = {}, {}
  for _, e in ipairs(payload.recent_events) do
    if e.msg == "same message" then frames[e.meta.traceback] = true end
    if e.kind == "error" and e.msg == err.msg then
      by_kind.org = e
    elseif (e.meta and e.meta.finding_id == finding.feedback_id) or e.kind == "ai_error" then
      by_kind[e.kind] = e
    end
  end
  check(frames["org.lua:42"] and frames["org.lua:51"], "same error at distinct call sites stays separate (#123)")
  local org = by_kind.org
  check(org and org.count == 2 and org.meta.source == "messages" and org.msg:find("refresh_agenda", 1, true)
    and org.msg:find("BufEnter Autocommands", 1, true) and by_kind.ai_error.msg:find("original ACP reason", 1, true),
    "reload and self-diagnosis preserve distinct errors, autocmd and full trace (#123)")
  check(by_kind.ai_applied and by_kind.ai_dismissed and by_kind.ai_reverted
    and by_kind.ai_reverted.meta.elapsed_sec >= 12 and by_kind.ai_reverted.meta.method == "undo"
    and by_kind.ai_reverted.meta.title == finding.title and by_kind.ai_applied.meta.path == finding.file,
    "Odin apply, rollback timing and dismissal share a finding ID (#122)")
  tel.record_ai_feedback("reverted", { feedback_id = "unpaired" }, "odin", "undo")
  for i = 1, 35 do tel.record_error("ui", "noise " .. i, { traceback = string.rep("x", 1500) }) end
  local function diagnostic()
    return vim.json.decode(tel._build_diagnostic_prompt():match("Telemetry Summary %(JSON%) %-%-%-\n(.*)$"))
  end
  local rows = diagnostic().ai_actions
  local pair = rows[3]
  check(rows[1].pair == "missing_application" and rows[2].action == "ai_dismissed"
    and pair.pair == "matched" and pair.finding_id == finding.feedback_id and pair.session == "analysis-a"
    and pair.turn == 2 and pair.method == "undo" and pair.apply_method == "panel" and pair.elapsed_sec >= 12,
    "#134: retained action chains survive reload and noisy recent events")
  for i = 1, 28 do tel.record_ai_feedback("applied", { feedback_id = tostring(i) }, "odin") end
  rows = diagnostic().ai_actions
  check(#rows == 24 and rows[1].finding_id == "28" and rows[1].pair == "no_revert_observed"
    and #vim.json.encode(rows) <= 8192, "#134: bounded newest-first action window")
end

do
  vim.g.inkstone_telemetry_auto_analyze = false
  tel._reset_for_test()
  vim.cmd("messages clear")
  vim.v.errmsg = ""
  local root = "[Org] Snapshot changed or unreadable: /tmp/inkstone_org/clock.json"
  local wrapped = '[Command Palette] [string "vim/_core/editor"]:480: nvim_exec2(), line 1: Vim:' .. root
  local st = tel._state()
  local before, count = st.meta.new_errors_since, st.stats.module_errors.org or 0
  tel.record_error("org", root, { source = "vim.notify", traceback = "org.lua:3257" })
  local original = tel._events()[#tel._events()]
  tel.record_error("org", wrapped, { source = "vim.notify", traceback = "picker.lua:1789" })
  vim.v.errmsg = wrapped
  tel.poll_runtime_errors()
  vim.v.errmsg = ""
  local copies = original.meta.propagation or {}
  check(st.meta.new_errors_since == before + 1 and st.stats.module_errors.org == count + 1
    and original.msg == root and original.meta.traceback == "org.lua:3257" and #copies == 2
    and copies[1].source == "command_palette" and copies[1].traceback == "picker.lua:1789"
    and copies[2].source == "v_errmsg" and copies[2].msg:find(wrapped, 1, true),
    "notification, command wrapper and v:errmsg count once with all sources (#125)")
  tel.record_error("org", root, { source = "vim.notify", traceback = "org.lua:3317" })
  check(st.stats.module_errors.org == count + 2, "independent call site counts separately (#125)")
  original.ts = original.ts - 10
  tel._events()[#tel._events()].ts = original.ts
  tel.record_error("org", wrapped, { source = "vim.notify", traceback = "picker.lua:1789" })
  check(st.stats.module_errors.org == count + 3, "later command error starts another incident (#125)")
  local body = "E999: independent test error"
  tel.record_error("core", "Error in command line:\n" .. body .. "\nstack traceback:\n\tfile.lua:7", { source = "messages" })
  local event = tel._events()[#tel._events()]
  tel.record_error("core", "v:errmsg: " .. body, { source = "v_errmsg" })
  check(event.meta.propagation and event.meta.propagation[1].source == "v_errmsg"
    and event.msg:find("file.lua:7", 1, true), "short v:errmsg joins the full messages traceback (#125)")
end

-- #156: Archived view interleaves insights and notes strictly by archive time descending.
do
  local st = tel._state()
  local now_t = os.time()
  st.insights[#st.insights + 1] = {
    id = 9901, kind = "improvement", priority = "P1", module = "kaiju",
    title = "较早归档的改进项", evidence = "", detail = "", suggestion = "",
    status = "done", seen_count = 1, created_at = now_t - 300, updated_at = now_t - 100,
  }
  st.notes[#st.notes + 1] = {
    id = 9902, text = "刚刚归档的新笔记", ft = "lua", model = "test", lsp = {},
    ts = now_t - 500, updated_at = now_t, status = "done",
  }
  tel.export_markdown()
  tel.open_panel()
  local pb_s = tel._panel_buf()
  local pw_s = tel._panel_win()
  if not tel._show_archived() then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
  end
  local r_note = find_row_in(pb_s, "刚刚归档的新笔记")
  local r_ins = find_row_in(pb_s, "较早归档的改进项")
  check(r_note ~= nil and r_ins ~= nil and r_note < r_ins,
    string.format("archived view sorts newer note above older insight (#156, note_row=%s ins_row=%s)",
      tostring(r_note), tostring(r_ins)))
  pcall(vim.api.nvim_win_close, pw_s, true)
end

-- #173: Feedback K detail preview with tall wrapped #F1 resolution + short #F2 followup
do
  local st = tel._state()
  local now_t = os.time()
  st.notes[#st.notes + 1] = {
    id = 9903,
    text = "超长详情K预览测试 #173",
    ft = "go",
    model = "default",
    lsp = {},
    ts = now_t - 600,
    updated_at = now_t,
    status = "open",
    resolution = "初始处理: " .. string.rep("已接入状态栏实时动画与全周期轮询追踪", 20),
    followups = {
      {
        id = 1,
        ts = now_t - 300,
        status = "done",
        text = "尝试执行rebuild失败，焦点被占用",
        resolved_at = now_t - 100,
        resolution = string.rep("已修复嵌入式工作区焦点让渡与重启恢复机制说明，含原子计数与RPC兜底。", 35),
      },
      {
        id = 2,
        ts = now_t - 10,
        status = "open",
        text = "仍然失败，日志见:messages",
      },
    },
  }
  tel.export_markdown()
  tel.open_panel()
  if tel._show_archived() then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
  end
  local pb_k = tel._panel_buf()
  local pw_k = tel._panel_win()
  local row_k = find_row_in(pb_k, "超长详情K预览测试 #173")
  check(row_k ~= nil, "found #173 test note in feedback panel")
  if row_k then
    vim.api.nvim_win_set_cursor(pw_k, { row_k, 0 })
    vim.api.nvim_feedkeys("K", "tx", false)
    local pv_w = tel._preview_win()
    check(pv_w ~= nil and vim.api.nvim_win_is_valid(pv_w), "K opened #173 detail preview float")
    if pv_w and vim.api.nvim_win_is_valid(pv_w) then
      local pv_b = vim.api.nvim_win_get_buf(pv_w)
      local lc = vim.api.nvim_buf_line_count(pv_b)
      local w0, wend, skip0 = 0, 0, 0
      vim.api.nvim_win_call(pv_w, function()
        w0 = vim.fn.line("w0")
        wend = vim.fn.line("w$")
        skip0 = vim.fn.winsaveview().skipcol or 0
      end)
      check(vim.wo[pv_w].smoothscroll == true and w0 < lc and wend == lc and skip0 > 0,
        string.format("Feedback K preview keeps tall wrapped #F1 tail visible with #F2 (w0=%d w$=%d lc=%d skip=%d smooth=%s) (#173)",
          w0, wend, lc, skip0, tostring(vim.wo[pv_w].smoothscroll)))
      -- Smooth scroll up with <M-k> reaches top lines, then <M-j> returns to bottom.
      local mk = vim.api.nvim_replace_termcodes("<M-k>", true, false, true)
      local mj = vim.api.nvim_replace_termcodes("<M-j>", true, false, true)
      for _ = 1, 15 do vim.api.nvim_feedkeys(mk, "tx", false) end
      local top_w0, top_skip = 0, 0
      vim.api.nvim_win_call(pv_w, function()
        top_w0 = vim.fn.line("w0")
        top_skip = vim.fn.winsaveview().skipcol or 0
      end)
      check(top_w0 == 1 and top_skip == 0,
        string.format("<M-k> smoothly scrolls #173 preview to top (w0=%d skip=%d) (#173)", top_w0, top_skip))
      for _ = 1, 15 do vim.api.nvim_feedkeys(mj, "tx", false) end
      local bot_w0, bot_end, bot_skip = 0, 0, 0
      vim.api.nvim_win_call(pv_w, function()
        bot_w0 = vim.fn.line("w0")
        bot_end = vim.fn.line("w$")
        bot_skip = vim.fn.winsaveview().skipcol or 0
      end)
      check(bot_w0 == w0 and bot_end == lc and bot_skip == skip0,
        string.format("<M-j> smoothly scrolls #173 preview back to bottom (w0=%d w$=%d skip=%d want_skip=%d) (#173)",
          bot_w0, bot_end, bot_skip, skip0))
    end
  end
  pcall(vim.api.nvim_win_close, pw_k, true)
end

-- 9. Full clear (:InkstoneFeedback! clear requires danger ui.confirm)
local ui_mod_fb = require("inkstone.plugins.ui")
vim.cmd("InkstoneFeedback! clear")
local fcf = ui_mod_fb._active_confirm()
check(fcf ~= nil and vim.wo[fcf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
  ":InkstoneFeedback! clear opens danger ui.confirm")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "tx", false)
check(#tel._state().notes > 0 or #tel._state().insights > 0,
  ":InkstoneFeedback! clear default cancel preserves state")
vim.cmd("InkstoneFeedback! clear")
vim.api.nvim_feedkeys("2", "tx", false)
check(#tel._state().insights == 0 and #tel._state().notes == 0 and #tel._events() == 0,
  ":InkstoneFeedback! clear reset all persisted telemetry state")

acp.stop({ force = true })
vim.fn.delete(tmp_dir, "rf")

io.stdout:write("TELEMETRY E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
