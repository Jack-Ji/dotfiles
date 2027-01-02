-- Interactive single-focus date input + floating month calendar picker for Inkstone Org.
-- Adapted in part from xheisenbugx/org.nvim (MIT License) for date shifting & preservation rules.
-- Pure Lua, zero external dependencies, pure-ASCII aligned grid (EAW=A safe).
local org_parser = require("inkstone.plugins.org_parser")

local M = {}

local cal_ns = vim.api.nvim_create_namespace("InkstoneOrgCalendar")
local active_state = nil

local REPEATER_CYCLE = { "+1d", "+1w", "+1m", ".+1d", "++1w", nil }
local WDAY_NAMES = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function days_in_month(y, m)
  if m == 2 then
    if (y % 4 == 0 and y % 100 ~= 0) or (y % 400 == 0) then
      return 29
    end
    return 28
  end
  if m == 4 or m == 6 or m == 9 or m == 11 then
    return 30
  end
  return 31
end

local function month_shift(year, month, delta)
  local total = year * 12 + (month - 1) + delta
  return math.floor(total / 12), (total % 12) + 1
end

local function weekday_mon0(y, m, d)
  local ok, ts = pcall(os.time, { year = y, month = m, day = d, hour = 12 })
  if not ok or not ts then return 0 end
  local wd = tonumber(os.date("%w", ts)) or 0 -- 0=Sun..6=Sat
  return (wd + 6) % 7 -- 0=Mon..6=Sun
end

local function check_sched_vs_due(due_str, sched_str)
  if type(due_str) ~= "string" or due_str == "" or type(sched_str) ~= "string" or sched_str == "" then
    return true, nil
  end
  local d_spec = org_parser.parse_date_spec(due_str)
  local s_spec = org_parser.parse_date_spec(sched_str)
  if not d_spec or not s_spec then
    return true, nil
  end
  if s_spec.date > d_spec.date then
    return false, string.format("计划日期 @sched(%s) 晚于截止日期 @due(%s)", s_spec.raw, d_spec.raw)
  end
  if s_spec.date == d_spec.date and s_spec.time and d_spec.time and s_spec.time > d_spec.time then
    return false, string.format("计划时间 @sched(%s) 晚于截止时间 @due(%s)", s_spec.raw, d_spec.raw)
  end
  return true, nil
end

--- Validate a raw date input string and return preview status.
---@param raw string|nil
---@param opts table|nil { kind = "due"|"sched", other_date = string|nil, base_date = string|nil }
---@return boolean valid, string|nil resolved, string msg
function M._validate(raw, opts)
  opts = opts or {}
  local resolved, err = org_parser.resolve_date_input(raw or "", opts.base_date)
  if err then
    return false, nil, "X 无效日期: " .. err
  end
  if resolved == "" then
    return true, "", "OK 将清空日期"
  end
  if opts.kind and opts.other_date and opts.other_date ~= "" then
    local due_v = opts.kind == "due" and resolved or opts.other_date
    local sched_v = opts.kind == "sched" and resolved or opts.other_date
    local ok_order, order_msg = check_sched_vs_due(due_v, sched_v)
    if not ok_order then
      return false, resolved, order_msg
    end
  end
  local sp = org_parser.parse_date_spec(resolved)
  local wday_lbl = ""
  if sp then
    local ts = org_parser.parse_date(sp.date)
    if ts then
      wday_lbl = " (" .. (WDAY_NAMES[(tonumber(os.date("%w", ts)) or 0) + 1] or "") .. ")"
    end
  end
  return true, resolved, "OK -> " .. (sp and (sp.date .. wday_lbl .. (sp.time and (" " .. sp.time) or "") .. (sp.repeater and (" " .. sp.repeater) or "")) or resolved)
end

