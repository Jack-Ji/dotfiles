-- Isolated regression tests for Inkstone Org Stages 1.5-5:
-- parser extensions/index/tx, org_calendar, org_table (+ calc formulas),
-- org_agenda (multi-view/presets/filters/refile), and org_capture (multi-line templates/drafts).
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local platform = require("inkstone.core.platform")
local org = require("inkstone.plugins.org")
local parser = require("inkstone.plugins.org_parser")
local cal = require("inkstone.plugins.org_calendar")
local tbl = require("inkstone.plugins.org_table")
local agenda = require("inkstone.plugins.org_agenda")
local capture = require("inkstone.plugins.org_capture")

local base = vim.fn.tempname()
vim.fn.mkdir(base, "p", 0x1ed)
base = platform.canonical(base)
local notes_dir = base .. "/notes"
local repo_dir = base .. "/repo"
vim.fn.mkdir(notes_dir, "p", 0x1ed)
vim.fn.mkdir(repo_dir, "p", 0x1ed)
vim.fn.mkdir(repo_dir .. "/.git", "p", 0x1ed)
vim.g.inkstone_org_dir = notes_dir
vim.g.inkstone_org_include_repo = true

-- Stage 1.5: ISO week, natural dates, shift_date_spec, org_index cache, atomic 2-file tx, manual repeater rollover
local function test_stage_1_5()
  local iy, iw = parser.iso_week("2027-01-04")
  check(iy == 2027 and iw == 1, "iso_week 2027-01-04 is 2027-W01")
  check(parser.resolve_date_input("w02", "2027-01-02") == "2027-01-11", "resolve w02 -> Monday 2027-01-11")
  check(parser.resolve_date_input("2027-w05", "2027-01-02") == "2027-02-01", "resolve 2027-w05 -> 2027-02-01")
  check(parser.resolve_date_input("sep 15", "2027-01-02") == "2027-09-15", "resolve 'sep 15' same year")
  check(parser.resolve_date_input("15 jan", "2027-05-01") == "2028-01-15", "resolve '15 jan' rolls to next year")
  check(parser.resolve_date_input("2028 sep 15", "2027-01-02") == "2028-09-15", "resolve '2028 sep 15' explicit year")
  local _, feb_err = parser.resolve_date_input("feb 30", "2027-01-02")
  check(feb_err ~= nil, "resolve 'feb 30' rejected")
  check(parser.shift_date_spec("2027-01-31 14:30 +1w", "m", 1) == "2027-02-28 14:30 +1w",
    "shift_date_spec preserves time and repeater while clamping month end")

  -- org_index cache hit & dirty buffer invalidation
  local f1 = notes_dir .. "/idx_test.md"
  vim.fn.writefile({ "# Index Root", "## TODO ItemA" }, f1)
  org._clear_file_index()
  local e1 = org._get_indexed_file(f1)
  local e2 = org._get_indexed_file(f1)
  check(e1 ~= nil and e1 == e2 and #e1.parsed.tasks == 1, "org_index caches unchanged file on disk")
  vim.cmd("edit! " .. vim.fn.fnameescape(f1))
  local b1 = vim.api.nvim_get_current_buf()
  local e3 = org._get_indexed_file(f1)
  check(e3 ~= nil and e3.loaded_buf == b1, "org_index switches to loaded buffer")
  vim.api.nvim_buf_set_lines(b1, 2, 2, false, { "## TODO DirtyTask" })
  local e4 = org._get_indexed_file(f1)
  check(e4 ~= nil and #e4.parsed.tasks == 2, "org_index invalidates immediately on dirty buffer changedtick")
  vim.cmd("write!")

  -- Atomic 2-file move_subtree_tx: cross-file heading level adjust + self-move guard + rollback
  local src_f = notes_dir .. "/refile_src.md"
  local dst_f = notes_dir .. "/refile_dst.md"
  vim.fn.writefile({ "# Src", "## TODO Moving [1/1]", "- [x] Done Child", "## TODO Stay" }, src_f)
  vim.fn.writefile({ "# Dst", "## Project" }, dst_f)
  local ok_self, err_self = org._move_subtree_tx(
    { file = src_f, start_lnum = 2, end_lnum = 3, kind = "heading" },
    { file = src_f, heading_lnum = 2, level = 2 }
  )
  check(ok_self == false and tostring(err_self):find("自身", 1, true) ~= nil,
    "_move_subtree_tx rejects moving subtree into itself")

  local ok_mv, rec_mv = org._move_subtree_tx(
    { file = src_f, start_lnum = 2, end_lnum = 3, kind = "heading" },
    { file = dst_f, heading_lnum = 2, level = 2 }
  )
  local dst_after = vim.fn.readfile(dst_f)
  local src_after = vim.fn.readfile(src_f)
  local dst_joined = table.concat(dst_after, "\n")
  check(ok_mv and rec_mv ~= nil and dst_joined:find("### TODO Moving [1/1]", 1, true) ~= nil and #src_after == 2,
    "_move_subtree_tx moves cross-file subtree and adjusts heading level ## -> ### (dst=" .. vim.inspect(dst_after) .. ")")

  -- Symlink refusal
  local link_f = notes_dir .. "/sym_dst.md"
  vim.uv.fs_symlink(dst_f, link_f)
  local ok_sym = org._move_subtree_tx(
    { file = src_f, start_lnum = 2, end_lnum = 2, kind = "heading" },
    { file = link_f, heading_lnum = nil, level = 0 }
  )
  check(ok_sym == false, "_move_subtree_tx refuses symlink destination")
  pcall(vim.uv.fs_unlink, link_f)

  -- Manual edit repeating task rollover via cookie refresh
  local rep_f = notes_dir .. "/manual_rep.md"
  vim.fn.writefile({ "- [/] 每日站会 @due(2027-01-02 +1d)" }, rep_f)
  vim.cmd("edit! " .. vim.fn.fnameescape(rep_f))
  local rb = vim.api.nvim_get_current_buf()
  org._refresh_buf(rb)
  vim.api.nvim_buf_set_lines(rb, 0, 1, false, { "- [x] 每日站会 @due(2027-01-02 +1d)" })
  vim.cmd("doautocmd TextChanged")
  vim.wait(400, function()
    return (vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1] or ""):find("2027-01-03", 1, true) ~= nil
  end, 20)
  local rep_after = vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1] or ""
  check(rep_after == "- [ ] 每日站会 @due(2027-01-03 +1d)",
    "manual edit [x] on repeating task rolls date forward and resets to [ ] (got: " .. rep_after .. ")")
