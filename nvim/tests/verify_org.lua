local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local helpers = dofile(tests_dir .. "/test_helpers.lua")
vim.env.GIT_AUTHOR_NAME = vim.env.GIT_AUTHOR_NAME or "Inkstone Test"
vim.env.GIT_AUTHOR_EMAIL = vim.env.GIT_AUTHOR_EMAIL or "test@inkstone.local"
vim.env.GIT_COMMITTER_NAME = vim.env.GIT_COMMITTER_NAME or "Inkstone Test"
vim.env.GIT_COMMITTER_EMAIL = vim.env.GIT_COMMITTER_EMAIL or "test@inkstone.local"
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local org = require("inkstone.plugins.org")
local parser = org._parser
local sync = org._sync
local outline = require("inkstone.plugins.outline")
local statusline = require("inkstone.plugins.statusline")
local acp = require("inkstone.plugins.acp")

-- Setup isolated temp directories (all mode 0755)
local base = helpers.tempdir()
local notes_dir = base .. "/notes"
local repo_dir = base .. "/repo"
local bare_remote = base .. "/remote.git"
local clone2_dir = base .. "/clone2"
vim.fn.mkdir(notes_dir, "p", 0x1ed)
vim.fn.mkdir(repo_dir, "p", 0x1ed)
vim.fn.mkdir(bare_remote, "p", 0x1ed)

vim.g.inkstone_org_dir = notes_dir
vim.g.inkstone_org_include_repo = true
vim.g.inkstone_org_auto_sync = false
vim.g.inkstone_acp_cmd = helpers.mock_acp_cmd(tests_dir)

-- 1. Consolidated :Org command & Highlight groups
check(vim.fn.exists(":Org") == 2, "consolidated :Org command registered")

for _, hg in ipairs({
  "InkstoneOrgTodo", "InkstoneOrgDoing", "InkstoneOrgWait", "InkstoneOrgDone",
  "InkstoneOrgCancel", "InkstoneOrgPrioA", "InkstoneOrgPrioB", "InkstoneOrgPrioC",
  "InkstoneOrgTag", "InkstoneOrgDate", "InkstoneOrgOverdue", "InkstoneOrgToday",
  "InkstoneOrgCookie", "InkstoneOrgLink", "InkstoneOrgClock",
  "InkstoneOrgHintTodo", "InkstoneOrgHintDoing", "InkstoneOrgHintWait",
  "InkstoneOrgHintDone", "InkstoneOrgHintCancel",
}) do
  local info = vim.api.nvim_get_hl(0, { name = hg, link = false })
  check(type(info) == "table" and (info.fg ~= nil or info.ctermfg ~= nil), "highlight group defined: " .. hg)
end