--- Build a pure-ASCII month calendar grid (5 chars per column, EAW=A safe).
---@param year integer
---@param month integer
---@param selected_date string|nil
---@param today_str string|nil
---@param workload_map table|nil
---@param meta table|nil { time = string|nil, repeater = string|nil }
---@return table { lines = string[], hls = table[], cell_map = table, title = string }
function M._build_month_grid(year, month, selected_date, today_str, workload_map, meta)
  today_str = today_str or org_parser.today_str(0)
  workload_map = workload_map or {}
  meta = meta or {}
  local dim = days_in_month(year, month)
  local first_col = weekday_mon0(year, month, 1)
  local _, w_start = org_parser.iso_week(string.format("%04d-%02d-01", year, month))
  local _, w_end = org_parser.iso_week(string.format("%04d-%02d-%02d", year, month, dim))
  local title = string.format(" <  %04d-%02d (W%02d-W%02d)  > ", year, month, w_start or 1, w_end or 1)

  local lines = {}
  local hls = {}
  local cell_map = {}

  -- Row 1: weekday header (fixed 5-char cells after 5-char week column)
  lines[1] = "  W   Mo   Tu   We   Th   Fr   Sa   Su  "
  hls[#hls + 1] = { 0, 0, -1, "Comment" }

  local row_cells = {}
  local cur_day = 1
  local week_idx = 0
  while cur_day <= dim do
    week_idx = week_idx + 1
    local first_real = (week_idx == 1) and 1 or cur_day
    local _, iw = org_parser.iso_week(string.format("%04d-%02d-%02d", year, month, first_real))
    local row_str = string.format(" %02d  ", iw or 1)
    local row0 = #lines
    local row1 = row0 + 1
    hls[#hls + 1] = { row0, 0, 4, "Comment" }
    local map_for_row = {}

    for col = 0, 6 do
      local col_s = #row_str
      local is_empty = (week_idx == 1 and col < first_col) or (cur_day > dim)
      if is_empty then
        row_str = row_str .. "  .  "
        hls[#hls + 1] = { row0, col_s, col_s + 5, "Comment" }
      else
        local dstr = string.format("%04d-%02d-%02d", year, month, cur_day)
        local is_sel = (selected_date == dstr)
        local is_today = (today_str == dstr)
        local wl = workload_map[dstr]
        local has_tasks = wl and wl.count and wl.count > 0
        local cell_txt
        local hl_grp = nil
        if is_sel then
          cell_txt = string.format("[%2d]%s", cur_day, has_tasks and "+" or " ")
          hl_grp = "InkstonePickerMatchSel"
        elseif is_today then
          cell_txt = string.format("*%2d*%s", cur_day, has_tasks and "+" or " ")
          hl_grp = "InkstoneOrgToday"
        elseif has_tasks then
          cell_txt = string.format(" %2d+ ", cur_day)
          hl_grp = wl.overdue and "InkstoneOrgOverdue" or "InkstoneOrgDate"
        else
          cell_txt = string.format(" %2d  ", cur_day)
        end
        row_str = row_str .. cell_txt
        if hl_grp then
          hls[#hls + 1] = { row0, col_s, col_s + #cell_txt, hl_grp }
        end
        map_for_row[#map_for_row + 1] = { col_s = col_s, col_e = col_s + #cell_txt, date = dstr }
        cur_day = cur_day + 1
      end
    end
    lines[#lines + 1] = row_str
    cell_map[row1] = map_for_row
    row_cells[#row_cells + 1] = map_for_row
  end

  -- Pad to 6 week rows so window height never jumps when flipping months.
  while week_idx < 6 do
    week_idx = week_idx + 1
    lines[#lines + 1] = string.rep(" ", #lines[1])
  end

  lines[#lines + 1] = string.rep("-", 40)
  hls[#hls + 1] = { #lines - 1, 0, -1, "FloatBorder" }

  local sel_wl = selected_date and workload_map[selected_date] or nil
  local sel_cnt = sel_wl and sel_wl.count or 0
  local sel_wday = ""
  if selected_date then
    local ts = org_parser.parse_date(selected_date)
    if ts then
      sel_wday = " (" .. (WDAY_NAMES[(tonumber(os.date("%w", ts)) or 0) + 1] or "") .. ")"
    end
  end
  local summary = string.format(" %s%s: %d task%s | T:%s | R:%s",
    selected_date or "(none)",
    sel_wday,
    sel_cnt,
    sel_cnt == 1 and "" or "s",
    meta.time or "--",
    meta.repeater or "--")
  lines[#lines + 1] = summary
  hls[#hls + 1] = { #lines - 1, 0, -1, "Comment" }

  return { lines = lines, hls = hls, cell_map = cell_map, title = title }
end

local function close_win_safe(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

function M.close()
  if not active_state then return end
  local st = active_state
  active_state = nil
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui and ui.pop_modal and st.modal_id then
    ui.pop_modal(st.modal_id)
  end
  close_win_safe(st.cal_win)
  close_win_safe(st.input_win)
  pcall(vim.cmd.stopinsert)
  if st.origin_win and vim.api.nvim_win_is_valid(st.origin_win) then
    pcall(vim.api.nvim_set_current_win, st.origin_win)
  end
end

function M.teardown()
  M.close()
end

function M._active()
  return active_state
end

--- Open single-focus date input + linked floating month calendar picker.
---@param opts table|nil { prompt, default_val, kind, other_date, base_date, workload_fn, title }
---@param on_done fun(val: string|nil)
---@return integer input_buf, integer input_win, integer cal_buf, integer cal_win
function M.open(opts, on_done)
  opts = opts or {}
  M.close()
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if not ok_ui then
    vim.ui.input({ prompt = opts.prompt or "Date: ", default = opts.default_val or "" }, on_done)
    return nil, nil, nil, nil
  end

  local origin_win = vim.api.nvim_get_current_win()
  local base_date = opts.base_date or org_parser.today_str(0)
  local prompt = tostring(opts.prompt or "Date (YYYY-MM-DD / mon / sep 15 / w39 / +2w)")
  local default_val = tostring(opts.default_val or "")
  local workload_map = {}
  if type(opts.workload_fn) == "function" then
    local ok_w, wm = pcall(opts.workload_fn)
    if ok_w and type(wm) == "table" then workload_map = wm end
  end

  local init_sp = org_parser.parse_date_spec(org_parser.resolve_date_input(default_val, base_date) or "")
  local init_date = (init_sp and init_sp.date) or base_date
  local view_y = tonumber(init_date:sub(1, 4)) or tonumber(os.date("%Y"))
  local view_m = tonumber(init_date:sub(6, 7)) or tonumber(os.date("%m"))
  local cur_time = init_sp and init_sp.time or nil
  local cur_rep = init_sp and init_sp.repeater or nil
  local sel_date = init_date

  local layer = ui.float_depth and (ui.float_depth() + 1) or 1
  local zindex = 50 + layer * 10
  local width = math.min(math.max(66, vim.fn.strdisplaywidth(prompt) + 12), math.max(46, vim.o.columns - 8))
  local cal_h = 9
  local total_h = 1 + 2 + cal_h + 2
  local top_row = math.max(1, math.floor((vim.o.lines - total_h) / 2))
  local left_col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local input_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[input_buf].buftype = "nofile"
  vim.bo[input_buf].bufhidden = "wipe"
  vim.b[input_buf].inkstone_status_hints = {
    label = "Org Date",
    insert = {
      { "<CR>", "确认" },
      { "<M-h/j/k/l>", "日/周" },
      { "<M-r>", "周期" },
      { "<Esc>", "日历键" },
      { "<C-c>", "取消" },
    },
    normal = {
      { "h/j/k/l", "日/周" },
      { "[/]", "月" },
      { "t", "今" },
      { "r", "周期" },
      { "T", "时间" },
      { "c", "清空" },
      { "<CR>", "确认" },
      { "q", "取消" },
    },
  }

  local cal_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[cal_buf].buftype = "nofile"
  vim.bo[cal_buf].bufhidden = "wipe"
  vim.bo[cal_buf].modifiable = false

  local input_win = vim.api.nvim_open_win(input_buf, true, {
    relative = "editor",
    width = width,
    height = 1,
    row = top_row,
    col = left_col,
    style = "minimal",
    border = "rounded",
    zindex = zindex,
    title = " > " .. vim.trim(prompt:gsub(":%s*$", "")) .. " ",
    title_pos = "left",
    footer = { { " 实时校验: YYYY-MM-DD / mon / sep 15 / w39 / +2w / HH:MM / +1w ", "FloatFooter" } },
    footer_pos = "left",
  })
  local cal_width = math.max(44, math.min(width, 48))
  local cal_col = left_col + math.floor((width - cal_width) / 2)
  local cal_win = vim.api.nvim_open_win(cal_buf, false, {
    relative = "editor",
    width = cal_width,
    height = cal_h,
    row = top_row + 3,
    col = cal_col,
    style = "minimal",
    border = "rounded",
    focusable = false,
    zindex = zindex,
    title = " Calendar ",
    title_pos = "center",
    footer = { { " h/j/k/l 日/周  [/] 月  t 今  r 周期  T 时  c 清空 ", "FloatFooter" } },
    footer_pos = "center",
  })
  vim.wo[input_win].winhighlight = ui.float_winhighlight(layer, nil, { focused = true })
  vim.wo[cal_win].winhighlight = ui.float_winhighlight(layer, nil, { focused = false })
  vim.wo[cal_win].wrap = false
  vim.wo[cal_win].cursorline = false

  if default_val ~= "" then
    vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, { default_val })
    pcall(vim.api.nvim_win_set_cursor, input_win, { 1, #default_val })
  end

  local modal_id = ui.push_modal({ wins = { input_win, cal_win }, primary_win = input_win, restore_insert = true })
  local st = {
    input_buf = input_buf,
    input_win = input_win,
    cal_buf = cal_buf,
    cal_win = cal_win,
    origin_win = origin_win,
    modal_id = modal_id,
    cell_map = {},
    finished = false,
  }
  active_state = st

  local function build_spec_str(date_s, tm_s, rep_s)
    if not date_s or date_s == "" then return "" end
    local parts = { date_s }
    if tm_s and tm_s ~= "" then parts[#parts + 1] = tm_s end
    if rep_s and rep_s ~= "" then parts[#parts + 1] = rep_s end
    return table.concat(parts, " ")
  end

  local function render_calendar()
    if not vim.api.nvim_win_is_valid(cal_win) or not vim.api.nvim_buf_is_valid(cal_buf) then return end
    local grid = M._build_month_grid(view_y, view_m, sel_date, base_date, workload_map, {
      time = cur_time,
      repeater = cur_rep,
    })
    st.cell_map = grid.cell_map
    vim.bo[cal_buf].modifiable = true
    vim.api.nvim_buf_set_lines(cal_buf, 0, -1, false, grid.lines)
    vim.bo[cal_buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(cal_buf, cal_ns, 0, -1)
    for _, h in ipairs(grid.hls) do
      ui.add_hl(cal_buf, cal_ns, h[4], h[1], h[2], h[3])
    end
    pcall(vim.api.nvim_win_set_config, cal_win, { title = grid.title, title_pos = "center" })
  end

  local function update_from_input()
    if not vim.api.nvim_win_is_valid(input_win) or not vim.api.nvim_buf_is_valid(input_buf) then return false end
    local cur = vim.api.nvim_buf_get_lines(input_buf, 0, 1, false)[1] or ""
    local valid, resolved, msg = M._validate(cur, opts)
    if resolved and resolved ~= "" then
      local sp = org_parser.parse_date_spec(resolved)
      if sp then
        sel_date = sp.date
        cur_time = sp.time
        cur_rep = sp.repeater
        view_y = tonumber(sp.date:sub(1, 4)) or view_y
        view_m = tonumber(sp.date:sub(6, 7)) or view_m
      end
    elseif resolved == "" then
      sel_date = nil
      cur_time = nil
      cur_rep = nil
    end
    pcall(vim.api.nvim_win_set_config, input_win, {
      footer = { { " " .. msg .. " ", valid and "DiagnosticOk" or "DiagnosticError" } },
      footer_pos = "left",
    })
    render_calendar()
    return valid
  end

  local function set_input_text(txt)
    if not vim.api.nvim_buf_is_valid(input_buf) or not vim.api.nvim_win_is_valid(input_win) then return end
    vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, { txt })
    pcall(vim.api.nvim_win_set_cursor, input_win, { 1, #txt })
    update_from_input()
  end

  local function shift_date(unit, delta)
    local anchor = build_spec_str(sel_date or base_date, cur_time, cur_rep)
    local next_s = org_parser.shift_date_spec(anchor, unit, delta)
    if next_s then set_input_text(next_s) end
  end

  local function shift_month_view(delta)
    if sel_date then
      shift_date("m", delta)
    else
      view_y, view_m = month_shift(view_y, view_m, delta)
      render_calendar()
    end
  end

  local function cycle_repeater()
    local next_rep = REPEATER_CYCLE[1]
    if cur_rep then
      next_rep = nil
      for i, r in ipairs(REPEATER_CYCLE) do
        if r == cur_rep then
          next_rep = REPEATER_CYCLE[i + 1]
          break
        end
      end
    end
    cur_rep = next_rep
    set_input_text(build_spec_str(sel_date or base_date, cur_time, cur_rep))
  end

  local function jump_today()
    set_input_text(build_spec_str(base_date, cur_time, cur_rep))
  end

  local function finish(val)
    if st.finished then return end
    st.finished = true
    M.close()
    vim.schedule(function()
      if type(on_done) == "function" then on_done(val) end
    end)
  end

  if type(ui.lock_float_keys) == "function" then
    ui.lock_float_keys(input_buf, {
      mode = "strict",
      allow = type(ui.input_edit_allow) == "function" and ui.input_edit_allow() or nil,
    })
  end
  if type(ui.attach_readline) == "function" then
    ui.attach_readline(input_buf, { on_change = update_from_input })
  end
  if type(ui.attach_pane_mouse) == "function" then
    ui.attach_pane_mouse(input_buf, {
      [cal_win] = function(dir) shift_month_view(dir) end,
    })
  end

  -- Click a date cell inside cal_win to select that date (preserving time & repeater).
  vim.keymap.set({ "n", "i" }, "<LeftMouse>", function()
    local mouse = vim.fn.getmousepos()
    if mouse.winid == cal_win and st.cell_map[mouse.line] then
      local c0 = math.max(0, (mouse.column or 1) - 1)
      for _, cell in ipairs(st.cell_map[mouse.line]) do
        if c0 >= cell.col_s and c0 < cell.col_e then
          sel_date = cell.date
          set_input_text(build_spec_str(sel_date, cur_time, cur_rep))
          return
        end
      end
    end
    if mouse.winid == input_win then
      pcall(vim.api.nvim_win_set_cursor, input_win, { 1, math.max(0, (mouse.column or 1) - 1) })
    end
  end, { buf = input_buf, silent = true, nowait = true })

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged", "InsertEnter" }, {
    buf = input_buf,
    callback = update_from_input,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(input_win),
    once = true,
    callback = function()
      if active_state == st and not st.finished then
        st.finished = true
        M.close()
        vim.schedule(function()
          if type(on_done) == "function" then on_done(nil) end
        end)
      end
    end,
  })

  local o = { buf = input_buf, silent = true, nowait = true }
  -- Submit & Cancel
  vim.keymap.set({ "i", "n" }, "<CR>", function()
    local cur = vim.api.nvim_buf_get_lines(input_buf, 0, 1, false)[1] or ""
    local valid, _, msg = M._validate(cur, opts)
    if not valid then
      update_from_input()
      pcall(vim.api.nvim_echo, { { "[Org] " .. msg .. "（请修正后再提交）", "ErrorMsg" } }, true, {})
      return
    end
    finish(cur)
  end, o)
  vim.keymap.set({ "i", "n" }, "<C-c>", function() finish(nil) end, o)
  vim.keymap.set("n", "<Esc>", function() finish(nil) end, o)
  vim.keymap.set("n", "q", function() finish(nil) end, o)

  -- Insert-mode zero-mode-switch calendar navigation
  for _, spec in ipairs({
    { "<M-h>", "d", -1 }, { "<A-h>", "d", -1 },
    { "<M-l>", "d", 1 },  { "<A-l>", "d", 1 },
    { "<M-j>", "w", 1 },  { "<A-j>", "w", 1 },
    { "<M-k>", "w", -1 }, { "<A-k>", "w", -1 },
    { "<M-[>", "m", -1 }, { "<A-[>", "m", -1 },
    { "<M-]>", "m", 1 },  { "<A-]>", "m", 1 },
  }) do
    vim.keymap.set("i", spec[1], function() shift_date(spec[2], spec[3]) end, o)
  end
  vim.keymap.set("i", "<M-r>", cycle_repeater, o)
  vim.keymap.set("i", "<A-r>", cycle_repeater, o)
  vim.keymap.set("i", "<M-t>", jump_today, o)
  vim.keymap.set("i", "<A-t>", jump_today, o)

  -- Normal-mode single-key calendar navigation
  vim.keymap.set("n", "h", function() shift_date("d", -1) end, o)
  vim.keymap.set("n", "l", function() shift_date("d", 1) end, o)
  vim.keymap.set("n", "j", function() shift_date("w", 1) end, o)
  vim.keymap.set("n", "k", function() shift_date("w", -1) end, o)
  vim.keymap.set("n", "[", function() shift_month_view(-1) end, o)
  vim.keymap.set("n", "]", function() shift_month_view(1) end, o)
  vim.keymap.set("n", "H", function() shift_month_view(-1) end, o)
  vim.keymap.set("n", "L", function() shift_month_view(1) end, o)
  vim.keymap.set("n", "{", function() shift_date("y", -1) end, o)
  vim.keymap.set("n", "}", function() shift_date("y", 1) end, o)
  vim.keymap.set("n", "t", jump_today, o)
  vim.keymap.set("n", "r", cycle_repeater, o)
  vim.keymap.set("n", "c", function() set_input_text("") end, o)
  vim.keymap.set("n", "T", function()
    local next_t = cur_time or "09:00"
    set_input_text(build_spec_str(sel_date or base_date, next_t, cur_rep))
    vim.cmd.startinsert({ bang = true })
  end, o)

  update_from_input()
  if #vim.api.nvim_list_uis() > 0 then
    vim.cmd.startinsert({ bang = true })
  end
  return input_buf, input_win, cal_buf, cal_win
end

return M