end

-- Stage 2: Interactive Date & Calendar Picker
local function test_stage_2_calendar()
  local grid = cal._build_month_grid(2027, 1, "2027-01-15", "2027-01-02", {
    ["2027-01-08"] = { count = 2, overdue = false },
    ["2027-01-01"] = { count = 1, overdue = true },
  }, { time = "14:30", repeater = "+1w" })
  check(grid.title:find("2027-01", 1, true) ~= nil and grid.lines[1]:find("Mo", 1, true) ~= nil,
    "calendar month grid header and title generated")
  local widths_ok = true
  for i = 1, 7 do
    local l = grid.lines[i]
    if l and vim.fn.strdisplaywidth(l) ~= #l then widths_ok = false end
  end
  check(widths_ok, "calendar month grid uses pure ASCII (zero EAW=A misalignment)")
  local joined = table.concat(grid.lines, "\n")
  check(joined:find("[15]", 1, true) ~= nil and joined:find("* 2*", 1, true) ~= nil
    and joined:find("8+", 1, true) ~= nil and joined:find("T:14:30", 1, true) ~= nil
    and joined:find("R:+1w", 1, true) ~= nil,
    "calendar marks selected, today, workload dots, time and repeater")

  -- Interactive navigation preserving time & repeater + @sched <= @due validation
  local got_val = nil
  local ib, iw, cb, cw = cal.open({
    prompt = "Schedule: ",
    default_val = "2027-01-15 14:30 +1w",
    kind = "sched",
    other_date = "2027-01-20",
    base_date = "2027-01-02",
  }, function(val) got_val = val end)
  check(ib ~= nil and iw ~= nil and cb ~= nil and cw ~= nil
    and vim.api.nvim_win_is_valid(iw) and vim.api.nvim_win_is_valid(cw),
    "org_calendar.open opens stacked input + calendar floats")

  -- Insert-mode <M-l> shifts +1 day while preserving 14:30 +1w
  local ml_map = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("<M-l>", "i", false, true) end)
  if ml_map and ml_map.callback then ml_map.callback() end
  check(vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1] == "2027-01-16 14:30 +1w",
    "calendar Insert <M-l> shifts +1d preserving time and repeater")

  -- Normal-mode 'j' (+1w -> 2027-01-23 > due 2027-01-20) blocks <CR> submit!
  local j_map = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("j", "n", false, true) end)
  if j_map and j_map.callback then j_map.callback() end
  check(vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1] == "2027-01-23 14:30 +1w",
    "calendar Normal 'j' shifts +1w")
  local cr_map = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("<CR>", "n", false, true) end)
  if cr_map and cr_map.callback then cr_map.callback() end
  check(vim.api.nvim_win_is_valid(iw), "calendar blocks submit when @sched > @due")

  -- Normal-mode 'k' (-1w -> 2027-01-16 <= 2027-01-20), 'r' cycles repeater, then <CR> submits
  local k_map = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("k", "n", false, true) end)
  if k_map and k_map.callback then k_map.callback() end
  local r_map = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("r", "n", false, true) end)
  if r_map and r_map.callback then r_map.callback() end
  if cr_map and cr_map.callback then cr_map.callback() end
  vim.wait(200, function() return got_val ~= nil end, 10)
  check(got_val == "2027-01-16 14:30 +1m",
    "calendar 'r' cycled +1w -> +1m and submitted cleanly (got: " .. tostring(got_val) .. ")")
  check(not vim.api.nvim_win_is_valid(iw) and not vim.api.nvim_win_is_valid(cw),
    "calendar closed both floats cleanly after submit")
end