-- 2. Parser unit tests (fenced code immunity, tasks, dates, cookies, subtree, table, words)
local sample = {
  "# Root Heading",
  "",
  "## TODO [#A] Alpha Task [1/2] :work:ai: @due(" .. parser.today_str(-1) .. ")",
  "- [x] Done sub",
  "- [ ] Open sub",
  "```bash",
  "# not a heading inside fence",
  "- [ ] not a task inside fence",
  "```",
  "",
  "## DOING Beta Task @due(" .. parser.today_str(0) .. ")",
  "参见 [[TargetNote#Section]] 与 src/main.c:42",
  "",
  "## WAIT Gamma Task @sched(" .. parser.today_str(2) .. ")",
  "",
  "| 名称 | 数量 | 说明 |",
  "| :--- | ---: | :---: |",
  "| 苹果 | 12 | 很好吃 |",
  "| banana | 3 | ok |",
}
local parsed = parser.parse_lines(sample, notes_dir .. "/sample.md")
check(#parsed.headings == 4, "fenced code ignored: heading count == 4 (got " .. #parsed.headings .. ")")
check(#parsed.tasks == 5, "fenced code ignored: task count == 5 (got " .. #parsed.tasks .. ")")
check(parsed.tasks[1].state == "TODO" and parsed.tasks[1].priority == "A"
  and parsed.tasks[1].cookie == "1/2" and #parsed.tasks[1].tags == 2
  and parsed.tasks[1].due == parser.today_str(-1),
  "parsed heading task state/prio/cookie/tags/due")
check(#parsed.links == 1 and parsed.links[1].target == "TargetNote" and parsed.links[1].heading == "Section",
  "parsed [[TargetNote#Section]] wiki-link")

-- Date resolution
check(parser.resolve_date_input("today") == parser.today_str(0), "resolve_date_input today")
check(parser.resolve_date_input("tomorrow") == parser.today_str(1), "resolve_date_input tomorrow")
check(parser.resolve_date_input("+3d") == parser.today_str(3), "resolve_date_input +3d")
check(parser.resolve_date_input("+1w") == parser.today_str(7), "resolve_date_input +1w")
check(parser.resolve_date_input("") == "", "resolve_date_input clears on empty")

-- Fold levels ignore code fence
local flevels = parser.compute_fold_levels(sample)
check(flevels[1] == ">1" and flevels[3] == ">2" and flevels[7] == "2",
  "compute_fold_levels respects code fence")

-- Cycle TODO + done stamp + cookie update
local cl1, ch1, st1 = parser.cycle_todo_line("- [ ] task one")
check(ch1 and st1 == "DOING" and cl1 == "- [/] task one", "checkbox cycle [ ] -> [/]")
local cl2, _, st2 = parser.cycle_todo_line(cl1)
check(st2 == "DONE" and cl2:find("@done(", 1, true) ~= nil, "checkbox cycle [/] -> [x] stamps @done")
local cl3, _, st3 = parser.cycle_todo_line(cl2)
check(st3 == "CANCEL" and cl3:find("@done(", 1, true) == nil, "checkbox cycle [x] -> [-] removes @done")
local cl4, _, st4 = parser.cycle_todo_line("## TODO [#B] Title")
check(st4 == "DOING" and cl4 == "## DOING [#B] Title", "heading cycle TODO -> DOING")

-- Priority cycle
local pl1 = parser.cycle_priority_line("## TODO Title")
check(pl1 == "## TODO [#A] Title", "priority cycle none -> [#A]")
local pl2 = parser.cycle_priority_line(pl1)
check(pl2 == "## TODO [#B] Title", "priority cycle [#A] -> [#B]")

-- Cookie recalculation
local ck_lines = vim.deepcopy(sample)
ck_lines[5] = "- [x] Open sub"
local ck_out, ck_changed = parser.update_cookies(ck_lines)
check(ck_changed and ck_out[3]:find("[2/2]", 1, true) ~= nil, "update_cookies updated [1/2] -> [2/2]")

-- Subtree promote/demote & move
local demoted, dem_ok = parser.promote_subtree(sample, 3, 1)
check(dem_ok and demoted[3]:match("^### "), "promote_subtree(+1) demoted heading ## -> ###")
local moved, new_l, mv_ok = parser.move_subtree(sample, 11, -1)
check(mv_ok and moved[3]:find("Beta Task", 1, true) ~= nil and new_l == 3,
  "move_subtree(-1) swapped Beta above Alpha (new_l=" .. tostring(new_l) .. ")")

-- CJK-safe table formatter
local ts, te, tfmt = require("inkstone.plugins.org_table").format_table(sample, 16)
check(ts == 16 and te == 19 and #tfmt == 4, "format_table detected table bounds 16..19")
local w_hdr = vim.fn.strdisplaywidth(tfmt[1])
local w_row = vim.fn.strdisplaywidth(tfmt[3])
local w_en = vim.fn.strdisplaywidth(tfmt[4])
check(w_hdr == w_row and w_row == w_en,
  string.format("format_table aligned CJK + ASCII display widths (%d/%d/%d)", w_hdr, w_row, w_en))

-- format_all_tables: multiple tables + outer-pipe-free + fence/prose immunity
local multi_doc = {
  "说明：a | b 不是表格",
  "",
  "| 项目 | 耗时 |",
  "| --- | ---: |",
  "| 需求评审 | 1h |",
  "| api | 20m |",
  "",
  "```md",
  "| raw | unaligned |",
  "| --- | --- |",
  "| keep | untouched |",
  "```",
  "",
  "标题 | 状态",
  "--- | ---",
  "联调 | 完成",
  "fix | ok",
}
local mfmt, mchanged = require("inkstone.plugins.org_table").format_all_tables(multi_doc)
check(mchanged, "format_all_tables reported changed=true")
check(mfmt[1] == "说明：a | b 不是表格", "format_all_tables left prose with pipe untouched")
check(mfmt[9] == "| raw | unaligned |" and mfmt[11] == "| keep | untouched |",
  "format_all_tables left fenced code block untouched")
check(vim.fn.strdisplaywidth(mfmt[3]) == vim.fn.strdisplaywidth(mfmt[5])
  and vim.fn.strdisplaywidth(mfmt[5]) == vim.fn.strdisplaywidth(mfmt[6]),
  "format_all_tables aligned first CJK table")
check(vim.fn.strdisplaywidth(mfmt[14]) == vim.fn.strdisplaywidth(mfmt[16])
  and vim.fn.strdisplaywidth(mfmt[16]) == vim.fn.strdisplaywidth(mfmt[17]),
  "format_all_tables aligned outer-pipe-free second CJK table")

-- Word count
check(parsed.word_count.words > 15 and parsed.word_count.read_min >= 1,
  "count_words counted CJK + Latin words (" .. parsed.word_count.words .. ")")

-- 3. Live Markdown buffer, highlights, statusline, outline, wiki-link jump & archive
local main_note = notes_dir .. "/sample.md"
vim.fn.writefile(sample, main_note)
vim.cmd("edit " .. vim.fn.fnameescape(main_note))
local mbuf = vim.api.nvim_get_current_buf()
check(vim.bo[mbuf].filetype == "markdown", "opened sample.md as markdown")
local marks = vim.api.nvim_buf_get_extmarks(mbuf, org._org_ns, 0, -1, { details = true })
check(#marks >= 6, "org extmark highlights applied in markdown buffer (count=" .. #marks .. ")")
local sline = statusline.render()
check(sline:find("字", 1, true) ~= nil, "statusline shows markdown word/task badge")

-- Outline renders Markdown heading tree natively
outline.open({ focus = false })
local obuf = nil
for _, w in ipairs(vim.api.nvim_list_wins()) do
  local b = vim.api.nvim_win_get_buf(w)
  if vim.bo[b].filetype == "inkstone_outline" then obuf = b end
end
check(obuf ~= nil, "Outline opened for markdown")
if obuf then
  local otxt = table.concat(vim.api.nvim_buf_get_lines(obuf, 0, -1, false), "\n")
  check(otxt:find("Root Heading", 1, true) ~= nil and otxt:find("Alpha Task", 1, true) ~= nil
    and otxt:find("[H2]", 1, true) ~= nil,
    "Outline rendered native Markdown heading tree")
  outline.close()
end

-- Live toggle TODO + auto cookie update
vim.api.nvim_win_set_cursor(0, { 5, 0 })
org.toggle_todo(mbuf)
check(vim.api.nvim_buf_get_lines(mbuf, 4, 5, false)[1]:find("^%- %[/]") ~= nil, "toggle_todo changed [ ] -> [/]")
org.toggle_todo(mbuf)
check(vim.api.nvim_buf_get_lines(mbuf, 2, 3, false)[1]:find("[2/2]", 1, true) ~= nil,
  "live toggle_todo refreshed parent heading cookie [2/2]")
-- Save sample.md changes so Agenda sees updated state
vim.cmd("write!")

-- Follow [[TargetNote#Section]] creates missing note cleanly & jumps
vim.api.nvim_win_set_cursor(0, { 12, 10 })
org.follow_link()
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
check(vim.api.nvim_get_current_buf() == mbuf and not vim.uv.fs_stat(notes_dir .. "/TargetNote.md"),
  "missing wiki note defaults to Cancel without writing or jumping")
local jumped = org.follow_link()
vim.api.nvim_feedkeys("2", "mx", false)
check(jumped and vim.api.nvim_buf_get_name(0):find("TargetNote.md", 1, true) ~= nil,
  "follow_link created and jumped to missing [[TargetNote]]")

-- Backlinks finder finds reference from sample.md
org.show_backlinks()
local picker = require("inkstone.plugins.picker")
local blp = picker._active()
check(blp ~= nil and #blp.items >= 1, "show_backlinks found backlink to TargetNote")
if blp then picker.close() end

-- 4. Journal, Capture (with code file:line ref) & Dual-Scope Project TODO.md
local code_file = repo_dir .. "/app.c"
vim.system({ "git", "init", "-q" }, { cwd = repo_dir }):wait()
vim.fn.writefile({ "int main() {", "    return 0;", "}" }, code_file)
vim.cmd("edit " .. vim.fn.fnameescape(code_file))
vim.api.nvim_win_set_cursor(0, { 2, 0 })
local cap_path, cap_line = org.capture({ text = "修复返回值", target = "project", prio = "A" })
check(cap_path == repo_dir .. "/TODO.md" and cap_line:find("app.c:2", 1, true) ~= nil
  and cap_line:find("[#A]", 1, true) ~= nil,
  "capture wrote project TODO.md with auto file:line ref & [#A] priority")
org.capture({ text = "全局想法", target = "inbox" })
check(vim.fn.filereadable(notes_dir .. "/inbox.md") == 1, "capture created inbox.md")

local jpath = org.open_journal(0)
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
check(not vim.uv.fs_stat(jpath), "journal creation defaults to Cancel")
vim.cmd("Org journal")
vim.api.nvim_feedkeys("2", "mx", false)
check(vim.fn.filereadable(jpath) == 1 and helpers.check_dir_mode_0755(notes_dir .. "/journal"),
  "open_journal created daily journal with dir mode 0755")

-- 5. Multi-color Agenda Dashboard (dual scope: global + project)
vim.cmd("edit " .. vim.fn.fnameescape(code_file))
org.open_agenda({ scope = "all" })
local abuf = org._agenda_buf()
local awin = org._agenda_win()
check(abuf ~= nil and awin ~= nil and vim.api.nvim_win_is_valid(awin), "OrgAgenda float opened")
local atext = table.concat(vim.api.nvim_buf_get_lines(abuf, 0, -1, false), "\n")
check(atext:find("Overdue", 1, true) ~= nil
  and atext:find("Today", 1, true) ~= nil
  and atext:find("Upcoming", 1, true) ~= nil
  and atext:find("修复返回值", 1, true) ~= nil
  and atext:find("全局想法", 1, true) ~= nil,
  "OrgAgenda aggregated both global notes & project TODO.md across date sections")
local amarks = vim.api.nvim_buf_get_extmarks(abuf, org._agenda_ns, 0, -1, { details = true })
local ahls = {}
for _, m in ipairs(amarks) do
  if m[4] and m[4].hl_group then ahls[m[4].hl_group] = true end
end
check(ahls["InkstoneOrgOverdue"] and ahls["InkstoneOrgToday"] and ahls["InkstoneOrgDate"] and ahls["InkstoneOrgDoing"],
  "OrgAgenda applied multi-color section highlights")

-- Toggle scope f -> global -> project -> all
vim.api.nvim_feedkeys("f", "tx", false)
local ag_global = table.concat(vim.api.nvim_buf_get_lines(abuf, 0, -1, false), "\n")
check(ag_global:find("Scope: GLOBAL", 1, true) ~= nil and ag_global:find("修复返回值", 1, true) == nil,
  "OrgAgenda 'f' filtered to GLOBAL scope")
vim.api.nvim_feedkeys("f", "tx", false)
local ag_proj = table.concat(vim.api.nvim_buf_get_lines(abuf, 0, -1, false), "\n")
check(ag_proj:find("Scope: PROJECT", 1, true) ~= nil and ag_proj:find("修复返回值", 1, true) ~= nil
  and ag_proj:find("全局想法", 1, true) == nil,
  "OrgAgenda 'f' filtered to PROJECT scope")
vim.api.nvim_feedkeys("q", "tx", false)
check(org._agenda_win() == nil, "OrgAgenda closed cleanly with q")

-- 6. Archive subtree
vim.cmd("edit " .. vim.fn.fnameescape(main_note))
vim.api.nvim_win_set_cursor(0, { 3, 0 })
check(org.archive_subtree(), "archive_subtree succeeded")
check(vim.fn.filereadable(notes_dir .. "/archive.md") == 1, "archive.md created")
local arch_txt = table.concat(vim.fn.readfile(notes_dir .. "/archive.md"), "\n")
check(arch_txt:find("Alpha Task", 1, true) ~= nil and arch_txt:find("@archived(", 1, true) ~= nil,
  "archive.md contains archived subtree & @archived stamp")

-- 7. Time Clocking + Persistence
vim.api.nvim_win_set_cursor(0, { 3, 0 })
org.clock_in()
local cbadge = org.status_badge(mbuf)
check(cbadge ~= nil and cbadge.hl == "InkstoneOrgClock" and cbadge.text:find("[CLK ", 1, true) ~= nil,
  "clock_in updated statusline clock badge")
check(helpers.check_dir_mode_0755(org._clock_store_dir()), "inkstone_org dir mode is 0755")
vim.wait(50, function() return false end)
local centry = org.clock_out(true)
check(centry ~= nil and centry.duration_sec >= 1, "clock_out recorded entry")
local reloaded_clock = org._reload_clock()
check(#reloaded_clock.entries >= 1 and reloaded_clock.active == nil, "clock.json persisted across reload")
org.clock_report()
local cr_open = false
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "inkstone_help" then
    cr_open = true
    vim.api.nvim_win_close(w, true)
  end
end
check(cr_open, "clock_report float opened and closed")

-- 8. AI Report & AI Breakdown
local rep_done = false
local rep_res = nil
org.ai_report("weekly", {
  on_done = function(err, res)
    if not err then rep_res = res end
    rep_done = true
  end,
})
vim.wait(4000, function() return rep_done end, 40)
check(rep_done and rep_res and rep_res.lines and table.concat(rep_res.lines, "\n"):find("工作周报", 1, true) ~= nil,
  "OrgAiReport generated Chinese weekly report via ACP")
if rep_res and rep_res.lines then
  local tlines = {}
  for _, l in ipairs(rep_res.lines) do
    if l:sub(1, 1) == "|" then tlines[#tlines + 1] = l end
  end
  local function pipe_cols(line)
    local cols = {}
    local n = vim.fn.strchars(line)
    for i = 0, n - 1 do
      if vim.fn.strcharpart(line, i, 1) == "|" then
        cols[#cols + 1] = vim.fn.strdisplaywidth(vim.fn.strcharpart(line, 0, i))
      end
    end
    return cols
  end
  local aligned = (#tlines == 4)
  local base_w = tlines[1] and vim.fn.strdisplaywidth(tlines[1]) or 0
  local base_p = tlines[1] and table.concat(pipe_cols(tlines[1]), ",") or ""
  for _, tl in ipairs(tlines) do
    if vim.fn.strdisplaywidth(tl) ~= base_w or table.concat(pipe_cols(tl), ",") ~= base_p then
      aligned = false
    end
  end
  check(aligned, "OrgAiReport auto-aligned CJK Markdown table (rows=" .. #tlines .. ", width=" .. base_w .. ", pipes=" .. base_p .. ")")
end
if rep_res and rep_res.win and vim.api.nvim_win_is_valid(rep_res.win) then
  vim.api.nvim_win_close(rep_res.win, true)
end

local bd_done = false
local bd_res = nil
vim.cmd("edit " .. vim.fn.fnameescape(main_note))
vim.api.nvim_win_set_cursor(0, { 3, 0 })
org.ai_breakdown({
  on_done = function(err, res)
    if not err then bd_res = res end
    bd_done = true
  end,
})
vim.wait(4000, function() return bd_done end, 40)
check(bd_done and bd_res and #bd_res.subtasks == 3, "OrgAiBreakdown opened diff preview with 3 subtasks")
if bd_res and bd_res.win and vim.api.nvim_win_is_valid(bd_res.win) then
  vim.api.nvim_feedkeys("a", "tx", false)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  check(table.concat(vim.api.nvim_buf_get_lines(mbuf, 0, -1, false), "\n"):find("梳理核心数据结构", 1, true) == nil,
    "OrgAiBreakdown 'a' + <CR> cancels insertion by default")
  vim.api.nvim_feedkeys("a2", "tx", false)
  vim.wait(80, function() return false end)
  local after_bd = table.concat(vim.api.nvim_buf_get_lines(mbuf, 0, -1, false), "\n")
  check(after_bd:find("梳理核心数据结构", 1, true) ~= nil, "OrgAiBreakdown 'a' + '2' inserted subtasks into buffer")
end

-- 9. Git Two-Way Async Sync (init -> push -> remote edit -> pull/rebase -> status)
vim.system({ "git", "init", "--bare", "-q", "-b", "main" }, { cwd = bare_remote }):wait()
local init_done, init_ok = false, false
sync.init_repo(notes_dir, bare_remote, function(ok)
  init_ok = ok
  init_done = true
end)
vim.wait(4000, function() return init_done end, 40)
check(init_done and init_ok, "OrgSyncInit initialized repo & remote")

local s1_done, s1_ok = false, false
sync.sync(notes_dir, { manual = false }, function(ok)
  s1_ok = ok
  s1_done = true
end)
vim.wait(5000, function() return s1_done end, 40)
check(s1_done and s1_ok, "OrgSync pushed initial notes to bare remote")

-- Second clone makes a remote commit
vim.system({ "git", "clone", "-q", bare_remote, clone2_dir }):wait()
vim.system({ "git", "config", "user.email", "t@example.com" }, { cwd = clone2_dir }):wait()
vim.system({ "git", "config", "user.name", "Test" }, { cwd = clone2_dir }):wait()
vim.fn.writefile({ "# Remote Note", "from device 2" }, clone2_dir .. "/remote.md")
vim.system({ "git", "add", "remote.md" }, { cwd = clone2_dir }):wait()
vim.system({ "git", "commit", "-qm", "remote edit" }, { cwd = clone2_dir }):wait()
vim.system({ "git", "push", "-q", "origin", "main" }, { cwd = clone2_dir }):wait()

-- Local edit + two-way sync pulls remote.md & pushes local.md cleanly!
vim.fn.writefile({ "# Local Note", "from device 1" }, notes_dir .. "/local.md")
local s2_done, s2_ok = false, false
sync.sync(notes_dir, { manual = false }, function(ok)
  s2_ok = ok
  s2_done = true
end)
vim.wait(5000, function() return s2_done end, 40)
check(s2_done and s2_ok
  and vim.fn.filereadable(notes_dir .. "/remote.md") == 1
  and vim.fn.filereadable(notes_dir .. "/local.md") == 1,
  "OrgSync two-way pull+rebase+push preserved both remote.md & local.md")

-- 10. Feedback #1-#8 regression checks
-- #4: <leader>fn mapped & consolidated :Org registered
check(vim.fn.maparg("<Space>fn", "n") ~= "", "feedback #4: <leader>fn mapped")
check(vim.fn.exists(":Org") == 2, "feedback #2/#5: consolidated :Org registered")

-- #3: move_subtree keeps a blank separator line between swapped sibling subtrees
local packed = {
  "# Root",
  "## First",
  "body 1",
  "## Second",
  "body 2",
}
local sw_lines, sw_cursor, sw_ok = parser.move_subtree(packed, 4, -1)
check(sw_ok and sw_lines[2] == "## Second" and sw_lines[3] == "body 2" and sw_lines[4] == "" and sw_lines[5] == "## First" and sw_cursor == 2,
  "feedback #3: move_subtree inserts blank line between adjacent subtrees (got: " .. table.concat(sw_lines, " | ") .. ")")

-- #1 & #2: inline virt_text meaning labels + context-aware cursor line hints
local hbuf = vim.api.nvim_create_buf(true, false)
vim.bo[hbuf].filetype = "markdown"
vim.api.nvim_buf_set_lines(hbuf, 0, -1, false, {
  "## TODO Task Title",
  "- [/] In progress task",
  "- [-] Cancelled task",
  "| A | B |",
  "See [[OtherNote]]",
  "plain prose line",
  "- [/] 正在处理\\",
  "      第二行\\",
  "      第三行",
  "      附注",
  "- [-] 已停止\\\\",
  "      普通说明",
  "- [x] 已完成\\",
  "      最后一行",
})
vim.api.nvim_set_current_buf(hbuf)
org._refresh_buf(hbuf)
local vmarks = vim.api.nvim_buf_get_extmarks(hbuf, org._org_ns, 0, -1, { details = true })
local saw_doing_vt, saw_cancel_vt = false, false
for _, m in ipairs(vmarks) do
  local vt = m[4] and m[4].virt_text and m[4].virt_text[1] and m[4].virt_text[1][1] or ""
  if vt:find("进行中", 1, true) then saw_doing_vt = true end
  if vt:find("已取消", 1, true) then saw_cancel_vt = true end
end
check(saw_doing_vt and saw_cancel_vt, "feedback #1: checkbox virt_text labels show 进行中 and 已取消")
do
  local labels = {}
  for _, mark in ipairs(vmarks) do
    local vt = mark[4].virt_text
    if vt then labels[mark[2] + 1] = vt[1][1] end
  end
  check(not labels[7] and not labels[8] and (labels[9] or ""):find("进行中", 1, true)
    and (labels[11] or ""):find("已取消", 1, true) and not labels[13]
    and (labels[14] or ""):find("已完成", 1, true),
    "Org status labels follow hard breaks to the final title line only (#198 #F3)")
end
local hd_txt, hd_chunks = org._line_hint(hbuf, 1, 0)
local hd_todo_hl = nil
for _, ch in ipairs(hd_chunks or {}) do
  if ch[1] == "待办" then hd_todo_hl = ch[2] end
end
check((hd_txt or ""):find("<Space>nt", 1, true) ~= nil and hd_todo_hl == "InkstoneOrgHintTodo",
  "feedback #2: heading task hint highlights current state with InkstoneOrgHintTodo")

local cb_txt, cb_chunks = org._line_hint(hbuf, 2, 0)
local cb_doing_hl, cb_todo_hl = nil, nil
for _, ch in ipairs(cb_chunks or {}) do
  if ch[1] == "[/]进行" then cb_doing_hl = ch[2] end
  if ch[1] == "[ ]待办" then cb_todo_hl = ch[2] end
end
check(cb_txt ~= nil and cb_txt:find("[/]进行", 1, true) ~= nil
  and cb_txt:find("▶", 1, true) == nil and cb_txt:find("◀", 1, true) == nil
  and cb_doing_hl == "InkstoneOrgHintDoing" and cb_todo_hl == "InkstoneOrgCancel",
  "feedback #2: checkbox hint uses highlight colors without arrows (doing=" .. tostring(cb_doing_hl) .. " todo=" .. tostring(cb_todo_hl) .. ")")
check((org._line_hint(hbuf, 4, 0) or ""):find("<Tab>/<S-Tab>", 1, true) ~= nil, "feedback #27: table hint mentions <Tab>/<S-Tab>")
check((org._line_hint(hbuf, 5, 6) or ""):find("gd", 1, true) ~= nil, "feedback #2: wiki-link hint mentions gd")
check(org._line_hint(hbuf, 6, 0) == nil, "feedback #2: plain prose line stays silent")
vim.api.nvim_buf_delete(hbuf, { force = true })

-- #7: Editing a note INSIDE git-initialized notes_dir MUST still aggregate repo_dir/TODO.md!
vim.cmd("cd " .. vim.fn.fnameescape(repo_dir))
vim.cmd("edit " .. vim.fn.fnameescape(notes_dir .. "/sample.md"))
org.open_agenda({ scope = "all", filter = "修复返回值" })
local abuf2 = org._agenda_buf()
local awin2 = org._agenda_win()
local ag2_txt = abuf2 and table.concat(vim.api.nvim_buf_get_lines(abuf2, 0, -1, false), "\n") or ""
local acfg2 = awin2 and vim.api.nvim_win_get_config(awin2) or {}
local atitle2 = type(acfg2.title) == "string" and acfg2.title or (type(acfg2.title) == "table" and acfg2.title[1][1] or "")
check(ag2_txt:find("修复返回值", 1, true) ~= nil,
  "feedback #7: Agenda aggregates repo_dir/TODO.md even while editing inside git-initialized notes_dir")
check(atitle2:find("Filter: 修复返回值", 1, true) ~= nil,
  "feedback #6: Agenda window title displays active filter ('" .. atitle2 .. "')")
vim.api.nvim_feedkeys("X", "tx", false)
check(org._agenda_filter() == "", "feedback #6: Agenda 'X' clears active filter")

-- #8 / #98: Agenda <Tab> switches to Archived view & displays archived Alpha Task with @src(...)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
local arch_view_txt = table.concat(vim.api.nvim_buf_get_lines(abuf2, 0, -1, false), "\n")
check(org._agenda_mode() == "archived" and arch_view_txt:find("Alpha Task", 1, true) ~= nil,
  "feedback #8/#98: Agenda <Tab> toggled to archived view and displayed Alpha Task")
vim.api.nvim_feedkeys("q", "tx", false)

-- #5: archive_subtree -> unarchive_last reverts BOTH archive.md and source buffer
vim.cmd("edit " .. vim.fn.fnameescape(notes_dir .. "/sample.md"))
local src_before = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
local arch_before = table.concat(vim.fn.readfile(notes_dir .. "/archive.md"), "\n")
vim.api.nvim_win_set_cursor(0, { 3, 0 })
vim.api.nvim_feedkeys(vim.keycode(" nA<CR>"), "mx", false)
check(table.concat(vim.fn.readfile(notes_dir .. "/archive.md"), "\n") == arch_before, "archive defaults to cancel")
vim.api.nvim_feedkeys(" nA2", "mx", false)
local src_mid = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
local arch_mid = table.concat(vim.fn.readfile(notes_dir .. "/archive.md"), "\n")
check(src_mid ~= src_before and arch_mid ~= arch_before and arch_mid:find("@src(", 1, true) ~= nil,
  "feedback #5: archive_subtree stamped @src and modified both files")
vim.api.nvim_feedkeys(vim.keycode(" nU<CR>"), "mx", false)
check(table.concat(vim.fn.readfile(notes_dir .. "/archive.md"), "\n") == arch_mid, "undo archive defaults to cancel")
vim.api.nvim_feedkeys(" nU2", "mx", false)
local src_after = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
local arch_after = table.concat(vim.fn.readfile(notes_dir .. "/archive.md"), "\n")
check(src_after:find("Beta Task", 1, true) ~= nil and arch_after == arch_before,
  "feedback #5: unarchive_last reverted both source buffer and archive.md")

-- :Org help opens compact card
vim.cmd("Org help")
local ohelp_ok = vim.bo[vim.api.nvim_get_current_buf()].filetype == "inkstone_help"
check(ohelp_ok, "feedback #2: :Org help opened reference card")
if ohelp_ok then vim.api.nvim_win_close(0, true) end

-- 11. Batch 4 Org checks (#27, #28, #29, #33, #41, #42, #43, #49, #50, #53)
local st_nl, st_ch = parser.set_state_on_line("- [ ] task", "DOING")
check(st_ch and st_nl == "- [/] task", "org_parser.set_state_on_line switched checkbox to DOING (#50)")
local ck_l1, ck_s1 = parser.add_clock_on_line("- [/] task", 120)
local ck_l2, ck_s2 = parser.add_clock_on_line(ck_l1, 180)
check(ck_s1 == 120 and ck_s2 == 300 and ck_l2:find("@clock(5m)", 1, true) ~= nil,
  "org_parser.add_clock_on_line accumulated durations (" .. ck_l2 .. ") (#33/#50)")
check(parser.smart_newline_template("- [ ] hello") == "- [ ] "
  and parser.smart_newline_template("## TODO parent") == "- [ ] "
  and parser.smart_newline_template("> quote") == "> "
  and parser.smart_newline_template("| a | b |") == "|  |  |"
  and parser.is_table_sep_line("| --- | :---: |") == true
  and parser.is_table_sep_line("| a | b |") == false,
  "org_parser.smart_newline_template & is_table_sep_line work (#16/#27)")
do
  local slash = string.char(92)
  check(parser.smart_newline_template("  + [/] 中文" .. slash .. "  ") == string.rep(" ", 8)
    and parser.smart_newline_template("12. [ ] 任务" .. slash) == string.rep(" ", 8)
    and parser.smart_newline_template("## TODO 标题" .. slash) == string.rep(" ", 8)
    and parser.smart_newline_template("- [ ] 路径" .. slash .. slash) == "- [ ] ",
    "#198: continuation aligns with task text and respects escaped backslashes")
  local path = notes_dir .. "/continuation.md"
  local first = "  - [ ] 第一行" .. slash
  vim.fn.writefile({ first, "- [ ] 独立任务" }, path)
  vim.cmd("edit! " .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.keycode("A<CR>第二行") .. slash .. vim.keycode("<CR>第三行<Esc>"), "tx", false)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  check(vim.deep_equal(lines, { first, "        第二行" .. slash, "        第三行", "- [ ] 独立任务" }),
    "#198: Insert CR preserves the marker and continues one task without nesting: " .. vim.inspect(lines))
  for _, keys in ipairs({ "o", "A<CR>" }) do
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    vim.api.nvim_feedkeys(vim.keycode(keys .. "下一项<Esc>"), "tx", false)
    check(vim.fn.getline(4) == "  - [ ] 下一项" and vim.fn.getline(5) == "- [ ] 独立任务",
      "#198: " .. keys .. " starts a sibling after the final continuation line")
  end
  for _, case in ipairs({
    { "  + [x] 开始", "        结束", "  + [ ] " },
    { "12. [/] 开始", "        结束", "13. [ ] " },
    { "* 开始", "  结束", "* " },
    { "## TODO 开始", "        结束", "- [ ] " },
  }) do
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { case[1] .. slash, case[2] })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.api.nvim_feedkeys(vim.keycode("A<CR>下一项<Esc>"), "tx", false)
    check(vim.fn.getline(3) == case[3] .. "下一项", "#198: restore marker from " .. case[1])
  end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.keycode("o补充<Esc>"), "tx", false)
  check(vim.fn.getline(2) == "        补充", "#198: Normal o uses the same continuation indent")
  vim.cmd("edit!")
end
local tbl_out, _, tbl_col, tbl_ch = require("inkstone.plugins.org_table").table_cell_step({ "| a | b |", "| --- | --- |", "| 1 | 2 |" }, 3, 6, 1)
check(tbl_ch and select(2, tbl_out[3]:gsub("|", "")) == 4 and tbl_col > 0,
  "org_parser.table_cell_step formatted and added column past last cell (#27)")
do
  local plain = vim.api.nvim_create_buf(false, false)
  local function insert_binding(buf)
    return vim.api.nvim_buf_call(buf, function() return vim.fn.maparg("<C-a>", "i", false, true) end)
  end
  local original = insert_binding(plain)
  local nf = notes_dir .. "/line_start.md"
  vim.fn.writefile({ "前行", "  中文任务", "数量 41" }, nf)
  vim.cmd("edit! " .. vim.fn.fnameescape(nf))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.keycode("Aprevious<Esc>jA<C-a>新<Esc>"), "tx", false)
  local actual = vim.api.nvim_get_current_line()
  check(actual == "新  中文任务" and vim.fn.line(".") == 2,
    "#192 Insert Ctrl-A goes to column zero without replaying the previous insertion: " .. actual)
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.api.nvim_feedkeys(vim.keycode("<C-a>"), "tx", false)
  check(vim.api.nvim_get_current_line() == "数量 42", "#192 Markdown normal Ctrl-A still increments numbers")
  for _, line in ipairs({ "  - [ ] 待办", "| 表头 | 内容 |" }) do
    vim.api.nvim_set_current_line(line)
    vim.api.nvim_feedkeys(vim.keycode("A<C-a>新<Esc>"), "tx", false)
    check(vim.api.nvim_get_current_line() == "新" .. line, "#192 Ctrl-A preserves list or table contents: " .. line)
  end
  check(vim.deep_equal(original, insert_binding(plain)), "#192 leaves unrelated buffers alone")
  vim.api.nvim_buf_delete(plain, { force = true })
  org.find_notes()
  local search = picker._active()
  local ui = require("inkstone.plugins.ui")
  local confirm, asked = ui.confirm, false
  ui.confirm = function(msg, _, done)
    asked = msg:find("归档笔记", 1, true) ~= nil
    done(false)
  end
  local binding = search and insert_binding(search.prompt_buf)
  if binding and binding.callback then binding.callback() end
  ui.confirm = confirm
  check(asked and picker._active() == search, "#192 note picker Ctrl-A still asks before archiving")
  if search then picker.close() end
end
-- #101: Normal-mode table <Tab>/<S-Tab> wraps across non-separator rows without extending columns
do
  local t3 = { "| a   | b   |", "| --- | --- |", "| 1   | 2   |", "| 3   | 4   |" }
  local o1, r1, c1 = require("inkstone.plugins.org_table").table_cell_step(t3, 1, 7, 1, { extend_col = false })
  check(r1 == 3 and c1 == 2 and select(2, o1[1]:gsub("|", "")) == 3,
    string.format("Normal <Tab> from header last col skips sep to row 3 cell 1 without adding col (r=%d c=%d) (#101)", r1, c1))
  local o2, r2, c2 = require("inkstone.plugins.org_table").table_cell_step(t3, 3, 7, 1, { extend_col = false })
  check(r2 == 4 and c2 == 2 and select(2, o2[3]:gsub("|", "")) == 3,
    string.format("Normal <Tab> from row 3 last col moves to row 4 cell 1 (r=%d c=%d) (#101)", r2, c2))
  local o3, r3, c3 = require("inkstone.plugins.org_table").table_cell_step(t3, 4, 7, 1, { extend_col = false })
  check(r3 == 1 and c3 == 2 and select(2, o3[4]:gsub("|", "")) == 3,
    string.format("Normal <Tab> from last row last col wraps to row 1 cell 1 (r=%d c=%d) (#101)", r3, c3))
  local o4, r4, c4 = require("inkstone.plugins.org_table").table_cell_step(t3, 3, 2, -1, { extend_col = false })
  check(r4 == 1 and c4 > 5 and select(2, o4[1]:gsub("|", "")) == 3,
    string.format("Normal <S-Tab> from row 3 cell 1 skips sep to row 1 last col (r=%d c=%d) (#101)", r4, c4))

  local nf = notes_dir .. "/normal_tab_tbl.md"
  vim.fn.writefile({ "| a   | b   |", "| --- | --- |", "| 1   | 2   |", "| 3   | 4   |" }, nf)
  vim.cmd("edit! " .. vim.fn.fnameescape(nf))
  vim.api.nvim_win_set_cursor(0, { 3, 7 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
  local npos = vim.api.nvim_win_get_cursor(0)
  local nline = vim.api.nvim_buf_get_lines(0, 2, 3, false)[1] or ""
  check(npos[1] == 4 and npos[2] == 2 and select(2, nline:gsub("|", "")) == 3,
    string.format("Real Normal <Tab> on last col moved to next row cell 1 without adding col (pos=%d:%d line=%s) (#101)",
      npos[1], npos[2], vim.inspect(nline)))
end
local dcands = parser.date_candidates("to")
check(vim.tbl_contains(dcands, "today") and vim.tbl_contains(dcands, "tomorrow")
  and not vim.tbl_contains(parser.date_candidates(""), "+1x"),
  "org_parser.date_candidates contains only supported date formats (#17/#28)")
local dv_ok, _, dv_msg = org._validate_date_preview("today")
local dv_bad = org._validate_date_preview("+1x")
check(dv_ok == true and dv_msg:find("合法", 1, true) ~= nil and dv_bad == false,
  "org._validate_date_preview validates legal and illegal dates in real time (#17)")
local h_todo = vim.api.nvim_get_hl(0, { name = "InkstoneOrgHintTodo", link = false })
check(h_todo.bg == nil and h_todo.bold == true,
  "InkstoneOrgHintTodo uses bold foreground with no background pill (#41)")
local gmaps = {}
for _, m in ipairs(vim.api.nvim_get_keymap("n")) do gmaps[m.lhs] = true end
check(not gmaps[" nU"] and not gmaps[" ni"] and not gmaps[" ns"] and gmaps[" no"] == true and gmaps[" nS"] == true,
  "buffer-only <leader>nU/<leader>ni/<leader>ns removed from global keymaps while <leader>no/<leader>nS are global (#11/#33/#55)")
local ssh_hint = sync._format_sync_error("git@git.sr.ht: Permission denied (publickey).")
check(ssh_hint:find("ssh-add -l", 1, true) ~= nil, "org_sync._format_sync_error attaches SSH hint (#26)")

-- Verify unarchive_last refuses to restore a second time when archive.md no longer has the record (#10)
vim.cmd("edit " .. vim.fn.fnameescape(notes_dir .. "/sample.md"))
local src_u0 = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
vim.api.nvim_win_set_cursor(0, { 3, 0 })
org.archive_subtree()
-- Remove archived line from archive.md to simulate already-reverted/deleted archive record
vim.fn.writefile({ "# Archive", "" }, notes_dir .. "/archive.md")
local un_ok = org.unarchive_last()
check(un_ok == false, "unarchive_last refuses duplicate restore when archive.md entry is missing (#10)")
vim.fn.writefile({ "# Archive", "" }, notes_dir .. "/archive.md")
org.unarchive_last()

-- Verify Agenda 'a' archives & refreshes immediately even when source file is open in a buffer (#9)
local ag_src = notes_dir .. "/ag_refresh.md"
vim.fn.writefile({ "# Ag Refresh", "## TODO Disappear Now", "detail" }, ag_src)
vim.cmd("edit " .. vim.fn.fnameescape(ag_src))
org.open_agenda({ mode = "active", scope = "all", filter = "Disappear Now" })
local ag_b = org._agenda_buf()
local ag_row = nil
for i, l in ipairs(vim.api.nvim_buf_get_lines(ag_b, 0, -1, false)) do
  if l:find("TODO", 1, true) and l:find("Disappear Now", 1, true) then ag_row = i; break end
end
check(ag_row ~= nil, "agenda displays Disappear Now before archiving (#9)")
if ag_row then
  vim.api.nvim_win_set_cursor(org._agenda_win(), { ag_row, 0 })
  local ui_mod = require("inkstone.plugins.ui")
  vim.api.nvim_feedkeys("a", "tx", false)
  check(ui_mod._active_confirm() ~= nil, "agenda 'a' opens ui.confirm even without UI")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  local still_before = table.concat(vim.api.nvim_buf_get_lines(ag_b, 0, -1, false), "\n")
  check(still_before:find("Disappear Now", 1, true) ~= nil, "agenda 'a' default cancel keeps task unarchived")
  vim.api.nvim_feedkeys("a2", "tx", false)
  local ag_after_lines = vim.api.nvim_buf_get_lines(ag_b, 0, -1, false)
  local still_has_task = false
  for _, l in ipairs(ag_after_lines) do
    if l:find("TODO", 1, true) and l:find("Disappear Now", 1, true) then still_has_task = true end
  end
  check(not still_has_task, "agenda 'a' refreshed and removed archived open-buffer task (#9)")
  vim.api.nvim_feedkeys(vim.keycode("j<Down>k<Up>"), "mx", false)
  check(vim.api.nvim_get_current_line() == "  (none)", "empty Agenda sections are selectable (#111 F1)")
  vim.api.nvim_feedkeys(vim.keycode("ta<CR>"), "mx", false)
  check(org._agenda_win() == vim.api.nvim_get_current_win() and vim.api.nvim_get_current_line() == "  (none)",
    "empty section ignores task mutations and open (#111 F1)")
  vim.api.nvim_feedkeys("X", "mx", false)
  check(vim.api.nvim_get_current_line():match("^  %[[GP]%] ") or vim.api.nvim_get_current_line() == "  (none)",
    "clearing filter restores an Agenda item (#111)")
end
if org._agenda_win() then vim.api.nvim_win_close(org._agenda_win(), true) end

-- Verify DOING task past @sched appears under Active directly after Overdue (#42, #43)
local b4_path = notes_dir .. "/batch4.md"
vim.fn.writefile({
  "# Batch 4",
  "## DOING Active overdue sched :work:",
  "  @sched(" .. parser.today_str(-2) .. ")",
}, b4_path)
org.open_agenda({ mode = "active", scope = "all", filter = "" })
local ab4 = table.concat(vim.api.nvim_buf_get_lines(org._agenda_buf(), 0, -1, false), "\n")
local p_over = ab4:find("● Overdue", 1, true)
local p_act = ab4:find("! Active", 1, true)
local p_tod = ab4:find("▸ Today", 1, true)
check(p_over and p_act and p_tod and p_over < p_act and p_act < p_tod,
  "Agenda orders Overdue -> Active -> Today (#43)")
local tags_db = org.collect_all_tags(0)
check(vim.tbl_contains(tags_db, "work"), "org.collect_all_tags indexed :work: tag (#29)")
if org._agenda_win() then vim.api.nvim_win_close(org._agenda_win(), true) end

-- Verify clock_in() uses the actual cursor row (not line 1) and <60s clock_out reverts state
local ck_path = notes_dir .. "/clock_row.md"
vim.fn.writefile({
  "- [ ] Line 1 untouched",
  "",
  "- [ ] Line 3 clock target",
}, ck_path)
vim.cmd("edit " .. vim.fn.fnameescape(ck_path))
vim.api.nvim_win_set_cursor(0, { 3, 0 })
local cact = org.clock_in()
local ck_lines_mid = vim.api.nvim_buf_get_lines(0, 0, -1, false)
check(cact ~= nil and cact.lnum == 3
  and ck_lines_mid[1] == "- [ ] Line 1 untouched"
  and ck_lines_mid[3] == "- [/] Line 3 clock target",
  "clock_in() clocked actual cursor row 3 and left row 1 untouched")
org.clock_out(true)
local ck_lines_after = vim.api.nvim_buf_get_lines(0, 0, -1, false)
check(ck_lines_after[3] == "- [ ] Line 3 clock target",
  "clock_out() within 60s reverted row 3 back to TODO")

do
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 2, -1, false, {
    "- [/] 计时任务\\", "      中间行\\", "      末行 @clock(2m)", "      保留说明",
  })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  org.set_deadline("+3d")
  org.set_schedule("today")
  org.toggle_todo(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local task = org._parser.parse_lines(lines, ck_path).tasks[2]
  check(lines[3] == "- [x] 计时任务\\" and lines[4] == "      中间行\\"
    and lines[5]:find("@done(", 1, true) and task.done == org._parser.today_str(0)
    and task.due == org._parser.today_str(3) and task.sched == org._parser.today_str(0),
    "Multiline state and dates round-trip on the last title line (#198 #F3)")
  org.toggle_todo(buf)
  org.set_schedule("")
  local active = org.clock_in()
  if active then active.started_at = os.time() - 60 end
  org.clock_out(true)
  vim.cmd("write")
  lines = vim.fn.readfile(ck_path)
  check(active and lines[3] == "- [/] 计时任务\\" and lines[5]:find("@clock(3m", 1, true)
    and vim.fn.count(lines[5], "@clock") == 1 and not lines[5]:find("@done", 1, true)
    and not lines[5]:find("@sched", 1, true) and lines[6] == "      保留说明",
    "Clock accumulates on disk without stale done or schedule tags (#198 #F3)")
  local heading = { "## TODO 标题\\", "        末行", "正文" }
  org._parser.edit_task(heading, 1, org._parser.cycle_todo_line)
  check(heading[1] == "## DOING 标题\\" and heading[2] == "         末行"
    and org._parser.task_title_end(heading, 1) == 2, "Heading state width keeps continuation aligned (#198 #F3)")
end

-- #43: Normal 'O' on TODO heading / table header inserts plain empty line above
local org_dir_t = org._org_dir()
local o_test_file = org_dir_t .. "/o_above_test.md"
vim.fn.writefile({
  "# TODO Parent Heading",
  "- [ ] child task",
  "| Col1 | Col2 |",
  "| --- | --- |",
  "| a | b |",
}, o_test_file)
vim.cmd("edit " .. vim.fn.fnameescape(o_test_file))
local obuf = vim.api.nvim_get_current_buf()
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_feedkeys("O", "tx", false)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
local l1_after = vim.api.nvim_buf_get_lines(obuf, 0, 1, false)[1]
check(l1_after == "", "Normal 'O' on TODO heading inserts empty line above, not '- [ ] ' (#43, got " .. vim.inspect(l1_after) .. ")")

-- Restore original lines and test 'O' on table header
vim.api.nvim_buf_set_lines(obuf, 0, -1, false, {
  "# TODO Parent Heading",
  "- [ ] child task",
  "| Col1 | Col2 |",
  "| --- | --- |",
  "| a | b |",
})
vim.api.nvim_win_set_cursor(0, { 3, 0 })
vim.api.nvim_feedkeys("O", "tx", false)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
local lt_after = vim.api.nvim_buf_get_lines(obuf, 2, 3, false)[1]
check(lt_after == "", "Normal 'O' on table header inserts empty line above, not table row (#43, got " .. vim.inspect(lt_after) .. ")")

-- #35 & #36: archive_subtree records undo seq; Agenda archive 'u' restores at original position without extra blank line
local a_test_file = org_dir_t .. "/restore_pos.md"
vim.fn.writefile({
  "# Top Note",
  "",
  "## TODO Middle Task @due(" .. org._parser.today_str(0) .. ")",
  "- [ ] subitem",
  "## Bottom Section",
}, a_test_file)
vim.cmd("edit! " .. vim.fn.fnameescape(a_test_file))
local abuf = vim.api.nvim_get_current_buf()
vim.api.nvim_win_set_cursor(0, { 3, 0 })
org.archive_subtree()
local top_rec = org._archive_undo_top()
check(top_rec ~= nil and top_rec.undo_seq_before ~= nil and top_rec.undo_seq_after ~= nil,
  "archive_subtree captured undo_seq_before/after (#35)")
local midx, mrec = org._find_undo_archive_match(abuf, top_rec.undo_seq_after, top_rec.undo_seq_before)
check(midx ~= nil and mrec == top_rec, "_find_undo_archive_match detects undoing an archive (#35)")
org.open_agenda()
local aw = org._agenda_win()
local ab = org._agenda_buf()
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
local r_row = nil
for i, l in ipairs(vim.api.nvim_buf_get_lines(ab, 0, -1, false)) do
  if l:find("Middle Task", 1, true) then r_row = i; break end
end
if r_row then
  vim.api.nvim_win_set_cursor(aw, { r_row, 0 })
  vim.api.nvim_feedkeys("u2", "tx", false)
end
vim.api.nvim_feedkeys("q", "tx", false)
local restored_lines = vim.api.nvim_buf_get_lines(abuf, 0, -1, false)
check(restored_lines[3] and restored_lines[3]:find("Middle Task", 1, true) ~= nil
  and restored_lines[4] == "- [ ] subitem"
  and restored_lines[5] == "## Bottom Section",
  "Agenda archive 'u' restored subtree to exact original line with no extra blank line (#36/#83, got " .. vim.inspect(restored_lines) .. ")")

-- #20 (#F3/#F5): Unified OR/AND for BOTH keywords and tags (space=OR, comma=AND, :prefix=tag)
check(org._matches_agenda_filter("deploy fix", "deploy backend", {}) == true,
  "space-separated keywords are OR (matches deploy) (#20 #F5)")
check(org._matches_agenda_filter("deploy fix", "fix bug", {}) == true,
  "space-separated keywords are OR (matches fix) (#20 #F5)")
check(org._matches_agenda_filter("deploy fix", "other task", {}) == false,
  "space-separated keywords reject unmatched text (#20 #F5)")
check(org._matches_agenda_filter("deploy,fix", "deploy and fix", {}) == true,
  "comma-separated keywords are AND (matches both) (#20 #F5)")
check(org._matches_agenda_filter("deploy, fix", "deploy only", {}) == false,
  "comma-separated keywords are AND (rejects missing term) (#20 #F5)")
check(org._matches_agenda_filter(":work deploy", "deploy backend", { "personal" }) == true,
  "space-separated tag OR keyword matches keyword alone (#20 #F5)")
check(org._matches_agenda_filter(":work deploy", "other task", { "work" }) == true,
  "space-separated tag OR keyword matches tag alone (#20 #F5)")
check(org._matches_agenda_filter(":work,deploy", "deploy backend", { "work" }) == true,
  "comma-separated tag AND keyword matches both (#20 #F5)")
check(org._matches_agenda_filter(":work,deploy", "deploy backend", { "personal" }) == false,
  "comma-separated tag AND keyword rejects missing tag (#20 #F5)")
check(org._matches_agenda_filter("deploy,:work", "other task", { "work" }) == false,
  "comma-separated keyword AND tag rejects missing keyword (#20 #F5)")
check(org._matches_agenda_filter(":work :urgent", "task", { "work" }) == true,
  "space-separated multi-tag filter is OR (matches work only) (#20 #F3)")
check(org._matches_agenda_filter(":work :urgent", "task", { "urgent" }) == true,
  "space-separated multi-tag filter is OR (matches urgent only) (#20 #F3)")
check(org._matches_agenda_filter(":work :urgent", "task", { "personal" }) == false,
  "space-separated multi-tag filter rejects unrelated tags (#20 #F3)")
check(org._matches_agenda_filter(":work,:urgent", "task", { "work", "urgent" }) == true,
  "comma-separated multi-tag filter is AND (matches both) (#20 #F3)")
check(org._matches_agenda_filter(":work,:urgent", "task", { "work" }) == false,
  "comma-separated multi-tag filter is AND (rejects missing tag) (#20 #F3)")
check(org._matches_agenda_filter(":work, :urgent", "task", { "work", "urgent" }) == true,
  "comma+space multi-tag filter is AND (#20 #F3)")
check(org._matches_agenda_filter(":work，:urgent", "task", { "work", "urgent" }) == true,
  "fullwidth comma multi-tag filter is AND (#20 #F3)")
check(org._matches_agenda_filter(":work,urgent", "urgent task", { "work" }) == true,
  ":work,urgent matches tag 'work' AND keyword 'urgent' (#20 #F5)")
check(org._matches_agenda_filter(":work,urgent", "task", { "work", "urgent" }) == false,
  ":work,urgent treats unprefixed 'urgent' strictly as keyword (#20 #F5)")
check(org._matches_agenda_filter(":work,deploy :personal,review", "weekly review", { "personal" }) == true,
  "(work AND deploy) OR (personal AND review) matches second group (#20 #F5)")
check(org._matches_agenda_filter(":work,deploy :personal,review", "deploy only", { "personal" }) == false,
  "(work AND deploy) OR (personal AND review) rejects cross-group match (#20 #F5)")
check(org._matches_agenda_filter(":work:urgent", "item", { "work", "urgent" }) == true,
  "compact :work:urgent filter is AND (#20 #F3)")

local mt_file = org_dir_t .. "/multi_tag_agenda.md"
vim.fn.writefile({
  "# Multi Tag",
  "## TODO Both Tags :work:urgent:",
  "## TODO Only Work :work:",
  "## TODO Only Personal :personal:",
}, mt_file)
org.open_agenda({ mode = "active", scope = "all", filter = ":work :urgent" })
local mt_or = table.concat(vim.api.nvim_buf_get_lines(org._agenda_buf(), 0, -1, false), "\n")
check(mt_or:find("Both Tags", 1, true) ~= nil and mt_or:find("Only Work", 1, true) ~= nil and mt_or:find("Only Personal", 1, true) == nil,
  "Agenda OR filter ':work :urgent' shows Both & Only Work, excludes Only Personal (#20 #F3)")
if org._agenda_win() then vim.api.nvim_win_close(org._agenda_win(), true) end

org.open_agenda({ mode = "active", scope = "all", filter = ":work,:urgent" })
local mt_and = table.concat(vim.api.nvim_buf_get_lines(org._agenda_buf(), 0, -1, false), "\n")
check(mt_and:find("Both Tags", 1, true) ~= nil and mt_and:find("Only Work", 1, true) == nil,
  "Agenda AND filter ':work,:urgent' shows only Both Tags (#20 #F3)")
if org._agenda_win() then vim.api.nvim_win_close(org._agenda_win(), true) end

-- #92: Agenda 'K' detail float sits adjacent to cursor and displays complete task body + @clock
local dt_file = org_dir_t .. "/detail_k_test.md"
vim.fn.writefile({
  "# Detail Project",
  "## TODO Detailed Task @due(" .. org._parser.today_str(0) .. ") @clock(25m) :work:",
  "First paragraph explaining task details.",
  "- [ ] sub step one",
  "- [x] sub step two",
  "## TODO 多行标题 @due(" .. org._parser.today_str(0) .. ")\\",
  "        标题续行\\",
  "        标题末行",
  "说明段落",
  "  + [/] 多行检查\\",
  "        检查续行 @clock(12m)",
  "    检查说明",
  "  - [ ] 同级任务",
  "### WAIT 等待反馈\\",
  "         明天复查",
  "1. [x] 已核对\\",
  "       第二步\\",
  "       第三步 @done(2026-12-01)",
  "       普通说明",
  "- [-] 已取消\\",
  "      取消原因",
  "```",
  "- [ ] 示例",
  "```",
  "## TODO Next Task",
}, dt_file)
org.open_agenda({ mode = "active", scope = "all", filter = "" })
local dw = org._agenda_win()
local db = org._agenda_buf()
local drow = nil
for i, l in ipairs(vim.api.nvim_buf_get_lines(db, 0, -1, false)) do
  if l:find("Detailed Task", 1, true) then drow = i; break end
end
check(drow ~= nil, "found Detailed Task row in Agenda (#92)")
if drow then
  vim.api.nvim_win_set_cursor(dw, { drow, 0 })
  vim.api.nvim_feedkeys("K", "tx", false)
  local pw = org._agenda_preview_win()
  check(pw ~= nil and vim.api.nvim_win_is_valid(pw), "Agenda K opened task detail float (#92)")
  if pw and vim.api.nvim_win_is_valid(pw) then
    local pt = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(pw), 0, -1, false), "\n")
    check(pt:find("First paragraph explaining task details", 1, true) ~= nil
      and pt:find("sub step one", 1, true) ~= nil
      and pt:find("@clock(25m)", 1, true) ~= nil,
      "Agenda K detail float displays full body, subtasks, and @clock metadata (#92)")
    local sp = vim.fn.screenpos(dw, drow, 1)
    local cur_sr = (sp and sp.row and sp.row > 0) and (sp.row - 1) or (vim.api.nvim_win_get_position(dw)[1] + 1 + (drow - vim.fn.line("w0", dw)))
    local fpos = vim.api.nvim_win_get_position(pw)
    local fh = vim.api.nvim_win_get_height(pw)
    check(fpos[1] == cur_sr + 1 or (fpos[1] + fh + 2) == cur_sr,
      string.format("Agenda K detail float is adjacent to cursor row (float=%d h=%d cur_sr=%d) (#92)", fpos[1], fh, cur_sr))
    check(vim.w[pw].inkstone_scroll_hint == "<M-h/j/k/l>",
      "Agenda K detail float sets <M-h/j/k/l> scroll hint (#93/#94/#151)")
    local mj_map = vim.fn.maparg("<M-j>", "n", false, true)
    local mk_map = vim.fn.maparg("<M-k>", "n", false, true)
    check(mj_map ~= nil and mj_map.buffer == 1 and mk_map ~= nil and mk_map.buffer == 1,
      "Agenda binds <M-j>/<M-k> via ui.attach_preview_scroll (#93)")
  end
  -- #95 #F1/#F2: <Esc> and q close Agenda detail float first without closing Agenda
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
  check(org._agenda_preview_win() == nil and org._agenda_win() ~= nil and vim.api.nvim_win_is_valid(org._agenda_win()),
    "<Esc> closes Agenda detail float without exiting Agenda (#95 #F1)")
  vim.api.nvim_feedkeys("K", "tx", false)
  check(org._agenda_preview_win() ~= nil, "re-opened Agenda detail float before q test (#95 #F2)")
  vim.api.nvim_feedkeys("q", "tx", false)
  check(org._agenda_preview_win() == nil and org._agenda_win() ~= nil and vim.api.nvim_win_is_valid(org._agenda_win()),
    "q closes Agenda detail float without exiting Agenda (#95 #F2)")
  vim.api.nvim_feedkeys("K", "tx", false)
  check(org._agenda_preview_win() ~= nil, "re-opened Agenda detail float before K toggle")
  vim.api.nvim_feedkeys("K", "tx", false)
  check(org._agenda_preview_win() == nil, "pressing K again closes forced task detail float (#92)")
end
do
  local function detail(title)
    for i, line in ipairs(vim.api.nvim_buf_get_lines(db, 0, -1, false)) do
      if line:find(title, 1, true) then
        vim.api.nvim_win_set_cursor(dw, { i, 0 })
        vim.api.nvim_feedkeys("K", "tx", false)
        local win = org._agenda_preview_win()
        if not win then break end
        local buf = vim.api.nvim_win_get_buf(win)
        local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        local colors = {}
        local ns = vim.api.nvim_get_namespaces().InkstoneOrgAgendaPreview
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
          colors[vim.trim(lines[mark[2] + 1])] = mark[4].hl_group
        end
        vim.api.nvim_feedkeys("K", "tx", false)
        return table.concat(lines, "\n"), colors
      end
    end
    return ""
  end
  local heading, colors = detail("多行标题")
  check(colors and colors["+ [/] 多行检查\\"] == "InkstoneOrgDoing"
    and colors["检查续行 @clock(12m)"] == "InkstoneOrgDoing"
    and colors["- [ ] 同级任务"] == "InkstoneOrgTodo" and not colors["检查说明"],
    "Agenda K colors checkbox continuations without bleeding into notes or siblings")
  check(colors and colors["### WAIT 等待反馈\\"] == "InkstoneOrgWait"
    and colors["明天复查"] == "InkstoneOrgWait" and colors["1. [x] 已核对\\"] == "InkstoneOrgDone"
    and colors["第二步\\"] == "InkstoneOrgDone" and colors["第三步 @done(2026-12-01)"] == "InkstoneOrgDone"
    and colors["取消原因"] == "InkstoneOrgCancel" and not colors["普通说明"] and not colors["- [ ] 示例"],
    "Agenda K colors nested multiline headings and numbered tasks while skipping prose and code")
  check(heading:find("\n多行标题\n标题续行\n标题末行\n@due(", 1, true)
    and heading:find("说明段落", 1, true) and vim.fn.count(heading, "标题续行") == 1,
    "Agenda K renders multiline headings before metadata exactly once (#198 #F2)")
  local box = detail("多行检查")
  check(box:find("\n多行检查\n检查续行\n@clock(12m)\n所属:", 1, true) and vim.fn.count(box, "检查续行") == 1
    and box:find("检查说明", 1, true) and not box:find("同级任务", 1, true),
    "Agenda K separates checkbox continuations from notes and siblings (#198 #F2)")
  local original = vim.fn.readfile(dt_file)
  vim.api.nvim_feedkeys("t2", "tx", false)
  local changed = vim.fn.readfile(dt_file)
  check(changed[10] == "  + [x] 多行检查\\" and changed[11]:find("@done(", 1, true),
    "Agenda writes completion to the final line (#198 #F3)")
  vim.api.nvim_feedkeys("u2", "tx", false)
  check(vim.deep_equal(original, vim.fn.readfile(dt_file)), "Agenda undo restores all task lines (#198 #F3)")
end
if org._agenda_win() then vim.api.nvim_win_close(org._agenda_win(), true) end

-- #97/#F1: Real Insert-mode <CR> mid-cell in Markdown table (normal + indented) and after reload
do
  local tbl_file = org_dir_t .. "/table_cr_test.md"
  vim.fn.writefile({
    "| Name | Note |",
    "| --- | --- |",
    "| foo | bar |",
    "",
    "  | A | B |",
    "  | - | - |",
    "  | 1 | 2 |",
  }, tbl_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(tbl_file))
  -- Simulate :InkstoneReload re-attaching an already-open markdown buffer
  org.setup()
  local tb = vim.api.nvim_get_current_buf()
  -- Real Insert mode <CR> mid-cell on data row ("| foo | bar |" col 3) and type "hello"
  vim.api.nvim_win_set_cursor(0, { 3, 3 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("i<CR>hello<Esc>", true, false, true), "tx", false)
  local tl = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
  check(#tl == 8 and tl[3]:find("foo", 1, true) ~= nil and tl[3]:find("bar", 1, true) ~= nil
    and parser.is_table_line(tl[4]) and tl[4]:find("hello", 1, true) ~= nil,
    string.format("real Insert <CR> mid-cell appended row and typed into cell 1 (lines=%d r4=%s) (#97 #F1)",
      #tl, vim.inspect(tl[4])))
  -- Real Insert mode <CR> mid-cell on indented table data row preserves indentation
  vim.api.nvim_win_set_cursor(0, { 8, 5 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("i<CR>x<Esc>", true, false, true), "tx", false)
  local tl_ind = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
  check(#tl_ind == 9 and (tl_ind[9] or ""):sub(1, 2) == "  " and (tl_ind[9] or ""):find("x", 1, true) ~= nil,
    string.format("real Insert <CR> preserves table indentation (r9=%s) (#97 #F1)", vim.inspect(tl_ind[9])))
  -- Header row mid-cell Insert <CR> inserts below separator row
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("i<CR><Esc>", true, false, true), "tx", false)
  local tl2 = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
  check(#tl2 == 10 and parser.is_table_sep_line(tl2[2]) and parser.is_table_line(tl2[3])
    and tl2[3]:find("foo", 1, true) == nil,
    string.format("real Insert <CR> mid-cell on header inserted below separator (r3=%s) (#97 #F1)", vim.inspect(tl2[3])))
end

-- #101 #F1: Normal-mode <CR> in Markdown table jumps to cell 1 of next non-separator row
do
  local ret_file = org_dir_t .. "/table_ret_test.md"
  vim.fn.writefile({
    "| Col1 | Col2 |",
    "| --- | --- |",
    "| a1 | a2 |",
    "| b1 | b2 |",
    "",
    "plain line 1",
    "plain line 2",
  }, ret_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(ret_file))
  local rb = vim.api.nvim_get_current_buf()
  local tc_cr = vim.api.nvim_replace_termcodes("<CR>", true, false, true)
  -- Header cell 2 -> skips separator -> row 3 cell 1
  vim.api.nvim_win_set_cursor(0, { 1, 8 })
  vim.api.nvim_feedkeys(tc_cr, "tx", false)
  local p1 = vim.api.nvim_win_get_cursor(0)
  check(p1[1] == 3 and p1[2] == 2,
    string.format("Normal <CR> on header skips separator to row 3 cell 1 (got %d,%d) (#101 #F1)", p1[1], p1[2]))
  -- Row 3 cell 2 -> row 4 cell 1 without mutating columns/rows
  vim.api.nvim_win_set_cursor(0, { 3, 10 })
  vim.api.nvim_feedkeys(tc_cr, "tx", false)
  local p2 = vim.api.nvim_win_get_cursor(0)
  local rlines = vim.api.nvim_buf_get_lines(rb, 0, -1, false)
  local _, pipes = (rlines[1] or ""):gsub("|", "")
  check(p2[1] == 4 and p2[2] == 2 and #rlines == 7 and pipes == 3,
    string.format("Normal <CR> moves to next row cell 1 without adding rows/cols (got %d,%d len=%d pipes=%d) (#101 #F1)", p2[1], p2[2], #rlines, pipes))
  -- Last row exits table to line 5 (blank line below) instead of wrapping to row 1 (#101 #F2)
  vim.api.nvim_feedkeys(tc_cr, "tx", false)
  local p3 = vim.api.nvim_win_get_cursor(0)
  check(p3[1] == 5 and p3[2] == 0,
    string.format("Normal <CR> on last row exits table to line 5 (got %d,%d) (#101 #F2)", p3[1], p3[2]))
  -- Next <CR> outside table uses native <CR> (moves down to line 6) (#101 #F2)
  vim.api.nvim_feedkeys(tc_cr, "tx", false)
  local p3b = vim.api.nvim_win_get_cursor(0)
  check(p3b[1] == 6 and p3b[2] == 0,
    string.format("Normal <CR> after exiting table resumes native <CR> to line 6 (got %d,%d) (#101 #F2)", p3b[1], p3b[2]))
  -- Non-table line falls back to native <CR> (moves down to line 7 col 0)
  vim.api.nvim_win_set_cursor(0, { 6, 4 })
  vim.api.nvim_feedkeys(tc_cr, "tx", false)
  local p4 = vim.api.nvim_win_get_cursor(0)
  check(p4[1] == 7 and p4[2] == 0,
    string.format("Normal <CR> outside table falls back to native <CR> (got %d,%d) (#101 #F1)", p4[1], p4[2]))

  -- Indented line right below table lands on first non-blank; table at EOF stays on last row (#101 #F2)
  local _, ind_l, ind_c = require("inkstone.plugins.org_table").table_cell_step({
    "| Aaa | Bbb |",
    "| --- | --- |",
    "| 111 | 222 |",
    "  after",
  }, 3, 2, 1, { extend_col = false, next_row = true })
  check(ind_l == 4 and ind_c == 2,
    string.format("table_cell_step next_row exits to first non-blank of line below (got %d,%d) (#101 #F2)", ind_l, ind_c))
  local _, eof_l, eof_c = require("inkstone.plugins.org_table").table_cell_step({
    "| Aaa | Bbb |",
    "| --- | --- |",
    "| 111 | 222 |",
  }, 3, 8, 1, { extend_col = false, next_row = true })
  check(eof_l == 3 and eof_c == 8,
    string.format("table_cell_step next_row at EOF stays on last row instead of wrapping (got %d,%d) (#101 #F2)", eof_l, eof_c))
end

-- #20 #F4: vim.ui.input fires opts.on_change on TextChangedI (and skips same-tick after CompleteDone)
do
  local seen = {}
  vim.ui.input({
    prompt = "AutoTag: ",
    default = "",
    on_change = function(_, _, cur) seen[#seen + 1] = cur end,
  }, function() end)
  local ib = vim.api.nvim_get_current_buf()
  local iw = vim.api.nvim_get_current_win()
  vim.api.nvim_buf_set_lines(ib, 0, 1, false, { ":" })
  -- Call the registered TextChangedI autocmd callback directly in headless Normal mode? Simulate mode check via callback guard
  local aus = vim.api.nvim_get_autocmds({ group = "InkstoneUiInputChange_" .. ib, event = "TextChangedI" })
  local done_aus = vim.api.nvim_get_autocmds({ group = "InkstoneUiInputChange_" .. ib, event = "CompleteDone" })
  check(#aus == 1 and #done_aus == 1, "vim.ui.input registered TextChangedI and CompleteDone for on_change (#20 #F4)")
  pcall(vim.api.nvim_win_close, iw, true)
  vim.wait(40, function() return false end)
end

-- Org AI busy state routes to unified Analyse statusline spinner (no ACP:working)
do
  local stl_mod = require("inkstone.plugins.statusline")
  org._set_ai_busy_for_test(true)
  local org_busy_stl = stl_mod.render()
  check(org.is_ai_busy()
    and stl_mod._spinner_running()
    and org_busy_stl:find("InkstoneAnalyseBusy", 1, true) ~= nil
    and org_busy_stl:find("Analyse", 1, true) ~= nil,
    "Org AI busy state triggers unified Analyse statusline spinner")
  org._set_ai_busy_for_test(false)
  check(not org.is_ai_busy() and not stl_mod._spinner_running(),
    "Org AI idle state stops Analyse statusline spinner")
end

-- #50: ~/ link parsing & global capture path
do
  local lk = parser.link_at_cursor("See ~/dev/demo/main.odin:42 for details", 8)
  check(lk ~= nil and lk.kind == "path" and lk.target == "~/dev/demo/main.odin" and lk.line == 42,
    "link_at_cursor parses ~/path:line (#50)")
  local url_lk = parser.link_at_cursor("https://example.com:8080/foo", 10)
  check(url_lk == nil, "link_at_cursor ignores http/https URLs (#50)")
  local ref = org._code_ref_for_cursor(vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win(), { target = "inbox" })
  check(ref == nil or ref:match("^[/~]") ~= nil or ref:match("^%a:"),
    "global inbox capture writes absolute/home-relative ref when outside org_dir (#50)")
end

-- #59: [/] / [%] cookies, nested checkbox progress & leading `- []` normalization
do
  local c_lines, c_changed = parser.update_cookies({
    "# Project [/]",
    "- [ ] Parent [/]",
    "  - [x] Sub 1",
    "  - [ ] Sub 2",
    "- [x] Sibling",
  })
  check(c_changed
    and c_lines[1] == "# Project [1/2]"
    and c_lines[2] == "- [/] Parent [1/2]",
    string.format("update_cookies handles [/] and nested parent checkboxes (h=%q p=%q) (#59, #203)",
      tostring(c_lines[1]), tostring(c_lines[2])))
  local nbuf = vim.api.nvim_create_buf(false, true)
  vim.bo[nbuf].filetype = "markdown"
  local nwin = vim.api.nvim_open_win(nbuf, true, { relative = "editor", width = 40, height = 4, row = 1, col = 1, border = "rounded" })
  vim.api.nvim_buf_set_lines(nbuf, 0, -1, false, { "- []fix me" })
  vim.api.nvim_win_set_cursor(nwin, { 1, 4 })
  org._normalize_empty_checkbox_line(nbuf)
  local norm_l = vim.api.nvim_buf_get_lines(nbuf, 0, 1, false)[1]
  check(norm_l == "- [ ] fix me",
    string.format("normalize_empty_checkbox_line turns '- []fix me' into '- [ ] fix me' (got %q) (#59)", tostring(norm_l)))
  pcall(vim.api.nvim_win_close, nwin, true)
  pcall(vim.api.nvim_buf_delete, nbuf, { force = true })
end

-- #51: org_sync shortstat parsing & summary formatting
do
  local st1 = sync._parse_shortstat(" 2 files changed, 14 insertions(+), 3 deletions(-)")
  local st2 = sync._parse_shortstat(" 1 file changed, 5 insertions(+)")
  local sum = sync._format_sync_summary(st1, st2, "main", true)
  check(st1 and st1.files == 2 and st1.ins == 14 and st1.del == 3
    and sum:find("2 文件 (+14/-3)", 1, true) ~= nil
    and sum:find("1 文件 (+5/-0)", 1, true) ~= nil,
    "org_sync parses shortstat and formats Chinese summary with ASCII diff stats (#51)")
  check(type(sync.is_syncing) == "function", "org_sync exposes is_syncing() (#51)")
end

-- #55 & #58: Agenda renders both @due & @sched and preserves per-view cursor across <Tab>
do
  local sched_file = notes_dir .. "/sched_both.md"
  vim.fn.writefile({
    "# Schedule Test",
    "## TODO Both dates @due(" .. parser.today_str(2) .. ") @sched(" .. parser.today_str(0) .. ")",
  }, sched_file)
  org.open_agenda({ scope = "global" })
  local abuf2 = org._agenda_buf()
  local awin2 = org._agenda_win()
  local alines2 = vim.api.nvim_buf_get_lines(abuf2, 0, -1, false)
  local ajoined2 = table.concat(alines2, "\n")
  check(ajoined2:find("@due(", 1, true) ~= nil and ajoined2:find("@sched(", 1, true) ~= nil,
    "Agenda renders both @due and @sched when both exist (#55)")
  local function entries()
    local rows = {}
    for i, text in ipairs(vim.api.nvim_buf_get_lines(abuf2, 0, -1, false)) do
      if text:match("^  %[[GP]%] ") or text:match("^  %(none") or text:match("^  %(no archived items") then rows[#rows + 1] = i end
    end
    return rows
  end
  local function jump(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
    return vim.api.nvim_win_get_cursor(awin2)[1]
  end
  local rows = entries()
  check(#rows >= 2 and vim.api.nvim_win_get_cursor(awin2)[1] == rows[1]
    and jump("k") == rows[1] and jump("<Down>") == rows[2] and jump("<Up>") == rows[1]
    and jump("999j") == rows[#rows] and jump("j") == rows[#rows], "org navigation skips non-item rows and clamps (#111)")
  check(jump("gg") == rows[1] and jump("G") == rows[#rows] and jump("Gk") == rows[#rows - 1],
    "gg/G target logical entries before the next key (#111 F1)")
  local pick = jump("ggj")
  local archived = jump("<Tab>")
  local first_archive = entries()[1] or 1
  local back = jump("<Tab>")
  check(pick == rows[2] and archived == first_archive and back == pick,
    string.format("org <Tab> restores selected item (arch=%d back=%d want=%d) (#58)", archived, back, pick))
  pcall(vim.api.nvim_win_close, awin2, true)
end

-- #49: _predict_undo_archive_hit blocks single/multi-step undo crossing archive commit
do
  local pfile = notes_dir .. "/pred_undo.md"
  vim.fn.writefile({ "# Root", "## TODO Task to archive", "body line" }, pfile)
  vim.cmd("edit " .. vim.fn.fnameescape(pfile))
  local pb = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  org.archive_subtree()
  local hit1_idx, hit1 = org._predict_undo_archive_hit(pb, 1)
  vim.cmd("let &undolevels = &undolevels")
  vim.api.nvim_buf_set_lines(pb, 0, 1, false, { "# Root edited" })
  local hit1_after = org._predict_undo_archive_hit(pb, 1)
  local hit2_idx, hit2 = org._predict_undo_archive_hit(pb, 2)
  check(hit1_idx ~= nil and hit1 ~= nil and hit1_after == nil and hit2_idx ~= nil and hit2 ~= nil,
    string.format("_predict_undo_archive_hit blocks 1u/2u crossing archive (#49) (h1=%s h1a=%s h2=%s)",
      tostring(hit1_idx), tostring(hit1_after), tostring(hit2_idx)))
  org.unarchive_last()
end

-- #59 #F1: normalize_checkbox_line handles -[], - [], -[x], - [x]foo, and [x ]/[ x]
do
  local cases = {
    { "-[]task", "- [ ] task" },
    { "- []task", "- [ ] task" },
    { "-[x]done", "- [x] done" },
    { "- [x]done", "- [x] done" },
    { "- [x ] done", "- [x] done" },
    { "- [ x] done", "- [x] done" },
    { "- [/ ] doing", "- [/] doing" },
    { "- [  ] todo", "- [ ] todo" },
  }
  for _, c in ipairs(cases) do
    local got, ch = parser.normalize_checkbox_line(c[1], { insert_mode = false })
    check(ch and got == c[2],
      string.format("normalize_checkbox_line(%q) -> %q (got %q) (#59 #F1)", c[1], c[2], tostring(got)))
  end
end

-- #127: reopening Agenda clears undo_stack
do
  org.open_agenda({ scope = "global" })
  local aw = org._agenda_win()
  check(org._agenda_undo_count() == 0, "reopening Agenda resets undo_stack to 0 (#127)")
  if aw then pcall(vim.api.nvim_win_close, aw, true) end
end

-- #124: _check_sched_vs_due warns when @sched is later than @due
do
  local ok1, msg1 = parser.check_sched_vs_due("2026-12-20", "2026-12-25")
  local ok2 = parser.check_sched_vs_due("2026-12-25", "2026-12-20")
  local ok3 = parser.check_sched_vs_due("2026-12-25", "2026-12-25")
  check(not ok1 and msg1 ~= nil and msg1:find("晚于截止日期", 1, true) ~= nil and ok2 and ok3,
    "_check_sched_vs_due flags sched > due and allows sched <= due (#124)")
end

-- #203: auto-rollup Org task tree status on subtask add/delete/complete (bottom-up)
do
  local today = parser.today_str(0)
  -- Multi-level tree: heading -> child heading / checkbox -> grandchild checkbox
  local t1, ch1 = parser.update_cookies({
    "# TODO Root",
    "## TODO Branch A",
    "- [x] Leaf 1",
    "- [ ] Leaf 2",
    "## DONE Branch B",
    "1. [ ] Num Parent",
    "   - [x] Num Child 1",
    "   - [x] Num Child 2",
  })
  check(ch1
    and t1[1] == "# DOING Root"
    and t1[2] == "## DOING Branch A"
    and t1[5] == "## DONE Branch B"
    and t1[6] == ("1. [x] Num Parent @done(" .. today .. ")"),
    "tree rollup: partial completion -> DOING, all done -> DONE + @done on ordered checkbox (#203)")

  -- Complete all leaves -> Branch A & Root become DONE with @done stamp
  local t2 = parser.update_cookies({
    "# DOING Root",
    "## DOING Branch A",
    "- [x] Leaf 1",
    "- [x] Leaf 2",
    "## DONE Branch B",
  })
  check(t2[2]:find("^## DONE Branch A @done%(") ~= nil
    and t2[1]:find("^# DONE Root @done%(") ~= nil,
    "tree rollup: completing last leaf propagates DONE + @done to ancestors (#203)")

  -- All children CANCEL -> parent CANCEL; WAIT children on heading -> WAIT; checkbox parent falls back to TODO
  local t3 = parser.update_cookies({
    "# TODO Root",
    "## TODO Cancel Group",
    "- [-] C1",
    "- [-] C2",
    "## TODO Wait Group",
    "### WAIT W1",
  })
  local t3_cb = parser.update_cookies({
    "- [ ] Cb Parent",
    "  - [-] Sub cancel",
  })
  check(t3[2] == "## CANCEL Cancel Group"
    and t3[5] == "## WAIT Wait Group"
    and t3[1] == "# WAIT Root"
    and t3_cb[1] == "- [-] Cb Parent",
    "tree rollup: CANCEL/WAIT rules propagate cleanly (#203)")

  -- Adding an open subtask to a DONE parent rolls back to DOING (if done siblings exist) or TODO, stripping @done
  local t4 = parser.update_cookies({
    "## DONE Parent @done(2026-12-01)",
    "- [x] Done sub",
    "- [ ] New open sub",
  })
  check(t4[1] == "## DOING Parent", "tree rollup: adding open child to DONE parent with done sibling -> DOING without @done (#203)")

  local t5 = parser.update_cookies({
    "## DONE Solo @done(2026-12-01)",
    "- [ ] Newly added child",
  })
  check(t5[1] == "## TODO Solo", "tree rollup: adding only open child to DONE parent -> TODO without @done (#203)")

  -- Deleting subtasks: remaining all done -> DONE; remaining all open -> TODO; deleting all -> leaf keeps own state
  local t6 = parser.update_cookies({
    "## DOING Parent",
    "- [x] Kept done",
  })
  check(t6[1]:find("^## DONE Parent @done%(") ~= nil, "tree rollup: deleting open child leaves all done -> DONE (#203)")
  local t7 = parser.update_cookies({
    "## DOING Parent",
    "- [ ] Kept open",
  })
  check(t7[1] == "## TODO Parent", "tree rollup: deleting done child leaves all open -> TODO (#203)")
  local t8, ch8 = parser.update_cookies({ "## DONE Leaf" })
  check(not ch8 and t8[1] == "## DONE Leaf", "tree rollup: deleting last child preserves leaf state (#203)")

  -- Plain heading without state keyword never gains a task keyword
  local t9, ch9 = parser.update_cookies({ "# Plain Title", "- [x] Done item" })
  check(not ch9 and t9[1] == "# Plain Title", "tree rollup: plain heading never gains TODO/DONE keyword (#203)")

  -- Multiline parent heading keeps continuation alignment and stamps @done on last title line
  local t10, ch10 = parser.update_cookies({
    "## TODO Parent\\",
    "        continued",
    "- [x] Done sub",
  })
  check(ch10 and t10[1] == "## DONE Parent\\" and t10[2]:match("^        continued @done%(") ~= nil,
    "tree rollup: multiline parent heading aligns continuation & stamps @done on last line (#203)")

  -- skip_lnum protects manual edit on parent line itself
  local t11, ch11 = parser.update_cookies({
    "## DONE Manual Parent",
    "- [ ] Child still open",
  }, { skip_lnum = 1 })
  check(not ch11 and t11[1] == "## DONE Manual Parent", "tree rollup: skip_lnum protects direct parent edit (#203)")

  -- Live buffer: toggle_todo on child rolls up parent (no cookie required), toggle on parent keeps manual state,
  -- InsertLeave/TextChanged refreshes parent without cookie, single 'u' reverts both child and parent.
  local rb = vim.api.nvim_create_buf(true, false)
  vim.bo[rb].filetype = "markdown"
  vim.api.nvim_set_current_buf(rb)
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, {
    "## TODO Parent",
    "- [ ] Child 1",
    "- [ ] Child 2",
  })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  org.toggle_todo(rb) -- Child 1 -> DOING
  check(vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1] == "## DOING Parent",
    "live toggle_todo on child updates cookie-less parent to DOING (#203)")
  org.toggle_todo(rb) -- Child 1 -> DONE
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  org.toggle_todo(rb) -- Child 2 -> DOING
  org.toggle_todo(rb) -- Child 2 -> DONE
  check(vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1]:find("^## DONE Parent @done%(") ~= nil,
    "live toggle_todo completing last child marks parent DONE (#203)")
  -- Manual toggle on parent itself must not snap back
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  org.toggle_todo(rb)
  check(vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1] == "## CANCEL Parent",
    "live toggle_todo directly on parent is not overwritten by skip_lnum (#203)")

  -- Reset to DONE parent with 1 done child, add new child via edit + single undo reverts both
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, {
    "## DONE Parent @done(" .. today .. ")",
    "- [x] Child 1",
  })
  vim.cmd("let &undolevels = &undolevels")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd("normal! o- [ ] Child 2")
  vim.cmd("stopinsert")
  vim.api.nvim_exec_autocmds("InsertLeave", { buffer = rb })
  check(vim.wait(1000, function()
    return vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1] == "## DOING Parent"
  end), "InsertLeave without cookie auto-updates parent DONE -> DOING (#203)")
  vim.cmd("normal! u")
  local after_u = vim.api.nvim_buf_get_lines(rb, 0, -1, false)
  check(#after_u == 2 and after_u[1]:find("^## DONE Parent @done%(") ~= nil,
    "single undo reverts added subtask and parent rollup together (#203)")

  -- Subtree promote/demote updates parent heading state
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, {
    "## TODO Parent",
    "## DONE Sibling",
  })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  org.demote_subtree()
  check(vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1]:find("^## DONE Parent @done%(") ~= nil,
    "demote_subtree attaching DONE heading under TODO parent rolls up parent to DONE (#203)")
  org.promote_subtree()
  check(vim.api.nvim_buf_get_lines(rb, 0, 2, false)[1]:find("^## DONE Parent") ~= nil,
    "promote_subtree detaching child keeps former parent valid without crashing (#203)")
  pcall(vim.api.nvim_buf_delete, rb, { force = true })

  -- Agenda 't' toggle on child task persists rolled-up parent status to disk
  local ag_tree_file = notes_dir .. "/tree_rollup_agenda.md"
  vim.fn.writefile({
    "## TODO AgendaParent",
    "- [x] AgendaChildDone",
    "- [/] AgendaChildDoing",
  }, ag_tree_file)
  org.open_agenda({ scope = "global", filter = "AgendaChildDoing" })
  local aw_t = org._agenda_win()
  local ab_t = org._agenda_buf()
  if aw_t and ab_t then
    for i, l in ipairs(vim.api.nvim_buf_get_lines(ab_t, 0, -1, false)) do
      if l:match("^%s+%[[GP]%]") and l:find("AgendaChildDoing", 1, true) then
        vim.api.nvim_win_set_cursor(aw_t, { i, 0 })
        vim.api.nvim_feedkeys("t2", "tx", false)
        break
      end
    end
    pcall(vim.api.nvim_win_close, aw_t, true)
  end
  org.open_agenda({ scope = "global", filter = "" })
  if org._agenda_win() then pcall(vim.api.nvim_win_close, org._agenda_win(), true) end
  local disk_lines = vim.fn.readfile(ag_tree_file)
  check(disk_lines[1] and disk_lines[1]:find("^## DONE AgendaParent @done%(") ~= nil,
    "Agenda 't' completing child rolls up parent to DONE on disk (#203, got " .. tostring(disk_lines[1]) .. ")")
end

-- #203 #F1: manually editing [x] / DONE to another state removes stale @done; transitioning into DONE stamps @done
;(function()
  local today = parser.today_str(0)
  -- Parser unit checks: stale @done stripped on non-DONE checkboxes, headings, multiline tasks, and skip_lnum
  local d1, dch1 = parser.update_cookies({
    "- [ ] Reopened leaf @done(2026-12-01)",
    "- [/] Resumed leaf @done(2026-12-01) @clock(5m)",
    "- [-] Canceled leaf @done(2026-12-01)",
    "1. [ ] Ordered leaf @done(2026-12-01)",
    "- [ ] Multiline leaf\\",
    "      second line @due(2026-12-30) @done(2026-12-01)",
    "## TODO Reopened heading @done(2026-12-01)",
    "## Plain heading @done(2026-12-01)",
    "```markdown",
    "- [ ] Fenced example @done(2026-12-01)",
    "```",
  })
  check(dch1
    and d1[1] == "- [ ] Reopened leaf"
    and d1[2] == "- [/] Resumed leaf @clock(5m)"
    and d1[3] == "- [-] Canceled leaf"
    and d1[4] == "1. [ ] Ordered leaf"
    and d1[5] == "- [ ] Multiline leaf\\"
    and d1[6] == "      second line @due(2026-12-30)"
    and d1[7] == "## TODO Reopened heading"
    and d1[8] == "## Plain heading"
    and d1[10] == "- [ ] Fenced example @done(2026-12-01)",
    "update_cookies strips stale @done on non-DONE tasks/multiline while skipping code fences (#203 #F1)")

  -- in_insert protects mid-typing plain heading from premature @done strip, while valid non-DONE state still strips
  local d2, dch2 = parser.update_cookies({
    "## DON Typing @done(2026-12-01)",
    "## TODO Ready @done(2026-12-01)",
  }, { in_insert = true })
  check(dch2 and d2[1] == "## DON Typing @done(2026-12-01)" and d2[2] == "## TODO Ready",
    "update_cookies with in_insert preserves @done on transient heading keyword while stripping valid non-DONE (#203 #F1)")

  -- skip_lnum still strips stale @done on manually edited parent without reverting its state
  local d3, dch3 = parser.update_cookies({
    "- [/] Parent @done(2026-12-01)",
    "  - [x] Child @done(2026-12-01)",
  }, { skip_lnum = 1 })
  check(dch3 and d3[1] == "- [/] Parent" and d3[2] == "  - [x] Child @done(2026-12-01)",
    "update_cookies strips stale @done on skip_lnum parent while keeping its manual state (#203 #F1)")

  -- stamp_done_lnums stamps only transitioned DONE lines, preserving legacy [x] and old @done dates
  local d4, dch4 = parser.update_cookies({
    "- [x] Newly done",
    "- [x] Legacy done",
    "- [x] Old done @done(2026-11-11)",
  }, { stamp_done_lnums = { [1] = true, [3] = true } })
  check(dch4
    and d4[1] == ("- [x] Newly done @done(" .. today .. ")")
    and d4[2] == "- [x] Legacy done"
    and d4[3] == "- [x] Old done @done(2026-11-11)",
    "stamp_done_lnums stamps newly DONE task without touching legacy [x] or existing @done date (#203 #F1)")

  -- Multiple cookies on the same line ([x/y] + [p%]) and checkbox cookie parsing/highlighting
  local d5, dch5 = parser.update_cookies({
    "## TODO MultiCookie [/] [%]",
    "- [ ] Parent [/] [%]",
    "  - [x] Sub 1",
    "  - [ ] Sub 2",
  })
  local d5_parsed = parser.parse_lines(d5)
  check(dch5
    and d5[1] == "## DOING MultiCookie [0/1] [0%]"
    and d5[2] == "- [/] Parent [1/2] [50%]"
    and d5_parsed.tasks[2] and d5_parsed.tasks[2].cookie == "1/2" and d5_parsed.tasks[2].title == "Parent",
    "update_cookies updates multiple cookies on one line and parses checkbox cookie (#203 #F1)")

  -- Insert-mode and InsertLeave double non-space mark inside brackets keeps newly typed mark instead of reverting to x
  local nm1, nch1, nd1 = parser.normalize_checkbox_line("- [x/] task", { insert_mode = true, col0 = 5 })
  local nm2, nch2, nd2 = parser.normalize_checkbox_line("- [/x] task", { insert_mode = true, col0 = 4 })
  local nm3, nch3 = parser.normalize_checkbox_line("- [x-] task", { insert_mode = true, col0 = 5 })
  local nm4, nch4 = parser.normalize_checkbox_line("- [x/] task", { insert_mode = false, col0 = 4 })
  local nm5, nch5 = parser.normalize_checkbox_line("- [/x] task", { insert_mode = false, col0 = 3 })
  check(nch1 and nm1 == "- [/] task" and nd1 == -1
    and nch2 and nm2 == "- [/] task" and nd2 == 0
    and nch3 and nm3 == "- [-] task"
    and nch4 and nm4 == "- [/] task"
    and nch5 and nm5 == "- [/] task",
    "normalize_checkbox_line keeps newly typed non-space mark next to x in insert and InsertLeave (#203 #F1)")

  -- Live buffer: standalone completed task edited [x] -> [ ] / [/] / [-] strips @done, preserves cursor col,
  -- supports single-step undo, and transitioning back -> [x] stamps @done
  local solo_file = base .. "/done_sync_solo.md"
  vim.fn.writefile({ "- [x] Solo task @done(2026-12-01)" }, solo_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(solo_file))
  local sb = vim.api.nvim_get_current_buf()
  vim.cmd("let &undolevels = &undolevels")
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  vim.cmd("normal! r ")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = sb })
  check(vim.wait(1000, function()
    return vim.api.nvim_buf_get_lines(sb, 0, 1, false)[1] == "- [ ] Solo task"
  end), "live Normal r<Space> on standalone [x] removes trailing @done (#203 #F1)")
  check(vim.api.nvim_win_get_cursor(0)[2] == 3,
    "live @done removal at EOL keeps cursor column inside checkbox (#203 #F1, got col=" .. tostring(vim.api.nvim_win_get_cursor(0)[2]) .. ")")
  vim.cmd("normal! u")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = sb })
  check(vim.api.nvim_buf_get_lines(sb, 0, 1, false)[1] == "- [x] Solo task @done(2026-12-01)",
    "single undo restores both [x] and @done on standalone task (#203 #F1)")

  -- Normal r/ -> [/] strips @done, then Normal rx -> [x] re-stamps @done(today)
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  vim.cmd("normal! r/")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = sb })
  check(vim.wait(1000, function()
    return vim.api.nvim_buf_get_lines(sb, 0, 1, false)[1] == "- [/] Solo task"
  end), "live Normal r/ on standalone [x] removes trailing @done (#203 #F1)")
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  vim.cmd("normal! rx")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = sb })
  check(vim.wait(1000, function()
    return vim.api.nvim_buf_get_lines(sb, 0, 1, false)[1] == ("- [x] Solo task @done(" .. today .. ")")
  end), "live Normal rx transitioning [/] -> [x] stamps @done(today) (#203 #F1)")

  -- Task tree: editing completed child [x] -> [ ] removes @done on BOTH child and rolled-back parent;
  -- single undo restores both; BufWritePre flushes pending @done removal to disk
  local tree_file = base .. "/done_sync_tree.md"
  vim.fn.writefile({
    "## DONE Parent @done(" .. today .. ")",
    "- [x] Child 1 @done(" .. today .. ")",
    "- [x] Child 2 @done(" .. today .. ")",
    "- [x] Legacy sibling",
  }, tree_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(tree_file))
  local tb = vim.api.nvim_get_current_buf()
  vim.cmd("let &undolevels = &undolevels")
  vim.api.nvim_win_set_cursor(0, { 3, 3 })
  vim.cmd("normal! r ")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = tb })
  check(vim.wait(1000, function()
    local ls = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
    return ls[1] == "## DOING Parent" and ls[3] == "- [ ] Child 2"
  end), "editing completed child [x] -> [ ] clears @done on both child and rolled-back parent (#203 #F1)")
  local tlines = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
  check(tlines[2] == ("- [x] Child 1 @done(" .. today .. ")") and tlines[4] == "- [x] Legacy sibling",
    "sibling completed task and legacy [x] task remain untouched (#203 #F1)")
  vim.cmd("normal! u")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = tb })
  local undone_tree = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
  check(undone_tree[1] == ("## DONE Parent @done(" .. today .. ")")
    and undone_tree[3] == ("- [x] Child 2 @done(" .. today .. ")"),
    "single undo reverts child edit, child @done removal, and parent rollback together (#203 #F1)")

  -- Immediate :write after Normal r- flushes pending @done removal before writing to disk
  vim.api.nvim_win_set_cursor(0, { 3, 3 })
  vim.cmd("normal! r-")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = tb })
  vim.cmd("silent write")
  local saved_tree = vim.fn.readfile(tree_file)
  check(saved_tree[3] == "- [-] Child 2" and saved_tree[1] == ("## DONE Parent @done(" .. today .. ")"),
    "BufWritePre flushes pending @done sync before writing to disk (#203 #F1, got " .. vim.inspect(saved_tree) .. ")")

  -- Insert mode: typing `/` right after `x` in `[x]` switches to `[/]` and clears `@done`
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  vim.api.nvim_feedkeys(vim.keycode("a/<Esc>"), "tx", false)
  check(vim.wait(1000, function()
    local ls = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
    return ls[2] == "- [/] Child 1" and ls[1] == "## DOING Parent"
  end), "Insert mode typing '/' after 'x' converts [x] -> [/], clears @done, and rolls parent back (#203 #F1)")

  -- Swapping non-DONE and legacy [x] via ddp does NOT falsely stamp @done onto legacy [x]
  vim.api.nvim_buf_set_lines(tb, 0, -1, false, {
    "- [ ] Open item",
    "- [x] Legacy item",
  })
  org._refresh_buf(tb)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd("normal! ddp")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = tb })
  vim.wait(200, function() return false end)
  local swapped = vim.api.nvim_buf_get_lines(tb, 0, -1, false)
  check(swapped[1] == "- [x] Legacy item" and swapped[2] == "- [ ] Open item",
    "ddp swapping open and legacy [x] does not falsely stamp @done on legacy [x] (#203 #F1)")

  -- Capture into inbox with DONE heading rolls back DONE heading & updates cookie on disk
  local cap_prev = vim.fn.readfile(notes_dir .. "/inbox.md")
  vim.fn.writefile({ "## DONE InboxDone [1/1] @done(" .. today .. ")", "- [x] Old done" }, notes_dir .. "/inbox.md")
  org.capture({ target = "inbox", text = "Captured open task", no_ref = true })
  local cap_after = vim.fn.readfile(notes_dir .. "/inbox.md")
  check(cap_after[1] == "## DOING InboxDone [1/2]",
    "capture updates parent DONE heading and cookie on disk (#203 #F1, got " .. tostring(cap_after[1]) .. ")")
  vim.fn.writefile(cap_prev, notes_dir .. "/inbox.md")

  -- Unloaded-file Agenda archive 'a' updates parent heading status & cookie on disk
  local unl_file = notes_dir .. "/unloaded_arch_203f1.md"
  vim.fn.writefile({
    "## DOING UnloadedParent [1/2]",
    "### DONE UnloadedDone @done(" .. today .. ")",
    "### TODO UnloadedOpen",
  }, unl_file)
  org.open_agenda({ scope = "global", filter = "UnloadedOpen" })
  local aw_u = org._agenda_win()
  local ab_u = org._agenda_buf()
  if aw_u and ab_u then
    for i, l in ipairs(vim.api.nvim_buf_get_lines(ab_u, 0, -1, false)) do
      if l:match("^%s+%[[GP]%]") and l:find("UnloadedOpen", 1, true) then
        vim.api.nvim_win_set_cursor(aw_u, { i, 0 })
        vim.api.nvim_feedkeys("a2", "tx", false)
        break
      end
    end
    pcall(vim.api.nvim_win_close, aw_u, true)
  end
  org.open_agenda({ scope = "global", filter = "" })
  if org._agenda_win() then pcall(vim.api.nvim_win_close, org._agenda_win(), true) end
  local unl_after = vim.fn.readfile(unl_file)
  check(unl_after[1] and unl_after[1]:find("^## DONE UnloadedParent %[1/1%] @done%(") ~= nil,
    "Agenda archive on unloaded file updates parent status & cookie on disk (#203 #F1, got " .. tostring(unl_after[1]) .. ")")
  vim.fn.delete(unl_file)

  pcall(vim.api.nvim_buf_delete, sb, { force = true })
  pcall(vim.api.nvim_buf_delete, tb, { force = true })
end)()

-- #204: nested checkbox/list subtree folding (unit + live Neovim folding & edits)
;(function()
  -- 1. Heading + nested checkboxes + grandchild + sibling leaf + subheading + sibling heading
  local fl1 = parser.compute_fold_levels({
    "## Parent",            -- 1: >2
    "- [ ] Task 1",         -- 2: >3
    "  - [ ] Sub 1.1",      -- 3: 3
    "  - [ ] Sub 1.2",      -- 4: >4
    "    - [ ] Grand 1.2.1",-- 5: 4
    "- [ ] Task 2",         -- 6: 2
    "### Sub",              -- 7: >3
    "## Next",              -- 8: >2
  })
  check(vim.deep_equal(fl1, { ">2", ">3", "3", ">4", "4", "2", ">3", ">2" }),
    "compute_fold_levels folds nested checkboxes under headings (#204, got " .. vim.inspect(fl1) .. ")")

  -- 2. Blank lines inside parent stay at parent level; trailing blank before sibling/heading drops out
  local fl2 = parser.compute_fold_levels({
    "## H",                 -- 1: >2
    "- [ ] Task 1",         -- 2: >3
    "  - [ ] Sub 1.1",      -- 3: 3
    "",                     -- 4: 3 (next nonblank is indented Sub 1.2)
    "  - [ ] Sub 1.2",      -- 5: 3
    "",                     -- 6: 2 (next nonblank is sibling Task 2)
    "- [ ] Task 2",         -- 7: 2
    "",                     -- 8: 2 (next nonblank is heading)
    "## Next",              -- 9: >2
  })
  check(vim.deep_equal(fl2, { ">2", ">3", "3", "3", "3", "2", "2", "2", ">2" }),
    "compute_fold_levels handles internal vs trailing blank lines (#204, got " .. vim.inspect(fl2) .. ")")

  -- 3. Indented vs column-0 fenced code blocks (# inside fence ignored)
  local fl3 = parser.compute_fold_levels({
    "## H",                 -- 1: >2
    "- [ ] Task 1",         -- 2: >3
    "  ```bash",            -- 3: 3
    "  # comment in fence", -- 4: 3
    "  ```",                -- 5: 3
    "```bash",              -- 6: 2
    "# col0 fence comment", -- 7: 2
    "```",                  -- 8: 2
  })
  check(vim.deep_equal(fl3, { ">2", ">3", "3", "3", "3", "2", "2", "2" }),
    "compute_fold_levels keeps indented fence inside task and drops col-0 fence to heading (#204, got " .. vim.inspect(fl3) .. ")")

  -- 4. Top-level checkboxes with no preceding heading
  local fl4 = parser.compute_fold_levels({
    "- [ ] Root",           -- 1: >1
    "  - [ ] Child",        -- 2: 1
    "- [ ] Leaf",           -- 3: 0
  })
  check(vim.deep_equal(fl4, { ">1", "1", "0" }),
    "compute_fold_levels folds top-level checkboxes without headings (#204, got " .. vim.inspect(fl4) .. ")")

  -- 5. Tab-indented subtasks & ordered checkboxes
  local fl5 = parser.compute_fold_levels({
    "1. [ ] Ordered Parent", -- 1: >1
    "   - [ ] Sub A",        -- 2: 1
    "- [ ] Tab Parent",      -- 3: >1
    "\t- [ ] Tab Child",     -- 4: 1
  })
  check(vim.deep_equal(fl5, { ">1", "1", ">1", "1" }),
    "compute_fold_levels supports ordered and tab-indented subtasks (#204, got " .. vim.inspect(fl5) .. ")")

  -- 6. Live Neovim buffer folding: za on heading, za on parent task, za on nested parent, <Right>, <S-Tab>, live edit
  local ffile = base .. "/fold_subtasks_204.md"
  vim.fn.writefile({
    "# Title",              -- 1: >1
    "## Parent",            -- 2: >2
    "- [ ] Task 1",         -- 3: >3
    "  - [ ] Sub 1.1",      -- 4: 3
    "",                     -- 5: 3
    "  - [ ] Sub 1.2",      -- 6: >4
    "    - [ ] Grand 1.2.1",-- 7: 4
    "",                     -- 8: 2
    "- [ ] Task 2",         -- 9: 2
    "- [ ] Leaf Edit",      -- 10: 2
  }, ffile)
  vim.cmd("edit! " .. vim.fn.fnameescape(ffile))
  local fb = vim.api.nvim_get_current_buf()

  -- za on ## Parent folds entire section through line 10
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd("normal! za")
  check(vim.fn.foldclosed(2) == 2 and vim.fn.foldclosedend(2) == 10,
    string.format("za on ## Parent folds all nested subtasks (closed=%d end=%d) (#204)",
      vim.fn.foldclosed(2), vim.fn.foldclosedend(2)))
  vim.cmd("normal! za")

  -- za on - [ ] Task 1 folds only lines 3..7, leaving Task 2 (line 9) visible
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd("normal! za")
  check(vim.fn.foldclosed(3) == 3 and vim.fn.foldclosedend(3) == 7 and vim.fn.foldclosed(9) == -1,
    string.format("za on - [ ] Task 1 folds only its subtree (closed=%d end=%d task2=%d) (#204)",
      vim.fn.foldclosed(3), vim.fn.foldclosedend(3), vim.fn.foldclosed(9)))

  -- <Right> opens folded Task 1 and places cursor at { 3, 0 }
  vim.api.nvim_win_set_cursor(0, { 3, 5 })
  vim.api.nvim_feedkeys(vim.keycode("<Right>"), "mx", false)
  local rp = vim.api.nvim_win_get_cursor(0)
  check(vim.fn.foldclosed(3) == -1 and rp[1] == 3 and rp[2] == 0,
    string.format("<Right> opens folded task and lands at col 0 (closed=%d pos=%d:%d) (#204)",
      vim.fn.foldclosed(3), rp[1], rp[2]))

  -- za on nested parent Sub 1.2 folds only lines 6..7
  vim.api.nvim_win_set_cursor(0, { 6, 2 })
  vim.cmd("normal! za")
  check(vim.fn.foldclosed(6) == 6 and vim.fn.foldclosedend(6) == 7 and vim.fn.foldclosed(4) == -1,
    string.format("za on nested Sub 1.2 folds only its grandchild (closed=%d end=%d sub1=%d) (#204)",
      vim.fn.foldclosed(6), vim.fn.foldclosedend(6), vim.fn.foldclosed(4)))
  vim.cmd("normal! za")

  -- <S-Tab> overview level 1 under # Title (top-level without heading test)
  local fl_top_file = base .. "/fold_top_204.md"
  vim.fn.writefile({
    "- [ ] Top Parent",
    "  - [ ] Top Child",
    "- [ ] Top Leaf",
  }, fl_top_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(fl_top_file))
  local tb2 = vim.api.nvim_get_current_buf()
  vim.wo.foldlevel = 0
  check(vim.fn.foldclosed(1) == 1 and vim.fn.foldclosedend(1) == 2 and vim.fn.foldclosed(3) == -1,
    "foldlevel=0 folds top-level parent task while keeping leaf visible (#204)")
  pcall(vim.api.nvim_buf_delete, tb2, { force = true })

  -- Live edit: adding an indented subtask under Leaf Edit makes it foldable
  vim.cmd("edit! " .. vim.fn.fnameescape(ffile))
  vim.api.nvim_buf_set_lines(fb, 10, 10, false, { "  - [ ] Added Sub" })
  org._refresh_buf(fb)
  vim.api.nvim_win_set_cursor(0, { 10, 0 })
  vim.cmd("normal! za")
  check(vim.fn.foldclosed(10) == 10 and vim.fn.foldclosedend(10) == 11,
    string.format("adding indented subtask makes previous leaf foldable (closed=%d end=%d fl10=%d fl11=%d) (#204)",
      vim.fn.foldclosed(10), vim.fn.foldclosedend(10), vim.fn.foldlevel(10), vim.fn.foldlevel(11)))
  pcall(vim.api.nvim_buf_delete, fb, { force = true })
end)()

-- Emacs Org parity: scoped rollup, Tab/Space indent, auto clock-out on DONE,
-- checkbox/list subtree promote/demote/move, ordered list repair, and TODO dependency enforcement
;(function()
  local today = parser.today_str(0)

  -- 1. Tab/Space indentation unification: 2-space parent + \t (4-col) child
  local tab_lines, tab_ch = parser.update_cookies({
    "  - [ ] Two-space parent [/]",
    "\t- [x] Tab child",
  })
  local tab_fl = parser.compute_fold_levels(tab_lines)
  check(tab_ch
    and tab_lines[1] == ("  - [x] Two-space parent [1/1] @done(" .. today .. ")")
    and tab_fl[1] == ">1" and tab_fl[2] == "1",
    "Tab/Space indent unified across update_cookies and compute_fold_levels (got " .. vim.inspect(tab_lines) .. ")")

  -- 2. Scoped ancestor rollup: editing Epic B does not overwrite manually set CANCEL Epic A
  local sc_lines, sc_ch = parser.update_cookies({
    "## CANCEL Epic A",
    "- [ ] Open under A",
    "## TODO Epic B",
    "- [x] Done under B",
  }, { changed_lnums = { [4] = true } })
  check(sc_ch
    and sc_lines[1] == "## CANCEL Epic A"
    and sc_lines[3]:find("^## DONE Epic B @done%(") ~= nil,
    "scoped changed_lnums rolls up Epic B without overwriting manual CANCEL Epic A")

  -- Live buffer: toggle_todo under Epic B preserves Epic A manual CANCEL; toggle under Epic A updates Epic A
  local sc_buf = vim.api.nvim_create_buf(true, false)
  vim.bo[sc_buf].filetype = "markdown"
  vim.api.nvim_set_current_buf(sc_buf)
  vim.api.nvim_buf_set_lines(sc_buf, 0, -1, false, {
    "## CANCEL Epic A",
    "- [ ] Open under A",
    "## TODO Epic B",
    "- [ ] Open under B",
  })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  org.toggle_todo(sc_buf) -- Open under B -> DOING
  local sc_after = vim.api.nvim_buf_get_lines(sc_buf, 0, -1, false)
  check(sc_after[1] == "## CANCEL Epic A" and sc_after[3] == "## DOING Epic B",
    "live toggle_todo under Epic B leaves unrelated manual CANCEL Epic A untouched")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  org.toggle_todo(sc_buf) -- Open under A -> DOING
  check(vim.api.nvim_buf_get_lines(sc_buf, 0, 1, false)[1] == "## DOING Epic A",
    "live toggle_todo under Epic A rolls up Epic A as expected")
  pcall(vim.api.nvim_buf_delete, sc_buf, { force = true })

  -- 3. Ordered list auto-renumbering (org-list-repair) & preserving intentional custom starts (12./13.)
  local ren1, rch1 = parser.renumber_ordered_lists({
    "1. [ ] First",
    "3. [ ] Third",
    "4. [ ] Fourth",
  })
  check(rch1 and ren1[1] == "1. [ ] First" and ren1[2] == "2. [ ] Third" and ren1[3] == "3. [ ] Fourth",
    "renumber_ordered_lists repairs gap after deleting middle item")

  local ren2, rch2 = parser.renumber_ordered_lists({
    "2. [ ] Was second",
    "3. [ ] Was third",
  })
  check(rch2 and ren2[1] == "1. [ ] Was second" and ren2[2] == "2. [ ] Was third",
    "renumber_ordered_lists shifts list starting at 2 back to 1")

  local ren3, rch3 = parser.renumber_ordered_lists({
    "12. [ ] Custom twelve",
    "13. [ ] Custom thirteen",
  })
  check(not rch3 and ren3[1] == "12. [ ] Custom twelve" and ren3[2] == "13. [ ] Custom thirteen",
    "renumber_ordered_lists preserves consecutive custom start 12./13.")

  -- Live delete of middle ordered item repairs numbering and single undo restores all
  local ol_buf = vim.api.nvim_create_buf(true, false)
  vim.bo[ol_buf].filetype = "markdown"
  vim.api.nvim_set_current_buf(ol_buf)
  vim.api.nvim_buf_set_lines(ol_buf, 0, -1, false, {
    "1. [ ] One",
    "2. [ ] Two",
    "3. [ ] Three",
  })
  org._refresh_buf(ol_buf)
  vim.cmd("let &undolevels = &undolevels")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd("normal! dd")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = ol_buf })
  check(vim.wait(1000, function()
    local ls = vim.api.nvim_buf_get_lines(ol_buf, 0, -1, false)
    return #ls == 2 and ls[1] == "1. [ ] One" and ls[2] == "2. [ ] Three"
  end), "live dd of item 2 repairs ordered list to 1., 2.")
  vim.cmd("normal! u")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = ol_buf })
  local ol_undo = vim.api.nvim_buf_get_lines(ol_buf, 0, -1, false)
  check(#ol_undo == 3 and ol_undo[2] == "2. [ ] Two" and ol_undo[3] == "3. [ ] Three",
    "single undo restores deleted ordered item and original numbering")
  pcall(vim.api.nvim_buf_delete, ol_buf, { force = true })

  -- 4. Checkbox/list subtree promote/demote/move & Insert <Tab>/<S-Tab>
  local cb_doc = {
    "## TODO Heading",
    "1. [ ] Parent A",
    "   - [ ] Sub A1",
    "   - [ ] Sub A2",
    "2. [ ] Parent B",
    "   - [ ] Sub B1",
  }
  local dem_cb, dem_ok = parser.promote_subtree(cb_doc, 5, 1, { shiftwidth = 2 })
  check(dem_ok
    and dem_cb[1] == "## TODO Heading"
    and dem_cb[5] == "  1. [ ] Parent B"
    and dem_cb[6] == "     - [ ] Sub B1",
    "promote_subtree(+1) demotes checkbox subtree with children & renumbers without touching heading")
  local pro_cb, pro_ok = parser.promote_subtree(dem_cb, 5, -1, { shiftwidth = 2 })
  check(pro_ok
    and pro_cb[5] == "2. [ ] Parent B"
    and pro_cb[6] == "   - [ ] Sub B1",
    "promote_subtree(-1) promotes checkbox subtree with children & renumbers outer list")
  local mv_cb, mv_row, mv_ok = parser.move_subtree(cb_doc, 5, -1)
  check(mv_ok and mv_row == 2
    and mv_cb[2] == "1. [ ] Parent B" and mv_cb[3] == "   - [ ] Sub B1"
    and mv_cb[4] == "2. [ ] Parent A" and mv_cb[5] == "   - [ ] Sub A1",
    "move_subtree(-1) swaps ordered checkbox subtrees with children and renumbers cleanly")

  -- Live Insert <Tab> / <S-Tab> on parent checkbox carries nested children
  local it_buf = vim.api.nvim_create_buf(true, false)
  vim.bo[it_buf].filetype = "markdown"
  vim.bo[it_buf].shiftwidth = 2
  vim.api.nvim_set_current_buf(it_buf)
  vim.api.nvim_buf_set_lines(it_buf, 0, -1, false, {
    "- [ ] Outer",
    "- [ ] Middle",
    "  - [ ] Nested",
  })
  vim.api.nvim_win_set_cursor(0, { 2, 6 })
  vim.api.nvim_feedkeys(vim.keycode("i<Tab><Esc>"), "mx", false)
  local it_after = vim.api.nvim_buf_get_lines(it_buf, 0, -1, false)
  check(it_after[2] == "  - [ ] Middle" and it_after[3] == "    - [ ] Nested",
    "Insert <Tab> on parent checkbox indents entire subtree (got " .. vim.inspect(it_after) .. ")")
  vim.api.nvim_win_set_cursor(0, { 2, 8 })
  vim.api.nvim_feedkeys(vim.keycode("i<S-Tab><Esc>"), "mx", false)
  local ist_after = vim.api.nvim_buf_get_lines(it_buf, 0, -1, false)
  check(ist_after[2] == "- [ ] Middle" and ist_after[3] == "  - [ ] Nested",
    "Insert <S-Tab> on parent checkbox dedents entire subtree (got " .. vim.inspect(ist_after) .. ")")
  pcall(vim.api.nvim_buf_delete, it_buf, { force = true })

  -- 5. Auto clock-out when clocked task transitions to DONE (toggle_todo, Agenda t, manual rx)
  local ac_file = notes_dir .. "/auto_clock_done.md"
  vim.fn.writefile({
    "- [ ] ClockViaToggle",
    "- [ ] ClockViaManual",
    "- [ ] ClockViaAgenda",
  }, ac_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(ac_file))
  local ac_buf = vim.api.nvim_get_current_buf()
  -- 5a. toggle_todo -> DONE auto clocks out & writes @clock(...)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local a1 = org.clock_in()
  check(a1 ~= nil and org.active_clock() ~= nil, "clocked into ClockViaToggle")
  if a1 then a1.started_at = os.time() - 120 end
  org.toggle_todo(ac_buf) -- DOING -> DONE
  local ac1_line = vim.api.nvim_buf_get_lines(ac_buf, 0, 1, false)[1]
  check(org.active_clock() == nil and ac1_line:find("^%- %[x%] ClockViaToggle") ~= nil
    and ac1_line:find("@clock%(", 1, false) ~= nil,
    "toggle_todo -> DONE auto clocks out and stamps @clock (line=" .. tostring(ac1_line) .. ")")
  -- 5b. manual rx -> DONE auto clocks out & writes @clock(...)
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  local a2 = org.clock_in()
  if a2 then a2.started_at = os.time() - 90 end
  org._refresh_buf(ac_buf)
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  vim.cmd("normal! rx")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = ac_buf })
  check(vim.wait(1000, function()
    local l = vim.api.nvim_buf_get_lines(ac_buf, 1, 2, false)[1]
    return org.active_clock() == nil and l:find("@clock%(", 1, false) ~= nil and l:find("@done%(", 1, false) ~= nil
  end), "manual rx -> [x] auto clocks out and stamps both @done and @clock")
  -- 5c. Agenda 't' -> DONE auto clocks out & writes @clock(...) to disk
  vim.cmd("silent write")
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  local a3 = org.clock_in()
  if a3 then a3.started_at = os.time() - 60 end
  vim.cmd("silent write")
  org.open_agenda({ scope = "global", filter = "ClockViaAgenda" })
  local aw_ac = org._agenda_win()
  local ab_ac = org._agenda_buf()
  if aw_ac and ab_ac then
    for i, l in ipairs(vim.api.nvim_buf_get_lines(ab_ac, 0, -1, false)) do
      if l:match("^%s+%[[GP]%]") and l:find("ClockViaAgenda", 1, true) then
        vim.api.nvim_win_set_cursor(aw_ac, { i, 0 })
        vim.api.nvim_feedkeys("t2", "tx", false)
        break
      end
    end
    pcall(vim.api.nvim_win_close, aw_ac, true)
  end
  org.open_agenda({ scope = "global", filter = "" })
  if org._agenda_win() then pcall(vim.api.nvim_win_close, org._agenda_win(), true) end
  local ac_disk = vim.fn.readfile(ac_file)
  check(org.active_clock() == nil and ac_disk[3] and ac_disk[3]:find("@clock%(", 1, false) ~= nil,
    "Agenda 't' -> DONE auto clocks out and persists @clock (line=" .. tostring(ac_disk[3]) .. ")")
  pcall(vim.api.nvim_buf_delete, ac_buf, { force = true })
  vim.fn.delete(ac_file)

  -- 6. Dependency enforcement (org-enforce-todo-dependencies)
  local dep_file = notes_dir .. "/dep_enforce.md"
  vim.fn.writefile({
    "## DOING DepParent",
    "- [ ] DepChildOpen",
    "- [x] DepChildDone @done(" .. today .. ")",
  }, dep_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(dep_file))
  local dep_buf = vim.api.nvim_get_current_buf()
  -- 6a. toggle_todo blocked on heading with incomplete child
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local t_res = org.toggle_todo(dep_buf) -- DOING -> WAIT (allowed)
  check(t_res and vim.api.nvim_buf_get_lines(dep_buf, 0, 1, false)[1] == "## WAIT DepParent",
    "dependency enforcement allows DOING -> WAIT even with open child")
  local t_block = org.toggle_todo(dep_buf) -- WAIT -> DONE (blocked)
  check(not t_block and vim.api.nvim_buf_get_lines(dep_buf, 0, 1, false)[1] == "## WAIT DepParent",
    "dependency enforcement blocks toggle_todo WAIT -> DONE with open child")

  -- 6b. Agenda 't' blocked on parent with incomplete child
  vim.cmd("silent write")
  org.open_agenda({ scope = "global", filter = "DepParent" })
  local aw_d = org._agenda_win()
  local ab_d = org._agenda_buf()
  if aw_d and ab_d then
    for i, l in ipairs(vim.api.nvim_buf_get_lines(ab_d, 0, -1, false)) do
      if l:match("^%s+%[[GP]%]") and l:find("DepParent", 1, true) then
        vim.api.nvim_win_set_cursor(aw_d, { i, 0 })
        vim.api.nvim_feedkeys("t2", "tx", false)
        break
      end
    end
    pcall(vim.api.nvim_win_close, aw_d, true)
  end
  org.open_agenda({ scope = "global", filter = "" })
  if org._agenda_win() then pcall(vim.api.nvim_win_close, org._agenda_win(), true) end
  check(vim.api.nvim_buf_get_lines(dep_buf, 0, 1, false)[1] == "## WAIT DepParent",
    "dependency enforcement blocks Agenda 't' WAIT -> DONE with open child")

  -- 6c. Manual rx on parent checkbox blocked & reverted while child is open
  vim.api.nvim_buf_set_lines(dep_buf, 0, -1, false, {
    "- [/] CbDepParent",
    "  - [ ] CbDepChild",
  })
  org._refresh_buf(dep_buf)
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  vim.cmd("normal! rx")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = dep_buf })
  check(vim.wait(1000, function()
    return vim.api.nvim_buf_get_lines(dep_buf, 0, 1, false)[1] == "- [/] CbDepParent"
  end), "dependency enforcement reverts manual rx on parent checkbox with open child")

  -- 6d. Once child is completed/canceled, parent completes; disabling config allows override
  vim.g.inkstone_org_enforce_dependencies = false
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local t_override = org.toggle_todo(dep_buf)
  check(t_override and vim.api.nvim_buf_get_lines(dep_buf, 0, 1, false)[1]:find("^%- %[x%] CbDepParent") ~= nil,
    "inkstone_org_enforce_dependencies=false allows manual DONE override")
  vim.g.inkstone_org_enforce_dependencies = nil
  pcall(vim.api.nvim_buf_delete, dep_buf, { force = true })
  vim.fn.delete(dep_file)
