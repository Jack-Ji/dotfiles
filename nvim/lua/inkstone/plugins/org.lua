-- Org-flavored Markdown workflow for Inkstone (P0 + P1 + P2 + Git Two-Way Sync).
-- Pure Lua, zero external dependencies, cross-platform (Linux / macOS / Windows).
local platform = require("inkstone.core.platform")
local org_parser = require("inkstone.plugins.org_parser")
local org_sync = require("inkstone.plugins.org_sync")
local M = {}

local org_ns = vim.api.nvim_create_namespace("InkstoneOrg")
local agenda_ns = vim.api.nvim_create_namespace("InkstoneOrgAgenda")
local agenda_active_ns = vim.api.nvim_create_namespace("InkstoneOrgAgendaActiveItem")
local agenda_preview_ns = vim.api.nvim_create_namespace("InkstoneOrgAgendaPreview")

local buf_cache = {} -- bufnr -> { tick, fold_levels, words, todo_done, todo_total, timer }
local fold_overview_level = 99
local agenda_state = {
  buf = nil,
  win = nil,
  rows = {},
  scope = "all",
  mode = "active",
  filter = "",
  origin_win = nil,
  preview_buf = nil,
  preview_win = nil,
  preview_timer = nil,
  preview_row = nil,
  preview_forced = false,
  undo_stack = {},
  view_state = {},
}
local capture_state = { buf = nil, win = nil, origin_buf = nil, origin_win = nil, target = "inbox", prio = nil, ref = nil }
-- Only an unsaved clock crosses reloads. Its writer retains the original
-- revision so a retry cannot adopt and overwrite another instance's save.
local clock_state = _G._inkstone_pending_clock or { entries = {}, dirty = false }
local clock_timer = nil
local org_ai_session = { cwd = nil, sid = nil }
local archive_undo_stack = {}
local hint_timer = nil
local hint_shown = false
local attach_token = tostring(vim.uv.hrtime())

local MAX_CLOCK_ENTRIES = 500
local MAX_ARCHIVE_UNDO = 20
local CLOCK_VERSION = 1

local function cfg_bool(key, default)
  local v = vim.g[key]
  if v == nil then return default end
  return v == true or v == 1
end

local function cfg_num(key, default)
  return tonumber(vim.g[key]) or default
end

local function org_dir()
  local raw = vim.g.inkstone_org_dir
  if type(raw) == "string" and vim.trim(raw) ~= "" then
    return platform.normalize(vim.fn.expand(vim.trim(raw)))
  end
  return platform.normalize(platform.join(vim.fn.expand("~"), "notes"))
end

local function include_repo()
  return cfg_bool("inkstone_org_include_repo", true)
end

local function enforce_dependencies()
  return cfg_bool("inkstone_org_enforce_dependencies", true)
end

local function agenda_days()
  return math.max(1, cfg_num("inkstone_org_agenda_days", 7))
end

local function auto_sync_enabled()
  return cfg_bool("inkstone_org_auto_sync", false)
end

local function auto_sync_debounce_ms()
  return math.max(500, cfg_num("inkstone_org_auto_sync_ms", 5000))
end

local function ensure_dir(dir)
  if dir and dir ~= "" and vim.fn.isdirectory(dir) == 0 then
    vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
  end
end

local function resolve_bufnr(bufnr)
  if not bufnr or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

local function stop_timer(t)
  if t then
    pcall(function()
      t:stop()
      t:close()
    end)
  end
  return nil
end

local function refresh_statusline()
  vim.schedule(function()
    pcall(vim.cmd, "redrawstatus")
  end)
end

local function is_inside_dir(path, dir)
  if not path or not dir or path == "" or dir == "" then
    return false
  end
  return platform.relative_to(path, dir) ~= nil
end

