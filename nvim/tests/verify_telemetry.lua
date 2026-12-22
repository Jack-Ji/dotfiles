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

local tmp_dir = vim.fn.tempname()
vim.fn.mkdir(tmp_dir, "p", 0x1ed)
local fb_path = tmp_dir .. "/FEEDBACK.md"

vim.g.inkstone_acp_cmd = {
  "python3",
  tests_dir .. "/mock_acp.py",
}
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

-- 1. User commands registered
check(vim.fn.exists(":InkstoneFeedback") == 2
  and vim.fn.exists(":InkstoneNote") == 2
  and vim.fn.exists(":InkstoneFeedbackAnalyze") == 2
  and vim.fn.exists(":InkstoneFeedbackExport") == 2
  and vim.fn.exists(":InkstoneFeedbackClear") == 2,
  "all :Inkstone* feedback commands registered")

-- 2. Signal capture, vim.notify hook (no recursion), privacy sanitization, and context snapshot
local home = vim.env.HOME or vim.fn.expand("~")
vim.notify("AI simulated error at " .. home .. "/secret/app.lua", vim.log.levels.ERROR)
vim.wait(10, function() return false end)
local st = tel._state()
check(st.meta.new_errors_since == 1, "vim.notify ERROR captured without recursion (got " .. st.meta.new_errors_since .. ")")

local evs = tel._events()
local sanitized = true
for _, e in ipairs(evs) do
  if home ~= "" and home ~= "~" and e.msg:find(home, 1, true) then
    sanitized = false
  end
end
check(sanitized, "home directory path sanitized in telemetry events")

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
check(vim.fn.isdirectory(sdir) == 1 and vim.fn.getfperm(sdir) == "rwxr-xr-x",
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
  "InkstoneFeedbackMenuKey",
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
check(panel_text:find("Progress: Open 3 (bug 1 · imp 1 · note 1) | Done 0 | Wontfix 0 (0% resolved)", 1, true) ~= nil,
  "panel displays Progress repair-progress summary line")
check(panel_text:find("✎ Open Notes (1)", 1, true) ~= nil and panel_text:find("[ ] #1 ", 1, true) ~= nil,
  "panel displays open note with [ ] checkbox")

-- Yank while note is open: MUST include open note
vim.api.nvim_feedkeys("y", "tx", false)
local yanked_open = vim.fn.getreg('"')
check(yanked_open:find("光标跳转有点卡", 1, true) ~= nil, "yank includes open note")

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
  vim.api.nvim_feedkeys("x", "tx", false)
end

local hls_done = collect_panel_hls(pbuf)
check(hls_done["InkstoneFeedbackArchiveTitle"] == true, "panel applied InkstoneFeedbackArchiveTitle after marking done")

local done_bug = nil
for _, it in ipairs(tel._state().insights) do
  if it.kind == "bug" then done_bug = it end
end
check(done_bug ~= nil and done_bug.status == "done", "pressing 'x' in panel marked bug insight as done")

local md_after_done = vim.fn.filereadable(fb_path) == 1 and table.concat(vim.fn.readfile(fb_path), "\n") or ""
check(md_after_done:find("## 已处理 / 暂不处理归档", 1, true) ~= nil
  and md_after_done:find("### [x]", 1, true) ~= nil,
  "FEEDBACK.md updated automatically to archive done bug")

-- 4b. Toggle note status with 'x': open -> done -> wontfix -> open
local function find_panel_row(needle)
  for i, line in ipairs(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)) do
    if line:find(needle, 1, true) then
      return i, line
    end
  end
  return nil, nil
end

local nrow1 = find_panel_row("光标跳转有点卡")
check(nrow1 ~= nil, "found open note row in panel")
vim.api.nvim_win_set_cursor(pwin, { nrow1, 0 })
vim.api.nvim_feedkeys("x", "tx", false)
local nrow_done, line_done = find_panel_row("光标跳转有点卡")
check(tel._state().notes[1].status == "done" and line_done and line_done:find("[✓] #1 [note]", 1, true) ~= nil,
  "pressing 'x' on note marked it done and moved it to Archived with [✓]")
local md_note_done = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_note_done:find("### 已归档体验笔记", 1, true) ~= nil
  and md_note_done:find("- [x] `#1`", 1, true) ~= nil
  and md_note_done:find("已修复 2", 1, true) ~= nil,
  "FEEDBACK.md archived done note with [x] and updated repair progress count")