end)()

-- #59 #F2: cookie refresh merges into preceding user edit undo block via undojoin
do
  local ub = vim.api.nvim_create_buf(true, false)
  vim.bo[ub].filetype = "markdown"
  vim.api.nvim_buf_set_lines(ub, 0, -1, false, { "# H [0/1]", "- [ ] task1" })
  vim.api.nvim_set_current_buf(ub)
  vim.cmd("let &undolevels = &undolevels")
  vim.cmd("normal! Gyy")
  vim.cmd("normal! p")
  org._update_cookies_in_buf(ub)
  local pasted = vim.api.nvim_buf_get_lines(ub, 0, -1, false)
  vim.cmd("normal! u")
  local undone = vim.api.nvim_buf_get_lines(ub, 0, -1, false)
  check(#pasted == 3 and pasted[1] == "# H [0/2]" and #undone == 2 and undone[1] == "# H [0/1]",
    string.format("single undo reverts both pasted task and cookie refresh (pasted=%s undone=%s) (#59 #F2)",
      vim.inspect(pasted), vim.inspect(undone)))
  pcall(vim.api.nvim_buf_delete, ub, { force = true })
end

-- #124 #F1: date_input_validated blocks submit on @sched > @due and updates footer live on <BS>
do
  local submitted = nil
  local db, dw = org._open_date_input_for_test("Schedule: ", "2026-12-25", function(val)
    submitted = val
  end, { kind = "sched", other_date = "2026-12-20" })
  vim.api.nvim_win_set_cursor(dw, { 1, 6 })
  vim.api.nvim_buf_call(db, function() vim.fn.maparg("<C-a>", "i", false, true).callback() end)
  check(vim.api.nvim_win_get_cursor(dw)[2] == 0 and vim.api.nvim_buf_get_lines(db, 0, 1, false)[1] == "2026-12-25",
    "#192 date prompt keeps its Readline Ctrl-A binding")
  local fcfg = vim.api.nvim_win_get_config(dw).footer
  local ftxt = (type(fcfg) == "table" and fcfg[1] and fcfg[1][1]) or ""
  local fhl = (type(fcfg) == "table" and fcfg[1] and fcfg[1][2]) or ""
  local cr_map = {}
  vim.api.nvim_buf_call(db, function()
    cr_map = vim.fn.maparg("<CR>", "i", false, true)
  end)
  cr_map.callback()
  local still_open = vim.api.nvim_win_is_valid(dw)
  check(submitted == nil and still_open and fhl == "DiagnosticError" and ftxt:find("晚于截止日期", 1, true) ~= nil,
    string.format("date_input_validated blocks @sched > @due submit with red footer (open=%s hl=%s txt=%q) (#124 #F1)",
      tostring(still_open), fhl, ftxt))
  -- Fix last digit via readline <BS> + buffer edit (2026-12-25 -> 2026-12-20) and confirm live footer update & submit
  local bs_map = {}
  vim.api.nvim_buf_call(db, function()
    bs_map = vim.fn.maparg("<BS>", "i", false, true)
  end)
  vim.api.nvim_win_set_cursor(dw, { 1, 10 })
  bs_map.callback()
  vim.api.nvim_buf_set_lines(db, 0, 1, false, { "2026-12-20" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = db })
  local fcfg2 = vim.api.nvim_win_get_config(dw).footer
  local fhl2 = (type(fcfg2) == "table" and fcfg2[1] and fcfg2[1][2]) or ""
  cr_map.callback()
  vim.wait(40, function() return submitted ~= nil end, 10)
  check(fhl2 == "DiagnosticOk" and submitted == "2026-12-20",
    string.format("fixing @sched updates footer to DiagnosticOk and allows submit (hl=%s val=%s) (#124 #F1)",
      fhl2, tostring(submitted)))