local function project_root_for(bufnr, opts)
  opts = opts or {}
  local exclude_org = opts.exclude_org_dir == true
  local gdir = exclude_org and org_dir() or nil
  local markers = { ".git", "go.mod", "Cargo.toml", "package.json", "pyproject.toml", "build.zig" }

  local function acceptable(root)
    if not root or root == "" then return nil end
    local norm = platform.normalize(root)
    if exclude_org and is_inside_dir(norm, gdir) then
      return nil
    end
    return norm
  end

  bufnr = resolve_bufnr(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    local r = acceptable(vim.fs.root(bufnr, markers))
    if r then return r end
  end

  local cwd_root = acceptable(vim.fs.root(vim.fn.getcwd(), markers))
  if cwd_root then return cwd_root end

  if exclude_org then
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" then
        local r = acceptable(vim.fs.root(b, markers))
        if r then return r end
      end
    end
    local cwd = platform.normalize(vim.fn.getcwd())
    if not is_inside_dir(cwd, gdir) then
      for _, fname in ipairs({ "TODO.md", "todo.md", "NOTES.md", "notes.md" }) do
        if vim.fn.filereadable(platform.join(cwd, fname)) == 1 then
          return cwd
        end
      end
    end
  end

  return nil
end

local function walk_markdown_files(root, out, skip_names, depth)
  depth = depth or 0
  if depth > 6 or vim.fn.isdirectory(root) == 0 then
    return
  end
  for name, kind in vim.fs.dir(root) do
    if name ~= ".git" and name ~= "node_modules" and not (skip_names and skip_names[name:lower()]) then
      local full = platform.normalize(platform.join(root, name))
      if kind == "directory" then
        walk_markdown_files(full, out, skip_names, depth + 1)
      elseif kind == "file" and name:lower():match("%.md$") then
        out[#out + 1] = full
      end
    end
  end
end

local function collect_source_files(bufnr, opts)
  opts = opts or {}
  local files = {}
  local seen = {}
  local gdir = org_dir()

  local function push(path, scope, root_base)
    local norm = platform.normalize(path)
    local key = platform.path_key(norm)
    if seen[key] or vim.fn.filereadable(norm) == 0 then
      return
    end
    seen[key] = true
    local rel = (root_base and platform.relative_to(norm, root_base)) or vim.fn.fnamemodify(norm, ":t")
    files[#files + 1] = {
      path = norm,
      rel = rel ~= "" and rel or vim.fn.fnamemodify(norm, ":t"),
      scope = scope,
    }
  end

  if vim.fn.isdirectory(gdir) == 1 then
    local found = {}
    local skip = not opts.include_archive and { ["archive.md"] = true, archive = true }
    walk_markdown_files(gdir, found, skip, 0)
    table.sort(found)
    for _, p in ipairs(found) do
      push(p, "global", gdir)
    end
  end

  if include_repo() then
    local proot = project_root_for(bufnr, { exclude_org_dir = true })
    if proot and not is_inside_dir(proot, gdir) then
      for _, fname in ipairs({ "TODO.md", "todo.md", "NOTES.md", "notes.md" }) do
        local p = platform.join(proot, fname)
        if vim.fn.filereadable(p) == 1 then
          push(p, "project", proot)
        end
      end
    end
  end

  return files
end

local function find_loaded_buf(abs_path)
  local key = platform.path_key(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and platform.path_key(name) == key then
        return b
      end
    end
  end
  return nil
end

local function read_file_lines(abs_path)
  local b = find_loaded_buf(abs_path)
  if b then
    return vim.api.nvim_buf_get_lines(b, 0, -1, false), b
  end
  if vim.fn.filereadable(abs_path) == 1 then
    local ok, lines = pcall(vim.fn.readfile, abs_path)
    if ok and type(lines) == "table" then
      return lines, nil
    end
  end
  return nil, nil
end

local function write_file_lines(abs_path, lines)
  local b = find_loaded_buf(abs_path)
  if b then
    local dirty = vim.bo[b].modified
    if not vim.bo[b].modifiable or vim.bo[b].readonly then return false, "Read-only buffer" end
    local before = vim.api.nvim_buf_get_lines(b, 0, -1, false)
    local ok, err = pcall(vim.api.nvim_buf_set_lines, b, 0, -1, false, lines)
    if not ok then return false, tostring(err) end
    if dirty then
      vim.notify("[Org] 已更新未保存的缓冲区，请保存后再同步: " .. abs_path, vim.log.levels.WARN)
    else
      ok, err = pcall(vim.api.nvim_buf_call, b, function() vim.cmd("silent write") end)
      if not ok then
        vim.api.nvim_buf_set_lines(b, 0, -1, false, before)
        vim.bo[b].modified = false
        return false, tostring(err)
      end
    end
    return true
  end
  return require("inkstone.core.file").write_lines(abs_path, lines)
end

local function persist_lines(path, lines)
  local ok, err = write_file_lines(path, lines)
  if not ok then vim.notify("[Org] 写入失败: " .. tostring(err), vim.log.levels.ERROR) end
  return ok
end

local function read_or_create(path, initial)
  local lines = read_file_lines(path)
  if lines then return lines end
  local _, _, code = vim.uv.fs_lstat(path)
  if code == "ENOENT" then return initial end
  vim.notify("[Org] 无法读取，已停止写入: " .. path, vim.log.levels.ERROR)
end

local function state_hl_for(st)
  if st == "TODO" then return "InkstoneOrgTodo" end
  if st == "DOING" then return "InkstoneOrgDoing" end
  if st == "WAIT" then return "InkstoneOrgWait" end
  if st == "DONE" then return "InkstoneOrgDone" end
  if st == "CANCEL" then return "InkstoneOrgCancel" end
  return "InkstoneOrgTodo"
end

local function prio_hl_for(p)
  if p == "A" then return "InkstoneOrgPrioA" end
  if p == "B" then return "InkstoneOrgPrioB" end
  return "InkstoneOrgPrioC"
end

local function is_clocked_task(file_path, lnum, title)
  local act = clock_state.active
  if not act then
    return false
  end
  if act.file and file_path and act.file ~= "" and file_path ~= "" then
    if platform.path_key(act.file) == platform.path_key(file_path) and tonumber(act.lnum) == tonumber(lnum) then
      return true
    end
  end
  if title and act.title and title ~= "" and act.title == title and act.file == file_path then
    return true
  end
  return false
end

local function apply_buf_highlights(bufnr, parsed, lines)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, org_ns, 0, -1)
  local today = org_parser.today_str(0)
  local bname = vim.api.nvim_buf_get_name(bufnr)
  local clock_dur = clock_state.active and math.max(0, os.time() - (tonumber(clock_state.active.started_at) or os.time())) or 0
  local clock_min = math.floor(clock_dur / 60)

  local ui = require("inkstone.plugins.ui")
  local function hl(row0, s, e, group)
    if s and e and e > s then
      ui.add_hl(bufnr, org_ns, group, row0, s, e)
    end
  end

  local function hl_meta(row0, line, task)
    if task.priority then
      local tok = "[#" .. task.priority .. "]"
      local ps, pe = line:find(tok, 1, true)
      if ps then hl(row0, ps - 1, pe, prio_hl_for(task.priority)) end
    end
    if task.cookie then
      local start_at = 1
      if task.kind == "checkbox" then
        local cb_pfx = line:match("^%s*[%-%*%+]%s+%[[%s/xX%-]%]")
          or line:match("^%s*%d+%.%s+%[[%s/xX%-]%]")
        if cb_pfx then start_at = #cb_pfx + 1 end
      end
      for _, pat in ipairs({ "%[%d+/%d+%]", "%[%d+%%%]", "%[/%]", "%[%%%]" }) do
        local pos = start_at
        while true do
          local cs, ce = line:find(pat, pos)
          if not cs then break end
          hl(row0, cs - 1, ce, "InkstoneOrgCookie")
          pos = ce + 1
        end
      end
    end
    for _, tag in ipairs(task.tags or {}) do
      local ttok = ":" .. tag .. ":"
      local ts, te = line:find(ttok, 1, true)
      if ts then hl(row0, ts - 1, te, "InkstoneOrgTag") end
    end
    if task.due then
      local dtok = "@due(" .. task.due .. ")"
      local ds, de = line:find(dtok, 1, true)
      if ds then
        local diff = org_parser.days_diff(task.due, today) or 99
        local g = "InkstoneOrgDate"
        if task.state ~= "DONE" and task.state ~= "CANCEL" then
          if diff < 0 then g = "InkstoneOrgOverdue"
          elseif diff == 0 then g = "InkstoneOrgToday" end
        else
          g = "InkstoneOrgCancel"
        end
        hl(row0, ds - 1, de, g)
      end
    end
    if task.sched then
      local stok = "@sched(" .. task.sched .. ")"
      local ss, se = line:find(stok, 1, true)
      if ss then
        local diff = org_parser.days_diff(task.sched, today) or 99
        local g = "InkstoneOrgDate"
        if task.state ~= "DONE" and task.state ~= "CANCEL" then
          if diff < 0 then g = "InkstoneOrgOverdue"
          elseif diff == 0 then g = "InkstoneOrgToday" end
        else
          g = "InkstoneOrgCancel"
        end
        hl(row0, ss - 1, se, g)
      end
    end
    if task.done then
      local otok = "@done(" .. task.done .. ")"
      local os_, oe = line:find(otok, 1, true)
      if os_ then hl(row0, os_ - 1, oe, "InkstoneOrgDone") end
    end
  end

  for _, h in ipairs(parsed.headings) do
    local row0 = h.lnum - 1
    local line = lines[h.lnum] or ""
    if h.state then
      local ks, ke = line:find(h.state, 1, true)
      if ks then hl(row0, ks - 1, ke, state_hl_for(h.state)) end
    end
    hl_meta(row0, line, h)
    local last = org_parser.task_title_end(lines, h.lnum)
    if last > h.lnum then hl_meta(last - 1, lines[last], h) end
    if is_clocked_task(bname, h.lnum, h.title) then
      pcall(vim.api.nvim_buf_set_extmark, bufnr, org_ns, last - 1, 0, {
        virt_text = { { string.format("  [CLK] 计时中 (%dm)", clock_min), "InkstoneOrgClock" } },
        virt_text_pos = "eol",
      })
    end
  end

  for _, t in ipairs(parsed.tasks) do
    if t.kind == "checkbox" then
      local row0 = t.lnum - 1
      local line = lines[t.lnum] or ""
      local ctok = "[" .. t.mark .. "]"
      local cs, ce = line:find(ctok, 1, true)
      if cs then hl(row0, cs - 1, ce, state_hl_for(t.state)) end
      hl_meta(row0, line, t)
      local last = org_parser.task_title_end(lines, t.lnum)
      if last > t.lnum then hl_meta(last - 1, lines[last], t) end
      local vts = {}
      if t.state == "DOING" then
        vts[#vts + 1] = { "  - 进行中", "InkstoneOrgDoing" }
      elseif t.state == "CANCEL" then
        vts[#vts + 1] = { "  - 已取消", "InkstoneOrgCancel" }
      elseif t.state == "DONE" and not t.done then
        vts[#vts + 1] = { "  - 已完成", "InkstoneOrgDone" }
      end
      if is_clocked_task(bname, t.lnum, t.title) then
        vts[#vts + 1] = { string.format("  [CLK] 计时中 (%dm)", clock_min), "InkstoneOrgClock" }
      end
      if #vts > 0 then
        pcall(vim.api.nvim_buf_set_extmark, bufnr, org_ns, last - 1, 0, {
          virt_text = vts,
          virt_text_pos = "eol",
        })
      end
    end
  end

  for _, lk in ipairs(parsed.links) do
    hl(lk.lnum - 1, lk.col_s, lk.col_e, "InkstoneOrgLink")
  end
end

local cookie_timers = {}
local cookie_timer_active = {}
local last_undo_seq = {}
local buf_task_states = {}
local auto_clock_out_if_done

local function task_states_from_parsed(parsed, lines)
  local by_lnum = {}
  for _, h in ipairs(parsed.headings) do
    by_lnum[h.lnum] = { kind = "heading", state = h.state, title = h.title or "" }
  end
  for _, t in ipairs(parsed.tasks) do
    if t.kind == "checkbox" then
      by_lnum[t.lnum] = { kind = "checkbox", state = t.state, title = t.title or "" }
    end
  end
  return { line_count = #lines, raw_lines = vim.deepcopy(lines), by_lnum = by_lnum }
end

local function snapshot_task_states(lines)
  return task_states_from_parsed(org_parser.parse_lines(lines), lines)
end

local function compute_changed_lnums(prev_lines, cur_lines, cursor_lnum)
  local changed = {}
  local cur_n = #(cur_lines or {})
  if cursor_lnum and cursor_lnum >= 1 and cursor_lnum <= cur_n then
    changed[cursor_lnum] = true
  end
  if type(prev_lines) == "table" then
    local prev_n = #prev_lines
    local min_n = math.min(prev_n, cur_n)
    local p = 0
    while p < min_n and prev_lines[p + 1] == cur_lines[p + 1] do
      p = p + 1
    end
    local s = 0
    while s < (min_n - p) and prev_lines[prev_n - s] == cur_lines[cur_n - s] do
      s = s + 1
    end
    if not (p == prev_n and prev_n == cur_n) then
      for i = math.max(1, p + 1), math.min(cur_n, cur_n - s) do
        changed[i] = true
      end
      if cur_n < prev_n or p + s >= cur_n then
        if cur_n > 0 then
          changed[math.max(1, math.min(cur_n, p))] = true
          changed[math.min(cur_n, p + 1)] = true
        end
      end
    end
  end
  return next(changed) ~= nil and changed or nil
end

local function detect_manual_done_transitions(prev, lines)
  if not prev or prev.line_count ~= #lines then
    return nil
  end
  local parsed = org_parser.parse_lines(lines)
  local stamp = nil
  for _, t in ipairs(parsed.tasks) do
    if t.state == "DONE" and not t.done and t.title and t.title ~= "" then
      local p = prev.by_lnum[t.lnum]
      if p and p.kind == t.kind and p.state ~= "DONE" and p.title == t.title then
        stamp = stamp or {}
        stamp[t.lnum] = true
      end
    end
  end
  return stamp
end

local function adjust_cursor_col(old_line, new_line, col0, in_insert)
  local new_len = #new_line
  local max_col = in_insert and new_len or math.max(0, new_len - 1)
  local old_len = #old_line
  local min_len = math.min(old_len, new_len)
  local pref = 0
  while pref < min_len and old_line:byte(pref + 1) == new_line:byte(pref + 1) do
    pref = pref + 1
  end
  local res
  if col0 <= pref then
    res = math.max(0, math.min(max_col, col0))
  else
    local suff = 0
    while suff < (min_len - pref) and old_line:byte(old_len - suff) == new_line:byte(new_len - suff) do
      suff = suff + 1
    end
    if col0 >= old_len - suff then
      res = math.max(0, math.min(max_col, col0 + (new_len - old_len)))
    else
      res = math.max(0, math.min(max_col, pref))
    end
  end
  while res > 0 and res < new_len do
    local b = new_line:byte(res + 1)
    if b and b >= 0x80 and b < 0xC0 then
      res = res - 1
    else
      break
    end
  end
  return res
end

local function refresh_buf_decorations(bufnr)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "markdown" then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local parsed = org_parser.parse_lines(lines, vim.api.nvim_buf_get_name(bufnr))
  local done_n, total_n = 0, 0
  for _, t in ipairs(parsed.tasks) do
    if t.state ~= "CANCEL" then
      total_n = total_n + 1
      if t.state == "DONE" then
        done_n = done_n + 1
      end
    end
  end
  local c = buf_cache[bufnr] or {}
  c.tick = vim.b[bufnr].changedtick
  c.fold_levels = org_parser.compute_fold_levels(lines)
  c.words = parsed.word_count.words
  c.todo_done = done_n
  c.todo_total = total_n
  buf_cache[bufnr] = c
  if not cookie_timer_active[bufnr] and vim.fn.mode(1):sub(1, 1) ~= "i" then
    buf_task_states[bufnr] = task_states_from_parsed(parsed, lines)
  end
  apply_buf_highlights(bufnr, parsed, lines)
  refresh_statusline()
end

local function schedule_refresh(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local c = buf_cache[bufnr] or {}
  c.timer = stop_timer(c.timer)
  c.timer = vim.uv.new_timer()
  c.timer:start(120, 0, vim.schedule_wrap(function()
    if buf_cache[bufnr] then
      buf_cache[bufnr].timer = stop_timer(buf_cache[bufnr].timer)
    end
    refresh_buf_decorations(bufnr)
  end))
  buf_cache[bufnr] = c
end

function M._foldexpr(lnum)
  local bufnr = vim.api.nvim_get_current_buf()
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if type(lnum) ~= "number" or lnum < 1 or lnum > line_count then
    return "0"
  end
  local c = buf_cache[bufnr]
  local tick = vim.b[bufnr].changedtick
  if not c or c.tick ~= tick or not c.fold_levels or #c.fold_levels ~= line_count then
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    c = c or {}
    c.tick = tick
    c.fold_levels = org_parser.compute_fold_levels(lines)
    buf_cache[bufnr] = c
  end
  return c.fold_levels[lnum] or "0"
end

local function get_buf_undo_seq(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return 0
  end
  local seq = 0
  pcall(vim.api.nvim_buf_call, bufnr, function()
    seq = vim.fn.undotree().seq_cur or 0
  end)
  return seq
end

local function update_cookies_in_buf(bufnr, opts)
  bufnr = resolve_bufnr(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local new_lines, changed = org_parser.update_cookies(lines, opts)
  if changed then
    local win = vim.api.nvim_get_current_win()
    local is_cur = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr
    local pos = is_cur and vim.api.nvim_win_get_cursor(win) or nil
    local in_insert = vim.fn.mode(1):sub(1, 1) == "i"
    pcall(vim.api.nvim_buf_call, bufnr, function()
      -- Merge cookie refresh into the preceding user edit's undo block so a single `u` reverts both (#59 #F2).
      pcall(vim.cmd, "undojoin")
      for i = 1, #lines do
        if lines[i] ~= new_lines[i] then
          vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, { new_lines[i] })
          if pos and pos[1] == i then
            local next_col = adjust_cursor_col(lines[i], new_lines[i], pos[2], in_insert)
            pcall(vim.api.nvim_win_set_cursor, win, { pos[1], next_col })
            pos[2] = next_col
          end
        end
      end
    end)
    last_undo_seq[bufnr] = get_buf_undo_seq(bufnr)
  end
  return changed
end

local function run_cookie_refresh(bufnr)
  cookie_timer_active[bufnr] = nil
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "markdown" then
    return
  end
  local cur_seq = get_buf_undo_seq(bufnr)
  if cur_seq < (last_undo_seq[bufnr] or 0) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local prev = buf_task_states[bufnr]
  local in_insert = vim.fn.mode(1):sub(1, 1) == "i"
  local stamp_done_lnums = detect_manual_done_transitions(prev, lines)
  local reverted_dep = false
  if stamp_done_lnums and enforce_dependencies() then
    local win = vim.api.nvim_get_current_win()
    local is_cur = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr
    local pos = is_cur and vim.api.nvim_win_get_cursor(win) or nil
    local blocked_lnums = {}
    for ln in pairs(stamp_done_lnums) do
      local open_n = org_parser.incomplete_children_count(lines, ln)
      if open_n > 0 then
        blocked_lnums[#blocked_lnums + 1] = { lnum = ln, open_n = open_n }
      end
    end
    if #blocked_lnums > 0 then
      table.sort(blocked_lnums, function(a, b) return a.lnum < b.lnum end)
      local new_lines = vim.deepcopy(lines)
      for _, bl in ipairs(blocked_lnums) do
        stamp_done_lnums[bl.lnum] = nil
        local prev_ent = prev and prev.by_lnum and prev.by_lnum[bl.lnum]
        local restore_st = (prev_ent and prev_ent.state and prev_ent.state ~= "DONE") and prev_ent.state or "TODO"
        org_parser.edit_task(new_lines, bl.lnum, function(l)
          return org_parser.set_state_on_line(l, restore_st)
        end)
        vim.notify(string.format("[Org] 还有 %d 个未完成子任务，无法将父任务标记为 DONE（请先完成或取消子任务）", bl.open_n), vim.log.levels.WARN)
      end
      pcall(vim.api.nvim_buf_call, bufnr, function()
        pcall(vim.cmd, "undojoin")
        for i = 1, #lines do
          if lines[i] ~= new_lines[i] then
            vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, { new_lines[i] })
            if pos and pos[1] == i then
              local next_col = adjust_cursor_col(lines[i], new_lines[i], pos[2], in_insert)
              pcall(vim.api.nvim_win_set_cursor, win, { pos[1], next_col })
              pos[2] = next_col
            end
          end
        end
      end)
      last_undo_seq[bufnr] = get_buf_undo_seq(bufnr)
      lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      reverted_dep = true
      if next(stamp_done_lnums) == nil then
        stamp_done_lnums = nil
      end
    end
  end

  local cur_row = nil
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
    cur_row = vim.api.nvim_win_get_cursor(win)[1]
  end
  local changed_lnums = compute_changed_lnums(prev and prev.raw_lines, lines, cur_row)

  local has_any = stamp_done_lnums ~= nil
  if not has_any then
    local task_n = 0
    for _, l in ipairs(lines) do
      if (org_parser.has_cookie_token and org_parser.has_cookie_token(l))
        or l:find("@done(", 1, true) ~= nil
        or l:match("^%s*%d+%.%s+") ~= nil
      then
        has_any = true
        break
      end
      if l:match("^#+%s+%u+")
        or l:match("^%s*[%-%*%+]%s+%[[%s/xX%-]%]")
        or l:match("^%s*%d+%.%s+%[[%s/xX%-]%]")
      then
        task_n = task_n + 1
        if task_n >= 2 then
          has_any = true
          break
        end
      end
    end
  end
  local changed = reverted_dep
  if has_any then
    local c2 = update_cookies_in_buf(bufnr, {
      skip_lnum = cur_row,
      stamp_done_lnums = stamp_done_lnums,
      in_insert = in_insert,
      changed_lnums = changed_lnums,
      renumber_lists = not in_insert,
    })
    if c2 then
      changed = true
    end
  end
  local latest_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if auto_clock_out_if_done and not in_insert then
    if auto_clock_out_if_done(vim.api.nvim_buf_get_name(bufnr), latest_lines, bufnr) then
      changed = true
      latest_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    end
  end
  if changed then
    refresh_buf_decorations(bufnr)
  end
  if changed or not in_insert then
    buf_task_states[bufnr] = snapshot_task_states(latest_lines)
  end
end

local function schedule_cookie_refresh(bufnr, delay_ms)
  bufnr = resolve_bufnr(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local old = cookie_timers[bufnr]
  if old and not old:is_closing() then
    old:stop()
  else
    old = vim.uv.new_timer()
    cookie_timers[bufnr] = old
  end
  cookie_timer_active[bufnr] = true
  old:start(delay_ms or 150, 0, vim.schedule_wrap(function()
    run_cookie_refresh(bufnr)
  end))
end

local function is_line_in_fence(lines, target_lnum)
  local fch, flen = nil, 0
  for i = 1, math.min(#lines, target_lnum) do
    local line = lines[i] or ""
    local m = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if m then
      local ch = m:sub(1, 1)
      if not fch then
        fch, flen = ch, #m
      elseif ch == fch and #m >= flen and line:match("^%s*" .. string.rep(ch, flen) .. "+%s*$") then
        if i == target_lnum then return true end
        fch, flen = nil, 0
      end
    end
    if i == target_lnum then
      return fch ~= nil
    end
  end
  return false
end

--- Auto-normalize malformed checkbox lines (`-[]`, `- []`, `-[x]`, `- [x]foo`, `[x ]`, etc.) (#59 #F1).
local function normalize_empty_checkbox_line(bufnr, opts)
  opts = opts or {}
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then
    return false
  end
  local win = vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= bufnr then
    return false
  end
  local pos = vim.api.nvim_win_get_cursor(win)
  local line = vim.api.nvim_buf_get_lines(bufnr, pos[1] - 1, pos[1], false)[1] or ""
  if not line:find("[", 1, true) or is_line_in_fence(vim.api.nvim_buf_get_lines(bufnr, 0, pos[1], false), pos[1]) then return false end
  local new_line, changed, col_delta = org_parser.normalize_checkbox_line(line, {
    insert_mode = opts.insert_mode == true,
    col0 = pos[2],
  })
  if not changed then
    return false
  end
  pcall(vim.cmd, "undojoin")
  vim.api.nvim_buf_set_lines(bufnr, pos[1] - 1, pos[1], false, { new_line })
  local target_col = math.max(0, math.min(#new_line, pos[2] + (col_delta or 0)))
  pcall(vim.api.nvim_win_set_cursor, win, { pos[1], target_col })
  last_undo_seq[bufnr] = get_buf_undo_seq(bufnr)
  return true
end

local function fit_display_width(str, max_w)
  if vim.fn.strdisplaywidth(str) <= max_w then
    return str
  end
  if max_w <= 1 then
    return ""
  end
  local total = vim.fn.strchars(str)
  local ellipsis = max_w >= 4 and "..." or ""
  local target = max_w - #ellipsis
  local lo, hi = 0, total
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if vim.fn.strdisplaywidth(vim.fn.strcharpart(str, 0, mid)) <= target then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return vim.fn.strcharpart(str, 0, lo) .. ellipsis
end

local function fit_chunks_width(chunks, max_w)
  local out = {}
  local text_parts = {}
  local used = 0
  for _, ch in ipairs(chunks) do
    local txt, hl = ch[1] or "", ch[2] or "MoreMsg"
    local w = vim.fn.strdisplaywidth(txt)
    if used + w <= max_w then
      out[#out + 1] = { txt, hl }
      text_parts[#text_parts + 1] = txt
      used = used + w
    else
      local remain = max_w - used
      if remain > 0 then
        local clipped = fit_display_width(txt, remain)
        if clipped ~= "" then
          out[#out + 1] = { clipped, hl }
          text_parts[#text_parts + 1] = clipped
        end
      end
      break
    end
  end
  return table.concat(text_parts), out
end

local STATE_ZH = {
  TODO = "待办",
  DOING = "进行中",
  WAIT = "等待",
  DONE = "已完成",
  CANCEL = "已取消",
}

local function hint_state_hl_for(st)
  if st == "TODO" then return "InkstoneOrgHintTodo" end
  if st == "DOING" then return "InkstoneOrgHintDoing" end
  if st == "WAIT" then return "InkstoneOrgHintWait" end
  if st == "DONE" then return "InkstoneOrgHintDone" end
  if st == "CANCEL" then return "InkstoneOrgHintCancel" end
  return "InkstoneOrgHintTodo"
end



--- Compute a context-aware shortcut hint for the current line in a Markdown/Org buffer.
---@param bufnr integer
---@param lnum integer  1-indexed
---@param col0 integer|nil  0-indexed
---@return string|nil, table|nil
function M._line_hint(bufnr, lnum, col0)
  if not cfg_bool("inkstone_org_cursor_hint", true) then
    return nil, nil
  end
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "markdown" then
    return nil, nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local line = lines[lnum]
  if not line or vim.trim(line) == "" or is_line_in_fence(lines, lnum) then
    return nil, nil
  end

  local max_cols = math.max(24, vim.o.columns - 12)
  local lk = org_parser.link_at_cursor(line, col0 or 0)
  if lk then
    local hint = lk.kind == "wiki"
      and "[Org · 链接] gd 跳转双链 · <Space>nb 查反链 · <Space>fn 找笔记"
      or "[Org · 引用] gd 跳转源码行"
    return fit_chunks_width({ { hint, "MoreMsg" } }, max_cols)
  end

  local parsed = org_parser.parse_lines({ line })
  local task = parsed.tasks[1]
  if task and task.kind == "checkbox" then
    local st = task.state or "TODO"
    local active_hl = hint_state_hl_for(st)
    local chunks = {
      { "[Org · ", "MoreMsg" },
      { STATE_ZH[st] or st, active_hl },
      { "] <Space>nt 状态(", "MoreMsg" },
    }
    local items = {
      { "TODO", "[ ]待办" },
      { "DOING", "[/]进行" },
      { "DONE", "[x]完成" },
      { "CANCEL", "[-]取消" },
    }
    for i, item in ipairs(items) do
      if i > 1 then
        chunks[#chunks + 1] = { " ", "MoreMsg" }
      end
      chunks[#chunks + 1] = { item[2], item[1] == st and active_hl or "InkstoneOrgCancel" }
    end
    chunks[#chunks + 1] = { ") · np 优 · nd 截止 · ni 计时", "MoreMsg" }
    return fit_chunks_width(chunks, max_cols)
  end

  local h = parsed.headings[1]
  if h then
    if h.state then
      local chunks = {
        { "[Org · ", "MoreMsg" },
        { STATE_ZH[h.state] or h.state, hint_state_hl_for(h.state) },
        { "] za/zA 折叠 · <Right> 展开 · <Space>nt 状态 · np 优 · nd/nS 日期 · <M-h/l/j/k> 移子树 · nA 归档 · nB 拆解", "MoreMsg" },
      }
      return fit_chunks_width(chunks, max_cols)
    end
    local hint = "[Org · 标题] za/zA 折叠 · <Right> 展开 · <S-Tab> 全局层级 · <M-h/l/j/k> 移子树 · <Space>nt 转TODO"
    return fit_chunks_width({ { hint, "MoreMsg" } }, max_cols)
  end

  local trimmed = vim.trim(line)
  if trimmed:sub(1, 1) == "|" and trimmed:find("|", 2, true) then
    return fit_chunks_width({ { "[Org · 表格] <Tab>/<S-Tab> 格式化并切换列", "MoreMsg" } }, max_cols)
  end

  return nil, nil
end

local function clear_echo_hint()
  if hint_shown then
    hint_shown = false
    pcall(vim.api.nvim_echo, { { "" } }, false, {})
  end
end

local function update_cursor_hint()
  if vim.fn.mode(1) ~= "n" then
    return
  end
  local win = vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local cfg = vim.api.nvim_win_get_config(win)
  if cfg and cfg.relative ~= "" then
    return
  end
  local bufnr = vim.api.nvim_win_get_buf(win)
  if vim.bo[bufnr].filetype ~= "markdown" then
    clear_echo_hint()
    return
  end
  local pos = vim.api.nvim_win_get_cursor(win)
  local hint, chunks = M._line_hint(bufnr, pos[1], pos[2])
  if hint and chunks then
    hint_shown = true
    pcall(vim.api.nvim_echo, chunks, false, {})
  else
    clear_echo_hint()
  end
end

local function schedule_cursor_hint(delay_ms)
  hint_timer = stop_timer(hint_timer)
  hint_timer = vim.uv.new_timer()
  hint_timer:start(delay_ms or 60, 0, vim.schedule_wrap(function()
    hint_timer = stop_timer(hint_timer)
    update_cursor_hint()
  end))
end

function M.toggle_todo(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local orig_lines = vim.deepcopy(lines)
  local changed, last = org_parser.edit_task(lines, row, org_parser.cycle_todo_line)
  if not changed then
    vim.notify("No heading or checkbox on current line.", vim.log.levels.INFO)
    return false
  end
  if enforce_dependencies() then
    local next_task = org_parser.parse_lines({ lines[row] }).tasks[1]
    if next_task and next_task.state == "DONE" then
      local open_n = org_parser.incomplete_children_count(orig_lines, row)
      if open_n > 0 then
        vim.notify(string.format("[Org] 还有 %d 个未完成子任务，无法将父任务标记为 DONE（请先完成或取消子任务）", open_n), vim.log.levels.WARN)
        return false
      end
    end
  end
  vim.api.nvim_buf_set_lines(bufnr, row - 1, last, false, vim.list_slice(lines, row, last))
  update_cookies_in_buf(bufnr, { skip_lnum = row, changed_lnums = { [row] = true } })
  if auto_clock_out_if_done then
    auto_clock_out_if_done(vim.api.nvim_buf_get_name(bufnr), vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), bufnr)
  end
  refresh_buf_decorations(bufnr)
  update_cursor_hint()
  return true
end

function M.cycle_priority(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  local new_line, changed = org_parser.cycle_priority_line(line)
  if not changed then
    vim.notify("No heading or checkbox on current line.", vim.log.levels.INFO)
    return false
  end
  vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, { new_line })
  refresh_buf_decorations(bufnr)
  return true
end

function M._validate_date_preview(raw)
  local resolved, err = org_parser.resolve_date_input(raw or "")
  if err then
    return false, err, "✗ 无效日期: " .. err
  end
  if resolved == "" then
    return true, "", "✓ 将清空日期"
  end
  return true, resolved, "✓ 合法日期 -> " .. resolved
end

--- Check whether @sched is later than @due (#124).
---@param due_str string|nil
---@param sched_str string|nil
---@return boolean ok, string|nil err_msg
function M._check_sched_vs_due(due_str, sched_str)
  if type(due_str) ~= "string" or due_str == "" or type(sched_str) ~= "string" or sched_str == "" then
    return true, nil
  end
  local d_ts = org_parser.parse_date(due_str)
  local s_ts = org_parser.parse_date(sched_str)
  if d_ts and s_ts and s_ts > d_ts then
    return false, string.format("计划日期 @sched(%s) 晚于截止日期 @due(%s)", sched_str, due_str)
  end
  return true, nil
end

local function date_input_validated(prompt, default_val, on_done, opts)
  opts = opts or {}
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.b[buf].inkstone_status_hints = { label = "Org Date", hints = { { "<CR>", "确认" }, { "<Esc>", "取消" } } }
  vim.bo[buf].bufhidden = "wipe"
  local width = math.min(math.max(66, vim.fn.strdisplaywidth(prompt) + 18), math.max(40, vim.o.columns - 8))
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local layer = (ok_ui and ui.float_depth) and (ui.float_depth() + 1) or 1
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = 1,
    row = math.max(1, math.floor(vim.o.lines / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    zindex = 50 + layer * 10,
    title = " > " .. vim.trim(prompt:gsub(":%s*$", "")) .. " ",
    title_pos = "left",
    footer = { { " 实时校验: YYYY-MM-DD / today / tomorrow / +Nd / +Nw / 空 ", "FloatFooter" } },
    footer_pos = "left",
  })
  vim.wo[win].winhighlight = (ok_ui and ui.float_winhighlight)
    and ui.float_winhighlight(layer, nil, { focused = true })
    or "NormalFloat:NormalFloat,FloatBorder:InkstoneFloatBorderFocus,FloatTitle:InkstonePickerPrompt"
  if default_val and default_val ~= "" then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { default_val })
    pcall(vim.api.nvim_win_set_cursor, win, { 1, #default_val })
  end
  local function update_validation_footer()
    if not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(buf) then
      return false
    end
    local cur = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
    local valid, resolved, msg = M._validate_date_preview(cur)
    if valid and resolved and opts.kind and opts.other_date then
      local due_v = (opts.kind == "due") and resolved or opts.other_date
      local sched_v = (opts.kind == "sched") and resolved or opts.other_date
      local ok_order, order_msg = M._check_sched_vs_due(due_v, sched_v)
      if not ok_order then
        valid = false
        msg = order_msg
      end
    end
    pcall(vim.api.nvim_win_set_config, win, {
      footer = { { " " .. msg .. " ", valid and "DiagnosticOk" or "DiagnosticError" } },
      footer_pos = "left",
    })
    return valid
  end

  local modal_id = (ok_ui and ui.push_modal) and ui.push_modal({ wins = { win }, primary_win = win, restore_insert = true }) or nil
  if ok_ui then
    if type(ui.lock_float_keys) == "function" then
      ui.lock_float_keys(buf, {
        mode = "strict",
        allow = type(ui.input_edit_allow) == "function" and ui.input_edit_allow() or nil,
      })
    end
    if type(ui.attach_readline) == "function" then
      ui.attach_readline(buf, { on_change = update_validation_footer })
    end
  end

  local finished = false
  local function finish(val)
    if finished then return end
    finished = true
    if ok_ui and ui.pop_modal and modal_id then ui.pop_modal(modal_id) end
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    pcall(vim.cmd.stopinsert)
    vim.schedule(function() on_done(val) end)
  end

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged", "InsertEnter" }, {
    buf = buf,
    callback = update_validation_footer,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if ok_ui and ui.pop_modal and modal_id then ui.pop_modal(modal_id) end
    end,
  })

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set({ "i", "n" }, "<CR>", function()
    local cur = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
    local valid, resolved, msg = M._validate_date_preview(cur)
    if not valid then
      update_validation_footer()
      pcall(vim.api.nvim_echo, { { "[Org] " .. msg, "WarningMsg" } }, true, {})
      return
    end
    if resolved and opts.kind and opts.other_date then
      local due_v = (opts.kind == "due") and resolved or opts.other_date
      local sched_v = (opts.kind == "sched") and resolved or opts.other_date
      local ok_order, order_msg = M._check_sched_vs_due(due_v, sched_v)
      if not ok_order then
        update_validation_footer()
        pcall(vim.api.nvim_echo, { { "[Org] " .. order_msg .. "（请修正后再提交）", "ErrorMsg" } }, true, {})
        return
      end
    end
    finish(cur)
  end, o)
  vim.keymap.set({ "i", "n" }, "<Esc>", function() finish(nil) end, o)
  vim.keymap.set({ "i", "n" }, "<C-c>", function() finish(nil) end, o)
  update_validation_footer()
  if #vim.api.nvim_list_uis() > 0 then
    vim.cmd.startinsert({ bang = true })
  end
  return buf, win
end

local function apply_date(kind, raw_input)
  local function commit(val)
    if val == nil then return end
    local resolved, err = org_parser.resolve_date_input(val)
    if err then
      vim.notify("[Org] " .. err, vim.log.levels.WARN)
      return
    end
    local bufnr = vim.api.nvim_get_current_buf()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local changed, last = org_parser.edit_task(lines, row, function(line)
      return org_parser.set_date_on_line(line, kind, resolved)
    end)
    if not changed then return end
    local updated = org_parser.task_line(lines, row)
    local due_v = updated:match("@due%((%d%d%d%d%-%d%d%-%d%d)%)")
    local sched_v = updated:match("@sched%((%d%d%d%d%-%d%d%-%d%d)%)")
    local ok_order, order_msg = M._check_sched_vs_due(due_v, sched_v)
    vim.api.nvim_buf_set_lines(bufnr, row - 1, last, false, vim.list_slice(lines, row, last))
    refresh_buf_decorations(bufnr)
    if not ok_order then
      vim.schedule(function()
        pcall(vim.api.nvim_echo, { { "[Org] " .. order_msg, "ErrorMsg" } }, true, {})
      end)
    end
  end
  if raw_input ~= nil then
    commit(raw_input)
    return
  end
  local prompt = kind == "sched" and "Schedule (today/+3d/+1w/YYYY-MM-DD, empty clears): "
    or "Deadline (today/+3d/+1w/YYYY-MM-DD, empty clears): "
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_row = vim.api.nvim_win_get_cursor(0)[1]
  local cur_line = org_parser.task_line(vim.api.nvim_buf_get_lines(cur_buf, 0, -1, false), cur_row)
  local existing_date = cur_line:match("@" .. kind .. "%((%d%d%d%d%-%d%d%-%d%d)%)")
  local other_date = kind == "sched"
    and cur_line:match("@due%((%d%d%d%d%-%d%d%-%d%d)%)")
    or cur_line:match("@sched%((%d%d%d%d%-%d%d%-%d%d)%)")
  local def_val = existing_date or org_parser.today_str(0)
  if #vim.api.nvim_list_uis() == 0 then
    vim.ui.input({ prompt = prompt, default = def_val }, commit)
  else
    date_input_validated(prompt, def_val, commit, { kind = kind, other_date = other_date })
  end
end

function M.set_deadline(raw_input)
  apply_date("due", raw_input)
end

function M.set_schedule(raw_input)
  apply_date("sched", raw_input)
end

function M.promote_subtree()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local sw = math.max(1, vim.bo[bufnr].shiftwidth or 2)
  local next_lines, changed = org_parser.promote_subtree(lines, row, -1, { shiftwidth = sw })
  if changed then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, next_lines)
    update_cookies_in_buf(bufnr, { changed_lnums = compute_changed_lnums(lines, next_lines, row) })
    refresh_buf_decorations(bufnr)
  end
end

function M.demote_subtree()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local sw = math.max(1, vim.bo[bufnr].shiftwidth or 2)
  local next_lines, changed = org_parser.promote_subtree(lines, row, 1, { shiftwidth = sw })
  if changed then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, next_lines)
    update_cookies_in_buf(bufnr, { changed_lnums = compute_changed_lnums(lines, next_lines, row) })
    refresh_buf_decorations(bufnr)
  end
end

function M.move_subtree_up()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local next_lines, next_row, changed = org_parser.move_subtree(lines, row, -1)
  if changed then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, next_lines)
    vim.api.nvim_win_set_cursor(0, { next_row, 0 })
    update_cookies_in_buf(bufnr, { changed_lnums = compute_changed_lnums(lines, next_lines, next_row) })
    refresh_buf_decorations(bufnr)
  end
end

function M.move_subtree_down()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local next_lines, next_row, changed = org_parser.move_subtree(lines, row, 1)
  if changed then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, next_lines)
    vim.api.nvim_win_set_cursor(0, { next_row, 0 })
    update_cookies_in_buf(bufnr, { changed_lnums = compute_changed_lnums(lines, next_lines, next_row) })
    refresh_buf_decorations(bufnr)
  end
end

function M.format_table()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local s, e, formatted = org_parser.format_table(lines, row)
  if not s then
    vim.notify("Cursor is not inside a Markdown table.", vim.log.levels.INFO)
    return false
  end
  vim.api.nvim_buf_set_lines(bufnr, s - 1, e, false, formatted)
  return true
end

local function archive_block_from_file(src_path, lines, s, e, src_bufnr)
  local gdir = org_dir()
  local arch_dir = (src_path ~= "" and not is_inside_dir(src_path, gdir))
    and vim.fn.fnamemodify(src_path, ":p:h")
    or gdir
  ensure_dir(arch_dir)
  local arch_path = platform.join(arch_dir, "archive.md")

  local src_label = ""
  if src_path and src_path ~= "" then
    local norm_src = platform.normalize(src_path)
    src_label = is_inside_dir(norm_src, gdir)
      and (platform.relative_to(norm_src, gdir) or norm_src)
      or norm_src
  end

  local orig_lines = {}
  for i = s, e do
    orig_lines[#orig_lines + 1] = lines[i]
  end

  local block = vim.list_slice(lines, s, e)
  local cleaned_first = org_parser.task_line(block, 1)
    :gsub("%s*@archived%(%d%d%d%d%-%d%d%-%d%d%)", "")
    :gsub("%s*@src%b()", "")
    :gsub("%s*@src_line%b()", "")
  local first_line = cleaned_first .. " @archived(" .. org_parser.today_str(0) .. ")"
  if src_label ~= "" then
    first_line = first_line .. " @src(" .. src_label .. ")"
  end
  first_line = first_line .. " @src_line(" .. tostring(s) .. ")"
  org_parser.edit_task(block, 1, function() return first_line end)
  first_line = org_parser.task_line(block, 1)
  block[#block + 1] = ""

  if platform.path_key(src_path) == platform.path_key(arch_path) then return nil, "Already archived" end
  if src_bufnr and not vim.bo[src_bufnr].modifiable then return nil, "Read-only source" end
  local prev_existing = read_or_create(arch_path, false)
  if prev_existing == nil then return nil, "Archive unreadable" end
  local existing = prev_existing and vim.deepcopy(prev_existing) or { "# Archive", "" }
  local arch_start = #existing + 1
  for _, l in ipairs(block) do
    existing[#existing + 1] = l
  end
  local ok_arch, aerr = write_file_lines(arch_path, existing)
  if not ok_arch then
    vim.notify("[Org] 归档写入失败，已保留原任务: " .. tostring(aerr or arch_path), vim.log.levels.ERROR)
    return nil, aerr
  end

  local undo_before, undo_after = nil, nil
  if src_bufnr and vim.api.nvim_buf_is_valid(src_bufnr) then
    pcall(function()
      undo_before = vim.api.nvim_buf_call(src_bufnr, function()
        return vim.fn.undotree().seq_cur
      end)
    end)
    vim.api.nvim_buf_set_lines(src_bufnr, s - 1, e, false, {})
    update_cookies_in_buf(src_bufnr, {
      changed_lnums = { [math.max(1, s - 1)] = true, [math.max(1, math.min(vim.api.nvim_buf_line_count(src_bufnr), s))] = true },
      renumber_lists = true,
    })
    pcall(function()
      undo_after = vim.api.nvim_buf_call(src_bufnr, function()
        return vim.fn.undotree().seq_cur
      end)
    end)
    refresh_buf_decorations(src_bufnr)
  else
    local updated_src = vim.deepcopy(lines)
    for i = e, s, -1 do
      table.remove(updated_src, i)
    end
    local arch_ch = #updated_src > 0 and {
      [math.max(1, math.min(#updated_src, s - 1))] = true,
      [math.min(#updated_src, s)] = true,
    } or nil
    updated_src = org_parser.update_cookies(updated_src, { changed_lnums = arch_ch, renumber_lists = true })
    local ok_src, serr = write_file_lines(src_path, updated_src)
    if not ok_src then
      if prev_existing then
        pcall(write_file_lines, arch_path, prev_existing)
      else
        pcall(vim.uv.fs_unlink, arch_path)
      end
      vim.notify("[Org] 源文件更新失败，已回滚归档: " .. tostring(serr or src_path), vim.log.levels.ERROR)
      return nil, serr
    end
    for i = e, s, -1 do
      table.remove(lines, i)
    end
  end

  archive_undo_stack[#archive_undo_stack + 1] = {
    src_path = src_path,
    src_lnum = s,
    arch_path = arch_path,
    arch_start = arch_start,
    arch_len = #block,
    first_line = first_line,
    orig_lines = orig_lines,
    undo_seq_before = undo_before,
    undo_seq_after = undo_after,
  }
  while #archive_undo_stack > MAX_ARCHIVE_UNDO do
    table.remove(archive_undo_stack, 1)
  end
  return arch_path, nil
end

function M.archive_subtree()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local s, e = org_parser.subtree_range(lines, row)
  if not s then
    vim.notify("No heading subtree at cursor to archive.", vim.log.levels.INFO)
    return false
  end
  local bname = vim.api.nvim_buf_get_name(bufnr)
  local arch_path = archive_block_from_file(bname, lines, s, e, bufnr)
  if not arch_path then
    return false
  end
  vim.notify("Archived subtree to " .. arch_path .. " (<leader>nU to revert both files)", vim.log.levels.INFO)
  return true
end

function M.unarchive_last()
  local rec = archive_undo_stack[#archive_undo_stack]
  if not rec then
    vim.notify("Nothing to unarchive in current session (use Agenda -> <Tab> to browse archive.md).", vim.log.levels.INFO)
    return false
  end

  -- `#10`: ONLY restore source buffer when the archived block was actually found & removed from archive.md.
  local arch_lines = read_file_lines(rec.arch_path)
  local rem_s, rem_e = nil, nil
  if arch_lines then
    if org_parser.task_line(arch_lines, rec.arch_start) == rec.first_line then
      rem_s = rec.arch_start
      rem_e = math.min(#arch_lines, rec.arch_start + rec.arch_len - 1)
    else
      for i = #arch_lines, 1, -1 do
        if org_parser.task_line(arch_lines, i) == rec.first_line then
          local hs, he = org_parser.subtree_range(arch_lines, i)
          rem_s = hs or i
          rem_e = he or i
          break
        end
      end
    end
  end
  if not (arch_lines and rem_s and rem_e) then
    table.remove(archive_undo_stack)
    vim.notify("[Org] 归档记录已不在 archive.md 中，已跳过重复回退。", vim.log.levels.WARN)
    return false
  end

  local new_arch_lines = vim.deepcopy(arch_lines)
  for i = rem_e, rem_s, -1 do
    table.remove(new_arch_lines, i)
  end

  -- Transactional restore: commit destination first, then shrink archive.md (rollback destination on failure).
  local restored_buf, restored_insert_at, prev_src_lines = nil, nil, nil
  if rec.src_path and rec.src_path ~= "" then
    local src_lines, src_buf = read_file_lines(rec.src_path)
    if not src_lines then src_lines = read_or_create(rec.src_path, {}) end
    if not src_lines then return false end
    local insert_at = math.max(1, math.min(#src_lines + 1, rec.src_lnum or (#src_lines + 1)))
    if src_buf and vim.api.nvim_buf_is_valid(src_buf) then
      restored_buf = src_buf
      restored_insert_at = insert_at
      vim.api.nvim_buf_set_lines(src_buf, insert_at - 1, insert_at - 1, false, rec.orig_lines)
      update_cookies_in_buf(src_buf, { changed_lnums = { [insert_at] = true } })
      refresh_buf_decorations(src_buf)
    else
      prev_src_lines = vim.deepcopy(src_lines)
      for i = #rec.orig_lines, 1, -1 do
        table.insert(src_lines, insert_at, rec.orig_lines[i])
      end
      src_lines = org_parser.update_cookies(src_lines, { changed_lnums = { [insert_at] = true } })
      local ok_src, serr = write_file_lines(rec.src_path, src_lines)
      if not ok_src then
        vim.notify("[Org] 回退恢复源文件失败，已保留归档记录: " .. tostring(serr or rec.src_path), vim.log.levels.ERROR)
        return false
      end
    end
  end

  local ok_arch, aerr = write_file_lines(rec.arch_path, new_arch_lines)
  if not ok_arch then
    if restored_buf and vim.api.nvim_buf_is_valid(restored_buf) then
      vim.api.nvim_buf_set_lines(restored_buf, restored_insert_at - 1, restored_insert_at - 1 + #rec.orig_lines, false, {})
      update_cookies_in_buf(restored_buf)
      refresh_buf_decorations(restored_buf)
    elseif prev_src_lines and rec.src_path and rec.src_path ~= "" then
      pcall(write_file_lines, rec.src_path, prev_src_lines)
    end
    vim.notify("[Org] 归档文件更新失败，已回滚回退操作: " .. tostring(aerr or rec.arch_path), vim.log.levels.ERROR)
    return false
  end

  table.remove(archive_undo_stack)
  vim.notify("Restored archived subtree back to " .. vim.fn.fnamemodify(rec.src_path or "source", ":t"), vim.log.levels.INFO)
  return true
end

function M.open_journal(offset_days)
  local gdir = org_dir()
  local jdir = platform.join(gdir, "journal")
  ensure_dir(jdir)
  local date_str = org_parser.today_str(offset_days or 0)
  local path = platform.join(jdir, date_str .. ".md")
  if vim.fn.filereadable(path) == 0 then
    local template = {
      "# " .. date_str .. " 工作日志",
      "",
      "## 今日计划 [0/0]",
      "",
      "## 进展与记录",
      "",
      "## 明日待办",
      "",
    }
    pcall(vim.fn.writefile, template, path)
  end
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return path
end

local function append_capture_line(target_kind, text, prio, ref, origin_bufnr)
  local clean = vim.trim(text or "")
  if clean == "" then
    return nil
  end
  local gdir = org_dir()
  local path, title
  if target_kind == "journal" then
    local jdir = platform.join(gdir, "journal")
    path = platform.join(jdir, org_parser.today_str(0) .. ".md")
    title = { "# " .. org_parser.today_str(0) .. " 工作日志", "", "## 随手捕获", "" }
  elseif target_kind == "project" then
    path = platform.join(project_root_for(origin_bufnr, { exclude_org_dir = true }) or vim.fn.getcwd(), "TODO.md")
    title = { "# Project TODO", "" }
  else
    path, title = platform.join(gdir, "inbox.md"), { "# Inbox", "" }
  end
  local ok, err = pcall(ensure_dir, vim.fs.dirname(path))
  if not ok then vim.notify(tostring(err), vim.log.levels.ERROR); return end
  local prio_str = prio and (" [#" .. prio .. "]") or ""
  local ref_str = (ref and ref ~= "") and (" (ref: " .. ref .. ")") or ""
  local line = "- [ ]" .. prio_str .. " " .. clean .. ref_str

  local lines = read_or_create(path, title)
  if not lines then return end
  lines[#lines + 1] = line
  lines = org_parser.update_cookies(lines, { changed_lnums = { [#lines] = true } })
  if not persist_lines(path, lines) then return end
  local lb = find_loaded_buf(path)
  if lb then refresh_buf_decorations(lb) end
  vim.notify("Captured to " .. vim.fn.fnamemodify(path, ":t"), vim.log.levels.INFO)
  return path, line
end

local function abbreviate_home(abs_path)
  local norm = platform.normalize(abs_path or "")
  local home = platform.normalize(vim.fn.expand("~"))
  if home ~= "" and norm:sub(1, #home + 1) == (home .. "/") then
    return "~" .. norm:sub(#home + 1)
  end
  return norm
end

local function code_ref_for_cursor(bufnr, win, opts)
  opts = opts or {}
  bufnr = resolve_bufnr(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return nil
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return nil
  end
  local target = opts.target or "inbox"
  local lnum = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_cursor(win)[1] or 1
  local norm_name = platform.normalize(name)
  local is_global_target = (target == "inbox" or target == "journal")
  if is_global_target and not is_inside_dir(norm_name, org_dir()) then
    return abbreviate_home(norm_name) .. ":" .. lnum
  end
  local proot = project_root_for(bufnr, { exclude_org_dir = true })
  local rel = proot and platform.relative_to(name, proot) or nil
  if not rel or rel == "" then
    return abbreviate_home(norm_name) .. ":" .. lnum
  end
  return rel .. ":" .. lnum
end

local function close_capture()
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui and ui.pop_modal and capture_state.modal_id then
    ui.pop_modal(capture_state.modal_id)
  end
  capture_state.modal_id = nil
  if capture_state.win and vim.api.nvim_win_is_valid(capture_state.win) then
    pcall(vim.api.nvim_win_close, capture_state.win, true)
  end
  capture_state.win = nil
  capture_state.buf = nil
  pcall(vim.cmd.stopinsert)
  if capture_state.origin_win and vim.api.nvim_win_is_valid(capture_state.origin_win) then
    pcall(vim.api.nvim_set_current_win, capture_state.origin_win)
  end
end

local function update_capture_title()
  if not capture_state.win or not vim.api.nvim_win_is_valid(capture_state.win) then
    return
  end
  local t_label = capture_state.target == "journal" and "Journal"
    or (capture_state.target == "project" and "Project TODO" or "Inbox")
  local p_label = capture_state.prio and ("[#" .. capture_state.prio .. "]") or "none"
  local title = string.format(" Capture -> %s · Prio: %s (<C-t>: target, <C-p>: prio, <CR>: save) ", t_label, p_label)
  pcall(vim.api.nvim_win_set_config, capture_state.win, { title = title, title_pos = "center" })
end

function M.capture(opts)
  opts = opts or {}
  local origin_buf = vim.api.nvim_get_current_buf()
  local origin_win = vim.api.nvim_get_current_win()
  local init_target = opts.target or "inbox"
  local ref = not opts.no_ref and code_ref_for_cursor(origin_buf, origin_win, { target = init_target }) or nil
  if opts.text and vim.trim(opts.text) ~= "" then
    return append_capture_line(init_target, opts.text, opts.prio, ref, origin_buf)
  end

  close_capture()
  capture_state.origin_buf = origin_buf
  capture_state.origin_win = origin_win
  capture_state.target = init_target
  capture_state.prio = opts.prio
  capture_state.ref = ref
  capture_state.no_ref = opts.no_ref == true

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  local width = math.min(math.max(56, vim.o.columns - 16), 92)
  local row = math.max(1, math.floor((vim.o.lines - 5) / 2))
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local layer = (ok_ui and ui.float_depth) and (ui.float_depth() + 1) or 1
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = 1,
    style = "minimal",
    border = "rounded",
    zindex = 50 + layer * 10,
    title = " Capture ",
    title_pos = "center",
    footer = ref and (" ref: " .. ref .. " ") or nil,
    footer_pos = "right",
  })
  vim.wo[win].winhighlight = (ok_ui and ui.float_winhighlight)
    and ui.float_winhighlight(layer, layer <= 1 and "InkstonePickerPrompt" or nil, { focused = true })
    or "NormalFloat:NormalFloat,FloatBorder:InkstoneFloatBorderFocus,FloatTitle:InkstonePickerPrompt"
  vim.b[buf].inkstone_status_hints = {
    label = "Capture", hints = { { "<CR>", "保存" }, { "<C-t>", "目标" }, { "<C-p>", "优先级" }, { "<Esc>", "取消" } },
  }
  capture_state.buf = buf
  capture_state.win = win
  update_capture_title()

  if ok_ui then
    if type(ui.push_modal) == "function" then
      capture_state.modal_id = ui.push_modal({ wins = { win }, primary_win = win, restore_insert = true })
    end
    if type(ui.lock_float_keys) == "function" then
      ui.lock_float_keys(buf, {
        mode = "strict",
        allow = type(ui.input_edit_allow) == "function" and ui.input_edit_allow() or nil,
      })
    end
    if type(ui.attach_readline) == "function" then
      ui.attach_readline(buf)
    end
  end

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set({ "i", "n" }, "<CR>", function()
    local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
    local t, p, r, ob = capture_state.target, capture_state.prio, capture_state.ref, capture_state.origin_buf
    if vim.trim(line) == "" or append_capture_line(t, line, p, r, ob) then
      close_capture()
    end
  end, o)
  vim.keymap.set({ "i", "n" }, "<C-t>", function()
    if capture_state.target == "inbox" then capture_state.target = "journal"
    elseif capture_state.target == "journal" then capture_state.target = "project"
    else capture_state.target = "inbox" end
    if not capture_state.no_ref then
      capture_state.ref = code_ref_for_cursor(capture_state.origin_buf, capture_state.origin_win, { target = capture_state.target })
      pcall(vim.api.nvim_win_set_config, capture_state.win, {
        footer = capture_state.ref and (" ref: " .. capture_state.ref .. " ") or nil,
        footer_pos = "right",
      })
    end
    update_capture_title()
  end, o)
  vim.keymap.set({ "i", "n" }, "<C-p>", function()
    if not capture_state.prio then capture_state.prio = "A"
    elseif capture_state.prio == "A" then capture_state.prio = "B"
    elseif capture_state.prio == "B" then capture_state.prio = "C"
    else capture_state.prio = nil end
    update_capture_title()
  end, o)
  vim.keymap.set({ "n", "i" }, "<C-c>", close_capture, o)
  vim.keymap.set({ "n", "i" }, "<Esc>", close_capture, o)
  vim.keymap.set("n", "q", close_capture, o)
  vim.cmd.startinsert({ bang = true })
end

-- ---------------------------------------------------------------------------
-- Multi-Color Agenda Dashboard
-- ---------------------------------------------------------------------------
--- Match Agenda filter tokens (`#20` #F5 — unified OR/AND for keywords and tags):
--- - Space-separated clauses are ORed (`a b`, `:work :urgent`, `:work deploy`).
--- - Comma-separated terms inside a clause (`,` / `，`, optional spaces around comma)
---   are ANDed (`a,b`, `:work,:urgent`, `:work,deploy`, `deploy,:work`).
--- - Terms starting with `:` match tags strictly (`:t1:t2` also ANDed); plain terms match full text.
local function matches_agenda_filter(filter_q, hay, tags)
  local fq = vim.trim(filter_q or ""):lower():gsub("，", ","):gsub("%s*,%s*", ",")
  if fq == "" then
    return true
  end
  local hay_l = (hay or ""):lower()
  local has_any_clause = false

  for clause_str in fq:gmatch("%S+") do
    local terms = {}
    for term in clause_str:gmatch("[^,]+") do
      if term ~= "" then
        if term:sub(1, 1) == ":" then
          local tag_wants = {}
          for w in term:gmatch("[^:]+") do
            if w ~= "" then
              tag_wants[#tag_wants + 1] = w
            end
          end
          if #tag_wants > 0 then
            terms[#terms + 1] = { kind = "tag", wants = tag_wants }
          end
        else
          terms[#terms + 1] = { kind = "kw", word = term }
        end
      end
    end
    if #terms > 0 then
      has_any_clause = true
      local clause_ok = true
      for _, tm in ipairs(terms) do
        if tm.kind == "tag" then
          for _, w in ipairs(tm.wants) do
            local found = false
            for _, tg in ipairs(tags or {}) do
              if tostring(tg):lower():find(w, 1, true) then
                found = true
                break
              end
            end
            if not found then
              clause_ok = false
              break
            end
          end
        else
          if not hay_l:find(tm.word, 1, true) then
            clause_ok = false
          end
        end
        if not clause_ok then
          break
        end
      end
      if clause_ok then
        return true
      end
    end
  end
  return not has_any_clause
end

local function collect_agenda_items(bufnr, scope, filter_q)
  local files = collect_source_files(bufnr)
  local today = org_parser.today_str(0)
  local horizon = agenda_days()
  local fq = vim.trim(filter_q or ""):lower()

  local groups = {
    overdue = {},
    today = {},
    upcoming = {},
    active = {},
    backlog = {},
  }

  for _, f in ipairs(files) do
    if scope == "all" or scope == f.scope then
      local lines = read_file_lines(f.path)
      if lines then
        local parsed = org_parser.parse_lines(lines, f.path)
        for _, t in ipairs(parsed.tasks) do
          if t.state ~= "DONE" and t.state ~= "CANCEL" then
            local hay = table.concat({
              f.rel, t.state or "", t.priority or "", t.title or "",
              table.concat(t.tags or {}, " "), t.due or "", t.sched or "",
            }, " "):lower()
            local match_ok = matches_agenda_filter(fq, hay, t.tags)
            if match_ok then
              local entry = {
                task = t,
                file = f.path,
                rel = f.rel,
                scope = f.scope,
                due_diff = t.due and org_parser.days_diff(t.due, today) or nil,
                sched_diff = t.sched and org_parser.days_diff(t.sched, today) or nil,
              }
              -- `#42`: DOING tasks past @sched (without overdue @due) belong in Active, not Overdue.
              if (entry.due_diff and entry.due_diff < 0)
                or (entry.sched_diff and entry.sched_diff < 0 and not entry.due_diff and t.state ~= "DOING") then
                groups.overdue[#groups.overdue + 1] = entry
              elseif t.state == "DOING" or t.state == "WAIT" or t.priority == "A" then
                groups.active[#groups.active + 1] = entry
              elseif entry.due_diff == 0 or entry.sched_diff == 0 then
                groups.today[#groups.today + 1] = entry
              elseif (entry.due_diff and entry.due_diff > 0 and entry.due_diff <= horizon)
                or (entry.sched_diff and entry.sched_diff > 0 and entry.sched_diff <= horizon) then
                groups.upcoming[#groups.upcoming + 1] = entry
              else
                groups.backlog[#groups.backlog + 1] = entry
              end
            end
          end
        end
      end
    end
  end

  local function prio_rank(p)
    if p == "A" then return 1 end
    if p == "B" then return 2 end
    if p == "C" then return 3 end
    return 4
  end
  local function sort_group(list)
    table.sort(list, function(a, b)
      local da = a.due_diff or a.sched_diff or 9999
      local db = b.due_diff or b.sched_diff or 9999
      if da ~= db then return da < db end
      local pa, pb = prio_rank(a.task.priority), prio_rank(b.task.priority)
      if pa ~= pb then return pa < pb end
      return a.rel < b.rel
    end)
  end
  for _, list in pairs(groups) do sort_group(list) end
  return groups, #files
end

local function collect_archived_items(bufnr, scope, filter_q)
  local gdir = org_dir()
  local arch_files = {}
  local seen = {}
  local function push_arch(path, fscope, root_base)
    local norm = platform.normalize(path)
    local key = platform.path_key(norm)
    if seen[key] or vim.fn.filereadable(norm) == 0 then return end
    seen[key] = true
    local rel = (root_base and platform.relative_to(norm, root_base)) or vim.fn.fnamemodify(norm, ":t")
    arch_files[#arch_files + 1] = { path = norm, rel = rel ~= "" and rel or "archive.md", scope = fscope }
  end

  push_arch(platform.join(gdir, "archive.md"), "global", gdir)
  if include_repo() then
    local proot = project_root_for(bufnr, { exclude_org_dir = true })
    if proot then
      push_arch(platform.join(proot, "archive.md"), "project", proot)
    end
  end

  local fq = vim.trim(filter_q or ""):lower()
  local items = {}
  for _, af in ipairs(arch_files) do
    if scope == "all" or scope == af.scope then
      local lines = read_file_lines(af.path) or {}
      local parsed = org_parser.parse_lines(lines, af.path)
      for _, h in ipairs(parsed.headings) do
        local raw = org_parser.task_line(lines, h.lnum)
        local arch_date = raw:match("@archived%((%d%d%d%d%-%d%d%-%d%d)%)")
        local src = raw:match("@src%(([^%)]+)%)")
        if arch_date or h.level >= 2 then
          local hay = table.concat({
            af.rel, h.state or "", h.title or "", table.concat(h.tags or {}, " "), src or "", arch_date or "",
          }, " "):lower()
          if matches_agenda_filter(fq, hay, h.tags) then
            local s, e = org_parser.subtree_range(lines, h.lnum)
            items[#items + 1] = {
              is_archived = true,
              task = h,
              file = af.path,
              rel = af.rel,
              scope = af.scope,
              archived_date = arch_date or "",
              src = src,
              start_lnum = s or h.lnum,
              end_lnum = e or h.lnum,
            }
          end
        end
      end
    end
  end
  table.sort(items, function(a, b)
    if a.archived_date ~= b.archived_date then
      return a.archived_date > b.archived_date
    end
    return a.start_lnum > b.start_lnum
  end)
  return items, #arch_files
end

local function agenda_title_text()
  local base = agenda_state.mode == "archived"
    and " Inkstone Org Agenda [ARCHIVED] "
    or " Inkstone Org Agenda "
  if agenda_state.filter ~= "" then
    return base .. "· Filter: " .. agenda_state.filter .. " "
  end
  return base
end

local function build_agenda_content()
  local origin_buf = (agenda_state.origin_win and vim.api.nvim_win_is_valid(agenda_state.origin_win))
    and vim.api.nvim_win_get_buf(agenda_state.origin_win) or 0
  local lines = {}
  local row_map, empty_sections = {}, {}
  local hls = {}

  local function push_hl(row0, s, e, g)
    if e == -1 or e > s then hls[#hls + 1] = { row0, s, e, g } end
  end
  local function add_line(txt)
    local r0 = #lines
    lines[#lines + 1] = txt
    return r0
  end

  local is_arch = agenda_state.mode == "archived"
  local header = is_arch
    and ("Inkstone Org Archive  ·  " .. org_parser.today_str(0))
    or ("Inkstone Org Agenda  ·  " .. org_parser.today_str(0))
  local r0 = add_line(header)
  push_hl(r0, 0, -1, is_arch and "InkstoneOrgDone" or "Title")
  r0 = add_line(string.rep("─", 80))
  push_hl(r0, 0, -1, "FloatBorder")

  local filter_display = agenda_state.filter ~= "" and agenda_state.filter or "(all)"
  local file_cnt = 0
  local groups, arch_items

  if is_arch then
    arch_items, file_cnt = collect_archived_items(origin_buf, agenda_state.scope, agenda_state.filter)
  else
    groups, file_cnt = collect_agenda_items(origin_buf, agenda_state.scope, agenda_state.filter)
  end

  local sync_st = org_sync.status()
  local meta = string.format(
    "Mode: %s  |  Scope: %s  |  Files: %d  |  Filter: %s  |  Sync: %s",
    agenda_state.mode:upper(),
    agenda_state.scope:upper(),
    file_cnt,
    filter_display,
    sync_st.state
  )
  r0 = add_line(meta)
  push_hl(r0, 0, -1, "Comment")
  if is_arch then
    local ms, me = meta:find("ARCHIVED", 1, true)
    if ms then push_hl(r0, ms - 1, me, "InkstoneOrgDone") end
  end
  if agenda_state.filter ~= "" then
    local fs, fe = meta:find("Filter: " .. agenda_state.filter, 1, true)
    if fs then push_hl(r0, fs - 1, fe, "WarningMsg") end
  end

  add_line("")

  if is_arch then
    local hrow = add_line(string.format("✓ Archived Items (%d)", #arch_items))
    push_hl(hrow, 0, -1, "InkstoneOrgDone")
    if #arch_items == 0 then
      local er = add_line("  (no archived items)")
      empty_sections[#lines] = "archive"
      push_hl(er, 0, -1, "InkstoneOrgCancel")
    else
      for _, it in ipairs(arch_items) do
        local scope_badge = it.scope == "project" and "[P]" or "[G]"
        local dstr = it.archived_date ~= "" and (" @archived(" .. it.archived_date .. ")") or ""
        local sstr = it.src and ("  <- " .. it.src) or ("  " .. it.rel .. ":" .. it.start_lnum)
        local line = string.format("  %s %s%s%s", scope_badge, it.task.title, dstr, sstr)
        local ir = add_line(line)
        row_map[#lines] = it
        push_hl(ir, 2, 2 + #scope_badge, it.scope == "project" and "InkstoneOrgDoing" or "InkstoneOrgDate")
        if dstr ~= "" then
          local ds, de = line:find(vim.trim(dstr), 1, true)
          if ds then push_hl(ir, ds - 1, de, "InkstoneOrgDone") end
        end
        local ls, le = line:find(vim.trim(sstr), #line - #sstr, true)
        if ls then push_hl(ir, ls - 1, le, "Comment") end
      end
    end
    return lines, row_map, hls, empty_sections
  end

  local function render_section(title, title_hl, list)
    local hrow = add_line(string.format("%s (%d)", title, #list))
    push_hl(hrow, 0, -1, title_hl)
    if #list == 0 then
      local er = add_line("  (none)")
      empty_sections[#lines] = title
      push_hl(er, 0, -1, "InkstoneOrgCancel")
    else
      for _, it in ipairs(list) do
        local t = it.task
        local scope_badge = it.scope == "project" and "[P]" or "[G]"
        local prio_str = t.priority and (" [#" .. t.priority .. "]") or ""
        local due_str = t.due and (" @due(" .. t.due .. ")") or ""
        local sched_str = t.sched and (" @sched(" .. t.sched .. ")") or ""
        local date_str = due_str .. sched_str
        local tag_str = (#(t.tags or {}) > 0) and (" :" .. table.concat(t.tags, ":") .. ":") or ""
        local loc_str = string.format("%s:%d", it.rel, t.lnum)
        local clocked_s = is_clocked_task(it.file, t.lnum, t.title) and "  [CLK] 计时中" or ""
        local line = string.format("  %s %-6s%s %s%s%s%s  %s",
          scope_badge, t.state, prio_str, t.title, date_str, tag_str, clocked_s, loc_str)
        local ir = add_line(line)
        row_map[#lines] = it

        local c = 2
        push_hl(ir, c, c + #scope_badge, it.scope == "project" and "InkstoneOrgDoing" or "InkstoneOrgDate")
        local ss, se = line:find(t.state, c + #scope_badge, true)
        if ss then push_hl(ir, ss - 1, se, state_hl_for(t.state)) end
        if t.priority then
          local ps, pe = line:find("[#" .. t.priority .. "]", 1, true)
          if ps then push_hl(ir, ps - 1, pe, prio_hl_for(t.priority)) end
        end
        if due_str ~= "" then
          local ds, de = line:find(vim.trim(due_str), 1, true)
          if ds then
            local dg = "InkstoneOrgDate"
            if it.due_diff and it.due_diff < 0 then dg = "InkstoneOrgOverdue"
            elseif it.due_diff == 0 then dg = "InkstoneOrgToday" end
            push_hl(ir, ds - 1, de, dg)
          end
        end
        if sched_str ~= "" then
          local scs, sce = line:find(vim.trim(sched_str), 1, true)
          if scs then
            local sg = "InkstoneOrgDate"
            if it.sched_diff and it.sched_diff < 0 then sg = "InkstoneOrgOverdue"
            elseif it.sched_diff == 0 then sg = "InkstoneOrgToday" end
            push_hl(ir, scs - 1, sce, sg)
          end
        end
        if tag_str ~= "" then
          local ts, te = line:find(vim.trim(tag_str), 1, true)
          if ts then push_hl(ir, ts - 1, te, "InkstoneOrgTag") end
        end
        if clocked_s ~= "" then
          local ks, ke = line:find("[CLK] 计时中", 1, true)
          if ks then push_hl(ir, ks - 1, ke, "InkstoneOrgClock") end
        end
        local ls, le = line:find(loc_str, #line - #loc_str, true)
        if ls then push_hl(ir, ls - 1, le, "Comment") end
      end
    end
    add_line("")
  end

  -- `#43`: Place Active directly after Overdue.
  render_section("● Overdue", "InkstoneOrgOverdue", groups.overdue)
  render_section("! Active / High Priority", "InkstoneOrgDoing", groups.active)
  render_section("▸ Today", "InkstoneOrgToday", groups.today)
  render_section(string.format("▸ Upcoming (%dd)", agenda_days()), "InkstoneOrgDate", groups.upcoming)
  render_section("- Backlog", "InkstoneOrgTodo", groups.backlog)

  return lines, row_map, hls, empty_sections
end

local function apply_agenda_hls(buf, hls)
  local ui = require("inkstone.plugins.ui")
  vim.api.nvim_buf_clear_namespace(buf, agenda_ns, 0, -1)
  for _, h in ipairs(hls or {}) do
    ui.add_hl(buf, agenda_ns, h[4], h[1], h[2], h[3])
  end
end

local function update_agenda_active_hl()
  if not agenda_state.win or not vim.api.nvim_win_is_valid(agenda_state.win)
    or not agenda_state.buf or not vim.api.nvim_buf_is_valid(agenda_state.buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(agenda_state.buf, agenda_active_ns, 0, -1)
  local row = vim.api.nvim_win_get_cursor(agenda_state.win)[1]
  local entry = agenda_state.rows[row]
  if entry == nil then
    return
  end
  local s_row, e_row = row, row
  while s_row > 1 and agenda_state.rows[s_row - 1] == entry do
    s_row = s_row - 1
  end
  local total = vim.api.nvim_buf_line_count(agenda_state.buf)
  while e_row < total and agenda_state.rows[e_row + 1] == entry do
    e_row = e_row + 1
  end
  for r = s_row, e_row do
    pcall(vim.api.nvim_buf_set_extmark, agenda_state.buf, agenda_active_ns, r - 1, 0, {
      line_hl_group = "InkstonePanelActiveItem",
      priority = 50,
    })
  end
end

local function agenda_status_hints()
  local is_arch = agenda_state.mode == "archived"
  return {
    label = is_arch and "Org Archive" or "Org Agenda",
    hints = is_arch
      and {
        { "<CR>", "跳" },
        { "u", "恢复" },
        { "D", "删除" },
        { "<Tab>", "待办" },
        { "K", "详情" },
        { "/", "过滤" },
        { "X", "清筛" },
        { "q", "关" },
      }
      or {
        { "<CR>", "跳" },
        { "t", "状态" },
        { "p", "优" },
        { "d", "截止" },
        { "s", "计划" },
        { "I/O", "计时" },
        { "u", "撤销" },
        { "a", "归档" },
        { "<Tab>", "已归档" },
        { "K", "详情" },
        { "/", "过滤" },
        { "X", "清筛" },
        { "<C-s>", "同步" },
        { "q", "关" },
      },
  }
end

local function refresh_agenda(opts)
  opts = opts or {}
  if not agenda_state.buf or not vim.api.nvim_buf_is_valid(agenda_state.buf) then
    return
  end
  local cur = (agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win))
    and vim.api.nvim_win_get_cursor(agenda_state.win)[1] or 1
  local preferred = not opts.restore_view and not opts.reset_cursor and agenda_state.nav.selected()
  local lines, row_map, hls, empty_sections = build_agenda_content()
  agenda_state.rows = row_map
  vim.bo[agenda_state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(agenda_state.buf, 0, -1, false, lines)
  vim.bo[agenda_state.buf].modifiable = false
  apply_agenda_hls(agenda_state.buf, hls)
  vim.b[agenda_state.buf].inkstone_status_hints = agenda_status_hints()
  if agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win) then
    pcall(vim.api.nvim_win_set_config, agenda_state.win, { title = agenda_title_text(), title_pos = "center" })
    if opts.restore_view then
      local saved = opts.restore_view
      local total_lines = math.max(1, #lines)
      local wh = vim.api.nvim_win_get_height(agenda_state.win)
      local lnum = math.max(1, math.min(total_lines, saved.lnum or 1))
      local max_top = math.max(1, total_lines - wh + 1)
      local topline = math.max(1, math.min(max_top, saved.topline or 1))
      local ltext = lines[lnum] or ""
      local col = math.max(0, math.min(#ltext, saved.col or 0))
      pcall(vim.api.nvim_win_call, agenda_state.win, function()
        vim.fn.winrestview({ lnum = lnum, col = col, topline = topline })
      end)
    elseif opts.reset_cursor then
      pcall(vim.api.nvim_win_set_cursor, agenda_state.win, { 1, 0 })
    else
      pcall(vim.api.nvim_win_set_cursor, agenda_state.win, { math.min(cur, #lines), 0 })
    end
    agenda_state.nav.refresh(row_map, preferred, empty_sections)
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui then ui.update_scrollbar(agenda_state.win) end
  end
  update_agenda_active_hl()
  pcall(vim.cmd, "redrawstatus")
end

local function stop_agenda_preview_timer()
  if agenda_state.preview_timer then
    pcall(function()
      agenda_state.preview_timer:stop()
      agenda_state.preview_timer:close()
    end)
    agenda_state.preview_timer = nil
  end
end

local function close_agenda_preview()
  stop_agenda_preview_timer()
  if agenda_state.preview_win and vim.api.nvim_win_is_valid(agenda_state.preview_win) then
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui and type(ui.close_scrollbar) == "function" then
      pcall(ui.close_scrollbar, agenda_state.preview_win)
    end
    pcall(vim.api.nvim_win_close, agenda_state.preview_win, true)
  end
  agenda_state.preview_win = nil
  agenda_state.preview_row = nil
  agenda_state.preview_forced = false
end

local function indent_width(line)
  local ws = (line or ""):match("^(%s*)") or ""
  return #(ws:gsub("\t", "    "))
end

--- Extract complete task body, parent heading (for checkboxes), and raw first line (`#92`).
local function extract_task_detail_body(entry, titles)
  if not entry or not entry.file then
    return {}, nil, ""
  end
  local file_lines = read_file_lines(entry.file)
  if not file_lines or #file_lines == 0 then
    return {}, nil, ""
  end
  local body = {}
  local parent_heading = nil
  local start_l = entry.is_archived and (entry.start_lnum or 1) or (entry.task and entry.task.lnum or 1)
  local raw_first, last, tail = org_parser.task_line(file_lines, start_l)
  if last > start_l then
    titles[1] = titles[1]:gsub("%s*@clock%b()", ""):gsub("%s*@src%b()", ""):gsub("%s*@src_line%b()", "")
    for i = start_l + 1, last do
      titles[#titles] = titles[#titles]:gsub("%s*\\%s*$", "")
      titles[#titles + 1] = vim.trim(i == last and tail or file_lines[i])
    end
  end

  if entry.is_archived then
    local s = entry.start_lnum or start_l
    local e = math.min(#file_lines, entry.end_lnum or s)
    for i = last + 1, e do
      body[#body + 1] = file_lines[i]
    end
  elseif entry.task and entry.task.kind == "heading" then
    local s, e = org_parser.subtree_range(file_lines, entry.task.lnum)
    local ss = s or entry.task.lnum
    local ee = e or ss
    for i = last + 1, ee do
      body[#body + 1] = file_lines[i]
    end
  else
    local lnum = entry.task and entry.task.lnum or start_l
    for i = lnum - 1, 1, -1 do
      if (file_lines[i] or ""):match("^#+%s+") then
        parent_heading = vim.trim(file_lines[i])
        break
      end
    end
    local base_ind = indent_width(file_lines[lnum] or "")
    local pending_blanks = {}
    for i = last + 1, #file_lines do
      local l = file_lines[i] or ""
      if l:match("^#+%s+") then
        break
      elseif vim.trim(l) == "" then
        pending_blanks[#pending_blanks + 1] = ""
      elseif indent_width(l) > base_ind then
        for _, bl in ipairs(pending_blanks) do
          body[#body + 1] = bl
        end
        pending_blanks = {}
        body[#body + 1] = l
      else
        break
      end
    end
  end

  while #body > 0 and vim.trim(body[1]) == "" do
    table.remove(body, 1)
  end
  while #body > 0 and vim.trim(body[#body]) == "" do
    table.remove(body)
  end
  return body, parent_heading, raw_first
end

local function show_agenda_preview(force)
  stop_agenda_preview_timer()
  if not agenda_state.win or not vim.api.nvim_win_is_valid(agenda_state.win)
    or not agenda_state.buf or not vim.api.nvim_buf_is_valid(agenda_state.buf) then
    close_agenda_preview()
    return
  end
  local row = vim.api.nvim_win_get_cursor(agenda_state.win)[1]
  local entry = agenda_state.rows[row]
  if not entry or not entry.task then
    close_agenda_preview()
    return
  end
  local line_text = vim.api.nvim_buf_get_lines(agenda_state.buf, row - 1, row, false)[1] or ""
  local win_w = vim.api.nvim_win_get_width(agenda_state.win)
  if not force and vim.fn.strdisplaywidth(line_text) <= math.max(10, win_w - 4) then
    close_agenda_preview()
    return
  end

  local t = entry.task
  local titles = { tostring(t.title or "") }
  local body, parent_heading, raw_first = extract_task_detail_body(entry, titles)
  local scope_lbl = entry.scope == "project" and "[Project]" or "[Global]"
  local clocked = (not entry.is_archived) and is_clocked_task(entry.file, t.lnum, t.title)
  local clock_tag = raw_first:match("@clock%(([^%)]+)%)")
  local done_tag = raw_first:match("@done%(([^%)]+)%)") or t.done
  local arch_tag = raw_first:match("@archived%(([^%)]+)%)") or entry.archived_date
  local src_tag = raw_first:match("@src%(([^%)]+)%)") or entry.src

  local plines = {}
  local phls = {}
  local function add_p(txt, hl, col_e)
    local r0 = #plines
    plines[#plines + 1] = txt
    if hl then
      phls[#phls + 1] = { r0, 0, col_e or -1, hl }
    end
  end

  local hdr = string.format("[%s]%s  %s  %s:%d%s",
    t.state or (entry.is_archived and "ARCHIVED" or "TODO"),
    t.priority and (" [#" .. t.priority .. "]") or "",
    scope_lbl,
    entry.rel or "",
    entry.is_archived and (entry.start_lnum or 1) or (t.lnum or 1),
    clocked and "  [CLK] 计时中" or "")
  add_p(hdr, entry.is_archived and "InkstoneOrgDone" or state_hl_for(t.state))
  for _, title in ipairs(titles) do add_p(title, "Title") end

  local meta_parts = {}
  if t.due then meta_parts[#meta_parts + 1] = "@due(" .. t.due .. ")" end
  if t.sched then meta_parts[#meta_parts + 1] = "@sched(" .. t.sched .. ")" end
  if done_tag and done_tag ~= "" then meta_parts[#meta_parts + 1] = "@done(" .. done_tag .. ")" end
  if clock_tag and clock_tag ~= "" then meta_parts[#meta_parts + 1] = "@clock(" .. clock_tag .. ")" end
  if arch_tag and arch_tag ~= "" then meta_parts[#meta_parts + 1] = "@archived(" .. arch_tag .. ")" end
  if src_tag and src_tag ~= "" then meta_parts[#meta_parts + 1] = "@src(" .. src_tag .. ")" end
  if t.tags and #t.tags > 0 then meta_parts[#meta_parts + 1] = ":" .. table.concat(t.tags, ":") .. ":" end
  if #meta_parts > 0 then
    add_p(table.concat(meta_parts, "  "), "InkstoneOrgDate")
  end
  if parent_heading and parent_heading ~= "" then
    add_p("所属: " .. parent_heading, "Comment")
  end

  if #body > 0 then
    local max_body_lines = 120
    add_p(string.rep("─", 24), "FloatBorder")
    local visible = vim.list_slice(body, 1, max_body_lines)
    local parsed = org_parser.parse_lines(visible, entry.file)
    local groups = {}
    for _, heading in ipairs(parsed.headings) do
      if not heading.state then groups[heading.lnum] = "InkstoneOrgDoing" end
    end
    for _, task in ipairs(parsed.tasks) do
      local group = state_hl_for(task.state)
      for row = task.lnum, org_parser.task_title_end(visible, task.lnum) do
        groups[row] = group
      end
    end
    for row, line in ipairs(visible) do
      add_p(line, groups[row])
    end
    if #body > max_body_lines then
      add_p(string.format("... (共 %d 行，按 <CR> 跳转全文)", #body), "Comment")
    end
  end

  local max_w = math.min(math.max(44, win_w - 4), math.max(44, vim.o.columns - 10))
  local wrapped_h = 0
  for _, l in ipairs(plines) do
    wrapped_h = wrapped_h + math.max(1, math.ceil(math.max(1, vim.fn.strdisplaywidth(l)) / math.max(10, max_w)))
  end
  local max_h = force and math.max(6, math.floor(vim.o.lines * 0.45)) or math.max(4, math.floor(vim.o.lines * 0.28))
  local ph = math.min(math.max(2, wrapped_h), max_h)
  local ppos = vim.api.nvim_win_get_position(agenda_state.win)
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local prow
  if ok_ui and type(ui.place_preview_avoiding_cursor) == "function" then
    prow, ph = ui.place_preview_avoiding_cursor(agenda_state.win, ph)
  else
    local cur_row = vim.api.nvim_win_get_cursor(agenda_state.win)[1]
    local top_row = vim.fn.line("w0", agenda_state.win)
    local cur_sr = ppos[1] + math.max(0, cur_row - top_row)
    prow = (cur_sr + 1 + ph + 1 <= vim.o.lines - 2) and (cur_sr + 1) or math.max(0, cur_sr - ph - 2)
  end
  local pcol = math.max(0, math.min(ppos[2] + 2, vim.o.columns - max_w - 2))

  if not agenda_state.preview_buf or not vim.api.nvim_buf_is_valid(agenda_state.preview_buf) then
    agenda_state.preview_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[agenda_state.preview_buf].bufhidden = "hide"
  end
  vim.bo[agenda_state.preview_buf].modifiable = true
  vim.api.nvim_buf_set_lines(agenda_state.preview_buf, 0, -1, false, plines)
  vim.bo[agenda_state.preview_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(agenda_state.preview_buf, agenda_preview_ns, 0, -1)
  if ok_ui and type(ui.add_hl) == "function" then
    for _, h in ipairs(phls) do
      ui.add_hl(agenda_state.preview_buf, agenda_preview_ns, h[4], h[1], h[2], h[3])
    end
  end

  local cfg = {
    relative = "editor",
    width = max_w,
    height = ph,
    row = prow,
    col = pcol,
    style = "minimal",
    border = "rounded",
    focusable = false,
    zindex = 120,
    title = " 任务详情 ",
    title_pos = "left",
  }
  if agenda_state.preview_win and vim.api.nvim_win_is_valid(agenda_state.preview_win) then
    pcall(vim.api.nvim_win_set_config, agenda_state.preview_win, cfg)
  else
    cfg.noautocmd = true
    agenda_state.preview_win = vim.api.nvim_open_win(agenda_state.preview_buf, false, cfg)
    vim.wo[agenda_state.preview_win].winhighlight = (ok_ui and ui.float_winhighlight)
      and ui.float_winhighlight(2)
      or "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:DiagnosticInfo"
    vim.wo[agenda_state.preview_win].wrap = true
    vim.wo[agenda_state.preview_win].linebreak = false
    vim.wo[agenda_state.preview_win].breakindent = false
  end
  vim.wo[agenda_state.preview_win].smoothscroll = true
  vim.wo[agenda_state.preview_win].scrolloff = 0
  vim.w[agenda_state.preview_win].inkstone_scroll_hint = "<M-h/j/k/l>"
  pcall(vim.api.nvim_win_set_cursor, agenda_state.preview_win, { 1, 0 })
  agenda_state.preview_row = row
  agenda_state.preview_forced = force == true
  if ok_ui and type(ui.update_scrollbar) == "function" then
    ui.update_scrollbar(agenda_state.preview_win)
  end
  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "redraw")
  end
end

local function schedule_agenda_preview()
  stop_agenda_preview_timer()
  if not agenda_state.win or not vim.api.nvim_win_is_valid(agenda_state.win) then
    close_agenda_preview()
    return
  end
  agenda_state.preview_timer = vim.uv.new_timer()
  agenda_state.preview_timer:start(120, 0, vim.schedule_wrap(function()
    stop_agenda_preview_timer()
    show_agenda_preview(false)
  end))
end

local function mutate_agenda_item(fn, record_undo)
  if not agenda_state.win or not vim.api.nvim_win_is_valid(agenda_state.win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(agenda_state.win)[1]
  local entry = agenda_state.rows[row]
  if not entry then
    return nil
  end
  local lines, loaded_b = read_file_lines(entry.file)
  if not lines or not lines[entry.task.lnum] then
    return nil
  end
  local first = entry.task.lnum
  local prev_line = lines[first]
  local current = org_parser.parse_lines({ prev_line }, entry.file).tasks[1]
  if not current or current.title ~= entry.task.title or current.state ~= entry.task.state then
    refresh_agenda()
    return nil
  end
  local orig_lines = vim.deepcopy(lines)
  local changed = fn(lines, entry.task.lnum, entry, loaded_b)
  if changed then
    local updated = org_parser.update_cookies(lines, {
      skip_lnum = entry.task.lnum,
      changed_lnums = { [entry.task.lnum] = true },
    })
    if auto_clock_out_if_done then
      local _, clocked_lines = auto_clock_out_if_done(entry.file, updated, loaded_b, { in_place_only = true })
      updated = clocked_lines
    end
    if not persist_lines(entry.file, updated) then return nil end
    if record_undo ~= false then
      local diffs = {}
      for i = 1, math.max(#orig_lines, #updated) do
        if orig_lines[i] ~= updated[i] then
          diffs[#diffs + 1] = { lnum = i, before = orig_lines[i], after = updated[i] }
        end
      end
      agenda_state.undo_stack[#agenda_state.undo_stack + 1] = {
        file = entry.file,
        diffs = diffs,
      }
      if #agenda_state.undo_stack > 30 then
        table.remove(agenda_state.undo_stack, 1)
      end
    end
    if loaded_b then refresh_buf_decorations(loaded_b) end
    refresh_agenda()
    return entry
  end
  return nil
end

local function agenda_undo_last()
  local snap = agenda_state.undo_stack[#agenda_state.undo_stack]
  if not snap then
    vim.notify("[Org] No agenda change to undo.", vim.log.levels.INFO)
    return false
  end
  local lines, loaded_b = read_file_lines(snap.file)
  if not lines or type(snap.diffs) ~= "table" then
    return false
  end
  for _, d in ipairs(snap.diffs) do
    if lines[d.lnum] ~= d.after then
      return false
    end
  end
  for _, d in ipairs(snap.diffs) do
    lines[d.lnum] = d.before
  end
  if not persist_lines(snap.file, lines) then return false end
  table.remove(agenda_state.undo_stack)
  if loaded_b then refresh_buf_decorations(loaded_b) end
  refresh_agenda()
  vim.notify("[Org] Undid last agenda edit.", vim.log.levels.INFO)
  return true
end

function M.open_agenda(opts)
  opts = opts or {}
  if agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win) then
    pcall(vim.api.nvim_win_close, agenda_state.win, true)
  end
  agenda_state.origin_win = vim.api.nvim_get_current_win()
  agenda_state.view_state = {}
  agenda_state.undo_stack = {}
  if opts.scope then agenda_state.scope = opts.scope end
  if opts.mode then agenda_state.mode = opts.mode else agenda_state.mode = "active" end
  if opts.filter ~= nil then agenda_state.filter = opts.filter end

  local lines, row_map, hls, empty_sections = build_agenda_content()
  agenda_state.rows = row_map
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if not ok_ui then return end
  local buf, win = ui.float_win(lines, {
    title = agenda_title_text(),
    filetype = "inkstone_help",
    width = math.min(math.max(82, vim.o.columns - 8), 124),
    height = math.min(math.max(16, #lines + 2), math.floor(vim.o.lines * 0.82)),
    cursorline = false,
    status_hints = agenda_status_hints(),
  })
  agenda_state.buf = buf
  agenda_state.win = win
  agenda_state.nav = ui.attach_item_navigation(buf, win, function(it) return it.file .. ":" .. (it.start_lnum or it.task.lnum) end)
  agenda_state.nav.refresh(row_map, nil, empty_sections)
  apply_agenda_hls(buf, hls)
  update_agenda_active_hl()

  local agrp = vim.api.nvim_create_augroup("InkstoneOrgAgendaPreview", { clear = true })
  vim.api.nvim_create_autocmd({ "BufWipeout", "WinClosed", "BufLeave" }, {
    group = agrp,
    buf = buf,
    callback = close_agenda_preview,
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "WinScrolled" }, {
    group = agrp,
    buf = buf,
    callback = function()
      update_agenda_active_hl()
      schedule_agenda_preview()
    end,
  })

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry then return end
    pcall(vim.api.nvim_win_close, win, true)
    agenda_state.win = nil
    vim.cmd("normal! m'")
    vim.cmd("edit " .. vim.fn.fnameescape(entry.file))
    pcall(vim.api.nvim_win_set_cursor, 0, { entry.task.lnum, 0 })
    vim.cmd("normal! zz")
  end, o)
  vim.keymap.set("n", "t", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task or agenda_state.mode == "archived" then return end
    local lines = read_file_lines(entry.file)
    if not lines or not lines[entry.task.lnum] then return end
    local nl, ch = org_parser.cycle_todo_line(lines[entry.task.lnum])
    if not ch then return end
    local parsed_next = org_parser.parse_lines({ nl }, entry.file).tasks[1]
    if enforce_dependencies() and parsed_next and parsed_next.state == "DONE" then
      local open_n = org_parser.incomplete_children_count(lines, entry.task.lnum)
      if open_n > 0 then
        vim.notify(string.format("[Org] 还有 %d 个未完成子任务，无法将父任务标记为 DONE（请先完成或取消子任务）", open_n), vim.log.levels.WARN)
        return
      end
    end
    local next_lbl = (parsed_next and parsed_next.state and parsed_next.state ~= "") and parsed_next.state or "无状态"
    require("inkstone.plugins.ui").confirm(
      string.format("将任务「%s」状态切换为 %s？", tostring(entry.task.title or ""), next_lbl),
      {
        confirm_label = "确认切换",
        cancel_label = "取消",
        cancel_msg = "[Org] 已取消切换状态",
      },
      function(confirmed)
        if not confirmed then return end
        mutate_agenda_item(function(ls, lnum)
          return org_parser.edit_task(ls, lnum, org_parser.cycle_todo_line)
        end)
      end
    )
  end, o)
  vim.keymap.set("n", "p", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task or agenda_state.mode == "archived" then return end
    local lines = read_file_lines(entry.file)
    if not lines or not lines[entry.task.lnum] then return end
    local nl, ch = org_parser.cycle_priority_line(lines[entry.task.lnum])
    if not ch then return end
    local parsed_next = org_parser.parse_lines({ nl }, entry.file).tasks[1]
    local next_lbl = (parsed_next and parsed_next.priority and parsed_next.priority ~= "") and ("#" .. parsed_next.priority) or "无优先级"
    require("inkstone.plugins.ui").confirm(
      string.format("将任务「%s」优先级切换为 %s？", tostring(entry.task.title or ""), next_lbl),
      {
        confirm_label = "确认切换",
        cancel_label = "取消",
        cancel_msg = "[Org] 已取消切换优先级",
      },
      function(confirmed)
        if not confirmed then return end
        mutate_agenda_item(function(ls, lnum)
          local nline, changed = org_parser.cycle_priority_line(ls[lnum])
          if changed then ls[lnum] = nline end
          return changed
        end)
      end
    )
  end, o)
  vim.keymap.set("n", "d", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry then return end
    local function commit_d(val)
      if val == nil then return end
      local resolved, err = org_parser.resolve_date_input(val)
      if err then vim.notify("[Org] " .. err, vim.log.levels.WARN); return end
      mutate_agenda_item(function(lines, lnum)
        if not org_parser.edit_task(lines, lnum, function(line)
          return org_parser.set_date_on_line(line, "due", resolved)
        end) then return false end
        local nl = org_parser.task_line(lines, lnum)
        local ok_order, order_msg = M._check_sched_vs_due(nl:match("@due%((%d%d%d%d%-%d%d%-%d%d)%)"), nl:match("@sched%((%d%d%d%d%-%d%d%-%d%d)%)"))
        if not ok_order then
          vim.schedule(function()
            pcall(vim.api.nvim_echo, { { "[Org] " .. order_msg, "ErrorMsg" } }, true, {})
          end)
        end
        return true
      end)
    end
    if #vim.api.nvim_list_uis() == 0 then
      vim.ui.input({ prompt = "Deadline (today/+3d/YYYY-MM-DD, empty clears): ", default = entry.task.due or org_parser.today_str(0) }, commit_d)
    else
      date_input_validated("Deadline (today/+3d/YYYY-MM-DD, empty clears): ", entry.task.due or org_parser.today_str(0), commit_d, { kind = "due", other_date = entry.task.sched })
    end
  end, o)
  vim.keymap.set("n", "s", function()
    if agenda_state.mode == "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry then return end
    local function commit_s(val)
      if val == nil then return end
      local resolved, err = org_parser.resolve_date_input(val)
      if err then vim.notify("[Org] " .. err, vim.log.levels.WARN); return end
      mutate_agenda_item(function(lines, lnum)
        if not org_parser.edit_task(lines, lnum, function(line)
          return org_parser.set_date_on_line(line, "sched", resolved)
        end) then return false end
        local nl = org_parser.task_line(lines, lnum)
        local ok_order, order_msg = M._check_sched_vs_due(nl:match("@due%((%d%d%d%d%-%d%d%-%d%d)%)"), nl:match("@sched%((%d%d%d%d%-%d%d%-%d%d)%)"))
        if not ok_order then
          vim.schedule(function()
            pcall(vim.api.nvim_echo, { { "[Org] " .. order_msg, "ErrorMsg" } }, true, {})
          end)
        end
        return true
      end)
    end
    if #vim.api.nvim_list_uis() == 0 then
      vim.ui.input({ prompt = "Schedule (today/+3d/YYYY-MM-DD, empty clears): ", default = entry.task.sched or org_parser.today_str(0) }, commit_s)
    else
      date_input_validated("Schedule (today/+3d/YYYY-MM-DD, empty clears): ", entry.task.sched or org_parser.today_str(0), commit_s, { kind = "sched", other_date = entry.task.due })
    end
  end, o)
  vim.keymap.set("n", "K", function()
    local cur_row = vim.api.nvim_win_get_cursor(win)[1]
    if agenda_state.preview_win and vim.api.nvim_win_is_valid(agenda_state.preview_win)
      and agenda_state.preview_row == cur_row and agenda_state.preview_forced then
      close_agenda_preview()
    else
      show_agenda_preview(true)
    end
  end, o)
  local ok_ui_ps, ui_ps = pcall(require, "inkstone.plugins.ui")
  if ok_ui_ps and type(ui_ps.attach_preview_scroll) == "function" then
    ui_ps.attach_preview_scroll(buf, function() return agenda_state.preview_win end, close_agenda_preview)
  end
  vim.keymap.set("n", "I", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task or agenda_state.mode == "archived" then return end
    require("inkstone.plugins.ui").confirm(
      string.format("开始为「%s」计时打卡？", tostring(entry.task.title or "")),
      {
        confirm_label = "确认开始",
        cancel_label = "取消",
        cancel_msg = "[Org] 已取消计时打卡",
      },
      function(confirmed)
        if not confirmed then return end
        M.clock_in_entry(entry)
        refresh_agenda()
      end
    )
  end, o)
  vim.keymap.set("n", "O", function()
    if not M.active_clock() then
      M.clock_out(false)
      refresh_agenda()
      return
    end
    require("inkstone.plugins.ui").confirm(
      "结束当前任务计时打卡？",
      {
        confirm_label = "确认结束",
        cancel_label = "取消",
        cancel_msg = "[Org] 继续计时",
      },
      function(confirmed)
        if not confirmed then return end
        M.clock_out(false)
        refresh_agenda()
      end
    )
  end, o)
  vim.keymap.set("n", "a", function()
    if agenda_state.mode == "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task then return end
    if entry.task.kind ~= "heading" then
      pcall(vim.api.nvim_echo, {
        { "[Org] 归档仅适用于标题子任务树（# 标题），单个列表任务不支持归档", "WarningMsg" },
      }, false, {})
      return
    end
    local lines_chk = read_file_lines(entry.file)
    local s_chk, e_chk = nil, nil
    if lines_chk and lines_chk[entry.task.lnum] then
      s_chk, e_chk = org_parser.subtree_range(lines_chk, entry.task.lnum)
    end
    local line_cnt = (s_chk and e_chk) and (e_chk - s_chk + 1) or 1
    local function do_archive()
      local lines, loaded_b = read_file_lines(entry.file)
      if not lines or not lines[entry.task.lnum] then return end
      local s, e = org_parser.subtree_range(lines, entry.task.lnum)
      if not s then return end
      local arch_path = archive_block_from_file(entry.file, lines, s, e, loaded_b)
      if not arch_path then
        return
      end
      -- `#9`: ALWAYS refresh Agenda regardless of whether source file was open in a buffer!
      refresh_agenda()
    end
    local ui = require("inkstone.plugins.ui")
    ui.confirm(string.format("归档子任务树 '%s'（共 %d 行）？", tostring(entry.task.title or ""), line_cnt), {
      confirm_label = "确认归档",
      cancel_label = "取消",
      confirm_msg = string.format("[Org] 已归档子任务树 '%s'", tostring(entry.task.title or "")),
      cancel_msg = "[Org] 已取消归档",
      danger = true,
    }, function(confirmed)
      if confirmed then
        do_archive()
      end
    end)
  end, o)
  vim.keymap.set("n", "<Tab>", function()
    close_agenda_preview()
    local cur_key = agenda_state.mode
    if win and vim.api.nvim_win_is_valid(win) then
      local saved = nil
      pcall(vim.api.nvim_win_call, win, function()
        saved = vim.fn.winsaveview()
      end)
      if saved then
        agenda_state.view_state[cur_key] = saved
      end
    end
    agenda_state.mode = agenda_state.mode == "archived" and "active" or "archived"
    local next_saved = agenda_state.view_state[agenda_state.mode]
    refresh_agenda({ restore_view = next_saved, reset_cursor = next_saved == nil })
  end, o)
  vim.keymap.set("n", "X", function()
    agenda_state.filter = ""
    refresh_agenda()
  end, o)
  vim.keymap.set("n", "u", function()
    if agenda_state.mode ~= "archived" then
      if #agenda_state.undo_stack == 0 then
        vim.notify("[Org] No agenda change to undo.", vim.log.levels.INFO)
        return
      end
      require("inkstone.plugins.ui").confirm(
        "撤销上一次 Agenda 修改？",
        {
          confirm_label = "确认撤销",
          cancel_label = "取消",
          cancel_msg = "[Org] 已取消撤销",
          danger = true,
        },
        function(confirmed)
          if confirmed then
            agenda_undo_last()
          end
        end
      )
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.is_archived then return end
    local function do_restore()
      local arch_lines = read_file_lines(entry.file)
      if not arch_lines then return end
      local s, e = entry.start_lnum, math.min(#arch_lines, entry.end_lnum)
      local raw_first = org_parser.task_line(arch_lines, s)

      -- `#36` / `#83`: Match session undo stack first for exact original position & lines.
      local matched_idx = nil
      local norm_arch = platform.path_key(entry.file)
      for idx = #archive_undo_stack, 1, -1 do
        local rec = archive_undo_stack[idx]
        if platform.path_key(rec.arch_path or "") == norm_arch and rec.first_line == raw_first then
          matched_idx = idx
          break
        end
      end
      local matched_rec = matched_idx and table.remove(archive_undo_stack, matched_idx) or nil

      local src_line = (matched_rec and matched_rec.src_lnum) or tonumber(raw_first:match("@src_line%((%d+)%)"))
      local restored
      local from_undo_rec = matched_rec and type(matched_rec.orig_lines) == "table"
      if from_undo_rec then
        -- Preserve exact verbatim orig_lines (including any original trailing blank separator, #131).
        restored = vim.deepcopy(matched_rec.orig_lines)
      else
        -- Snapshot body lines BEFORE removing [s..rem_e] from arch_lines!
        restored = vim.list_slice(arch_lines, s, e)
        local first = raw_first
          :gsub("%s*@archived%(%d%d%d%d%-%d%d%-%d%d%)", "")
          :gsub("%s*@src_line%b()", "")
          :gsub("%s*@src%b()", "")
        org_parser.edit_task(restored, 1, function() return first end)
        -- Strip at most ONE trailing blank separator line appended during archiving (#83 / #131).
        if #restored > 1 and vim.trim(restored[#restored] or "") == "" then
          table.remove(restored)
        end
      end

      -- Prepare shrunken archive contents without writing until destination restore succeeds.
      local rem_e = e
      while rem_e < #arch_lines and vim.trim(arch_lines[rem_e + 1] or "") == "" do
        rem_e = rem_e + 1
        break
      end
      for i = rem_e, s, -1 do
        table.remove(arch_lines, i)
      end

      local dst = matched_rec and matched_rec.src_path or nil
      if (not dst or dst == "") and entry.src and entry.src ~= "" then
        if entry.src:match("^/") or entry.src:match("^%a:[/\\]") then
          dst = platform.normalize(entry.src)
        else
          dst = platform.join(org_dir(), entry.src)
        end
      end
      if not dst or vim.fn.filereadable(dst) == 0 then
        ensure_dir(org_dir())
        dst = platform.join(org_dir(), "inbox.md")
      end
      local dst_lines, dst_buf = read_file_lines(dst)
      local prev_dst_lines = dst_lines and vim.deepcopy(dst_lines) or nil
      if not dst_lines then dst_lines = read_or_create(dst, { "# Inbox", "" }) end
      if not dst_lines then return end
      local insert_at
      if src_line and src_line >= 1 then
        insert_at = math.max(1, math.min(#dst_lines + 1, src_line))
      else
        insert_at = #dst_lines + 1
      end
      if insert_at > #dst_lines then
        if #dst_lines > 0 and vim.trim(dst_lines[#dst_lines] or "") ~= "" and vim.trim(restored[1] or "") ~= "" then
          table.insert(restored, 1, "")
        end
      elseif not from_undo_rec then
        if (dst_lines[insert_at] or ""):match("^#+%s+") and vim.trim(restored[#restored] or "") ~= "" then
          restored[#restored + 1] = ""
        end
      end
      if dst_buf and vim.api.nvim_buf_is_valid(dst_buf) then
        vim.api.nvim_buf_set_lines(dst_buf, insert_at - 1, insert_at - 1, false, restored)
        update_cookies_in_buf(dst_buf, { changed_lnums = { [insert_at] = true } })
        refresh_buf_decorations(dst_buf)
      else
        for i = #restored, 1, -1 do
          table.insert(dst_lines, insert_at, restored[i])
        end
        dst_lines = org_parser.update_cookies(dst_lines, { changed_lnums = { [insert_at] = true } })
        local ok_dst, derr = write_file_lines(dst, dst_lines)
        if not ok_dst then
          vim.notify("[Org] 恢复目标文件写入失败，已保留归档记录: " .. tostring(derr or dst), vim.log.levels.ERROR)
          return
        end
      end
      local ok_arch, aerr = write_file_lines(entry.file, arch_lines)
      if not ok_arch then
        if dst_buf and vim.api.nvim_buf_is_valid(dst_buf) then
          vim.api.nvim_buf_set_lines(dst_buf, insert_at - 1, insert_at - 1 + #restored, false, {})
          update_cookies_in_buf(dst_buf)
          refresh_buf_decorations(dst_buf)
        elseif prev_dst_lines then
          pcall(write_file_lines, dst, prev_dst_lines)
        end
        vim.notify("[Org] 归档文件更新失败，已回滚恢复操作: " .. tostring(aerr or entry.file), vim.log.levels.ERROR)
        return
      end
      vim.notify("Restored to " .. vim.fn.fnamemodify(dst, ":t"), vim.log.levels.INFO)
      refresh_agenda()
    end
    require("inkstone.plugins.ui").confirm(
      string.format("撤销归档并恢复「%s」？", tostring(entry.task and entry.task.title or "")),
      {
        confirm_label = "确认恢复",
        cancel_label = "取消",
        cancel_msg = "[Org] 已取消恢复",
        danger = true,
      },
      function(confirmed)
        if confirmed then
          do_restore()
        end
      end
    )
  end, o)
  vim.keymap.set("n", "D", function()
    if agenda_state.mode ~= "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.is_archived then return end
    local function do_del()
      local arch_lines = read_file_lines(entry.file)
      if not arch_lines then return end
      local s, e = entry.start_lnum, math.min(#arch_lines, entry.end_lnum)
      for i = e, s, -1 do
        table.remove(arch_lines, i)
      end
      if not persist_lines(entry.file, arch_lines) then return end
      refresh_agenda()
    end
    require("inkstone.plugins.ui").confirm("永久删除该归档记录？", {
      confirm_label = "确认删除",
      cancel_label = "取消",
      confirm_msg = "[Org] 已永久删除归档记录",
      cancel_msg = "[Org] 已取消删除归档记录",
      danger = true,
    }, function(confirmed)
      if confirmed then
        do_del()
      end
    end)
  end, o)
  vim.keymap.set("n", "f", function()
    if agenda_state.scope == "all" then agenda_state.scope = "global"
    elseif agenda_state.scope == "global" then agenda_state.scope = "project"
    else agenda_state.scope = "all" end
    refresh_agenda()
  end, o)
  vim.keymap.set("n", "/", function()
    local function complete_agenda_tags(inp_buf, inp_win, cur, is_auto)
      local col = math.min(#cur, (inp_win and vim.api.nvim_win_is_valid(inp_win)) and vim.api.nvim_win_get_cursor(inp_win)[2] or #cur)
      local left = cur:sub(1, col)
      local right = cur:sub(col + 1)
      local pref = left:match(":([%w_%-]*)$")
      local delim = ":"
      if pref == nil then return end
      local before = left:sub(1, #left - #pref - #delim)
      local used = {}
      for t in before:gmatch(":([%w_%-]+)") do
        used[t:lower()] = true
      end
      local matches = {}
      local matches_unused = {}
      local lp = pref:lower()
      for _, tg in ipairs(M.collect_all_tags(0)) do
        local tl = tg:lower()
        if lp == "" or tl:sub(1, #lp) == lp then
          matches[#matches + 1] = tg
          if not used[tl] then
            matches_unused[#matches_unused + 1] = tg
          end
        end
      end
      local cands = #matches_unused > 0 and matches_unused or matches
      if #cands == 0 then return end
      if not is_auto and #cands == 1 then
        local new_left = before .. delim .. cands[1]
        local next_line = new_left .. right
        vim.api.nvim_buf_set_lines(inp_buf, 0, -1, false, { next_line })
        pcall(vim.api.nvim_win_set_cursor, inp_win, { 1, #new_left })
        return
      end
      -- `#20` (#F4): Show selectable completion popup menu (auto on `:`/`,`, or on <Tab>).
      local pitems = {}
      for _, tg in ipairs(cands) do
        pitems[#pitems + 1] = { word = tg, abbr = delim .. tg, kind = "[Tag]" }
      end
      local start_col = #left - #pref + 1
      pcall(vim.fn.complete, start_col, pitems)
    end
    vim.ui.input({
      prompt = "Agenda filter (空格=OR · 逗号=AND · :标签自动补全): ",
      default = agenda_state.filter,
      on_tab = function(inp_buf, inp_win, cur)
        complete_agenda_tags(inp_buf, inp_win, cur, false)
      end,
      on_change = function(inp_buf, inp_win, cur)
        complete_agenda_tags(inp_buf, inp_win, cur, true)
      end,
    }, function(val)
      if val ~= nil then
        agenda_state.filter = vim.trim(val)
      end
      if agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win) then
        vim.api.nvim_set_current_win(agenda_state.win)
        refresh_agenda()
      end
    end)
  end, o)
  vim.keymap.set("n", "c", function()
    pcall(vim.api.nvim_win_close, win, true)
    agenda_state.win = nil
    M.capture()
  end, o)
  vim.keymap.set("n", "<C-s>", function()
    org_sync.confirm_sync(org_dir(), function()
      refresh_agenda()
    end)
  end, o)
  vim.keymap.set("n", "R", refresh_agenda, o)
end

-- ---------------------------------------------------------------------------
-- Wiki-Links, Backlinks & Note Finder
-- ---------------------------------------------------------------------------
local function find_wiki_target(target, cur_buf_dir)
  local norm_target = target:gsub("%.md$", "")
  local slug = norm_target:lower()
  local files = collect_source_files(0, { include_archive = true })
  for _, f in ipairs(files) do
    local stem = vim.fn.fnamemodify(f.path, ":t:r"):lower()
    local rel_no_ext = f.rel:gsub("%.md$", ""):lower()
    if stem == slug or rel_no_ext == slug then
      return f.path
    end
  end
  if cur_buf_dir and cur_buf_dir ~= "" then
    local cand = platform.join(cur_buf_dir, norm_target .. ".md")
    if vim.fn.filereadable(cand) == 1 then
      return cand
    end
  end
  return nil
end

local function resolve_path_ref(target, bufnr)
  local expanded = target
  if expanded:match("^~[/\\]") or expanded == "~" then
    expanded = vim.fn.expand(expanded)
  end
  if expanded:match("^/") or expanded:match("^%a:[/\\]") then
    return platform.normalize(expanded)
  end
  local candidates = {}
  local seen = {}
  local function add_root(r)
    if r and r ~= "" then
      local norm = platform.normalize(r)
      if not seen[norm] then
        seen[norm] = true
        candidates[#candidates + 1] = norm
      end
    end
  end
  add_root(project_root_for(bufnr, { exclude_org_dir = true }))
  local bname = vim.api.nvim_buf_get_name(bufnr)
  if bname ~= "" then
    add_root(vim.fn.fnamemodify(bname, ":p:h"))
  end
  add_root(vim.fn.getcwd())
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" and vim.bo[b].filetype ~= "markdown" then
      add_root(project_root_for(b, { exclude_org_dir = true }))
    end
  end
  add_root(org_dir())
  for _, r in ipairs(candidates) do
    local p = platform.join(r, expanded)
    if vim.fn.filereadable(p) == 1 then
      return p
    end
  end
  return platform.join(candidates[1] or vim.fn.getcwd(), expanded)
end

function M.follow_link()
  local bufnr = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  local line = vim.api.nvim_buf_get_lines(bufnr, pos[1] - 1, pos[1], false)[1] or ""
  local lk = org_parser.link_at_cursor(line, pos[2])
  if not lk then
    local ref_tok = line:match("%(ref:%s*([^%s%)]+)%)")
    if ref_tok then
      local ref_col = line:find(ref_tok, 1, true)
      if ref_col then
        lk = org_parser.link_at_cursor(line, ref_col - 1)
      end
    end
  end
  if not lk then
    return false
  end

  if lk.kind == "path" then
    local target = resolve_path_ref(lk.target, bufnr)
    if vim.fn.filereadable(target) == 0 then
      vim.notify("File not found: " .. target, vim.log.levels.WARN)
      return true
    end
    vim.cmd("normal! m'")
    vim.cmd("edit " .. vim.fn.fnameescape(target))
    pcall(vim.api.nvim_win_set_cursor, 0, { lk.line, 0 })
    vim.cmd("normal! zz")
    return true
  end

  local cur_dir = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":p:h")
  local found = find_wiki_target(lk.target, cur_dir)
  if not found then
    local gdir = org_dir()
    ensure_dir(gdir)
    found = platform.join(gdir, lk.target:gsub("%.md$", "") .. ".md")
    ensure_dir(vim.fn.fnamemodify(found, ":h"))
    pcall(vim.fn.writefile, { "# " .. lk.target, "" }, found)
    vim.notify("Created note: " .. found, vim.log.levels.INFO)
  end
  vim.cmd("normal! m'")
  vim.cmd("edit " .. vim.fn.fnameescape(found))
  if lk.heading then
    local target_l = lk.heading:lower()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    for i, l in ipairs(lines) do
      local txt = l:match("^#+%s+(.*)$")
      if txt and txt:lower():find(target_l, 1, true) then
        pcall(vim.api.nvim_win_set_cursor, 0, { i, 0 })
        vim.cmd("normal! zz")
        break
      end
    end
  end
  return true
end

function M.show_backlinks()
  local cur_name = vim.api.nvim_buf_get_name(0)
  if cur_name == "" then
    vim.notify("Current buffer has no file name.", vim.log.levels.INFO)
    return
  end
  local stem = vim.fn.fnamemodify(cur_name, ":t:r"):lower()
  local files = collect_source_files(0, { include_archive = true })
  local items = {}
  for _, f in ipairs(files) do
    local lines = read_file_lines(f.path)
    if lines then
      local parsed = org_parser.parse_lines(lines, f.path)
      for _, lk in ipairs(parsed.links) do
        local tstem = vim.fn.fnamemodify(lk.target:gsub("%.md$", ""), ":t"):lower()
        if tstem == stem then
          items[#items + 1] = {
            path = f.path,
            lnum = lk.lnum,
            col = lk.col_s + 1,
            display = string.format("%s:%d  %s", f.rel, lk.lnum, vim.trim(lines[lk.lnum] or "")),
          }
        end
      end
    end
  end
  if #items == 0 then
    vim.notify("No backlinks found for [[" .. vim.fn.fnamemodify(cur_name, ":t:r") .. "]].", vim.log.levels.INFO)
    return
  end
  require("inkstone.plugins.picker").open({
    title = "Backlinks: " .. vim.fn.fnamemodify(cur_name, ":t:r"),
    items = items,
  })
end

--- Collect deduplicated tag database across org_dir and current project notes (`#29`).
---@param bufnr integer|nil
---@return string[]
function M.collect_all_tags(bufnr)
  local files = collect_source_files(bufnr or 0, { include_archive = true })
  local seen = {}
  local tags = {}
  for _, f in ipairs(files) do
    local lines = read_file_lines(f.path)
    if lines then
      local parsed = org_parser.parse_lines(lines, f.path)
      for _, t in ipairs(parsed.tasks or {}) do
        for _, tg in ipairs(t.tags or {}) do
          if tg ~= "" and not seen[tg] then
            seen[tg] = true
            tags[#tags + 1] = tg
          end
        end
      end
      for _, h in ipairs(parsed.headings or {}) do
        for _, tg in ipairs(h.tags or {}) do
          if tg ~= "" and not seen[tg] then
            seen[tg] = true
            tags[#tags + 1] = tg
          end
        end
      end
    end
  end
  table.sort(tags)
  return tags
end

local function mutable_note(path)
  local root = vim.uv.fs_realpath(org_dir())
  local real = vim.uv.fs_realpath(path)
  local b = find_loaded_buf(path)
  if not root or not real or not platform.relative_to(real, root)
    or (vim.uv.fs_lstat(path) or {}).type ~= "file" or (b and vim.bo[b].modified)
    or platform.path_key(real) == platform.path_key(platform.join(root, "archive.md")) then
    vim.notify("[Org] 仅允许操作已保存的普通全局笔记", vim.log.levels.WARN)
    return false
  end
  return true, b
end

local function archive_note_file(path)
  if not path or vim.fn.filereadable(path) == 0 then return false end
  local arch_dir = platform.join(org_dir(), "archive")
  ensure_dir(arch_dir)
  local base = vim.fn.fnamemodify(path, ":t")
  local dst = platform.join(arch_dir, base)
  local allowed, b = mutable_note(path)
  if not allowed then return false end
  if not platform.relative_to(vim.uv.fs_realpath(arch_dir), vim.uv.fs_realpath(org_dir()))
    or vim.uv.fs_lstat(dst) or find_loaded_buf(dst) then
    vim.notify("[Org] 归档目标冲突: " .. dst, vim.log.levels.WARN)
    return false
  end
  local ok = vim.uv.fs_copyfile(path, dst, { excl = true })
  if ok and not vim.uv.fs_unlink(path) then vim.uv.fs_unlink(dst); ok = false end
  if ok then
    if b then vim.api.nvim_buf_set_name(b, dst) end
    vim.notify("[Org] Archived note to " .. dst, vim.log.levels.INFO)
    return true
  end
  vim.notify("[Org] Failed to archive note: " .. path, vim.log.levels.ERROR)
  return false
end

local function delete_note_file(path)
  if not path or vim.fn.filereadable(path) == 0 then return false end
  local allowed, b = mutable_note(path)
  if not allowed then return false end
  local ok = vim.fn.delete(path) == 0
  if ok and b then pcall(vim.api.nvim_buf_delete, b, {}) end
  if ok then
    vim.notify("[Org] Deleted note: " .. vim.fn.fnamemodify(path, ":t"), vim.log.levels.INFO)
    return true
  end
  return false
end

function M.find_notes()
  local files = collect_source_files(0, { include_archive = true })
  local items = {}
  local tag_items = {}
  local seen_tags = {}
  for _, f in ipairs(files) do
    local tag = f.scope == "project" and "[P]" or "[G]"
    items[#items + 1] = {
      path = f.path,
      lnum = 1,
      tags = {},
      display = string.format("%s %s", tag, f.rel),
    }
    local lines = read_file_lines(f.path)
    if lines then
      local parsed = org_parser.parse_lines(lines, f.path)
      for _, h in ipairs(parsed.headings) do
        local tstr = (h.tags and #h.tags > 0) and ("  :" .. table.concat(h.tags, ":") .. ":") or ""
        items[#items + 1] = {
          path = f.path,
          lnum = h.lnum,
          tags = h.tags or {},
          display = string.format("%s %s:%d  %s %s%s", tag, f.rel, h.lnum, string.rep("#", h.level), h.title, tstr),
        }
        for _, tg in ipairs(h.tags or {}) do
          if tg ~= "" and not seen_tags[tg] then
            seen_tags[tg] = true
            tag_items[#tag_items + 1] = tg
          end
        end
      end
    end
  end
  if #items == 0 then
    vim.notify("No notes found in " .. org_dir(), vim.log.levels.INFO)
    return
  end
  local picker = require("inkstone.plugins.picker")
  local function filter_and_render_notes(ps, query)
    local q = vim.trim(tostring(query or "")):lower()
    local filtered = {}
    if q:sub(1, 1) == ":" then
      local want = q:sub(2):gsub(":$", "")
      for _, it in ipairs(items) do
        for _, tg in ipairs(it.tags or {}) do
          if want == "" or tg:lower():find(want, 1, true) then
            filtered[#filtered + 1] = it
            break
          end
        end
      end
    elseif q == "" then
      filtered = items
    else
      for _, it in ipairs(items) do
        if it.display:lower():find(q, 1, true) then
          filtered[#filtered + 1] = it
        end
      end
    end
    ps.filtered = filtered
    ps.cursor = 1
    if ps.results_buf and vim.api.nvim_buf_is_valid(ps.results_buf) then
      local rlines = {}
      for i = 1, math.min(#filtered, 200) do
        rlines[i] = filtered[i].display
      end
      if #rlines == 0 then rlines = { "  (no matches)" } end
      vim.bo[ps.results_buf].modifiable = true
      vim.api.nvim_buf_set_lines(ps.results_buf, 0, -1, false, rlines)
      vim.bo[ps.results_buf].modifiable = false
    end
  end
  local st = picker.open({
    title = "Org Notes & Headings (:tag 按标签 · <C-a> 归档 · <C-d> 删除)",
    items = items,
    dynamic_query = filter_and_render_notes,
  })
  if st and st.prompt_buf and vim.api.nvim_buf_is_valid(st.prompt_buf) then
    local po = { buf = st.prompt_buf, silent = true, nowait = true }
    vim.keymap.set({ "i", "n" }, "<C-a>", function()
      local choice = st.filtered[st.cursor]
      if choice and choice.path then
        local target_path = choice.path
        local fname = vim.fn.fnamemodify(target_path, ":t")
        require("inkstone.plugins.ui").confirm("归档笔记 " .. fname .. " 至 archive/？", {
          confirm_label = "确认归档",
          cancel_label = "取消",
          cancel_msg = "[Org] 已取消归档笔记",
        }, function(confirmed)
          if confirmed then
            picker.close()
            archive_note_file(target_path)
            vim.schedule(M.find_notes)
          end
        end)
      end
    end, po)
    vim.keymap.set({ "i", "n" }, "<C-d>", function()
      local choice = st.filtered[st.cursor]
      if choice and choice.path then
        local target_path = choice.path
        local fname = vim.fn.fnamemodify(target_path, ":t")
        require("inkstone.plugins.ui").confirm("永久删除笔记 " .. fname .. "？", {
          confirm_label = "确认删除",
          cancel_label = "取消",
          cancel_msg = "[Org] 已取消删除笔记",
        }, function(confirmed)
          if confirmed then
            picker.close()
            delete_note_file(target_path)
            vim.schedule(M.find_notes)
          end
        end)
      end
    end, po)
  end
end

-- ---------------------------------------------------------------------------
-- Time Clocking (P2)
-- ---------------------------------------------------------------------------
local function clock_store_dir()
  return platform.join(vim.fn.stdpath("state"), "inkstone_org")
end

local function clock_store_path()
  return platform.join(clock_store_dir(), "clock.json")
end

local function load_clock(force)
  if clock_state.dirty or (clock_state.loaded and not force) then return end
  local dec, writer, check = require("inkstone.core.file").snapshot(clock_store_path())
  if dec and (dec.version ~= CLOCK_VERSION or not vim.islist(dec.entries)
      or (dec.active ~= nil and type(dec.active) ~= "table")) then
    dec = nil
    check = function() return false, "Invalid clock snapshot: " .. clock_store_path() end
  end
  clock_state.loaded = true
  clock_state.writer, clock_state.check = writer, check
  clock_state.active = dec and type(dec.active) == "table" and dec.active or nil
  clock_state.entries = dec and type(dec.entries) == "table" and dec.entries or {}
end

local function clock_payload()
  return { version = CLOCK_VERSION, active = clock_state.active, entries = clock_state.entries }
end

local function save_clock()
  if not clock_state.dirty then return true end
  local called, ok, err = pcall(function()
    ensure_dir(clock_store_dir())
    while #clock_state.entries > MAX_CLOCK_ENTRIES do table.remove(clock_state.entries, 1) end
    return clock_state.writer(clock_payload())
  end)
  if not called or not ok then
    _G._inkstone_pending_clock = clock_state
    local why = tostring(called and (err or "clock write failed") or ok)
    if clock_state.error ~= why then
      clock_state.error = why
      pcall(vim.notify, "[Org] 计时未保存，已保留待重试: " .. why, vim.log.levels.ERROR)
    end
    refresh_statusline()
    return false, why
  end
  clock_state.dirty, clock_state.error = false, nil
  _G._inkstone_pending_clock = nil
  return true
end

local function can_change_clock()
  if not save_clock() then return false end
  local ok, why = clock_state.check()
  if not ok then
    vim.notify("[Org] " .. why .. "，请检查文件后执行 :InkstoneReload", vim.log.levels.ERROR)
  end
  return ok
end

local function start_clock_timer()
  clock_timer = stop_timer(clock_timer)
  if not clock_state.active then return end
  clock_timer = vim.uv.new_timer()
  clock_timer:start(60000, 60000, vim.schedule_wrap(function()
    if not clock_state.active then
      clock_timer = stop_timer(clock_timer)
      return
    end
    local lb = clock_state.active.file and find_loaded_buf(clock_state.active.file) or nil
    if lb then refresh_buf_decorations(lb) end
    refresh_statusline()
  end))
end

local function format_duration(sec)
  sec = math.max(0, math.floor(tonumber(sec) or 0))
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  if h > 0 then
    return string.format("%dh%02dm", h, m)
  end
  if m > 0 then
    return string.format("%dm", m)
  end
  return string.format("%ds", sec)
end

local function update_task_line_in_file(file, lnum, transform)
  if not file or file == "" or not lnum then return false end
  local lines, loaded_b = read_file_lines(file)
  if not lines or not lines[lnum] then return nil end
  if org_parser.edit_task(lines, lnum, transform) then
    local updated = org_parser.update_cookies(lines, { skip_lnum = lnum, changed_lnums = { [lnum] = true } })
    if not persist_lines(file, updated) then return nil end
    if loaded_b then refresh_buf_decorations(loaded_b) end
    return true
  end
  return false
end

local function clock_task_snapshot(lines, row)
  if not lines or not lines[row] then return end
  local last = org_parser.task_title_end(lines, row)
  return table.concat(lines, "\n", row, last)
end

auto_clock_out_if_done = function(file, lines, loaded_buf, opts)
  opts = opts or {}
  load_clock()
  if not clock_state.active or not file or file == "" then
    return false, lines
  end
  local act = clock_state.active
  if platform.path_key(act.file or "") ~= platform.path_key(file) then
    return false, lines
  end
  local parsed = org_parser.parse_lines(lines, file)
  local target_lnum = nil
  for _, t in ipairs(parsed.tasks) do
    if t.lnum == act.lnum and t.state == "DONE" and (not act.title or act.title == "" or t.title == act.title) then
      target_lnum = t.lnum
      break
    end
  end
  if not target_lnum and act.title and act.title ~= "" then
    local matches = {}
    for _, t in ipairs(parsed.tasks) do
      if t.state == "DONE" and t.title == act.title then
        matches[#matches + 1] = t.lnum
      end
    end
    if #matches == 1 then
      target_lnum = matches[1]
    end
  end
  if not target_lnum then
    return false, lines
  end
  if not can_change_clock() then
    return false, lines
  end
  local now = os.time()
  local dur = math.max(1, now - (tonumber(act.started_at) or now))
  local out_lines = opts.in_place_only and lines or vim.deepcopy(lines)
  org_parser.edit_task(out_lines, target_lnum, function(l)
    local nl = org_parser.add_clock_on_line(l, dur)
    return nl, nl ~= l
  end)
  if not opts.in_place_only then
    if loaded_buf and vim.api.nvim_buf_is_valid(loaded_buf) and vim.bo[loaded_buf].modifiable then
      local win = vim.api.nvim_get_current_win()
      local is_cur = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == loaded_buf
      local pos = is_cur and vim.api.nvim_win_get_cursor(win) or nil
      local in_insert = vim.fn.mode(1):sub(1, 1) == "i"
      pcall(vim.api.nvim_buf_call, loaded_buf, function()
        pcall(vim.cmd, "undojoin")
        for i = 1, #lines do
          if lines[i] ~= out_lines[i] then
            vim.api.nvim_buf_set_lines(loaded_buf, i - 1, i, false, { out_lines[i] })
            if pos and pos[1] == i then
              local next_col = adjust_cursor_col(lines[i], out_lines[i], pos[2], in_insert)
              pcall(vim.api.nvim_win_set_cursor, win, { pos[1], next_col })
              pos[2] = next_col
            end
          end
        end
      end)
      last_undo_seq[loaded_buf] = get_buf_undo_seq(loaded_buf)
      refresh_buf_decorations(loaded_buf)
    else
      persist_lines(file, out_lines)
    end
  end
  local entry = {
    file = act.file,
    lnum = target_lnum,
    title = act.title,
    started_at = act.started_at,
    ended_at = now,
    duration_sec = dur,
  }
  clock_state.entries[#clock_state.entries + 1] = entry
  clock_state.active = nil
  clock_timer = stop_timer(clock_timer)
  clock_state.dirty = true
  save_clock()
  refresh_statusline()
  vim.notify(string.format("Clocked out: %s (%s) · 任务已完成自动结束计时", entry.title, format_duration(dur)), vim.log.levels.INFO)
  return true, out_lines
end

function M.clock_out(silent)
  load_clock()
  if not clock_state.active then
    if clock_state.dirty then
      if not save_clock() then return nil end
      refresh_statusline()
      return clock_state.entries[#clock_state.entries]
    end
    if not silent then
      vim.notify("No active Org clock.", vim.log.levels.INFO)
    end
    return nil
  end
  local act = clock_state.active
  local now = os.time()
  local dur = math.max(1, now - (tonumber(act.started_at) or now))

  local function finalize(mark_done)
    local entry = {
      file = act.file,
      lnum = act.lnum,
      title = act.title,
      started_at = act.started_at,
      ended_at = now,
      duration_sec = dur,
    }
    if clock_state.active ~= act or not can_change_clock() then return end
    local reverted = false
    if act.file and act.lnum then
      local lines = read_file_lines(act.file)
      if not lines or not act.expected or clock_task_snapshot(lines, act.lnum) ~= act.expected then
        mark_done = false
        vim.notify("[Org] 任务已变更或不可读，仅记录计时，跳过任务回写", vim.log.levels.WARN)
      elseif mark_done and enforce_dependencies() then
        local open_n = org_parser.incomplete_children_count(lines, act.lnum)
        if open_n > 0 then
          mark_done = false
          vim.notify(string.format("[Org] 还有 %d 个未完成子任务，已记录计时但未标记 DONE", open_n), vim.log.levels.WARN)
        end
      end
      if lines and act.expected and clock_task_snapshot(lines, act.lnum) == act.expected then
        if dur < 60 and act.prev_state and act.prev_state ~= "DOING" and not mark_done then
          reverted = update_task_line_in_file(act.file, act.lnum, function(line)
            return org_parser.set_state_on_line(line, act.prev_state)
          end)
        else
          local ok = update_task_line_in_file(act.file, act.lnum, function(line)
            local nl = org_parser.add_clock_on_line(line, dur)
            if mark_done then
              nl = org_parser.set_state_on_line(nl, "DONE")
            end
            return nl, nl ~= line
          end)
          if ok == nil then return end
        end
      end
      if reverted == nil then return end
      local loaded_b = find_loaded_buf(act.file)
      if loaded_b then refresh_buf_decorations(loaded_b) end
    end
    clock_state.entries[#clock_state.entries + 1] = entry
    clock_state.active = nil
    clock_timer = stop_timer(clock_timer)
    clock_state.dirty = true
    if not save_clock() then return nil end
    refresh_statusline()

    if not silent then
      local suffix = reverted and (" · 已回退状态为 " .. tostring(act.prev_state))
        or (mark_done and " · 已标为 DONE" or "")
      vim.notify(string.format("Clocked out: %s (%s)%s", entry.title, format_duration(dur), suffix), vim.log.levels.INFO)
    end
    refresh_agenda()
    return entry
  end

  -- `#21` / `#74` / `#38`: Default to Cancel (index 1) and ask BEFORE stopping clock!
  if not silent and act.file and act.lnum and #vim.api.nvim_list_uis() > 0 then
    local opts = dur >= 60
      and { "取消（继续计时，不修改状态）", "结束计时（保持当前状态）", "结束计时并标记 DONE" }
      or { "取消（继续计时，不修改状态）", "结束计时并回退原状态", "结束计时并标记 DONE" }
    vim.ui.select(opts, {
      prompt = string.format("停止计时 '%s' (%s)？", tostring(act.title or "task"), format_duration(dur)),
    }, function(choice)
      if not choice or choice:sub(1, #"取消") == "取消" then
        vim.notify("[Org] 已取消退出计时，继续计时中。", vim.log.levels.INFO)
        return
      end
      finalize(choice == "结束计时并标记 DONE")
    end)
    return nil
  end
  return finalize(false)
end

--- Start clocking a specific task entry (used by Agenda `I` and `M.clock_in()`, `#50`).
---@param entry table  { file, task = { lnum, title, state } }
---@return table|nil
function M.clock_in_entry(entry)
  load_clock()
  if not entry or not entry.file or not entry.task then
    return nil
  end
  local pending = clock_state.dirty and clock_state.active
  if not can_change_clock() then return nil end
  if pending and pending.file == entry.file and pending.lnum == entry.task.lnum and pending.title == entry.task.title then
    start_clock_timer()
    refresh_statusline()
    return pending
  end
  if clock_state.active then
    if not M.clock_out(true) then return end
  end
  local line = (read_file_lines(entry.file) or {})[entry.task.lnum]
  local current = line and org_parser.parse_lines({ line }, entry.file).tasks[1]
  if not current or current.title ~= entry.task.title or current.state ~= entry.task.state then return nil end
  local prev_state = entry.task.state or "TODO"
  if prev_state ~= "DOING" then
    local ok = update_task_line_in_file(entry.file, entry.task.lnum, function(line)
      return org_parser.set_state_on_line(line, "DOING")
    end)
    if ok == nil then return end
  end
  clock_state.active = {
    expected = clock_task_snapshot(read_file_lines(entry.file), entry.task.lnum),
    file = entry.file,
    lnum = entry.task.lnum,
    title = entry.task.title or "task",
    prev_state = prev_state,
    started_at = os.time(),
  }
  clock_state.dirty = true
  if not save_clock() then return nil end
  start_clock_timer()
  local lb = find_loaded_buf(entry.file)
  if lb then refresh_buf_decorations(lb) end
  refresh_statusline()
  vim.notify("Clocked in: " .. clock_state.active.title .. " (DOING)", vim.log.levels.INFO)
  return clock_state.active
end

function M.clock_in()
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  local parsed = org_parser.parse_lines({ line }, vim.api.nvim_buf_get_name(bufnr))
  local task = parsed.tasks[1]
  -- `#33`: Restrict <leader>ni to actual TODO/checkbox task lines.
  if not task then
    vim.notify("[Org] 当前行不是待办任务，请将光标移到 TODO/复选框行后再开始计时", vim.log.levels.WARN)
    return nil
  end
  task.lnum = row
  return M.clock_in_entry({
    file = vim.api.nvim_buf_get_name(bufnr),
    task = task,
  })
end

function M.clock_report()
  load_clock()
  local now = os.time()
  local today_start = org_parser.parse_date(org_parser.today_str(0)) - 12 * 3600
  local week_start = now - 7 * 86400

  local today_sum, week_sum = 0, 0
  local by_title = {}
  local function add_entry(title, start_ts, dur)
    if start_ts >= today_start then today_sum = today_sum + dur end
    if start_ts >= week_start then
      week_sum = week_sum + dur
      by_title[title] = (by_title[title] or 0) + dur
    end
  end

  for _, e in ipairs(clock_state.entries) do
    add_entry(e.title or "task", tonumber(e.started_at) or 0, tonumber(e.duration_sec) or 0)
  end
  if clock_state.active then
    add_entry(clock_state.active.title or "task", tonumber(clock_state.active.started_at) or now, math.max(0, now - (tonumber(clock_state.active.started_at) or now)))
  end

  local lines = {
    "Inkstone Org Clock Report",
    string.rep("─", 56),
    string.format("Active:       %s", clock_state.active and (clock_state.active.title .. " (" .. format_duration(now - clock_state.active.started_at) .. ")") or "(none)"),
    string.format("Today total:  %s", format_duration(today_sum)),
    string.format("Last 7 days:  %s", format_duration(week_sum)),
    "",
    "Breakdown (Last 7 days):",
  }
  local sorted = {}
  for k, v in pairs(by_title) do sorted[#sorted + 1] = { title = k, sec = v } end
  table.sort(sorted, function(a, b) return a.sec > b.sec end)
  if #sorted == 0 then
    lines[#lines + 1] = "  (no clock entries yet)"
  else
    for _, it in ipairs(sorted) do
      lines[#lines + 1] = string.format("  %-10s  %s", format_duration(it.sec), it.title)
    end
  end
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui then
    local buf = ui.float_win(lines, { title = "Org Clock Report", filetype = "inkstone_help" })
    ui.style_kv_buf(buf)
  end
end

-- ---------------------------------------------------------------------------
-- AI Report & Task Breakdown (P2)
-- ---------------------------------------------------------------------------
local org_ai_in_flight = 0

local function notify_org_ai_status()
  local stl = package.loaded["inkstone.plugins.statusline"]
  if type(stl) == "table" and type(stl.notify_activity_change) == "function" then
    pcall(stl.notify_activity_change)
  end
end

local function run_org_ai(prompt, cwd, cb)
  local ok_acp, acp = pcall(require, "inkstone.plugins.acp")
  if not ok_acp or not acp.is_available() then
    cb({ message = "ACP agent CLI not found in PATH." }, nil)
    return
  end
  org_ai_in_flight = org_ai_in_flight + 1
  notify_org_ai_status()
  local done = false
  local function finish(perr, text)
    if done then
      return
    end
    done = true
    local ai = package.loaded["inkstone.plugins.ai"]
    if perr and ai then ai.report_service_error(perr) end
    org_ai_in_flight = math.max(0, org_ai_in_flight - 1)
    notify_org_ai_status()
    vim.schedule(function()
      cb(perr, text)
    end)
  end
  local function send(sid)
    acp.set_session_policy(sid, { allow_read_tools = true })
    acp.prompt(sid, prompt, {
      label = "Org AI",
      on_done = function(perr, text)
        finish(perr, text)
      end,
    })
  end
  local status = acp.status()
  if org_ai_session.sid and org_ai_session.cwd == cwd and status.state == "ready" and org_ai_session.job == status.job_id then
    send(org_ai_session.sid)
    return
  end
  acp.new_session(cwd, function(err, sid)
    if err then
      finish(err, nil)
      return
    end
    org_ai_session = { cwd = cwd, sid = sid, job = acp.status().job_id }
    send(sid)
  end)
end

function M.is_ai_busy()
  return org_ai_in_flight > 0
end

function M.active_clock()
  load_clock()
  return clock_state.active and vim.deepcopy(clock_state.active) or nil
end

function M.org_dir()
  return org_dir()
end

function M.ai_report(period, opts)
  opts = opts or {}
  period = (period == "daily" or period == "weekly") and period or "weekly"
  local days = period == "daily" and 1 or 7
  local cutoff_date = org_parser.today_str(-(days - 1))
  local cutoff_ts = os.time() - days * 86400

  local done_tasks, doing_tasks = {}, {}
  for _, f in ipairs(collect_source_files(0, { include_archive = true })) do
    local lines = read_file_lines(f.path)
    if lines then
      local parsed = org_parser.parse_lines(lines, f.path)
      for _, t in ipairs(parsed.tasks) do
        local finished = t.done or org_parser.task_line(lines, t.lnum):match("@archived%((%d%d%d%d%-%d%d%-%d%d)%)")
        if t.state == "DONE" and finished and finished >= cutoff_date and finished <= org_parser.today_str(0) then
          done_tasks[#done_tasks + 1] = string.format("- %s (%s)", t.title, f.rel)
        elseif t.state == "DOING" or t.state == "WAIT" then
          doing_tasks[#doing_tasks + 1] = string.format("- [%s] %s (%s)", t.state, t.title, f.rel)
        end
      end
    end
  end

  load_clock()
  local clock_lines = {}
  for _, e in ipairs(clock_state.entries) do
    if (tonumber(e.started_at) or 0) >= cutoff_ts then
      clock_lines[#clock_lines + 1] = string.format("- %s: %s", e.title, format_duration(e.duration_sec))
    end
  end

  local git_lines = {}
  local proot = project_root_for(0)
  if proot and vim.fn.executable("git") == 1 then
    local gres = vim.system(
      platform.resolve_cmd({ "git", "-C", proot, "log", "--since=" .. days .. ".days", "--oneline", "-n", "25" }),
      { text = true }
    ):wait()
    if gres.code == 0 and gres.stdout then
      for l in gres.stdout:gmatch("[^\r\n]+") do
        git_lines[#git_lines + 1] = "- " .. l
      end
    end
  end

  local prompt = table.concat({
    "You are the Inkstone Org report generator.",
    string.format("Generate a concise, well-structured Chinese %s work report in Markdown based on the data below.", period == "daily" and "daily" or "weekly"),
    "Include sections: 已完成、进行中、时间投入（如有）、风险/下步计划.",
    "",
    "Completed tasks:",
    #done_tasks > 0 and table.concat(done_tasks, "\n") or "(none)",
    "",
    "In-progress / waiting tasks:",
    #doing_tasks > 0 and table.concat(doing_tasks, "\n") or "(none)",
    "",
    "Clock entries:",
    #clock_lines > 0 and table.concat(clock_lines, "\n") or "(none)",
    "",
    "Git commits:",
    #git_lines > 0 and table.concat(git_lines, "\n") or "(none)",
  }, "\n")

  run_org_ai(prompt, org_dir(), function(err, text)
    if err then
      vim.notify("[Org AI Report] failed: " .. tostring(err.message or err), vim.log.levels.ERROR)
      if opts.on_done then opts.on_done(err, nil) end
      return
    end
    local rlines = vim.split((text or ""):gsub("\r\n", "\n"), "\n", { plain = true })
    rlines = org_parser.format_all_tables(rlines)
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    local buf, win
    if ok_ui then
      local max_w = 64
      for _, l in ipairs(rlines) do
        local w = vim.fn.strdisplaywidth(l)
        if w > max_w then max_w = w end
      end
      local max_cols = math.max(64, math.min(vim.o.columns - 8, 132))
      local win_w = math.min(max_w + 2, max_cols)
      buf, win = ui.float_win(rlines, {
        title = string.format("Org AI %s Report (s: save, y: yank, q: close)", period),
        filetype = "markdown",
        width = win_w,
        height = math.min(math.max(12, #rlines + 2), math.floor(vim.o.lines * 0.78)),
        status_hints = {
          label = "Org Report",
          hints = {
            { "s", "保存" },
            { "y", "复制" },
            { "<C-f>/<C-b>", "翻页" },
            { "q", "关闭" },
          },
        },
      })
      vim.keymap.set("n", "s", function()
        local rdir = platform.join(org_dir(), "reports")
        local out = platform.join(rdir, org_parser.today_str(0) .. "-" .. period .. ".md")
        local exists = vim.fn.filereadable(out) == 1
        ui.confirm((exists and "覆盖报告 " or "保存报告 ") .. out .. "？", {
          confirm_label = exists and "确认覆盖" or "确认保存",
          danger = exists,
        }, function(confirmed)
          if not confirmed then return end
          ensure_dir(rdir)
          if persist_lines(out, rlines) then vim.notify("Saved report to " .. out, vim.log.levels.INFO) end
        end)
      end, { buf = buf, silent = true, nowait = true })
      vim.keymap.set("n", "y", function()
        local joined = table.concat(rlines, "\n")
        pcall(vim.fn.setreg, '"', joined)
        pcall(vim.fn.setreg, "+", joined)
        vim.notify("Report copied to clipboard.", vim.log.levels.INFO)
      end, { buf = buf, silent = true, nowait = true })
    end
    if opts.on_done then opts.on_done(nil, { buf = buf, win = win, lines = rlines }) end
  end)
end

function M.ai_breakdown(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local s, e = org_parser.subtree_range(lines, row)
  local target_row = s or row
  local ctx_end = e or math.min(#lines, row + 10)
  local ctx = {}
  for i = target_row, ctx_end do
    ctx[#ctx + 1] = lines[i]
  end

  local prompt = table.concat({
    "You are the Inkstone Org task breakdown assistant.",
    "Break down the task/heading below into 3-6 concise, actionable Markdown checkbox subtasks (`- [ ] ...`).",
    "Return ONLY the subtask lines wrapped in a single ```markdown code block.",
    "",
    table.concat(ctx, "\n"),
  }, "\n")

  run_org_ai(prompt, org_dir(), function(err, text)
    if err then
      vim.notify("[Org AI Breakdown] failed: " .. tostring(err.message or err), vim.log.levels.ERROR)
      if opts.on_done then opts.on_done(err, nil) end
      return
    end
    local inner = (text or ""):match("```[%w_%-]*%s*\r?\n(.-)\r?\n```") or (text or "")
    local new_sub = {}
    for l in inner:gsub("\r\n", "\n"):gmatch("[^\n]+") do
      if vim.trim(l) ~= "" then
        new_sub[#new_sub + 1] = l
      end
    end
    if #new_sub == 0 then
      vim.notify("[Org AI Breakdown] returned empty subtasks.", vim.log.levels.WARN)
      if opts.on_done then opts.on_done("empty", nil) end
      return
    end

    local diff_lines = { "--- a/current", "+++ b/breakdown", string.format("@@ -%d,0 +%d,%d @@", target_row, target_row + 1, #new_sub) }
    for _, l in ipairs(new_sub) do
      diff_lines[#diff_lines + 1] = "+" .. l
    end
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    local fbuf, fwin
    if ok_ui then
      fbuf, fwin = ui.float_win(diff_lines, {
        title = "Org Task Breakdown (<CR>/a: insert, q: close)",
        filetype = "diff",
        width = math.min(math.max(56, vim.o.columns - 12), 96),
        height = math.min(math.max(6, #diff_lines + 1), math.floor(vim.o.lines * 0.6)),
        cursorline = true,
        status_hints = {
          label = "Org Breakdown",
          hints = {
            { "<CR>/a", "插入子任务" },
            { "q", "取消" },
          },
        },
      })
      local function apply()
        if vim.api.nvim_win_is_valid(fwin) then
          vim.api.nvim_win_close(fwin, true)
        end
        if vim.api.nvim_buf_is_valid(bufnr) then
          vim.api.nvim_buf_set_lines(bufnr, target_row, target_row, false, new_sub)
          update_cookies_in_buf(bufnr, { changed_lnums = { [math.min(vim.api.nvim_buf_line_count(bufnr), target_row + 1)] = true } })
          refresh_buf_decorations(bufnr)
          vim.notify(string.format("Inserted %d subtask(s) (press 'u' to undo).", #new_sub), vim.log.levels.INFO)
        end
      end
      local function confirm_apply()
        require("inkstone.plugins.ui").confirm("将 AI 拆分的子任务写入当前文件？", {
          confirm_label = "确认写入",
          cancel_label = "取消",
          cancel_msg = "[Org] 已取消写入拆分结果",
        }, function(confirmed)
          if confirmed then apply() end
        end)
      end
      local o = { buf = fbuf, silent = true, nowait = true }
      vim.keymap.set("n", "<CR>", confirm_apply, o)
      vim.keymap.set("n", "a", confirm_apply, o)
    end
    if opts.on_done then opts.on_done(nil, { buf = fbuf, win = fwin, subtasks = new_sub }) end
  end)
end

function M.show_help()
  local lines = {
    "Inkstone Org-flavored Markdown Quick Reference",
    string.rep("─", 62),
    "状态与复选框含义 (<leader>nt 循环):",
    "  复选框:  [ ] 待办  ->  [/] 进行中  ->  [x] 已完成  ->  [-] 已取消",
    "  标题:    TODO -> DOING -> WAIT -> DONE -> CANCEL -> 无",
    "  优先级:  [#A] 高  [#B] 中  [#C] 低  (<leader>np 循环)",
    "  日期:    today / tomorrow / +3d / +1w / YYYY-MM-DD / 空清空",
    "",
    "全局快捷键 (<leader>n* & <leader>fn):",
    "  <leader>na   多色 Agenda 仪表盘 (<Tab> 已归档 · s 计划 · <C-s> 同步 · K 详情)",
    "  <leader>nc   快速捕获待办 (纯插入，自动附带 file:line 溯源)",
    "  <leader>nj   打开今日工作日志 (journal/YYYY-MM-DD.md)",
    "  <leader>fn   搜索笔记与标题 (:tag 按标签 · <C-a> 归档 · <C-d> 删除)",
    "  <leader>no   结束当前任务计时 (支持取消继续计时)",
    "  <leader>nS   异步 Git 双向同步 (:Org sync init/status)",
    "  <leader>nw   AI 生成周报 (:Org report daily|weekly)",
    "  <leader>n?   打开本速查卡片 (兼容中文 <leader>n？)",
    "",
    "Markdown 文档内快捷键:",
    "  <C-a> (Insert)       移到当前行首（缩进前）",
    "  za / zA / <Right> / <S-Tab> 折叠/展开当前节 (展开定位首行) / 循环全局层级",
    "  表格内 <Tab>/<S-Tab> 自动格式化并切换单元格 (末列自动新增列)",
    "  o / O / <CR>         按上下文自动续写子任务/列表/表格数据行/引用",
    "  <M-h/l/j/k>          子树升降级 / 上下移 (自动保持空行间隔)",
    "  <leader>nt / np      切换任务状态 / 优先级 (自动更新 [x/y])",
    "  <leader>nd / ns      设置截止 @due / 计划 @sched 日期 (实时校验)",
    "  <leader>ni           开始当前 TODO 行计时 (状态栏与行尾高亮显示)",
    "  <leader>nA / nU      归档当前子树 / 撤销最近归档",
    "  gd / <leader>nb      跳转 [[双链]] 或 file:line / 查反链",
    "  <leader>nB           AI 拆解当前任务为子任务 (Diff 预览)",
  }
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui then
    local buf = ui.float_win(lines, {
      title = "Org Help",
      filetype = "inkstone_help",
      width = math.min(68, math.max(48, vim.o.columns - 8)),
      height = math.min(#lines + 1, math.max(12, vim.o.lines - 6)),
    })
    local ns = agenda_ns
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    ui.add_hl(buf, ns, "Title", 0, 0, -1)
    ui.add_hl(buf, ns, "FloatBorder", 1, 0, -1)
    for _, row0 in ipairs({ 2, 8, 19 }) do
      ui.add_hl(buf, ns, "InkstoneOrgDoing", row0, 0, -1)
    end
    for idx, line in ipairs(lines) do
      local r0 = idx - 1
      if r0 > 8 and r0 ~= 19 and line:sub(1, 2) == "  " then
        local ks, ke = line:find("^  %S.-%s%s+")
        if ks and ke then
          ui.add_hl(buf, ns, "Special", r0, 2, ke)
        end
      end
    end
  end
end

-- ---------------------------------------------------------------------------
-- Statusline Badge (Pure Memory)
-- ---------------------------------------------------------------------------
function M.status_badge(bufnr)
  bufnr = resolve_bufnr(bufnr)
  if clock_state.dirty then return { text = "! 计时未保存", hl = "InkstoneStatusDiagError" } end
  if clock_state.active then
    local mins = math.floor((os.time() - (tonumber(clock_state.active.started_at) or os.time())) / 60)
    local short = clock_state.active.title or "task"
    if vim.fn.strchars(short) > 14 then
      short = vim.fn.strcharpart(short, 0, 14) .. "..."
    end
    return { text = string.format("[CLK %dm] %s", mins, short), hl = "InkstoneOrgClock" }
  end
  local sync_badge = org_sync.status_badge()
  if sync_badge then
    return sync_badge
  end
  if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "markdown" then
    local c = buf_cache[bufnr]
    if c and (c.words or 0) > 0 then
      local txt = c.words .. "字"
      if (c.todo_total or 0) > 0 then
        txt = txt .. " " .. c.todo_done .. "/" .. c.todo_total
      end
      return { text = txt, hl = "InkstoneStatusMuted" }
    end
  end
  return nil
end

-- ---------------------------------------------------------------------------
-- Setup, Autocmds, Commands & Keymaps
-- ---------------------------------------------------------------------------
local function attach_markdown_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return
  end
  vim.b[bufnr].inkstone_org_attach_token = attach_token
  -- Configure folding for markdown notes cleanly (open by default).
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
    vim.wo[win].foldmethod = "expr"
    vim.wo[win].foldexpr = "v:lua.require('inkstone.plugins.org')._foldexpr(v:lnum)"
    vim.wo[win].foldenable = true
    vim.wo[win].foldlevel = fold_overview_level
  end

  local function step_table_cursor(dir, opts)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local col0 = vim.api.nvim_win_get_cursor(0)[2]
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local nl, tl, tc, changed = org_parser.table_cell_step(lines, row, col0, dir, opts)
    if changed then
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, nl)
    end
    pcall(vim.api.nvim_win_set_cursor, 0, { tl, tc })
  end

  local o = { buf = bufnr, silent = true, nowait = true }
  vim.keymap.set("i", "<C-a>", "<Home>", { buf = bufnr, silent = true, desc = "Org: beginning of line" })
  -- `#53` & `#27`: NEVER hijack <C-i> on non-table lines!
  -- `#101`: Normal <Tab> moves across cells/rows without extending a new column.
  vim.keymap.set("n", "<Tab>", function()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    if org_parser.is_table_line(cur) then
      step_table_cursor(1, { extend_col = false })
    else
      local keys = vim.api.nvim_replace_termcodes("<C-i>zz", true, false, true)
      vim.api.nvim_feedkeys(keys, "n", false)
    end
  end, o)
  -- `#101` #F1: Normal <CR> on a table line jumps to cell 1 of next non-separator row.
  vim.keymap.set("n", "<CR>", function()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    if org_parser.is_table_line(cur) then
      step_table_cursor(1, { extend_col = false, next_row = true })
    else
      local cnt = vim.v.count > 0 and tostring(vim.v.count) or ""
      local keys = vim.api.nvim_replace_termcodes(cnt .. "<CR>", true, false, true)
      vim.api.nvim_feedkeys(keys, "n", false)
    end
  end, o)
  -- `#12`: Folding via za/zA/<Right> only (no <M-z>); opening always lands on fold header col 0.
  vim.keymap.set("n", "<Right>", function()
    local fc = vim.fn.foldclosed(".")
    if fc ~= -1 then
      pcall(vim.cmd, "normal! zo")
      pcall(vim.api.nvim_win_set_cursor, 0, { fc, 0 })
    else
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Right>", true, false, true), "n", false)
    end
  end, o)
  vim.keymap.set("n", "<Left>", function()
    local fc = vim.fn.foldclosed(".")
    if fc ~= -1 then
      pcall(vim.api.nvim_win_set_cursor, 0, { fc, 0 })
    else
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Left>", true, false, true), "n", false)
    end
  end, o)
  vim.keymap.set("n", "za", function()
    local fc = vim.fn.foldclosed(".")
    pcall(vim.cmd, "normal! za")
    if fc ~= -1 then
      pcall(vim.api.nvim_win_set_cursor, 0, { fc, 0 })
    end
  end, o)
  vim.keymap.set("n", "zA", function()
    local fc = vim.fn.foldclosed(".")
    pcall(vim.cmd, "normal! zA")
    if fc ~= -1 then
      pcall(vim.api.nvim_win_set_cursor, 0, { fc, 0 })
    end
  end, o)
  vim.keymap.set("n", "<S-Tab>", function()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    if org_parser.is_table_line(cur) then
      step_table_cursor(-1, { extend_col = false })
      return
    end
    if fold_overview_level == 99 then fold_overview_level = 0
    elseif fold_overview_level == 0 then fold_overview_level = 1
    else fold_overview_level = 99 end
    vim.wo.foldlevel = fold_overview_level
    vim.notify("Org fold overview: level " .. fold_overview_level, vim.log.levels.INFO)
  end, o)
  vim.keymap.set("i", "<Tab>", function()
    if vim.fn.pumvisible() == 1 then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-n>", true, false, true), "n", false)
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    local row = pos[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    if org_parser.is_table_line(cur) then
      step_table_cursor(1, { extend_col = true })
      return
    end
    -- `#29`: Tag completion when typing `:prefix` in markdown Insert mode.
    local before = cur:sub(1, pos[2])
    local tag_pref = before:match("[:]([%w_%-]*)$")
    if tag_pref ~= nil and not before:match("::$") then
      local tags = M.collect_all_tags(bufnr)
      local matches = {}
      local lp = tag_pref:lower()
      for _, tg in ipairs(tags) do
        if lp == "" or tg:lower():sub(1, #lp) == lp then
          matches[#matches + 1] = { word = tg .. ":", abbr = ":" .. tg .. ":" }
        end
      end
      if #matches > 0 then
        vim.fn.complete(pos[2] - #tag_pref + 1, matches)
        return
      end
    end
    -- Task indent / heading level demote on Insert <Tab> (#59).
    local sw = math.max(1, vim.bo[bufnr].shiftwidth or 2)
    local h_hashes = cur:match("^(#+)%s+")
    if h_hashes and #h_hashes < 6 then
      local nl = "#" .. cur
      vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, { nl })
      pcall(vim.api.nvim_win_set_cursor, 0, { row, pos[2] + 1 })
      update_cookies_in_buf(bufnr, { skip_lnum = row, changed_lnums = { [row] = true } })
      refresh_buf_decorations(bufnr)
      return
    end
    if cur:match("^%s*[%-%*%+]%s+%[[%s/xX%-]%]") or cur:match("^%s*%d+%.%s+%[[%s/xX%-]%]") then
      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      local next_lines, ch = org_parser.promote_subtree(lines, row, 1, { shiftwidth = sw })
      if ch then
        local col_delta = #next_lines[row] - #lines[row]
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, next_lines)
        pcall(vim.api.nvim_win_set_cursor, 0, { row, math.max(0, pos[2] + col_delta) })
        update_cookies_in_buf(bufnr, { skip_lnum = row, changed_lnums = compute_changed_lnums(lines, next_lines, row) })
        refresh_buf_decorations(bufnr)
      end
      return
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "n", false)
  end, o)
  vim.keymap.set("i", "<S-Tab>", function()
    if vim.fn.pumvisible() == 1 then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-p>", true, false, true), "n", false)
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    local row = pos[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    if org_parser.is_table_line(cur) then
      step_table_cursor(-1, { extend_col = false })
      return
    end
    local sw = math.max(1, vim.bo[bufnr].shiftwidth or 2)
    local h_hashes = cur:match("^(#+)%s+")
    if h_hashes and #h_hashes > 1 then
      local nl = cur:sub(2)
      vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, { nl })
      pcall(vim.api.nvim_win_set_cursor, 0, { row, math.max(0, pos[2] - 1) })
      update_cookies_in_buf(bufnr, { skip_lnum = row, changed_lnums = { [row] = true } })
      refresh_buf_decorations(bufnr)
      return
    end
    if cur:match("^%s+[%-%*%+]%s+%[[%s/xX%-]%]") or cur:match("^%s+%d+%.%s+%[[%s/xX%-]%]") then
      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      local next_lines, ch = org_parser.promote_subtree(lines, row, -1, { shiftwidth = sw })
      if ch then
        local col_delta = #next_lines[row] - #lines[row]
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, next_lines)
        pcall(vim.api.nvim_win_set_cursor, 0, { row, math.max(0, pos[2] + col_delta) })
        update_cookies_in_buf(bufnr, { skip_lnum = row, changed_lnums = compute_changed_lnums(lines, next_lines, row) })
        refresh_buf_decorations(bufnr)
      end
      return
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<S-Tab>", true, false, true), "n", false)
  end, o)
  local function template_below(row, line)
    local tpl = org_parser.smart_newline_template(line)
    if tpl then return tpl end
    -- A final continuation has no marker of its own. Walk only its hard breaks.
    local indent = line:match("^(%s+)%S")
    if not indent then return end
    for i = row - 1, 1, -1 do
      local prev = vim.fn.getline(i)
      if org_parser.continuation_indent(prev) ~= indent then return end
      local sibling = org_parser.list_template(prev)
      if sibling then return sibling end
    end
  end

  -- `#27` / `#16`: Contextual smart templates for o / O / Insert <CR> (table header inserts into body!).
  vim.keymap.set("n", "o", function()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    local nxt = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    local tpl = template_below(row, cur)
    local insert_at = row
    if org_parser.is_table_line(cur) and org_parser.is_table_sep_line(nxt) then
      insert_at = row + 1
    end
    vim.api.nvim_buf_set_lines(bufnr, insert_at, insert_at, false, { tpl or "" })
    local c = (tpl and org_parser.is_table_line(tpl)) and 2 or #(tpl or "")
    pcall(vim.api.nvim_win_set_cursor, 0, { insert_at + 1, c })
    vim.cmd.startinsert({ bang = not (tpl and org_parser.is_table_line(tpl)) })
  end, o)
  vim.keymap.set("n", "O", function()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local cur = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    local nxt = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    local tpl = ""
    -- `#43` / `#27`: O inserts ABOVE cur; never inherit template from a heading or table header/sep below.
    local below_is_block_start = cur:match("^#+%s+") ~= nil
      or org_parser.is_table_sep_line(cur)
      or (org_parser.is_table_line(cur) and org_parser.is_table_sep_line(nxt))
    if not below_is_block_start and row > 1 then
      local prev = vim.api.nvim_buf_get_lines(bufnr, row - 2, row - 1, false)[1] or ""
      local prev_is_heading = prev:match("^#+%s+") ~= nil
      local prev_is_tbl_hdr = org_parser.is_table_line(prev) and org_parser.is_table_sep_line(cur)
      if not prev_is_heading and not prev_is_tbl_hdr and not org_parser.is_table_sep_line(prev) then
        tpl = org_parser.smart_newline_template(prev) or ""
      end
    end
    vim.api.nvim_buf_set_lines(bufnr, row - 1, row - 1, false, { tpl })
    local c = (tpl ~= "" and org_parser.is_table_line(tpl)) and 2 or #tpl
    pcall(vim.api.nvim_win_set_cursor, 0, { row, c })
    vim.cmd.startinsert({ bang = not (tpl ~= "" and org_parser.is_table_line(tpl)) })
  end, o)
  -- Pre-check undotree() before executing `u` so archive undo is blocked cleanly (#49).
  vim.keymap.set("n", "u", function()
    local cnt = math.max(1, vim.v.count1)
    local _, rec = M._predict_undo_archive_hit(bufnr, cnt)
    if rec then
      pcall(vim.api.nvim_echo, {
        { "[Org] 该撤销涉及子树归档操作，已临时阻止 u。请按 <leader>nU 同步回退源文档与 archive.md", "WarningMsg" },
      }, false, {})
      return
    end
    pcall(vim.cmd, "normal! " .. cnt .. "u")
  end, o)
  vim.keymap.set("i", "<CR>", function()
    if vim.fn.pumvisible() == 1 then
      local ci = vim.fn.complete_info({ "selected" })
      if type(ci) == "table" and (ci.selected or -1) >= 0 then
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-y>", true, false, true), "n", false)
        return
      end
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    local cur = vim.api.nvim_buf_get_lines(bufnr, pos[1] - 1, pos[1], false)[1] or ""
    local nxt = vim.api.nvim_buf_get_lines(bufnr, pos[1], pos[1] + 1, false)[1] or ""
    local is_tbl = org_parser.is_table_line(cur)
    local tpl = template_below(pos[1], cur)
    -- `#97`: Inside a table row, Insert <CR> from ANY column atomically appends a new aligned row below.
    if tpl and tpl ~= "" and (is_tbl or pos[2] >= #cur) then
      local insert_at = pos[1]
      if is_tbl and org_parser.is_table_sep_line(nxt) then
        insert_at = pos[1] + 1
      end
      if is_tbl then
        local indent = (cur:match("^(%s*)") or "")
        local all_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        table.insert(all_lines, insert_at + 1, indent .. tpl)
        local ts, te, tfmt = org_parser.format_table(all_lines, insert_at + 1)
        if ts and te and tfmt then
          -- `all_lines` has 1 newly inserted row, so original buffer spans [ts-1, te-1) (half-open).
          vim.api.nvim_buf_set_lines(bufnr, ts - 1, te - 1, false, tfmt)
        else
          vim.api.nvim_buf_set_lines(bufnr, insert_at, insert_at, false, { indent .. tpl })
        end
        pcall(vim.api.nvim_win_set_cursor, 0, { insert_at + 1, #indent + 2 })
      else
        vim.api.nvim_buf_set_lines(bufnr, insert_at, insert_at, false, { tpl })
        pcall(vim.api.nvim_win_set_cursor, 0, { insert_at + 1, #tpl })
      end
    else
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "n", false)
    end
  end, o)
  vim.keymap.set("n", "gd", function()
    if M.follow_link() then
      return
    end
    local clients = vim.lsp.get_clients({ bufnr = bufnr })
    for _, c in ipairs(clients) do
      if c:supports_method("textDocument/definition") then
        vim.lsp.buf.definition()
        return
      end
    end
    pcall(vim.api.nvim_echo, { { "[Org] 当前光标处无可用链接或 LSP 定义跳转", "Comment" } }, false, {})
  end, o)
  vim.keymap.set("n", "<M-h>", M.promote_subtree, o)
  vim.keymap.set("n", "<M-l>", M.demote_subtree, o)
  vim.keymap.set("n", "<M-k>", M.move_subtree_up, o)
  vim.keymap.set("n", "<M-j>", M.move_subtree_down, o)
  vim.keymap.set("n", "<leader>nt", function() M.toggle_todo(bufnr) end, o)
  vim.keymap.set("n", "<leader>np", function() M.cycle_priority(bufnr) end, o)
  vim.keymap.set("n", "<leader>nd", function() M.set_deadline() end, o)
  vim.keymap.set("n", "<leader>ns", function() M.set_schedule() end, o)
  vim.keymap.set("n", "<leader>nA", function()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local tick = vim.api.nvim_buf_get_changedtick(bufnr)
    require("inkstone.plugins.ui").confirm("归档当前子树并修改源文件？", {
      confirm_label = "确认归档", danger = true,
    }, function(confirmed)
      if confirmed and vim.api.nvim_get_current_buf() == bufnr and vim.api.nvim_win_get_cursor(0)[1] == row
        and vim.api.nvim_buf_get_changedtick(bufnr) == tick then M.archive_subtree() end
    end)
  end, o)
  vim.keymap.set("n", "<leader>nU", function()
    local rec = archive_undo_stack[#archive_undo_stack]
    if not rec then return M.unarchive_last() end
    require("inkstone.plugins.ui").confirm("撤销最近归档并恢复源文件？", {
      confirm_label = "确认撤销", danger = true,
    }, function(confirmed)
      if confirmed and archive_undo_stack[#archive_undo_stack] == rec then M.unarchive_last() end
    end)
  end, o)
  vim.keymap.set("n", "<leader>ni", M.clock_in, o)
  vim.keymap.set("n", "<leader>nb", M.show_backlinks, o)
  vim.keymap.set("n", "<leader>nB", function() M.ai_breakdown() end, o)

  refresh_buf_decorations(bufnr)
  schedule_cursor_hint(60)
end

function M.teardown()
  for _, c in pairs(buf_cache) do
    c.timer = stop_timer(c.timer)
  end
  for b, t in pairs(cookie_timers) do
    cookie_timers[b] = stop_timer(t)
  end
  cookie_timer_active = {}
  buf_task_states = {}
  hint_timer = stop_timer(hint_timer)
  clock_timer = stop_timer(clock_timer)
  org_sync.stop_timers()
  return save_clock()
end

function M.setup()
  load_clock()
  if clock_state.active then
    start_clock_timer()
  end

  local group = vim.api.nvim_create_augroup("InkstoneOrg", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "markdown",
    callback = function(ev)
      attach_markdown_buffer(ev.buf)
    end,
  })
  -- `#12` / `#97`: Re-apply foldexpr and re-attach keymaps after :InkstoneReload or buffer switches.
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = function(ev)
      if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "markdown" and vim.bo[ev.buf].buftype == "" then
        if vim.b[ev.buf].inkstone_org_attach_token ~= attach_token then
          attach_markdown_buffer(ev.buf)
        else
          local win = vim.api.nvim_get_current_win()
          if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == ev.buf then
            if vim.wo[win].foldmethod ~= "expr" then
              vim.wo[win].foldmethod = "expr"
              vim.wo[win].foldexpr = "v:lua.require('inkstone.plugins.org')._foldexpr(v:lnum)"
              vim.wo[win].foldenable = true
              vim.wo[win].foldlevel = fold_overview_level
            end
          end
        end
      end
    end,
  })
  -- Immediately re-attach already-loaded markdown buffers so :InkstoneReload updates live notes.
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].filetype == "markdown" and vim.bo[b].buftype == "" then
      attach_markdown_buffer(b)
    end
  end
  vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
    group = group,
    callback = function(ev)
      if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "markdown" then
        local cur_seq = get_buf_undo_seq(ev.buf)
        local prev_seq = last_undo_seq[ev.buf]
        local is_undo = prev_seq ~= nil and cur_seq < prev_seq
        last_undo_seq[ev.buf] = cur_seq
        if is_undo then
          local t = cookie_timers[ev.buf]
          if t and not t:is_closing() then
            t:stop()
          end
          cookie_timer_active[ev.buf] = nil
          buf_task_states[ev.buf] = snapshot_task_states(vim.api.nvim_buf_get_lines(ev.buf, 0, -1, false))
        else
          normalize_empty_checkbox_line(ev.buf, { insert_mode = false })
          schedule_cookie_refresh(ev.buf, ev.event == "InsertLeave" and 10 or 80)
        end
        schedule_refresh(ev.buf)
        schedule_cursor_hint(60)
      end
    end,
  })
  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group,
    callback = function(ev)
      if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "markdown" then
        normalize_empty_checkbox_line(ev.buf, { insert_mode = true })
        last_undo_seq[ev.buf] = get_buf_undo_seq(ev.buf)
        schedule_cookie_refresh(ev.buf, 120)
        schedule_refresh(ev.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    callback = function(ev)
      if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "markdown" and cookie_timer_active[ev.buf] then
        local t = cookie_timers[ev.buf]
        if t and not t:is_closing() then
          t:stop()
        end
        run_cookie_refresh(ev.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(ev)
      if not vim.api.nvim_buf_is_valid(ev.buf) then return end
      if vim.bo[ev.buf].filetype == "markdown" then
        refresh_buf_decorations(ev.buf)
      end
      local name = vim.api.nvim_buf_get_name(ev.buf)
      if auto_sync_enabled() and name ~= "" and is_inside_dir(name, org_dir()) then
        org_sync.schedule_auto_sync(org_dir(), auto_sync_debounce_ms())
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      local c = buf_cache[ev.buf]
      if c then
        c.timer = stop_timer(c.timer)
        buf_cache[ev.buf] = nil
      end
      cookie_timers[ev.buf] = stop_timer(cookie_timers[ev.buf])
      cookie_timer_active[ev.buf] = nil
      last_undo_seq[ev.buf] = nil
      buf_task_states[ev.buf] = nil
    end,
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      schedule_cursor_hint(60)
    end,
  })
  vim.api.nvim_create_autocmd({ "InsertEnter", "CmdlineEnter", "BufLeave" }, {
    group = group,
    callback = function(ev)
      if ev.event == "InsertEnter" and vim.api.nvim_buf_is_valid(ev.buf)
        and vim.bo[ev.buf].filetype == "markdown" and not cookie_timer_active[ev.buf]
      then
        buf_task_states[ev.buf] = snapshot_task_states(vim.api.nvim_buf_get_lines(ev.buf, 0, -1, false))
      end
      hint_timer = stop_timer(hint_timer)
      clear_echo_hint()
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if not M.teardown() then
        -- Never replace a conflicting clock.json when the process exits.
        local path = platform.join(clock_store_dir(), "clock.pending." .. vim.fn.getpid() .. "." .. vim.uv.hrtime() .. ".json")
        local ok, err = require("inkstone.core.file").replace(path, vim.json.encode(clock_payload()) .. "\n")
        vim.notify("[Org] " .. (ok and ("计时恢复副本: " .. path) or ("计时恢复副本写入失败: " .. tostring(err))),
          ok and vim.log.levels.WARN or vim.log.levels.ERROR)
      end
    end,
  })

  -- Consolidated command (:Org) — frequent actions live on <leader>n* / <leader>fn / buffer keys.
  local org_subcmds = { "agenda", "capture", "journal", "report", "clock", "sync", "help" }
  local org_sub2 = {
    report = { "daily", "weekly" },
    clock = { "report", "in", "out" },
    sync = { "init", "status" },
  }
  vim.api.nvim_create_user_command("Org", function(args)
    local raw = vim.trim(args.args or "")
    local sub, rest = raw:match("^(%S+)%s*(.*)$")
    sub = sub or "agenda"
    rest = vim.trim(rest or "")
    if sub == "agenda" then
      M.open_agenda(rest ~= "" and { filter = rest } or {})
    elseif sub == "capture" then
      M.capture(rest ~= "" and { text = rest } or {})
    elseif sub == "journal" then
      M.open_journal(tonumber(rest) or 0)
    elseif sub == "report" then
      M.ai_report(rest ~= "" and rest or "weekly")
    elseif sub == "clock" then
      if rest == "in" then
        M.clock_in()
      elseif rest == "out" then
        M.clock_out(false)
      elseif rest == "" or rest == "report" then
        M.clock_report()
      else
        vim.notify("Usage: :Org clock [report|in|out]", vim.log.levels.WARN)
      end
    elseif sub == "sync" then
      local s2, remote = rest:match("^(%S+)%s*(.*)$")
      remote = vim.trim(remote or "")
      if s2 == nil or s2 == "" then
        org_sync.confirm_sync(org_dir())
      elseif s2 == "init" then
        local dir = org_dir()
        require("inkstone.plugins.ui").confirm("初始化 Org 仓库并提交笔记？", {
          confirm_label = "确认初始化",
        }, function(confirmed)
          if not confirmed then return end
          org_sync.init_repo(dir, remote ~= "" and remote or nil, function(_, msg)
            vim.notify("[Org Sync] " .. tostring(msg), vim.log.levels.INFO)
          end)
        end)
      elseif s2 == "status" then
        org_sync.show_status(org_dir())
      else
        vim.notify("Usage: :Org sync [init [remote]|status]", vim.log.levels.WARN)
      end
    elseif sub == "help" then
      M.show_help()
    else
      vim.notify("Usage: :Org [agenda|capture|journal|report|clock|sync|help]", vim.log.levels.WARN)
    end
  end, {
    nargs = "*",
    complete = function(arg_lead, cmd_line)
      local words = vim.split(vim.trim(cmd_line), "%s+", { trimempty = true })
      if #words <= 1 or (#words == 2 and arg_lead ~= "") then
        return vim.tbl_filter(function(s)
          return s:sub(1, #arg_lead) == arg_lead
        end, org_subcmds)
      end
      local list2 = org_sub2[words[2]]
      if list2 and (#words == 2 or (#words == 3 and arg_lead ~= "")) then
        return vim.tbl_filter(function(s)
          return s:sub(1, #arg_lead) == arg_lead
        end, list2)
      end
      return {}
    end,
    desc = "Org workflow command (:Org [agenda|capture|journal|report|clock|sync|help])",
  })

  -- Global keymaps (<leader>n* namespace — buffer-only actions live in attach_markdown_buffer, `#33`, `#11`)
  local map = vim.keymap.set
  map("n", "<leader>na", function() M.open_agenda() end, { desc = "Org: agenda dashboard" })
  map("n", "<leader>nc", function() M.capture() end, { desc = "Org: quick capture" })
  map("n", "<leader>nj", function() M.open_journal(0) end, { desc = "Org: today's journal" })
  map("n", "<leader>no", function() M.clock_out(false) end, { desc = "Org: clock out" })
  map("n", "<leader>fn", M.find_notes, { desc = "Find: Org notes & headings" })
  map("n", "<leader>n?", M.show_help, { desc = "Org: quick reference help" })
  map("n", "<leader>n？", M.show_help, { desc = "Org: quick reference help (fullwidth ?)" })
  map("n", "<leader>nS", function() org_sync.confirm_sync(org_dir()) end, { desc = "Org: git sync" })
  map("n", "<leader>nw", function() M.ai_report("weekly") end, { desc = "Org: AI weekly report" })
end

-- Expose internals for headless testing.
M._parser = org_parser
M._sync = org_sync
M._org_dir = org_dir
M._org_ns = org_ns
M._agenda_ns = agenda_ns
M._agenda_active_ns = agenda_active_ns
M._agenda_buf = function() return (agenda_state.buf and vim.api.nvim_buf_is_valid(agenda_state.buf)) and agenda_state.buf or nil end
M._agenda_win = function() return (agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win)) and agenda_state.win or nil end
M._capture_win = function() return (capture_state.win and vim.api.nvim_win_is_valid(capture_state.win)) and capture_state.win or nil end
M._clock_state = function() load_clock(); return clock_state end
M._reload_clock = function() load_clock(true); return clock_state end
M._clock_store_dir = clock_store_dir
M._refresh_buf = refresh_buf_decorations
M._buf_cache = function(b) return buf_cache[resolve_bufnr(b)] end
M._archive_note_file = archive_note_file
M._collect_source_files = collect_source_files
M._agenda_mode = function() return agenda_state.mode end
M._agenda_filter = function() return agenda_state.filter end
M._matches_agenda_filter = matches_agenda_filter
M._agenda_preview_win = function() return (agenda_state.preview_win and vim.api.nvim_win_is_valid(agenda_state.preview_win)) and agenda_state.preview_win or nil end
M._agenda_undo_count = function() return #agenda_state.undo_stack end
M._archive_undo_count = function() return #archive_undo_stack end
M._archive_undo_top = function() return archive_undo_stack[#archive_undo_stack] end
M._archive_undo_clear = function() archive_undo_stack = {} end
--- Predict whether undoing `count` steps from current undotree position hits or crosses
--- any archive record for `bufnr` (#49).
---@param bufnr integer
---@param count integer|nil
---@return integer|nil match_idx, table|nil rec
function M._predict_undo_archive_hit(bufnr, count)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or #archive_undo_stack == 0 then
    return nil, nil
  end
  local key = platform.path_key(vim.api.nvim_buf_get_name(bufnr))
  local buf_recs = {}
  for idx = #archive_undo_stack, 1, -1 do
    local rec = archive_undo_stack[idx]
    if platform.path_key(rec.src_path or "") == key and rec.undo_seq_after and rec.undo_seq_before then
      buf_recs[#buf_recs + 1] = { idx = idx, rec = rec }
    end
  end
  if #buf_recs == 0 then
    return nil, nil
  end
  local ut = nil
  pcall(vim.api.nvim_buf_call, bufnr, function()
    ut = vim.fn.undotree()
  end)
  if type(ut) ~= "table" then
    return nil, nil
  end
  local parent = {}
  local function walk_entries(entries, prev_seq)
    local last = prev_seq
    for _, ent in ipairs(entries or {}) do
      if type(ent.alt) == "table" then
        walk_entries(ent.alt, last)
      end
      if ent.seq then
        parent[ent.seq] = last
        last = ent.seq
      end
    end
  end
  walk_entries(ut.entries, 0)
  local steps = math.max(1, tonumber(count) or 1)
  local cur = ut.seq_cur or 0
  for _ = 1, steps do
    local prev = parent[cur]
    if prev == nil then
      break
    end
    for _, br in ipairs(buf_recs) do
      local r = br.rec
      if cur == r.undo_seq_after or (prev <= r.undo_seq_before and cur >= r.undo_seq_after) then
        return br.idx, r
      end
    end
    cur = prev
    if cur == 0 then
      break
    end
  end
  return nil, nil
end

M._normalize_empty_checkbox_line = normalize_empty_checkbox_line
M._update_cookies_in_buf = update_cookies_in_buf
M._open_date_input_for_test = date_input_validated
M._code_ref_for_cursor = code_ref_for_cursor

function M._find_undo_archive_match(bufnr, seq_before, seq_after)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, nil
  end
  local key = platform.path_key(vim.api.nvim_buf_get_name(bufnr))
  for idx = #archive_undo_stack, 1, -1 do
    local rec = archive_undo_stack[idx]
    if platform.path_key(rec.src_path or "") == key
      and rec.undo_seq_after == seq_before
      and rec.undo_seq_before == seq_after
    then
      return idx, rec
    end
  end
  return nil, nil
end

M._set_ai_busy_for_test = function(flag)
  org_ai_in_flight = flag and 1 or 0
  notify_org_ai_status()
end

return M