-- Yank while note is done: MUST omit done note
vim.api.nvim_feedkeys("y", "tx", false)
local yanked_done = vim.fn.getreg('"')
check(yanked_done:find("光标跳转有点卡", 1, true) == nil, "yank omits done note")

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

-- Cycle done -> wontfix -> open
nrow_done = find_panel_row("光标跳转有点卡")
vim.api.nvim_win_set_cursor(pwin, { nrow_done, 0 })
vim.api.nvim_feedkeys("x", "tx", false)
local nrow_wf, line_wf = find_panel_row("光标跳转有点卡")
check(tel._state().notes[1].status == "wontfix" and line_wf and line_wf:find("[-] #1 [note]", 1, true) ~= nil,
  "second 'x' on archived note cycled status to wontfix with [-]")
local md_note_wf = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_note_wf:find("- [-] `#1`", 1, true) ~= nil and md_note_wf:find("暂不处理 1", 1, true) ~= nil,
  "FEEDBACK.md updated wontfix note with [-] and progress count")

vim.api.nvim_win_set_cursor(pwin, { nrow_wf, 0 })
vim.api.nvim_feedkeys("x", "tx", false)
local _, line_reopen = find_panel_row("光标跳转有点卡")
check(tel._state().notes[1].status == "open" and line_reopen and line_reopen:find("[ ] #1 ", 1, true) ~= nil,
  "third 'x' on archived note restored it to open with [ ]")

-- Mark note done again to verify cold reload preserves note status
local nrow_re = find_panel_row("光标跳转有点卡")
vim.api.nvim_win_set_cursor(pwin, { nrow_re, 0 })
vim.api.nvim_feedkeys("x", "tx", false)
check(tel._state().notes[1].status == "done", "re-marked note done before persistence test")

-- 5. Edit (#11), wider 3-line wrapped note input (#9), export ('e'), delete ('D'), close ('q')
local edited_note = tel.edit_note(1, "已修改的体验笔记")
check(edited_note and tel._state().notes[1].text == "已修改的体验笔记", "feedback #11: edit_note updated note text")
local md_after_edit = table.concat(vim.fn.readfile(fb_path), "\n")
check(md_after_edit:find("已修改的体验笔记", 1, true) ~= nil, "feedback #11: FEEDBACK.md updated after edit_note")
local edited_ins = tel.edit_insight(2, "优化快捷键提示文案")
check(edited_ins and table.concat(vim.fn.readfile(fb_path), "\n"):find("优化快捷键提示文案", 1, true) ~= nil,
  "feedback #11: edit_insight updated insight and FEEDBACK.md")

-- Check wider 3-line wrapped vim.ui.input (#9)
vim.o.columns = 120
vim.ui.input({ prompt = "Note", width = 84, height = 3, wrap = true }, function() end)
local iw = vim.api.nvim_get_current_win()
local icfg = vim.api.nvim_win_get_config(iw)
check(icfg.height == 3 and icfg.width >= 80 and vim.wo[iw].wrap == true,
  string.format("feedback #9: wrapped vim.ui.input opened 3-line wide float (w=%s h=%s wrap=%s)", tostring(icfg.width), tostring(icfg.height), tostring(vim.wo[iw].wrap)))
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
vim.wait(40, function() return false end)

-- Verify cold reload preserves note status BEFORE deleting note
tel.flush()
tel._reset_for_test()
tel.load({ reload = true })
check(#tel._state().notes == 1 and tel._state().notes[1].status == "done",
  "cold reload restored note status 'done' from disk")

-- Reopen panel after reload and delete note with 'D'
tel.open_panel()
pbuf = tel._panel_buf()
pwin = tel._panel_win()
local note_row = find_panel_row("已修改的体验笔记")
if note_row then
  vim.api.nvim_win_set_cursor(pwin, { note_row, 0 })
  vim.api.nvim_feedkeys("D", "tx", false)
end
check(#tel._state().notes == 0, "pressing 'D' on note row deleted note")
vim.api.nvim_feedkeys("e", "tx", false)
vim.api.nvim_feedkeys("q", "tx", false)
check(tel._panel_win() == nil, "pressing 'q' closed feedback panel")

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

-- 8. Full clear (:InkstoneFeedbackClear!)
vim.cmd("InkstoneFeedbackClear!")
check(#tel._state().insights == 0 and #tel._state().notes == 0 and #tel._events() == 0,
  ":InkstoneFeedbackClear! reset all persisted telemetry state")

acp.stop({ force = true })
vim.fn.delete(tmp_dir, "rf")

io.stdout:write("TELEMETRY E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