end

-- #131: Agenda archive rejects single checkbox task & preserves blank line on restore
do
  local af = notes_dir .. "/arch_blank_131.md"
  local today_s = parser.today_str(0)
  vim.fn.writefile({
    "## TODO Parent Heading131\\",
    "        归档末行 @due(" .. today_s .. ")",
    "- [ ] SingleCheckbox131 @due(" .. today_s .. ")",
    "",
    "## TODO SiblingHeading131 @due(" .. today_s .. ")",
    "- [ ] next item",
  }, af)
  vim.cmd("edit! " .. vim.fn.fnameescape(af))
  local sbuf = vim.api.nvim_get_current_buf()
  org.open_agenda({ scope = "global" })
  local aw = org._agenda_win()
  local ab = org._agenda_buf()
  local cb_row = nil
  for i, l in ipairs(vim.api.nvim_buf_get_lines(ab, 0, -1, false)) do
    if l:find("SingleCheckbox131", 1, true) then cb_row = i; break end
  end
  check(cb_row ~= nil, "Agenda shows single checkbox task (#131)")
  if cb_row then
    vim.api.nvim_win_set_cursor(aw, { cb_row, 0 })
    vim.api.nvim_feedkeys("a", "tx", false)
  end
  check(#vim.api.nvim_buf_get_lines(sbuf, 0, -1, false) == 6,
    "Agenda 'a' refuses to archive a single checkbox task (#131)")
  -- Archive heading subtree and restore it via Agenda Archived 'u' (with session undo record)
  local hd_row = nil
  for i, l in ipairs(vim.api.nvim_buf_get_lines(ab, 0, -1, false)) do
    if l:find("Parent Heading131", 1, true) then hd_row = i; break end
  end
  if hd_row then
    vim.api.nvim_win_set_cursor(aw, { hd_row, 0 })
    vim.api.nvim_feedkeys("a2", "tx", false)
  end
  local after_arch = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
  check(#after_arch == 2, "Agenda 'a' archives heading subtree cleanly (#131)")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
  local rr1 = nil
  for i, l in ipairs(vim.api.nvim_buf_get_lines(ab, 0, -1, false)) do
    if l:find("Parent Heading131", 1, true) then rr1 = i; break end
  end
  if rr1 then
    vim.api.nvim_win_set_cursor(aw, { rr1, 0 })
    vim.api.nvim_feedkeys("u2", "tx", false)
  end
  local rest1 = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
  check(#rest1 == 6 and rest1[2] == "        归档末行 @due(" .. today_s .. ")" and rest1[4] == "" and rest1[5]:find("SiblingHeading131", 1, true) ~= nil,
    "Agenda archive 'u' preserves blank separator line before next heading (#131, got " .. vim.inspect(rest1) .. ")")
  -- Also test restore fallback without session undo record (archive.md direct parse)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
  local hd_row2 = nil
  for i, l in ipairs(vim.api.nvim_buf_get_lines(ab, 0, -1, false)) do
    if l:find("Parent Heading131", 1, true) then hd_row2 = i; break end
  end
  if hd_row2 then
    vim.api.nvim_win_set_cursor(aw, { hd_row2, 0 })
    vim.api.nvim_feedkeys("a2", "tx", false)
  end
  org._archive_undo_clear()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
  local rr2 = nil
  for i, l in ipairs(vim.api.nvim_buf_get_lines(ab, 0, -1, false)) do
    if l:find("Parent Heading131", 1, true) then rr2 = i; break end
  end
  if rr2 then
    vim.api.nvim_win_set_cursor(aw, { rr2, 0 })
    vim.api.nvim_feedkeys("u2", "tx", false)
  end
  local rest2 = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
  check(#rest2 == 6 and rest2[2] == "        归档末行 @due(" .. today_s .. ")" and rest2[4] == "" and rest2[5]:find("SiblingHeading131", 1, true) ~= nil,
    "Agenda archive 'u' fallback restores blank separator line before next heading (#131, got " .. vim.inspect(rest2) .. ")")
  pcall(vim.api.nvim_win_close, aw, true)
end

-- Failure-injection: Org Sync commit hook rejection, unresolved conflict abort, init_repo failure, and Org archive write failure
;(function()
  local org_sync = require("inkstone.plugins.org_sync")
  local sync_repo = base .. "/fail_sync_repo"
  vim.fn.mkdir(sync_repo, "p", 0x1ed)
  vim.fn.writefile({ "# Test note" }, sync_repo .. "/a.md")
  vim.fn.system({ "git", "-C", sync_repo, "init", "-b", "main" })
  vim.fn.system({ "git", "-C", sync_repo, "config", "user.name", "Test" })
  vim.fn.system({ "git", "-C", sync_repo, "config", "user.email", "test@example.com" })
  local hook_path = sync_repo .. "/.git/hooks/pre-commit"
  vim.fn.writefile({ "#!/bin/sh", "echo 'hook rejected' >&2", "exit 1" }, hook_path)
  vim.fn.setfperm(hook_path, "rwxr-xr-x")

  -- 1) init_repo surfaces commit failure instead of reporting ok
  local init_ok, init_msg = nil, nil
  org_sync.init_repo(sync_repo, nil, function(ok, msg)
    init_ok = ok
    init_msg = msg
  end)
  vim.wait(3000, function() return init_ok ~= nil end, 20)
  check(init_ok == false and org_sync.status().state == "error"
    and tostring(init_msg):find("hook rejected", 1, true) ~= nil,
    "org_sync.init_repo fails loudly when pre-commit hook rejects commit (got ok=" .. tostring(init_ok) .. " state=" .. tostring(org_sync.status().state) .. ")")

  -- 2) sync() surfaces commit failure instead of treating it as nothing-to-commit
  local s_ok, s_msg = nil, nil
  org_sync.sync(sync_repo, { manual = false }, function(ok, msg)
    s_ok = ok
    s_msg = msg
  end)
  vim.wait(3000, function() return s_ok ~= nil end, 20)
  check(s_ok == false and org_sync.status().state == "error"
    and tostring(s_msg):find("commit failed", 1, true) ~= nil,
    "org_sync.sync fails loudly when commit is rejected (got ok=" .. tostring(s_ok) .. " msg=" .. tostring(s_msg) .. ")")

  -- 3) Remove hook, create initial commit, then simulate unresolved merge conflict (MERGE_HEAD)
  vim.fn.delete(hook_path)
  vim.fn.system({ "git", "-C", sync_repo, "add", "-A" })
  vim.fn.system({ "git", "-C", sync_repo, "commit", "-m", "init" })
  local head_sha = vim.trim(vim.fn.system({ "git", "-C", sync_repo, "rev-parse", "HEAD" }))
  vim.fn.writefile({ "<<<<<<< HEAD", "conflict", "=======", "other", ">>>>>>> branch" }, sync_repo .. "/a.md")
  vim.fn.writefile({ head_sha }, sync_repo .. "/.git/MERGE_HEAD")
  local c_ok, c_msg = nil, nil
  org_sync.sync(sync_repo, { manual = false }, function(ok, msg)
    c_ok = ok
    c_msg = msg
  end)
  vim.wait(3000, function() return c_ok ~= nil end, 20)
  local head_after = vim.trim(vim.fn.system({ "git", "-C", sync_repo, "rev-parse", "HEAD" }))
  check(c_ok == false and org_sync.status().state == "conflict" and head_after == head_sha,
    "org_sync.sync refuses to add/commit when unresolved conflict state exists (state=" .. tostring(org_sync.status().state) .. " msg=" .. tostring(c_msg) .. ")")
  vim.fn.delete(sync_repo .. "/.git/MERGE_HEAD")

  -- 4) Org archive write failure must preserve source buffer subtree with zero data loss
  local arch_fail_dir = base .. "/arch_fail_notes"
  vim.fn.mkdir(arch_fail_dir, "p", 0x1ed)
  -- Create a directory at archive.md so fs_rename / writefile fails cleanly
  vim.fn.mkdir(arch_fail_dir .. "/archive.md", "p", 0x1ed)
  local prev_org_dir = vim.g.inkstone_org_dir
  vim.g.inkstone_org_dir = arch_fail_dir
  local src_f = arch_fail_dir .. "/keep.md"
  local src_orig = { "## TODO KeepMeOnFailure", "- [ ] Important child task" }
  vim.fn.writefile(src_orig, src_f)
  vim.cmd("edit! " .. vim.fn.fnameescape(src_f))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local arch_res = org.archive_subtree()
  local src_after = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  check(arch_res == false and #src_after == 2 and src_after[1] == "## TODO KeepMeOnFailure",
    "org.archive_subtree preserves source content when archive.md write fails")
  vim.g.inkstone_org_dir = prev_org_dir