-- Stage 3: Table Manager & Safe Spreadsheet Formulas
local function test_stage_3_table()
  local sample = {
    "| 项目 | 单价 | 数量 | 小计 |",
    "| :--- | ---: | ---: | ---: |",
    "| 书籍 | 45.5 | 2 | 0 |",
    "| 外设 | 199 | 1 | 0 |",
    "| 合计 | | 0 | 0 |",
    "<!-- calc: $4 = $2 * $3; %.2f | @last$3 = SUM($3); @last$4 = SUM($4); %.2f -->",
  }
  local calc_out, calc_ch, calc_errs = tbl.recalc_table(sample, 3)
  check(calc_ch and #calc_errs == 0
    and calc_out[3]:find("91.00", 1, true) ~= nil
    and calc_out[4]:find("199.00", 1, true) ~= nil
    and calc_out[5]:find("3", 1, true) ~= nil
    and calc_out[5]:find("290.00", 1, true) ~= nil,
    "recalc_table computes $4=$2*$3 and @last SUM($3)/SUM($4) cleanly")

  -- Formula error handling (div by zero)
  local div0 = { "| a | b |", "| --- | --- |", "| 10 | 0 |", "<!-- calc: $2 = $1 / 0 -->" }
  local d0_out, _, d0_errs = tbl.recalc_table(div0, 3)
  check(#d0_errs > 0 and d0_out[3]:find("#ERR", 1, true) ~= nil,
    "recalc_table writes #ERR and reports division by zero")

  -- @-$c running balance + ROUND/AVG/COUNT/MIN/MAX/ABS
  local bal = {
    "| dt | amt | bal |",
    "| --- | --- | --- |",
    "| 1 | 100 | 0 |",
    "| 2 | -25 | 0 |",
    "| 3 | 50 | 0 |",
    "<!-- calc: $3 = @-$3 + $2 -->",
  }
  local bal_out, _, bal_errs = tbl.recalc_table(bal, 3)
  check(#bal_errs == 0 and bal_out[3]:find("100", 1, true) ~= nil
    and bal_out[4]:find("75", 1, true) ~= nil and bal_out[5]:find("125", 1, true) ~= nil,
    "recalc_table supports @-$c running balance")

  -- Row/Col CRUD & align cycle
  local t0 = tbl.create_table(2, 2, "")
  check(#t0 == 4, "create_table 2x2 generates 4 lines")
  local t1, _, _, c1 = tbl.insert_row(t0, 3, 1)
  check(c1 and #t1 == 5, "insert_row adds row below")
  local t2, _, _, c2 = tbl.delete_row(t1, 4)
  check(c2 and #t2 == 4, "delete_row removes data row")
  local t3, _, _, c3 = tbl.insert_col(t0, 1, 2, 1)
  check(c3 and t3[1]:find("Col 1", 1, true) and select(2, t3[1]:gsub("|", "")) == 4, "insert_col adds column")
  local t4, _, _, c4 = tbl.delete_col(t3, 1, 2)
  check(c4 and select(2, t4[1]:gsub("|", "")) == 3, "delete_col removes column")
  local t5, _, _, c5 = tbl.move_col(t0, 1, 2, 1)
  check(c5 and t5[1]:find("Col 2 | Col 1", 1, true) ~= nil, "move_col swaps columns")
  local t6, _, _, c6 = tbl.cycle_col_align(t0, 1, 2)
  check(c6 and t6[2]:find(":---:", 1, true) ~= nil, "cycle_col_align cycles left -> center")
  local t7, _, _, c7 = tbl.cycle_col_align(t6, 1, 2)
  check(c7 and t7[2]:find("---:", 1, true) ~= nil, "cycle_col_align cycles center -> right")

  -- Multi-type sort + @last summary row protection
  local sort_in = {
    "| item | price |",
    "| --- | --- |",
    "| b | 200 |",
    "| a | 20 |",
    "| c | 1,000 |",
    "| TOTAL | 1220 |",
    "<!-- calc: @last$2 = SUM($2) -->",
  }
  local s_out, _, _, s_ch = tbl.sort_table(sort_in, 3, 11, { mode = "auto", desc = false })
  check(s_ch and s_out[3]:find("20", 1, true) ~= nil and s_out[4]:find("200", 1, true) ~= nil
    and s_out[5]:find("1,000", 1, true) ~= nil and s_out[6]:find("TOTAL", 1, true) ~= nil,
    "sort_table auto-detects numeric with commas and preserves @last summary row")

  -- CSV/TSV RFC4180 round-trip (with quoted comma & pipe escaping)
  local md_from_csv = tbl.from_delimited({ 'name,note', '"a,b","x|y"' })
  check(#md_from_csv == 3 and md_from_csv[3]:find("a,b", 1, true) ~= nil
    and md_from_csv[3]:find("x\\|y", 1, true) ~= nil,
    "from_delimited handles quoted commas and escapes pipes")
  local back_csv = tbl.to_delimited(md_from_csv, 1, ",")
  check(#back_csv == 2 and back_csv[2] == '"a,b",x|y',
    "to_delimited round-trips quoted CSV cleanly")
end

-- Stage 4: Multi-View Agenda, Presets & Enhanced Filter Predicates
local function test_stage_4_agenda()
  local today = parser.today_str(0)
  local af = notes_dir .. "/ag_ext.md"
  vim.fn.writefile({
    "# Agenda Ext",
    "## TODO [#A] HighPrio :work: @due(" .. today .. " 09:30 +1w) @effort(2h)",
    "## WAIT WaitingTask :blocked: @effort(30m)",
    "## TODO UnscheduledTask :misc:",
  }, af)
  org._clear_file_index()

  -- Enhanced match filter predicates
  local parsed = parser.parse_lines(vim.fn.readfile(af), af)
  local t_high, t_wait, t_un = parsed.tasks[1], parsed.tasks[2], parsed.tasks[3]
  check(agenda.matches_agenda_filter("prio=A", "highprio", t_high.tags, t_high) == true
    and agenda.matches_agenda_filter("prio=A", "waiting", t_wait.tags, t_wait) == false,
    "filter predicate prio=A works")
  check(agenda.matches_agenda_filter("state=WAIT", "waiting", t_wait.tags, t_wait) == true
    and agenda.matches_agenda_filter("-:blocked", "waiting", t_wait.tags, t_wait) == false
    and agenda.matches_agenda_filter("-:blocked", "highprio", t_high.tags, t_high) == true,
    "filter predicates state=WAIT and -:blocked negation work")
  check(agenda.matches_agenda_filter("effort<=1h", "waiting", t_wait.tags, t_wait) == true
    and agenda.matches_agenda_filter("effort<=1h", "highprio", t_high.tags, t_high) == false,
    "filter predicate effort<=1h works")
  check(agenda.matches_agenda_filter("due=none,sched=none", "unscheduled", t_un.tags, t_un) == true
    and agenda.matches_agenda_filter("has:repeater", "highprio", t_high.tags, t_high) == true
    and agenda.matches_agenda_filter("has:repeater", "unscheduled", t_un.tags, t_un) == false,
    "filter predicates due=none,sched=none and has:repeater work")

  -- Multi-view switching (list -> week -> day -> archived) + date shift
  org.open_agenda({ view = "list", scope = "global" })
  local ab = org._agenda_buf()
  local aw = org._agenda_win()
  check(aw ~= nil and org._agenda_view() == "list", "Agenda opens in list view")
  local list_txt = table.concat(vim.api.nvim_buf_get_lines(ab, 0, -1, false), "\n")
  check(list_txt:find("Tasks:", 1, true) ~= nil and list_txt:find("Effort:", 1, true) ~= nil,
    "Agenda list view shows summary bar with Tasks & Effort")

  vim.api.nvim_feedkeys("v", "tx", false)
  local wk_txt = table.concat(vim.api.nvim_buf_get_lines(ab, 0, -1, false), "\n")
  check(org._agenda_view() == "week" and wk_txt:find("09:30", 1, true) ~= nil and wk_txt:find("HighPrio", 1, true) ~= nil,
    "Agenda 'v' switches to week view showing timed item 09:30")

  vim.api.nvim_feedkeys("v", "tx", false)
  local day_txt = table.concat(vim.api.nvim_buf_get_lines(ab, 0, -1, false), "\n")
  check(org._agenda_view() == "day" and day_txt:find("Time Grid:", 1, true) ~= nil and day_txt:find("NOW ", 1, true) ~= nil,
    "Agenda 'v' switches to day Time Grid view with NOW marker")

  -- Ensure bare 'g' is not bound (gg / G must remain intact)
  local g_map = vim.api.nvim_buf_call(ab, function() return vim.fn.maparg("g", "n", false, true) end)
  check(not g_map or not g_map.lhs or g_map.lhs == "", "Agenda does not bind bare 'g'")

  -- Shift day forward & back
  local prev_anchor = agenda._state().anchor_date
  vim.api.nvim_feedkeys("]", "tx", false)
  check(agenda._state().anchor_date ~= prev_anchor, "Agenda ']' shifts day forward")
  vim.api.nvim_feedkeys(".", "tx", false)
  check(agenda._state().anchor_date == today, "Agenda '.' resets day to today")

  vim.api.nvim_feedkeys("4", "tx", false)
  check(org._agenda_view() == "archived" and org._agenda_mode() == "archived", "Agenda '4' jumps to archived view")
  vim.api.nvim_feedkeys("1", "tx", false)
  check(org._agenda_view() == "list" and org._agenda_mode() == "active", "Agenda '1' jumps back to list view")
  vim.api.nvim_feedkeys("q", "tx", false)
  check(org._agenda_win() == nil, "Agenda closes cleanly")
end

-- Stage 5: Structured Multi-Line Capture Templates & Draft Safety
local function test_stage_5_capture()
  local lines, cr, cc = capture._expand_template("## TODO %?\n\n来源：%l\n```%L\n%i\n```", {
    ref = "main.lua:10-12",
    lang = "lua",
    selection = "    local x = 1\n    return x",
    today = "2027-01-02",
    time = "14:00",
  })
  check(cr == 1 and cc == 8 and lines[1] == "## TODO "
    and lines[3] == "来源：main.lua:10-12"
    and lines[4] == "```lua" and lines[5] == "local x = 1" and lines[6] == "return x",
    "capture._expand_template places cursor at %?, dedents %i, expands %l and %L")

  -- Interactive multi-line capture: <CR> inserts newline (does NOT save), <C-s> saves!
  capture._clear_draft()
  local cb, cw = org.capture({ template = "task", target = "inbox", no_ref = true })
  check(cb ~= nil and cw ~= nil and vim.api.nvim_win_is_valid(cw), "multi-line Capture float opened")
  vim.api.nvim_buf_set_lines(cb, 0, -1, false, { "- [ ] First Capture Line", "  - [ ] Nested Subitem" })
  local cs_map = vim.api.nvim_buf_call(cb, function() return vim.fn.maparg("<C-s>", "i", false, true) end)
  local cr_map = vim.api.nvim_buf_call(cb, function() return vim.fn.maparg("<CR>", "i", false, true) end)
  check(cs_map and cs_map.callback ~= nil and (not cr_map or cr_map.buffer ~= 1),
    "Capture binds <C-s> to save and does not override <CR> with buffer-local submit")
  cs_map.callback()
  check(vim.api.nvim_win_is_valid(cw), "Capture waits for save confirmation")
  vim.api.nvim_feedkeys("2", "tx", false)
  local inbox_txt = table.concat(vim.fn.readfile(notes_dir .. "/inbox.md"), "\n")
  check(not vim.api.nvim_win_is_valid(cw)
    and inbox_txt:find("First Capture Line", 1, true) ~= nil
    and inbox_txt:find("Nested Subitem", 1, true) ~= nil,
    "Capture <C-s> saves full multi-line block to inbox.md")

  -- Discard confirmation saves last_draft & <C-r> restores it
  local cb2, cw2 = org.capture({ template = "task", target = "inbox", no_ref = true })
  vim.api.nvim_buf_set_lines(cb2, 0, -1, false, { "- [ ] Draft To Recover" })
  local cc_map = vim.api.nvim_buf_call(cb2, function() return vim.fn.maparg("<C-c>", "i", false, true) end)
  cc_map.callback()
  -- ui.confirm opens at row 1 (Cancel); send '2' to confirm discard
  check(vim.api.nvim_win_is_valid(cw2), "Capture discard asks ui.confirm before closing modified draft")
  vim.api.nvim_feedkeys("2", "tx", false)
  check(capture._last_draft() ~= nil, "discarded Capture draft saved for <C-r> recovery")
  local cb3, cw3 = org.capture({ template = "task", target = "inbox", no_ref = true })
  local cr_rec = vim.api.nvim_buf_call(cb3, function() return vim.fn.maparg("<C-r>", "i", false, true) end)
  cr_rec.callback()
  vim.api.nvim_feedkeys("2", "tx", false)
  local recovered = vim.api.nvim_buf_get_lines(cb3, 0, 1, false)[1] or ""
  check(recovered == "- [ ] Draft To Recover", "Capture <C-r> restores previous draft cleanly")
  capture.teardown()
  check(not vim.api.nvim_win_is_valid(cw3), "capture.teardown closes active capture window")
end

local function keys(seq)
  vim.api.nvim_feedkeys(vim.keycode(seq), "mx", false)
end

local function choose_heading()
  local picker = require("inkstone.plugins.picker")._active()
  assert(picker and picker.on_choice, "Picker must receive on_choice")
  for i, item in ipairs(picker.filtered) do
    if item.text:find("ReviewTarget", 1, true) then
      picker.cursor = i
      keys("<CR>")
      return
    end
  end
  error("Missing target in real Picker")
end

local function test_agenda_confirmation()
  local src = notes_dir .. "/guard.md"
  local archive = notes_dir .. "/archive.md"
  local original = { "## TODO GuardAlpha", "## TODO GuardBeta" }
  vim.fn.writefile(original, src)
  vim.fn.writefile({ "# Archive", "## DONE GuardArchived" }, archive)
  local function select_row(title)
    for row, item in pairs(agenda._state().rows) do
      if item.task and item.task.title == title then
        vim.api.nvim_win_set_cursor(org._agenda_win(), { row, 0 })
        return
      end
    end
    error("missing Agenda row " .. title)
  end
  org.open_agenda({ view = "list", scope = "global", filter = "Guard" })
  select_row("GuardAlpha")
  keys("p")
  select_row("GuardBeta")
  local notify, warned = vim.notify, false
  vim.notify = function(msg, level)
    if level == vim.log.levels.WARN and msg:find("选择已变化", 1, true) then warned = true end
  end
  keys("2")
  vim.notify = notify
  check(warned, "Agenda warns when the confirmed row changes")
  check(vim.deep_equal(vim.fn.readfile(src), original), "Agenda confirmation cannot apply priority to a different row")
  keys("4")
  select_row("GuardArchived")
  keys("D")
  local replacement = { "# Archive", "## DONE New entry", "## DONE GuardArchived" }
  vim.fn.writefile(replacement, archive)
  keys("2")
  check(vim.deep_equal(vim.fn.readfile(archive), replacement), "Agenda D rejects stale archive line numbers")
  select_row("GuardArchived")
  keys("D2")
  check(vim.deep_equal(vim.fn.readfile(archive), { "# Archive", "## DONE New entry" }), "fresh Agenda D deletes only the confirmed record")
  keys("q")
end

local function test_note_files()
  local picker = require("inkstone.plugins.picker")
  local ui = require("inkstone.plugins.ui")
  local function same_path(p1, p2) return platform.path_key(p1) == platform.path_key(p2) end
  local src = notes_dir .. "/move note.md"
  local dst = notes_dir .. "/archive/move note.md"
  local raw = { "\239\187\191# Note\r", "无末尾换行" }
  vim.fn.writefile(raw, src, "b")
  local function choose(key)
    org.find_notes()
    local st = assert(picker._active())
    for i, item in ipairs(st.filtered) do
      if same_path(item.path, src) then
        st.cursor = i
        keys(key)
        return assert(ui._active_confirm())
      end
    end
    error("missing note")
  end
  local cf = choose("<C-d>")
  check(vim.wo[cf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true), "note deletion shows danger confirmation")
  keys("<CR>")
  check(vim.fn.filereadable(src) == 1 and picker._active(), "note deletion cancels by default")
  picker.close()
  for _, key in ipairs({ "<C-a>", "<C-d>" }) do
    choose(key)
    vim.fn.writefile({ "replacement" }, src)
    keys("2")
    check(vim.fn.filereadable(src) == 1 and vim.fn.readfile(src)[1] == "replacement"
      and not vim.uv.fs_stat(dst), "note action rejects replacement during confirmation " .. key)
    check(picker._active() ~= nil, "note conflict keeps Picker available for reselection")
    picker.close()
    vim.fn.delete(dst)
    vim.fn.writefile(raw, src, "b")
  end
  local file = require("inkstone.core.file")
  local create = file.create_bytes
  file.create_bytes = function() return false, "injected publish failure" end
  local moved = org._archive_note_file(src)
  file.create_bytes = create
  check(not moved and vim.fn.filereadable(src) == 1 and not vim.uv.fs_stat(dst), "failed note publication leaves source intact")
  local unlink = vim.uv.fs_unlink
  local function fail_unlink(rollback)
    vim.uv.fs_unlink = function(path)
      if same_path(path, src) or (rollback and same_path(path, dst)) then return nil, "injected unlink failure" end
      return unlink(path)
    end
    local ok, why = org._archive_note_file(src)
    vim.uv.fs_unlink = unlink
    return not ok and vim.fn.filereadable(src) == 1, tostring(why)
  end
  check(fail_unlink(false) and not vim.uv.fs_stat(dst), "archive source removal failure rolls back destination")
  local kept, err = fail_unlink(true)
  check(kept and vim.fn.filereadable(dst) == 1 and err:find(src, 1, true) and err:find(dst, 1, true),
    "failed archive compensation keeps both files and reports both paths")
  vim.fn.delete(dst)
  vim.cmd("edit! " .. vim.fn.fnameescape(src))
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "dirty" })
  check(not org._archive_note_file(src) and not vim.uv.fs_stat(dst), "archive rejects dirty note")
  vim.cmd("edit!")
  local count = org._archive_undo_count()
  vim.uv.fs_unlink = function(path)
    local ok, err = unlink(path)
    if same_path(path, src) and ok then vim.fn.writefile({ "concurrent" }, dst) end
    return ok, err
  end
  local ok = org._archive_note_file(src)
  vim.uv.fs_unlink = unlink
  check(not ok and vim.deep_equal(vim.fn.readfile(src, "b"), raw) and vim.fn.readfile(dst)[1] == "concurrent"
    and same_path(vim.api.nvim_buf_get_name(buf), src)
    and vim.bo[buf].bomb and org._archive_undo_count() == count, "post-unlink conflict restores loaded BOM note and keeps concurrent destination")
  if not same_path(vim.api.nvim_buf_get_name(buf), src) then vim.api.nvim_buf_set_name(buf, src) end
  vim.fn.delete(dst)
  choose("<C-a>")
  keys("2")
  assert(vim.wait(1000, function() return picker._active() ~= nil end), "note picker did not reopen")
  picker.close()
  check(vim.fn.filereadable(dst) == 1 and vim.deep_equal(vim.fn.readfile(dst, "b"), raw)
    and same_path(vim.api.nvim_buf_get_name(buf), dst)
    and org._archive_undo_count() == count + 1, "archive preserves bytes, follows loaded note and registers undo")
  vim.fn.writefile({ "conflict" }, src)
  check(not org.unarchive_last() and vim.fn.readfile(src)[1] == "conflict" and org._archive_undo_count() == count + 1,
    "archive undo keeps history on destination conflict")
  vim.fn.delete(src)
  vim.uv.fs_unlink = function(path)
    if same_path(path, dst) then return nil, "injected undo failure" end
    return unlink(path)
  end
  local restored = org.unarchive_last()
  vim.uv.fs_unlink = unlink
  check(not restored and not vim.uv.fs_stat(src) and vim.fn.filereadable(dst) == 1
    and same_path(vim.api.nvim_buf_get_name(buf), dst) and org._archive_undo_count() == count + 1,
    "failed undo rolls back buffer name and retains retry history")
  keys("<leader>nU2")
  check(vim.fn.filereadable(src) == 1 and vim.deep_equal(vim.fn.readfile(src, "b"), raw)
    and not vim.uv.fs_stat(dst) and org._archive_undo_count() == count
    and same_path(vim.api.nvim_buf_get_name(buf), src), "confirmed retry restores exact note bytes and buffer")
  vim.api.nvim_buf_delete(buf, { force = true })
end

local function test_transactions()
  local file = require("inkstone.core.file")
  local store = require("inkstone.plugins.org_store")
  local a, b = notes_dir .. "/source.md", notes_dir .. "/destination.md"
  local original, target = { "# Source", "## TODO ReviewMove" }, { "# ReviewTarget" }
  vim.fn.writefile(original, a)
  vim.fn.writefile(target, b)
  local src = { file = a, start_lnum = 2, end_lnum = 2, expected = original }
  local dst = { file = b, heading_lnum = 1, expected = target }
  local write = file.write_lines
  local function fail(path, rollback)
    local count = 0
    file.write_lines = function(p, lines)
      count = count + 1
      if p == path or (rollback and count == 3) then return false, "injected" end
      return write(p, lines)
    end
  end
  fail(b)
  check(not store.move_subtree(src, dst) and vim.deep_equal(vim.fn.readfile(a), original), "first write failure preserves source")
  fail(a)
  local fresh = notes_dir .. "/fresh.md"
  check(not store.transfer(fresh, false, target, a, original, {}) and not vim.uv.fs_stat(fresh),
    "rollback removes only the newly created destination")
  local ok, err = store.move_subtree(src, dst)
  check(not ok and err:find("已回滚") and vim.deep_equal(vim.fn.readfile(b), target), "move restores destination after source failure")
  fail(a, true)
  ok, err = store.move_subtree(src, dst)
  check(not ok and err:find("回滚失败") and vim.fn.readfile(b)[3] == "## TODO ReviewMove", "failed rollback is explicitly reported")
  file.write_lines = write
  vim.fn.writefile(target, b)
  file.write_lines = function(path, lines)
    local success, why = write(path, lines)
    if path == a then vim.fn.writefile({ "concurrent" }, b) end
    return success, why
  end
  ok, err = store.move_subtree(src, dst)
  file.write_lines = write
  check(not ok and vim.deep_equal(vim.fn.readfile(a), original) and vim.fn.readfile(b)[1] == "concurrent",
    "concurrent destination edit survives and source is restored")
  vim.fn.writefile(target, b)
  local moved, rec = store.move_subtree(src, dst)
  assert(moved, rec)
  fail(b)
  ok, err = store.undo_move(rec)
  check(not ok and err:find("已回滚") and #vim.fn.readfile(a) == 1 and vim.fn.readfile(b)[3] == "## TODO ReviewMove", "undo compensates second write failure")
  file.write_lines = write
  vim.fn.writefile({ "later" }, b, "a")
  check(not store.undo_move(rec) and vim.fn.readfile(b)[4] == "later", "undo preserves later changes")
  vim.fn.writefile(target, b)
  check(not store.move_subtree(src, dst), "stale source snapshot rejected")
  vim.fn.writefile(original, a)
  local db = vim.fn.bufadd(b)
  vim.fn.bufload(db)
  vim.api.nvim_buf_set_lines(db, -1, -1, false, { "dirty" })
  check(not store.move_subtree(src, dst) and #vim.fn.readfile(a) == 2, "dirty destination blocks source removal")
  vim.api.nvim_buf_delete(db, { force = true })

  org.open_agenda({ view = "list", scope = "global", filter = "ReviewMove" })
  local win = org._agenda_win()
  for i, entry in pairs(agenda._state().rows) do
    if entry.file == a then vim.api.nvim_win_set_cursor(win, { i, 0 }); break end
  end
  keys("R")
  choose_heading()
  keys("<CR>")
  check(#vim.fn.readfile(a) == 2, "Refile defaults to Cancel")
  keys("R")
  choose_heading()
  keys("2")
  check(#vim.fn.readfile(a) == 1 and vim.fn.readfile(b)[3] == "## TODO ReviewMove", "Agenda R through Picker moves the selected task")
  keys("u2")
  check(vim.deep_equal(vim.fn.readfile(a), original) and vim.deep_equal(vim.fn.readfile(b), target), "Agenda u restores both files")
  keys("q")

  vim.g.inkstone_org_capture_templates = { review = { template = "## TODO ReviewCapture%?" } }
  check(vim.tbl_contains(vim.fn.getcompletion("Org capture rev", "cmdline"), "review"), "custom template completion")
  vim.cmd("Org capture review")
  local buf = vim.api.nvim_get_current_buf()
  keys("<C-f>")
  choose_heading()
  check(vim.api.nvim_get_current_buf() == buf, "Picker restores Capture focus")
  keys("<C-s>2")
  check(table.concat(vim.fn.readfile(b)):find("## TODO ReviewCapture", 1, true), "Capture saves under picked heading")
  local hints = require("inkstone.plugins.statusline").get_command_hints().commands.Org.subcommands
  check(vim.inspect(hints):find('"review"', 1, true), "custom capture template in command hints")
  vim.g.inkstone_org_capture_templates = nil

  vim.cmd("edit! " .. vim.fn.fnameescape(a))
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd("Org refile")
  choose_heading()
  keys("2")
  check(#vim.fn.readfile(a) == 1, "Markdown Refile writes source")
  org.open_agenda({ view = "list" })
  keys("u2q")
  check(vim.deep_equal(vim.fn.readfile(a), original), "Markdown Refile can be undone after opening Agenda")

  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  assert(org.archive_subtree())
  local record = org._archive_undo_top()
  fail(record.arch_path)
  check(not org.unarchive_last() and org._archive_undo_top() == record and #vim.fn.readfile(a) == 1,
    "failed archive undo rolls back restored source and retains history")
  file.write_lines = write
  check(org.unarchive_last() and vim.deep_equal(vim.fn.readfile(a), original), "archive undo succeeds on retry")
end

local function test_sync_lifecycle()
  local sync = require("inkstone.plugins.org_sync")
  local system, start = vim.system, sync.sync
  local reply, started = nil, 0
  local function is_repo_git_cmd(cmd)
    if type(cmd) ~= "table" then return false end
    local has_git, has_dir = false, false
    for i, arg in ipairs(cmd) do
      local low = vim.fs.basename(tostring(arg)):lower()
      if low == "git" or low == "git.exe" or low == "git.cmd" then has_git = true end
      if arg == "-C" and cmd[i + 1] and platform.path_key(cmd[i + 1]) == platform.path_key(repo_dir) then
        has_dir = true
      end
    end
    return has_git and has_dir
  end
  vim.system = function(cmd, opts, cb)
    if is_repo_git_cmd(cmd) then
      reply = cb
      return {}
    end
    return system(cmd, opts, cb)
  end
  sync.sync = function() started = started + 1 end
  sync.schedule_auto_sync(repo_dir, 1)
  assert(vim.wait(500, function() return reply ~= nil end))
  sync.stop_timers()
  reply({ code = 0, stdout = "origin" })
  local drained = false
  vim.schedule(function() drained = true end)
  vim.wait(500, function() return drained end)
  sync.sync = start
  reply = nil
  local result, blocked
  sync.init_repo(repo_dir, nil, function(ok) result = ok end)
  sync.init_repo(repo_dir, nil, function(ok) blocked = not ok end)
  check(blocked and sync.is_syncing(), "initialization exposes activity and rejects a second request")
  reply({ code = 0, stdout = "existing HEAD" })
  vim.wait(500, function() return result ~= nil end)
  check(result and not sync.is_syncing(), "initialization releases activity after reply")
  vim.system = function() error("injected launch error") end
  local failed
  sync.sync(repo_dir, {}, function(ok) failed = not ok end)
  vim.system = system
  vim.wait(500, function() return failed ~= nil end)
  check(failed and not sync.is_syncing(), "failed Git process start leaves OrgSync idle")
  check(drained and started == 0, "late remote lookup after teardown cannot start an auto-sync")
end

local function test_review()
  local csv = tbl.from_delimited({ "a,b,c", '1,"hi', 'hello ""world""",', '2,"<br>",3' })
  local back = tbl.to_delimited(csv, 1, ",")
  check(#back == 3 and back[2] == '1,"hi\nhello ""world""",' and back[3] == "2,<br>,3", "CSV preserves multiline fields, quotes, literal breaks and empty cells")
  check(not tbl.from_delimited({ "a,b", '1,"open' }), "reject incomplete CSV")
  local before = #vim.api.nvim_list_wins()
  for _ = 1, 20 do
    cal.open({ default_val = "2027-01-01" }, function() end)
    cal.close()
  end
  check(not cal._active() and #vim.api.nvim_list_wins() == before, "20 calendar cycles release floats")
  local buf = org.capture({ template = "code", no_ref = true })
  keys("<C-p>")
  check(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]:find("[#C]", 1, true), "Code priority cycles from template B to C")
  capture.teardown()
  buf = org.capture({ template = "meeting", no_ref = true })
  keys("<C-d>")
  local input = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(input, 0, -1, false, { "2030-12-24" })
  keys("<CR>")
  vim.wait(300, function()
    return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]:find("2030-12-24", 1, true) ~= nil
  end, 5)
  local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
  check(line:match("^### ") and line:match("@due%(2030%-12%-24%)") and select(2, line:gsub("@due", "")) == 1,
    "Meeting replaces default deadline and nests under journal section")
  capture.teardown()

  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "ab中文cd", "ef中文gh" })
  keys("gg02lv1l<Esc>")
  local vb = org.capture_visual({ no_ref = true })
  check(vim.tbl_contains(vim.api.nvim_buf_get_lines(vb, 0, -1, false), "中文"), "character selection captures only selected CJK text")
  capture.teardown()
  keys("gg0<C-v>jl<Esc>")
  vb = org.capture_visual({ no_ref = true })
  check(table.concat(vim.api.nvim_buf_get_lines(vb, 0, -1, false), "\n"):find("ab\nef", 1, true), "block selection preserves columns")
  capture.teardown()

  local journal = org.open_journal(92)
  vim.fs.mkdir(vim.fs.dirname(journal), { parents = true, mode = 0x1ed })
  vim.fn.writefile({ "other writer" }, journal)
  keys("2")
  check(vim.fn.readfile(journal)[1] == "other writer" and platform.path_key(vim.api.nvim_buf_get_name(0)) ~= platform.path_key(journal),
    "journal confirmation cannot overwrite or jump to a concurrently created file")

  local inbox = notes_dir .. "/inbox.md"
  local initial = vim.fn.readfile(inbox)
  vim.cmd("Org capture ReviewText")
  keys("<CR>")
  check(vim.deep_equal(initial, vim.fn.readfile(inbox)), "text capture defaults to Cancel")
  vim.cmd("Org capture ReviewText")
  keys("2")
  check(table.concat(vim.fn.readfile(inbox)):find("ReviewText", 1, true), "confirmed text capture persists")

  local count = vim.api.nvim_buf_line_count(0)
  vim.cmd("Org table create 2x2")
  keys("<CR>")
  check(vim.api.nvim_buf_line_count(0) == count, "table create cancels by default")
  vim.cmd("Org table create 2x2")
  keys("2")
  check(vim.api.nvim_buf_line_count(0) > count, "confirmed table create edits original buffer")
  local pos = vim.api.nvim_win_get_cursor(0)
  vim.api.nvim_win_set_cursor(0, { pos[1] + 2, 2 })
  local previous = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  vim.cmd("Org table menu")
  keys("4<CR>")
  check(vim.deep_equal(previous, vim.api.nvim_buf_get_lines(0, 0, -1, false)), "delete row defaults to Cancel")
  vim.cmd("Org table menu")
  keys("42")
  check(vim.api.nvim_buf_line_count(0) == #previous - 1, "confirmed row deletion applies once")

  -- CSV multiline blank line inside quotes + direct export + confirmed import + direct move
  local csv_blank = tbl.from_delimited({ "a,b", '1,"line1', "", 'line3"', "" })
  local csv_blank_back = tbl.to_delimited(csv_blank, 1, ",")
  check(csv_blank and #csv_blank == 3 and csv_blank[3]:find("line1<br><br>line3", 1, true) ~= nil
    and #csv_blank_back == 2 and csv_blank_back[2] == '1,"line1\n\nline3"',
    "CSV preserves blank lines inside quoted fields and skips empty physical lines outside quotes")

  local orig_get_clip, orig_set_clip = tbl._get_clip, tbl._set_clip
  local exported = nil
  tbl._set_clip = function(val) exported = val; return true end
  tbl._get_clip = function() return 'a,b\n1,"line1\n\nline3"\n\n' end

  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, {
    "| c1 | c2 |",
    "| --- | --- |",
    "| r1a | r1b |",
    "| r2a | r2b |",
  })
  vim.api.nvim_win_set_cursor(0, { 3, 2 })
  local before_move = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  vim.cmd("Org table csv")
  check(exported and exported:find("r1a,r1b", 1, true) ~= nil,
    "CSV export inside table runs directly without confirmation modal")

  tbl.move(0, "move_col", 1)
  local after_col = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  check(after_col[1] ~= before_move[1] and after_col[3]:find("| r1b | r1a |", 1, true) ~= nil,
    "table move_col applies immediately without confirmation modal")
  tbl.move(0, "move_row", 1)
  local after_row = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  check(after_row[3]:find("r2b", 1, true) ~= nil and after_row[4]:find("r1b", 1, true) ~= nil,
    "table move_row applies immediately without confirmation modal")

  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "outside table" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd("Org table csv")
  keys("<CR>")
  check(vim.api.nvim_buf_line_count(0) == 1, "CSV import outside table defaults to Cancel")
  vim.cmd("Org table csv")
  keys("2")
  local imported_txt = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(vim.api.nvim_buf_line_count(0) == 4 and imported_txt:find("line1<br><br>line3", 1, true) ~= nil,
    "confirmed CSV import preserves blank lines inside quoted cells")

  tbl._get_clip, tbl._set_clip = orig_get_clip, orig_set_clip

  local draft = org.capture({ template = "task", no_ref = true })
  vim.api.nvim_buf_set_lines(draft, 0, -1, false, { "- [ ] retry" })
  local file = require("inkstone.core.file")
  local write = file.write_lines
  file.write_lines = function() return false, "injected" end
  keys("<C-s>2")
  file.write_lines = write
  check(vim.api.nvim_buf_is_valid(draft) and capture._last_draft().lines[1] == "- [ ] retry",
    "failed Capture keeps both editor and recoverable draft")
  capture.teardown()

  if vim.fn.has("win32") == 0 then
    local created_p = notes_dir .. "/perm_create.md"
    local replaced_p = notes_dir .. "/perm_replace.md"
    local ok_c = file.create_lines(created_p, { "# perm" })
    local ok_r = file.write_lines(replaced_p, { "# perm" })
    local st_c = vim.uv.fs_stat(created_p)
    local st_r = vim.uv.fs_stat(replaced_p)
    check(ok_c and st_c and (st_c.mode % 512) == 0x1a4,
      "create_lines creates new file with POSIX mode 0644")
    check(ok_r and st_r and (st_r.mode % 512) == 0x1a4,
      "write_lines creates new file with POSIX mode 0644")
  end

  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "[[sub/]]", "[[.]]" })
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  org.follow_link()
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  org.follow_link()
  check(not vim.uv.fs_stat(notes_dir .. "/sub/.md") and not vim.uv.fs_stat(notes_dir .. "/..md"),
    "follow_link rejects trailing slash and dot wiki paths")
end

test_stage_1_5()
test_stage_2_calendar()
test_stage_3_table()
test_stage_4_agenda()
test_stage_5_capture()
test_transactions()
test_sync_lifecycle()
test_review()
test_agenda_confirmation()
test_note_files()

vim.fn.delete(base, "rf")
io.stdout:write("ORG EXT E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