end)()

-- Active item background highlight in Agenda panel
do
  local active_hl = vim.api.nvim_get_hl(0, { name = "InkstonePanelActiveItem", link = false })
  check(type(active_hl) == "table" and active_hl.bg ~= nil,
    "InkstonePanelActiveItem highlight group defined with bg")
  local hl_dir = base .. "/active_hl_notes"
  vim.fn.mkdir(hl_dir, "p", 0x1ed)
  vim.fn.writefile({
    "# Tasks",
    "## TODO AlphaTask",
    "## TODO BetaTask",
  }, hl_dir .. "/tasks.md")
  local prev_dir = vim.g.inkstone_org_dir
  vim.g.inkstone_org_dir = hl_dir
  org.open_agenda({ mode = "active", scope = "global", filter = "" })
  local abuf = org._agenda_buf()
  local awin = org._agenda_win()
  local ans = org._agenda_active_ns
  check(abuf ~= nil and awin ~= nil and vim.wo[awin].cursorline == false,
    "agenda panel disables dark cursorline in favor of active item highlight")
  vim.api.nvim_win_set_cursor(awin, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = abuf })
  local em_hdr = vim.api.nvim_buf_get_extmarks(abuf, ans, 0, -1, { details = true })
  check(#em_hdr == 0, "agenda active highlight cleared on non-item header row")
  local lines = vim.api.nvim_buf_get_lines(abuf, 0, -1, false)
  local alpha_row, beta_row = nil, nil
  for i, l in ipairs(lines) do
    if l:find("AlphaTask", 1, true) then alpha_row = i end
    if l:find("BetaTask", 1, true) then beta_row = i end
  end
  check(alpha_row ~= nil and beta_row ~= nil, "found AlphaTask and BetaTask rows in agenda")
  if alpha_row and beta_row then
    vim.api.nvim_win_set_cursor(awin, { alpha_row, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = abuf })
    local em_a = vim.api.nvim_buf_get_extmarks(abuf, ans, 0, -1, { details = true })
    check(#em_a == 1 and em_a[1][2] == alpha_row - 1
      and em_a[1][4] and em_a[1][4].line_hl_group == "InkstonePanelActiveItem",
      "agenda highlights AlphaTask row with InkstonePanelActiveItem")
    vim.api.nvim_win_set_cursor(awin, { beta_row, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = abuf })
    local em_b = vim.api.nvim_buf_get_extmarks(abuf, ans, 0, -1, { details = true })
    check(#em_b == 1 and em_b[1][2] == beta_row - 1
      and em_b[1][4] and em_b[1][4].line_hl_group == "InkstonePanelActiveItem",
      "agenda moves active highlight to BetaTask row on CursorMoved")
    vim.api.nvim_win_set_cursor(awin, { 1, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = abuf })
    local em_clear = vim.api.nvim_buf_get_extmarks(abuf, ans, 0, -1, { details = true })
    check(#em_clear == 0, "agenda clears active highlight when returning to non-item row")
  end
  if awin and vim.api.nvim_win_is_valid(awin) then
    vim.api.nvim_win_close(awin, true)
  end
  vim.g.inkstone_org_dir = prev_dir
end

-- Phase 1: Parsing robustness (frontmatter, CommonMark fences, inline code masking,
-- multiline unification, CJK tags, extended dates/time/repeaters, @effort, single-source spans)
;(function()
  -- 1) YAML frontmatter immunity vs unclosed horizontal rule
  local fm_lines = {
    "---",
    "title: 测试笔记",
    "tags: demo",
    "---",
    "# TODO Real Heading",
    "- [ ] Real Task",
  }
  local fm_parsed = parser.parse_lines(fm_lines, "fm.md")
  check(fm_parsed.frontmatter ~= nil and fm_parsed.frontmatter.end_lnum == 4
    and fm_parsed.frontmatter.fields.title == "测试笔记",
    "frontmatter parsed with fields and end_lnum")
  check(#fm_parsed.headings == 1 and fm_parsed.headings[1].lnum == 5 and #fm_parsed.tasks == 2,
    "frontmatter skipped by parse_lines")
  local fm_folds = parser.compute_fold_levels(fm_lines)
  check(fm_folds[1] == "0" and fm_folds[2] == "0" and fm_folds[4] == "0" and fm_folds[5] == ">1",
    "frontmatter lines have fold level 0")
  local hr_lines = { "---", "# TODO After HR", "- [ ] Task After HR" }
  local hr_parsed = parser.parse_lines(hr_lines, "hr.md")
  check(hr_parsed.frontmatter == nil and #hr_parsed.headings == 1 and #hr_parsed.tasks == 2,
    "unclosed leading --- treated as horizontal rule, does not swallow document")
  local fm_tbl_lines = { "---", "| a | b |", "| --- | --- |", "| 1 | 2 |", "---", "| c|d |", "| ---|--- |", "| 3|4 |" }
  local fm_tbl_out, fm_tbl_ch = require("inkstone.plugins.org_table").format_all_tables(fm_tbl_lines)
  check(fm_tbl_ch and fm_tbl_out[2] == "| a | b |" and fm_tbl_out[6] == "| c   | d   |",
    "format_all_tables skips frontmatter and formats body table")
  local fm_wc = parser.count_words({ "---", "ignored words here", "---", "hi 你好" })
  check(fm_wc.words == 3, "count_words ignores YAML frontmatter (got " .. tostring(fm_wc.words) .. ")")

  -- 2) CommonMark backtick fence bug fix: single-line ```inline``` does NOT open a fence
  local cm_lines = {
    "```inline code```",
    "# TODO Heading After Inline Triple Backtick",
    "- [ ] Task After Inline Triple Backtick",
  }
  local cm_parsed = parser.parse_lines(cm_lines, "cm.md")
  check(#cm_parsed.headings == 1 and #cm_parsed.tasks == 2,
    "single-line triple-backtick inline span does not open unclosed code fence")
  check(not parser.is_ignored_line(cm_lines, 2),
    "is_ignored_line returns false after single-line triple-backtick inline span")

  -- 3) Inline code span masking & immunity (links, metadata, cookies, mutations)
  local ic_line = "示例 `[[fake]]` 和 `` `@due(2026-01-01)` `` 与 `[0/3]` 以及 `a/b.lua:12` :real: @due(2027-02-03)"
  local masked = parser.mask_inline_code(ic_line)
  check(#masked == #ic_line and not masked:find("fake", 1, true)
    and not masked:find("2026-01-01", 1, true) and not masked:find("0/3", 1, true)
    and masked:find(":real:", 1, true) ~= nil and masked:find("@due(2027-02-03)", 1, true) ~= nil,
    "mask_inline_code preserves byte offsets and masks inline code spans only")
  local ic_task_line = "## TODO Task `[0/3]` `[[fake]]` `@due(2026-01-01)` :real: @due(2027-02-03)"
  local ic_parsed = parser.parse_lines({ ic_task_line }, "ic.md")
  check(#ic_parsed.links == 0 and ic_parsed.tasks[1].due == "2027-02-03"
    and ic_parsed.tasks[1].cookie == nil
    and #ic_parsed.tasks[1].tags == 1 and ic_parsed.tasks[1].tags[1] == "real",
    "parse_lines ignores links, dates, cookies inside inline code spans")
  local fake_col = ic_task_line:find("fake", 1, true) - 1
  check(parser.link_at_cursor(ic_task_line, fake_col) == nil,
    "link_at_cursor ignores wiki links inside inline code spans")
  local ic_upd = parser.set_date_on_line(ic_task_line, "due", "2027-03-04")
  check(ic_upd:find("`@due(2026-01-01)`", 1, true) ~= nil
    and ic_upd:find("@due(2027-03-04)", 1, true) ~= nil
    and ic_upd:find("@due(2027-02-03)", 1, true) == nil,
    "set_date_on_line leaves inline-code @due untouched")
  local ck_in = { "## TODO Parent `[0/3]` [0/1]", "- [x] Done Child" }
  local ck_out = parser.update_cookies(ck_in)
  check(ck_out[1]:find("`[0/3]`", 1, true) ~= nil and ck_out[1]:find("[1/1]", 1, true) ~= nil,
    "update_cookies preserves inline-code cookie text while updating real cookie")

  -- 4) CJK tags vs Chinese prose colons
  local cjk_parsed = parser.parse_lines({
    "## TODO 优化查询性能 :工作:后端:p0: @effort(1h30m) @due(2027-01-10)",
    "## TODO 说明：测试：结果",
  }, "cjk.md")
  check(#cjk_parsed.tasks[1].tags == 3 and cjk_parsed.tasks[1].tags[1] == "工作"
    and cjk_parsed.tasks[1].tags[2] == "后端" and cjk_parsed.tasks[1].effort == "1h30m",
    "CJK tags and @effort parsed cleanly")
  check(#cjk_parsed.tasks[2].tags == 0,
    "Chinese fullwidth punctuation is not misparsed as tags")

  -- 5) Multi-line task unification & exact span line numbers
  local ml_lines = {
    "## TODO 多行任务标题 \\",
    "        续行内容 :工作: @due(2027-01-15 14:30 +1w) @effort(2h)",
  }
  local ml_parsed = parser.parse_lines(ml_lines, "ml.md")
  local mlt = ml_parsed.tasks[1]
  check(mlt and mlt.end_lnum == 2 and mlt.due == "2027-01-15" and mlt.due_time == "14:30"
    and mlt.due_repeater == "+1w" and mlt.effort == "2h" and mlt.tags[1] == "工作",
    "multi-line task merges continuation-line tags, date/time/repeater, and effort")
  local due_span_line, eff_span_line = nil, nil
  for _, sp in ipairs(ml_parsed.spans) do
    if sp.kind == "due" then due_span_line = sp.lnum end
    if sp.kind == "effort" then eff_span_line = sp.lnum end
  end
  check(due_span_line == 2 and eff_span_line == 2,
    "multi-line metadata highlight spans placed on exact continuation line")

  -- 6) Live buffer extmark immunity via single-source parsed.spans
  local sp_file = notes_dir .. "/spans_p1.md"
  vim.fn.writefile({
    "## TODO 实时高亮 `@due(2026-01-01)` :后端: @due(2027-02-05)",
  }, sp_file)
  vim.cmd("edit! " .. vim.fn.fnameescape(sp_file))
  org._refresh_buf(0)
  local sp_marks = vim.api.nvim_buf_get_extmarks(0, org._org_ns, 0, -1, { details = true })
  local overdue_cnt, date_cnt, tag_cnt = 0, 0, 0
  for _, m in ipairs(sp_marks) do
    local g = m[4] and m[4].hl_group
    if g == "InkstoneOrgOverdue" then overdue_cnt = overdue_cnt + 1
    elseif g == "InkstoneOrgDate" then date_cnt = date_cnt + 1
    elseif g == "InkstoneOrgTag" then tag_cnt = tag_cnt + 1 end
  end
  check(overdue_cnt == 0 and date_cnt == 1 and tag_cnt == 1,
    "live highlights use parsed.spans (inline-code fake overdue date not highlighted)")

  -- 7) Extended date/time/repeater resolution & validation
  local base_d = "2027-01-31" -- Sunday
  check(parser.resolve_date_input("yesterday", base_d) == "2027-01-30", "yesterday resolves relative to base")
  check(parser.resolve_date_input("-2d", base_d) == "2027-01-29", "-2d resolves cleanly")
  check(parser.resolve_date_input("+1m", "2027-01-31") == "2027-02-28", "+1m clamps Jan 31 to Feb 28")
  check(parser.resolve_date_input("+1m", "2028-01-31") == "2028-02-29", "+1m clamps Jan 31 to leap-year Feb 29")
  check(parser.resolve_date_input("+1y", "2028-02-29") == "2029-02-28", "+1y clamps leap day to Feb 28")
  check(parser.resolve_date_input("mon", "2027-01-31") == "2027-02-01", "weekday 'mon' resolves to upcoming Monday")
  check(parser.resolve_date_input("next fri", "2027-01-31") == "2027-02-05", "'next fri' resolves to next week Friday")
  check(parser.resolve_date_input("2027-02-10 23:59 +1w", base_d) == "2027-02-10 23:59 +1w",
    "full date + time + repeater resolves")
  local _, err_tm = parser.resolve_date_input("2027-02-10 25:00", base_d)
  check(err_tm ~= nil, "invalid time 25:00 rejected")
  local _, err_rep = parser.resolve_date_input("2027-02-10 +0d", base_d)
  check(err_rep ~= nil, "invalid repeater +0d rejected")
  local ok_t1 = parser.check_sched_vs_due("2027-02-10 14:00", "2027-02-10 15:00")
  local ok_t2 = parser.check_sched_vs_due("2027-02-10 14:00", "2027-02-10 13:00")
  check(ok_t1 == false and ok_t2 == true, "_check_sched_vs_due compares same-day HH:MM times")

  -- 8) Repeater advancement (+, .+, ++) & empty checkbox cycling
  local r1 = parser.advance_repeater_date("2027-01-01 +1w", "2027-01-20")
  local r2 = parser.advance_repeater_date("2027-01-01 .+3d", "2027-01-20")
  local r3 = parser.advance_repeater_date("2027-01-01 09:00 ++1w", "2027-01-20")
  check(r1 == "2027-01-08 +1w" and r2 == "2027-01-23 .+3d" and r3 == "2027-01-22 09:00 ++1w",
    "advance_repeater_date supports +, .+, ++ catch-up semantics")
  local rc_line, rc_ch, rc_st, rc_info = parser.cycle_todo_line("- [/] 每周复盘 @due(2027-01-05 +1w)", { base_date = "2027-01-05" })
  check(rc_ch and rc_st == "TODO" and rc_info and rc_info.repeated
    and rc_line == "- [ ] 每周复盘 @due(2027-01-12 +1w)",
    "cycle_todo_line auto-advances repeating checkbox back to TODO without @done")
  local rh_line, rh_ch, rh_info = parser.set_state_on_line("## TODO 月度账单 @sched(2027-01-31 +1m)", "DONE", { base_date = "2027-01-31" })
  check(rh_ch and rh_info and rh_info.repeated
    and rh_line == "## TODO 月度账单 @sched(2027-02-28 +1m)",
    "set_state_on_line DONE auto-advances repeating heading back to TODO")
  local empty_cb_parsed = parser.parse_lines({ "- [ ]" }, "empty_cb.md")
  local ec_next = parser.cycle_todo_line("- [ ]")
  check(#empty_cb_parsed.tasks == 1 and ec_next == "- [/]",
    "empty checkbox '- [ ]' parses and cycles cleanly")
end)()

acp.stop({ force = true })
vim.fn.delete(base, "rf")

io.stdout:write("ORG E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
