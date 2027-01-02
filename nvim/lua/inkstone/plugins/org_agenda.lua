-- Multi-view Agenda dashboard & cross-file Refile for Inkstone Org.
-- Adapted in part from xheisenbugx/org.nvim (MIT License) for time-grid, match predicates & refile UX.
-- Pure Lua, zero external dependencies, strict DAG (uses injected ctx, never requires org.lua).
local platform = require("inkstone.core.platform")
local org_parser = require("inkstone.plugins.org_parser")
local org_sync = require("inkstone.plugins.org_sync")

local M = {}

local agenda_ns = vim.api.nvim_create_namespace("InkstoneOrgAgenda")
local agenda_active_ns = vim.api.nvim_create_namespace("InkstoneOrgAgendaActiveItem")
local agenda_preview_ns = vim.api.nvim_create_namespace("InkstoneOrgAgendaPreview")

local agenda_state = {
  buf = nil,
  win = nil,
  rows = {},
  scope = "all",
  view = "list",      -- "list" | "week" | "day" | "archived"
  prev_view = "list", -- remembered when toggling archived with <Tab>
  mode = "active",    -- mirrored: "archived" when view == "archived", else "active"
  group_by = "default", -- "default" | "priority" | "file" | "state" | "tag"
  anchor_date = nil,  -- YYYY-MM-DD for week/day views
  show_done_days = nil, -- optional number for "本周已完成" preset
  filter = "",
  origin_win = nil,
  preview_buf = nil,
  preview_win = nil,
  preview_timer = nil,
  preview_row = nil,
  preview_forced = false,
  undo_stack = {},
  view_state = {},
  nav = nil,
  ctx = nil,
}

local WDAY_SHORT = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local BUILTIN_PRESETS = {
  { id = "default",  name = "默认全览",           view = "list", scope = "all", filter = "", group_by = "default", show_done_days = nil },
  { id = "focus",    name = "高优聚焦 (A/DOING)", view = "list", scope = "all", filter = "prio=A state=DOING", group_by = "priority", show_done_days = nil },
  { id = "unsched",  name = "待排期池 (无日期)",  view = "list", scope = "all", filter = "due=none,sched=none", group_by = "file", show_done_days = nil },
  { id = "waiting",  name = "等待阻塞 (WAIT)",    view = "list", scope = "all", filter = "state=WAIT", group_by = "file", show_done_days = nil },
  { id = "done7d",   name = "本周已完成 (近7天)", view = "list", scope = "all", filter = "", group_by = "file", show_done_days = 7 },
}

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

local function prio_rank(p)
  if p == "A" then return 1 end
  if p == "B" then return 2 end
  if p == "C" then return 3 end
  return 4
end

local function format_dur_compact(sec)
  sec = math.max(0, math.floor(tonumber(sec) or 0))
  if sec <= 0 then return "0m" end
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  if h > 0 then
    return m > 0 and string.format("%dh%dm", h, m) or string.format("%dh", h)
  end
  return string.format("%dm", math.max(1, m))
end

local function effort_to_sec(eff)
  if not eff or eff == "" then return 0 end
  local _, sec = org_parser.parse_effort(eff)
  return sec or 0
end

local function indent_width(line)
  local ws = (line or ""):match("^(%s*)") or ""
  return #(ws:gsub("\t", "    "))
end

local function week_monday(date_str)
  local ts = org_parser.parse_date(date_str)
  if not ts then return org_parser.today_str(0) end
  local wd = tonumber(os.date("%w", ts)) or 0
  local iso_wd = wd == 0 and 7 or wd
  return org_parser.shift_date_spec(date_str, "d", -(iso_wd - 1)) or date_str
end

local function date_wday_short(date_str)
  local ts = org_parser.parse_date(date_str)
  if not ts then return "" end
  return WDAY_SHORT[(tonumber(os.date("%w", ts)) or 0) + 1] or ""
end

local function get_ctx()
  return agenda_state.ctx
end

local function set_view(v)
  if v == "archived" then
    if agenda_state.view ~= "archived" then
      agenda_state.prev_view = agenda_state.view
    end
    agenda_state.view = "archived"
    agenda_state.mode = "archived"
  else
    agenda_state.view = v
    agenda_state.prev_view = v
    agenda_state.mode = "active"
  end
end

-- ---------------------------------------------------------------------------
-- Enhanced Match Query Filter (OR=space, AND=comma, :tag, -negation, predicates)
-- Adapted from xheisenbugx/org.nvim (MIT License).
-- ---------------------------------------------------------------------------
local function match_predicate(term, tags, task)
  -- Negation prefix: `-:tag` or `-word`
  if term:sub(1, 1) == "-" and #term > 1 then
    local inner = term:sub(2)
    return inner, true
  end
  if not task then
    return nil, false
  end
  if term == "has:repeater" then
    return (task.due_repeater ~= nil and task.due_repeater ~= "")
      or (task.sched_repeater ~= nil and task.sched_repeater ~= ""), nil
  end
  local pk, op, pv = nil, nil, nil
  for _, cand_op in ipairs({ "<=", ">=", "=", "<", ">" }) do
    local s, e = term:find(cand_op, 1, true)
    if s and s > 1 then
      local left = term:sub(1, s - 1)
      local right = term:sub(e + 1)
      if left:match("^[a-z]+$") and right ~= "" then
        pk, op, pv = left, cand_op, right
        break
      end
    end
  end
  if not pk then
    return nil, false
  end
  if pk == "prio" or pk == "priority" then
    local tr = prio_rank(task.priority)
    local pr = prio_rank(pv:upper())
    if pr == 4 and pv ~= "none" then return false, nil end
    if op == "=" then return tr == pr, nil
    elseif op == "<=" then return tr <= pr, nil
    elseif op == "<" then return tr < pr, nil
    elseif op == ">=" then return tr >= pr, nil
    elseif op == ">" then return tr > pr, nil end
  elseif pk == "state" then
    local st = (task.state or ""):lower()
    if op == "=" then return st == pv, nil end
    return false, nil
  elseif pk == "due" then
    if pv == "none" then return (task.due == nil or task.due == ""), nil end
    if op == "=" then return task.due == pv, nil
    elseif op == "<=" then return task.due ~= nil and task.due <= pv, nil
    elseif op == "<" then return task.due ~= nil and task.due < pv, nil
    elseif op == ">=" then return task.due ~= nil and task.due >= pv, nil
    elseif op == ">" then return task.due ~= nil and task.due > pv, nil end
  elseif pk == "sched" then
    if pv == "none" then return (task.sched == nil or task.sched == ""), nil end
    if op == "=" then return task.sched == pv, nil
    elseif op == "<=" then return task.sched ~= nil and task.sched <= pv, nil
    elseif op == "<" then return task.sched ~= nil and task.sched < pv, nil
    elseif op == ">=" then return task.sched ~= nil and task.sched >= pv, nil
    elseif op == ">" then return task.sched ~= nil and task.sched > pv, nil end
  elseif pk == "effort" then
    local _, want_sec = org_parser.parse_effort(pv)
    if not want_sec then return false, nil end
    local have_sec = effort_to_sec(task.effort)
    if have_sec <= 0 then return false, nil end
    if op == "=" then return have_sec == want_sec, nil
    elseif op == "<=" then return have_sec <= want_sec, nil
    elseif op == "<" then return have_sec < want_sec, nil
    elseif op == ">=" then return have_sec >= want_sec, nil
    elseif op == ">" then return have_sec > want_sec, nil end
  end
  return nil, false
end

--- Match Agenda filter tokens (OR=space, AND=comma, :tag, -:tag, -word, prio=/state=/effort=/due=/sched=/has:repeater).
function M.matches_agenda_filter(filter_q, hay, tags, task)
  local fq = vim.trim(filter_q or ""):lower():gsub("，", ","):gsub("%s*,%s*", ",")
  if fq == "" then
    return true
  end
  local hay_l = (hay or ""):lower()
  local has_any_clause = false

  local function eval_single_term(term)
    if term:sub(1, 1) == ":" then
      local tag_wants = {}
      for w in term:gmatch("[^:]+") do
        if w ~= "" then tag_wants[#tag_wants + 1] = w end
      end
      if #tag_wants == 0 then return true end
      for _, w in ipairs(tag_wants) do
        local found = false
        for _, tg in ipairs(tags or {}) do
          if tostring(tg):lower():find(w, 1, true) then
            found = true
            break
          end
        end
        if not found then return false end
      end
      return true
    end
    local pred_res = match_predicate(term, tags, task)
    if type(pred_res) == "boolean" then
      return pred_res
    end
    return hay_l:find(term, 1, true) ~= nil
  end

  for clause_str in fq:gmatch("%S+") do
    local terms = {}
    for term in clause_str:gmatch("[^,]+") do
      if term ~= "" then terms[#terms + 1] = term end
    end
    if #terms > 0 then
      has_any_clause = true
      local clause_ok = true
      for _, term in ipairs(terms) do
        local negated = false
        local check_term = term
        if term:sub(1, 1) == "-" and #term > 1 then
          negated = true
          check_term = term:sub(2)
        end
        local matched = eval_single_term(check_term)
        if negated then matched = not matched end
        if not matched then
          clause_ok = false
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

-- ---------------------------------------------------------------------------
-- Data Collection (uses ctx.get_indexed_file mtime/changedtick cache)
-- ---------------------------------------------------------------------------
local function collect_matching_entries(bufnr, scope, filter_q, opts)
  opts = opts or {}
  local ctx = get_ctx()
  local files = ctx.collect_source_files(bufnr)
  local today = org_parser.today_str(0)
  local fq = vim.trim(filter_q or ""):lower()
  local show_done_days = opts.show_done_days
  local entries = {}

  for _, f in ipairs(files) do
    if scope == "all" or scope == f.scope then
      local idx = ctx.get_indexed_file(f.path)
      if idx and idx.parsed then
        for _, t in ipairs(idx.parsed.tasks or {}) do
          local include = false
          if show_done_days then
            if t.state == "DONE" and t.done then
              local diff = org_parser.days_diff(t.done, today)
              if diff and diff >= -show_done_days and diff <= 0 then
                include = true
              end
            end
          else
            include = (t.state ~= "DONE" and t.state ~= "CANCEL")
          end
          if include then
            local hay = table.concat({
              f.rel, t.state or "", t.priority or "", t.title or "",
              table.concat(t.tags or {}, " "), t.due_raw or t.due or "",
              t.sched_raw or t.sched or "", t.effort or "",
            }, " "):lower()
            if M.matches_agenda_filter(fq, hay, t.tags, t) then
              entries[#entries + 1] = {
                task = t,
                expected = idx.lines,
                file = f.path,
                rel = f.rel,
                scope = f.scope,
                due_diff = t.due and org_parser.days_diff(t.due, today) or nil,
                sched_diff = t.sched and org_parser.days_diff(t.sched, today) or nil,
              }
            end
          end
        end
      end
    end
  end
  return entries, #files
end

local function sort_entries(list)
  table.sort(list, function(a, b)
    local da = a.due_diff or a.sched_diff or 9999
    local db = b.due_diff or b.sched_diff or 9999
    if da ~= db then return da < db end
    local pa, pb = prio_rank(a.task.priority), prio_rank(b.task.priority)
    if pa ~= pb then return pa < pb end
    return a.rel < b.rel
  end)
end

local function collect_agenda_groups(bufnr, scope, filter_q)
  local ctx = get_ctx()
  local horizon = ctx.agenda_days()
  local entries, file_cnt = collect_matching_entries(bufnr, scope, filter_q, {
    show_done_days = agenda_state.show_done_days,
  })
  local groups = { overdue = {}, today = {}, upcoming = {}, active = {}, backlog = {} }
  for _, entry in ipairs(entries) do
    local t = entry.task
    if agenda_state.show_done_days then
      groups.today[#groups.today + 1] = entry
    elseif (entry.due_diff and entry.due_diff < 0)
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
  for _, list in pairs(groups) do sort_entries(list) end
  return groups, entries, file_cnt
end

local function collect_archived_items(bufnr, scope, filter_q)
  local ctx = get_ctx()
  local gdir = ctx.org_dir()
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
  if ctx.include_repo() then
    local proot = ctx.project_root_for(bufnr, { exclude_org_dir = true })
    if proot then
      push_arch(platform.join(proot, "archive.md"), "project", proot)
    end
  end

  local fq = vim.trim(filter_q or ""):lower()
  local items = {}
  for _, af in ipairs(arch_files) do
    if scope == "all" or scope == af.scope then
      local lines = ctx.read_file_lines(af.path) or {}
      local parsed = org_parser.parse_lines(lines, af.path)
      for _, h in ipairs(parsed.headings or {}) do
        local raw = org_parser.task_line(lines, h.lnum)
        local arch_date = raw:match("@archived%((%d%d%d%d%-%d%d%-%d%d)%)")
        local src = raw:match("@src%(([^%)]+)%)")
        if arch_date or h.level >= 2 then
          local hay = table.concat({
            af.rel, h.state or "", h.title or "", table.concat(h.tags or {}, " "), src or "", arch_date or "",
          }, " "):lower()
          if M.matches_agenda_filter(fq, hay, h.tags, h) then
            local s, e = org_parser.subtree_range(lines, h.lnum)
            items[#items + 1] = {
              is_archived = true,
              expected = lines,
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
    if a.archived_date ~= b.archived_date then return a.archived_date > b.archived_date end
    return a.start_lnum > b.start_lnum
  end)
  return items, #arch_files
end

local function today_clock_sec()
  local ctx = get_ctx()
  if not ctx or not ctx.clock_today_sec then return 0 end
  return ctx.clock_today_sec() or 0
end

local function agenda_title_text()
  local label_map = {
    list = " Inkstone Org Agenda ",
    week = " Inkstone Org Agenda [WEEK] ",
    day = " Inkstone Org Agenda [DAY] ",
    archived = " Inkstone Org Agenda [ARCHIVED] ",
  }
  local base = label_map[agenda_state.view] or " Inkstone Org Agenda "
  if agenda_state.filter ~= "" then
    return base .. "· Filter: " .. agenda_state.filter .. " "
  end
  return base
end

-- ---------------------------------------------------------------------------
-- Content Rendering across 4 Views (list / week / day / archived)
-- ---------------------------------------------------------------------------
local function render_task_line(add_line, push_hl, row_map, it, prefix_badge, lines)
  local ctx = get_ctx()
  local t = it.task
  local scope_badge = it.scope == "project" and "[P]" or "[G]"
  local prio_str = t.priority and (" [#" .. t.priority .. "]") or ""
  local due_str = t.due and (" @due(" .. (t.due_raw or t.due) .. ")") or ""
  local sched_str = t.sched and (" @sched(" .. (t.sched_raw or t.sched) .. ")") or ""
  local eff_str = t.effort and (" @effort(" .. t.effort .. ")") or ""
  local date_str = due_str .. sched_str .. eff_str
  local tag_str = (#(t.tags or {}) > 0) and (" :" .. table.concat(t.tags, ":") .. ":") or ""
  local loc_str = string.format("%s:%d", it.rel, t.lnum)
  local clocked_s = ctx.is_clocked_task(it.file, t.lnum, t.title) and "  [CLK] 计时中" or ""
  local lead = prefix_badge and (prefix_badge .. " ") or ""
  local line = string.format("  %s%s %-6s%s %s%s%s%s  %s",
    lead, scope_badge, t.state, prio_str, t.title, date_str, tag_str, clocked_s, loc_str)
  local ir = add_line(line)
  row_map[#lines] = it

  local c = 2 + #lead
  if prefix_badge then
    push_hl(ir, 2, 2 + #prefix_badge, "InkstoneOrgToday")
  end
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
  if eff_str ~= "" then
    local es, ee = line:find(vim.trim(eff_str), 1, true)
    if es then push_hl(ir, es - 1, ee, "InkstoneOrgCookie") end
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

local function build_agenda_content()
  local ctx = get_ctx()
  local origin_buf = (agenda_state.origin_win and vim.api.nvim_win_is_valid(agenda_state.origin_win))
    and vim.api.nvim_win_get_buf(agenda_state.origin_win) or 0
  local lines = {}
  local row_map, empty_sections = {}, {}
  local hls = {}
  local today = org_parser.today_str(0)
  local anchor = agenda_state.anchor_date or today

  local function push_hl(row0, s, e, g)
    if e == -1 or e > s then hls[#hls + 1] = { row0, s, e, g } end
  end
  local function add_line(txt)
    local r0 = #lines
    lines[#lines + 1] = txt
    return r0
  end

  local view = agenda_state.view
  local is_arch = view == "archived"
  local header = is_arch
    and ("Inkstone Org Archive  |  " .. today)
    or ("Inkstone Org Agenda  |  " .. (view == "list" and today or (view:upper() .. " @ " .. anchor)))
  local r0 = add_line(header)
  push_hl(r0, 0, -1, is_arch and "InkstoneOrgDone" or "Title")
  r0 = add_line(string.rep("-", 84))
  push_hl(r0, 0, -1, "FloatBorder")

  local filter_display = agenda_state.filter ~= "" and agenda_state.filter or "(all)"
  local sync_st = org_sync.status()
  local file_cnt = 0

  local function emit_meta(extra_str)
    local meta = string.format(
      "View: %s | Scope: %s | Files: %d | Filter: %s | Sync: %s%s",
      view:upper(),
      agenda_state.scope:upper(),
      file_cnt,
      filter_display,
      sync_st.state,
      extra_str or ""
    )
    local mr = add_line(meta)
    push_hl(mr, 0, -1, "Comment")
    if is_arch then
      local ms, me = meta:find("ARCHIVED", 1, true)
      if ms then push_hl(mr, ms - 1, me, "InkstoneOrgDone") end
    end
    if agenda_state.filter ~= "" then
      local fs, fe = meta:find("Filter: " .. agenda_state.filter, 1, true)
      if fs then push_hl(mr, fs - 1, fe, "WarningMsg") end
    end
    add_line("")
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
        render_task_line(add_line, push_hl, row_map, it, nil, lines)
      end
    end
    add_line("")
  end

  if is_arch then
    local arch_items
    arch_items, file_cnt = collect_archived_items(origin_buf, agenda_state.scope, agenda_state.filter)
    emit_meta("")
    local hrow = add_line(string.format("Archived Items (%d)", #arch_items))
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

  if view == "week" then
    local entries
    entries, file_cnt = collect_matching_entries(origin_buf, agenda_state.scope, agenda_state.filter)
    local mon = week_monday(anchor)
    local overdue = {}
    local by_day = {}
    for d = 0, 6 do
      local ds = org_parser.shift_date_spec(mon, "d", d)
      by_day[ds] = {}
    end
    for _, it in ipairs(entries) do
      local t = it.task
      if (it.due_diff and it.due_diff < 0)
        or (it.sched_diff and it.sched_diff < 0 and not it.due_diff and t.state ~= "DOING") then
        overdue[#overdue + 1] = it
      end
      local placed = {}
      if t.sched and by_day[t.sched] then
        placed[t.sched] = (t.due and t.due ~= t.sched) and "[S]" or ""
      end
      if t.due and by_day[t.due] then
        if placed[t.due] then
          placed[t.due] = ""
        else
          placed[t.due] = (t.sched and t.sched ~= t.due) and "[D]" or ""
        end
      end
      for dstr, badge in pairs(placed) do
        local tm = (dstr == t.sched and t.sched_time) or (dstr == t.due and t.due_time) or nil
        by_day[dstr][#by_day[dstr] + 1] = { entry = it, badge = badge, time = tm }
      end
    end
    emit_meta(" | ClockedToday: " .. format_dur_compact(today_clock_sec()))
    if #overdue > 0 then
      sort_entries(overdue)
      render_section("● Overdue", "InkstoneOrgOverdue", overdue)
    end
    for d = 0, 6 do
      local ds = org_parser.shift_date_spec(mon, "d", d)
      local bucket = by_day[ds] or {}
      table.sort(bucket, function(a, b)
        local ta = a.time or "99:99"
        local tb = b.time or "99:99"
        if ta ~= tb then return ta < tb end
        return prio_rank(a.entry.task.priority) < prio_rank(b.entry.task.priority)
      end)
      local eff_sum = 0
      for _, b in ipairs(bucket) do eff_sum = eff_sum + effort_to_sec(b.entry.task.effort) end
      local is_today = ds == today
      local hdr = string.format("%s %s %s (%d%s)",
        is_today and ">" or "-",
        date_wday_short(ds),
        ds,
        #bucket,
        eff_sum > 0 and (" | Effort: " .. format_dur_compact(eff_sum)) or "")
      local hr = add_line(hdr)
      push_hl(hr, 0, -1, is_today and "InkstoneOrgToday" or "InkstoneOrgDate")
      if #bucket == 0 then
        local er = add_line("  (none)")
        empty_sections[#lines] = ds
        push_hl(er, 0, -1, "InkstoneOrgCancel")
      else
        for _, b in ipairs(bucket) do
          local prefix = nil
          if b.time and b.badge ~= "" then prefix = b.time .. " " .. b.badge
          elseif b.time then prefix = b.time
          elseif b.badge ~= "" then prefix = b.badge end
          render_task_line(add_line, push_hl, row_map, b.entry, prefix, lines)
        end
      end
      add_line("")
    end
    return lines, row_map, hls, empty_sections
  end

  if view == "day" then
    local entries
    entries, file_cnt = collect_matching_entries(origin_buf, agenda_state.scope, agenda_state.filter)
    local overdue, timed, allday = {}, {}, {}
    for _, it in ipairs(entries) do
      local t = it.task
      if (it.due_diff and it.due_diff < 0)
        or (it.sched_diff and it.sched_diff < 0 and not it.due_diff and t.state ~= "DOING") then
        overdue[#overdue + 1] = it
      end
      if t.sched == anchor or t.due == anchor then
        local tm = (t.sched == anchor and t.sched_time) or (t.due == anchor and t.due_time) or nil
        if tm then
          timed[#timed + 1] = { entry = it, time = tm }
        else
          allday[#allday + 1] = it
        end
      end
    end
    emit_meta(" | ClockedToday: " .. format_dur_compact(today_clock_sec()))
    if #overdue > 0 then
      sort_entries(overdue)
      render_section("● Overdue", "InkstoneOrgOverdue", overdue)
    end
    local hdr = add_line(string.format("Time Grid: %s (%s)", anchor, date_wday_short(anchor)))
    push_hl(hdr, 0, -1, anchor == today and "InkstoneOrgToday" or "Title")
    local now_hm = os.date("%H:%M")
    local now_placed = (anchor ~= today)
    table.sort(timed, function(a, b) return a.time < b.time end)
    local slots = { "08:00", "10:00", "12:00", "14:00", "16:00", "18:00", "20:00" }
    local ti = 1
    for si, slot in ipairs(slots) do
      local next_slot = slots[si + 1] or "24:00"
      if not now_placed and now_hm < slot then
        local nr = add_line(string.format("  --- NOW %s ---", now_hm))
        push_hl(nr, 0, -1, "InkstoneOrgToday")
        now_placed = true
      end
      local sr = add_line(string.format("  %s  ----------------", slot))
      push_hl(sr, 0, -1, "Comment")
      while ti <= #timed and timed[ti].time < next_slot do
        if not now_placed and now_hm <= timed[ti].time then
          local nr = add_line(string.format("  --- NOW %s ---", now_hm))
          push_hl(nr, 0, -1, "InkstoneOrgToday")
          now_placed = true
        end
        render_task_line(add_line, push_hl, row_map, timed[ti].entry, timed[ti].time, lines)
        ti = ti + 1
      end
    end
    while ti <= #timed do
      render_task_line(add_line, push_hl, row_map, timed[ti].entry, timed[ti].time, lines)
      ti = ti + 1
    end
    if not now_placed then
      local nr = add_line(string.format("  --- NOW %s ---", now_hm))
      push_hl(nr, 0, -1, "InkstoneOrgToday")
    end
    add_line("")
    sort_entries(allday)
    render_section("All-day", "InkstoneOrgDate", allday)
    return lines, row_map, hls, empty_sections
  end

  -- List view (default)
  local groups, entries
  groups, entries, file_cnt = collect_agenda_groups(origin_buf, agenda_state.scope, agenda_state.filter)
  local eff_total = 0
  for _, it in ipairs(entries) do eff_total = eff_total + effort_to_sec(it.task.effort) end
  local summary_extra = string.format(" | Tasks: %d | Overdue: %d | Effort: %s | Clocked: %s",
    #entries, #groups.overdue, format_dur_compact(eff_total), format_dur_compact(today_clock_sec()))
  emit_meta(agenda_state.show_done_days and (" | DoneWindow: " .. agenda_state.show_done_days .. "d") or summary_extra)

  if agenda_state.show_done_days then
    render_section(string.format("✓ Completed (%dd)", agenda_state.show_done_days), "InkstoneOrgDone", groups.today)
    return lines, row_map, hls, empty_sections
  end

  local grp = agenda_state.group_by or "default"
  if grp == "priority" then
    local buckets = { A = {}, B = {}, C = {}, N = {} }
    for _, it in ipairs(entries) do
      local k = it.task.priority or "N"
      buckets[k][#buckets[k] + 1] = it
    end
    for _, b in pairs(buckets) do sort_entries(b) end
    render_section("[#A] Priority A", "InkstoneOrgPrioA", buckets.A)
    render_section("[#B] Priority B", "InkstoneOrgPrioB", buckets.B)
    render_section("[#C] Priority C", "InkstoneOrgPrioC", buckets.C)
    render_section("No Priority", "InkstoneOrgTodo", buckets.N)
  elseif grp == "file" then
    local order, by_file = {}, {}
    for _, it in ipairs(entries) do
      if not by_file[it.rel] then by_file[it.rel] = {}; order[#order + 1] = it.rel end
      by_file[it.rel][#by_file[it.rel] + 1] = it
    end
    table.sort(order)
    for _, rel in ipairs(order) do
      sort_entries(by_file[rel])
      render_section(rel, "InkstoneOrgDate", by_file[rel])
    end
  elseif grp == "state" then
    local st_order = { "DOING", "WAIT", "TODO" }
    local by_st = { DOING = {}, WAIT = {}, TODO = {} }
    for _, it in ipairs(entries) do
      local k = by_st[it.task.state] and it.task.state or "TODO"
      by_st[k][#by_st[k] + 1] = it
    end
    for _, st in ipairs(st_order) do
      sort_entries(by_st[st])
      render_section(st, state_hl_for(st), by_st[st])
    end
  elseif grp == "tag" then
    local order, by_tag = {}, {}
    for _, it in ipairs(entries) do
      local tgs = it.task.tags or {}
      if #tgs == 0 then
        if not by_tag["(untagged)"] then by_tag["(untagged)"] = {}; order[#order + 1] = "(untagged)" end
        by_tag["(untagged)"][#by_tag["(untagged)"] + 1] = it
      else
        for _, tg in ipairs(tgs) do
          local key = ":" .. tg .. ":"
          if not by_tag[key] then by_tag[key] = {}; order[#order + 1] = key end
          by_tag[key][#by_tag[key] + 1] = it
        end
      end
    end
    table.sort(order)
    for _, k in ipairs(order) do
      sort_entries(by_tag[k])
      render_section(k, "InkstoneOrgTag", by_tag[k])
    end
  else
    -- `#43`: Place Active directly after Overdue.
    render_section("● Overdue", "InkstoneOrgOverdue", groups.overdue)
    render_section("! Active / High Priority", "InkstoneOrgDoing", groups.active)
    render_section("▸ Today", "InkstoneOrgToday", groups.today)
    render_section(string.format("▸ Upcoming (%dd)", ctx.agenda_days()), "InkstoneOrgDate", groups.upcoming)
    render_section("- Backlog", "InkstoneOrgTodo", groups.backlog)
  end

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
  if entry == nil then return end
  local s_row, e_row = row, row
  while s_row > 1 and agenda_state.rows[s_row - 1] == entry do s_row = s_row - 1 end
  local total = vim.api.nvim_buf_line_count(agenda_state.buf)
  while e_row < total and agenda_state.rows[e_row + 1] == entry do e_row = e_row + 1 end
  for r = s_row, e_row do
    pcall(vim.api.nvim_buf_set_extmark, agenda_state.buf, agenda_active_ns, r - 1, 0, {
      line_hl_group = "InkstonePanelActiveItem",
      priority = 50,
    })
  end
end

local function agenda_status_hints()
  local v = agenda_state.view
  if v == "archived" then
    return {
      label = "Org Archive",
      hints = {
        { "<CR>", "跳" }, { "u", "恢复" }, { "D", "删除" }, { "<Tab>", "返回" },
        { "K", "详情" }, { "/", "过滤" }, { "X", "清筛" }, { "q", "关" },
      },
    }
  end
  local hints = {
    { "<CR>", "跳" }, { "v", "视图" }, { "t", "状态" }, { "p", "优" },
    { "d/s", "日历" }, { "R", "Refile" }, { "S", "分组" }, { "V", "预设" },
    { "c", "捕获" }, { "e", "改标" }, { "I/O", "计时" }, { "u", "撤销" },
    { "a", "归档" }, { "<Tab>", "已归档" }, { "/", "过滤" }, { "q", "关" },
  }
  if v == "week" or v == "day" then
    table.insert(hints, 3, { "[/]/.", "翻期" })
  end
  return {
    label = v == "week" and "Agenda Week" or (v == "day" and "Agenda Day" or "Org Agenda"),
    hints = hints,
  }
end

local function refresh_agenda(opts)
  opts = opts or {}
  if not agenda_state.buf or not vim.api.nvim_buf_is_valid(agenda_state.buf) then return end
  local cur = (agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win))
    and vim.api.nvim_win_get_cursor(agenda_state.win)[1] or 1
  local preferred = not opts.restore_view and not opts.reset_cursor and agenda_state.nav and agenda_state.nav.selected()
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
    if agenda_state.nav then
      agenda_state.nav.refresh(row_map, preferred, empty_sections)
    end
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui then ui.update_scrollbar(agenda_state.win) end
  end
  update_agenda_active_hl()
  pcall(vim.cmd, "redrawstatus")
end

-- ---------------------------------------------------------------------------
-- Detail Preview Float (K / auto on overflow)
-- ---------------------------------------------------------------------------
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

local function extract_task_detail_body(entry, titles)
  local ctx = get_ctx()
  if not entry or not entry.file then return {}, nil, "" end
  local file_lines = ctx.read_file_lines(entry.file)
  if not file_lines or #file_lines == 0 then return {}, nil, "" end
  local body = {}
  local parent_heading = nil
  local start_l = entry.is_archived and (entry.start_lnum or 1) or (entry.task and entry.task.lnum or 1)
  local raw_first, last, tail = org_parser.task_line(file_lines, start_l)
  if last > start_l then
    titles[1] = titles[1]:gsub("%s*@clock%b()", ""):gsub("%s*@effort%b()", ""):gsub("%s*@src%b()", ""):gsub("%s*@src_line%b()", "")
    for i = start_l + 1, last do
      titles[#titles] = titles[#titles]:gsub("%s*\\%s*$", "")
      titles[#titles + 1] = vim.trim(i == last and tail or file_lines[i])
    end
  end

  if entry.is_archived then
    local s = entry.start_lnum or start_l
    local e = math.min(#file_lines, entry.end_lnum or s)
    for i = last + 1, e do body[#body + 1] = file_lines[i] end
  elseif entry.task and entry.task.kind == "heading" then
    local s, e = org_parser.subtree_range(file_lines, entry.task.lnum)
    local ss = s or entry.task.lnum
    local ee = e or ss
    for i = last + 1, ee do body[#body + 1] = file_lines[i] end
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
        for _, bl in ipairs(pending_blanks) do body[#body + 1] = bl end
        pending_blanks = {}
        body[#body + 1] = l
      else
        break
      end
    end
  end

  while #body > 0 and vim.trim(body[1]) == "" do table.remove(body, 1) end
  while #body > 0 and vim.trim(body[#body]) == "" do table.remove(body) end
  return body, parent_heading, raw_first
end

local function show_agenda_preview(force)
  local ctx = get_ctx()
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
  local clocked = (not entry.is_archived) and ctx.is_clocked_task(entry.file, t.lnum, t.title)
  local clock_tag = raw_first:match("@clock%(([^%)]+)%)")
  local done_tag = raw_first:match("@done%(([^%)]+)%)") or t.done
  local arch_tag = raw_first:match("@archived%(([^%)]+)%)") or entry.archived_date
  local src_tag = raw_first:match("@src%(([^%)]+)%)") or entry.src

  local plines, phls = {}, {}
  local function add_p(txt, hl, col_e)
    local r0 = #plines
    plines[#plines + 1] = txt
    if hl then phls[#phls + 1] = { r0, 0, col_e or -1, hl } end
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
  if t.due then meta_parts[#meta_parts + 1] = "@due(" .. (t.due_raw or t.due) .. ")" end
  if t.sched then meta_parts[#meta_parts + 1] = "@sched(" .. (t.sched_raw or t.sched) .. ")" end
  if t.effort and t.effort ~= "" then meta_parts[#meta_parts + 1] = "@effort(" .. t.effort .. ")" end
  if done_tag and done_tag ~= "" then meta_parts[#meta_parts + 1] = "@done(" .. done_tag .. ")" end
  if clock_tag and clock_tag ~= "" then meta_parts[#meta_parts + 1] = "@clock(" .. clock_tag .. ")" end
  if arch_tag and arch_tag ~= "" then meta_parts[#meta_parts + 1] = "@archived(" .. arch_tag .. ")" end
  if src_tag and src_tag ~= "" then meta_parts[#meta_parts + 1] = "@src(" .. src_tag .. ")" end
  if t.tags and #t.tags > 0 then meta_parts[#meta_parts + 1] = ":" .. table.concat(t.tags, ":") .. ":" end
  if #meta_parts > 0 then add_p(table.concat(meta_parts, "  "), "InkstoneOrgDate") end
  if parent_heading and parent_heading ~= "" then add_p("所属: " .. parent_heading, "Comment") end

  if #body > 0 then
    local max_body_lines = 120
    add_p(string.rep("-", 24), "FloatBorder")
    local visible = vim.list_slice(body, 1, max_body_lines)
    local parsed = org_parser.parse_lines(visible, entry.file)
    local groups = {}
    for _, heading in ipairs(parsed.headings) do
      if not heading.state then groups[heading.lnum] = "InkstoneOrgDoing" end
    end
    for _, task in ipairs(parsed.tasks) do
      local group = state_hl_for(task.state)
      for r = task.lnum, org_parser.task_title_end(visible, task.lnum) do groups[r] = group end
    end
    for r, line in ipairs(visible) do add_p(line, groups[r]) end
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

-- ---------------------------------------------------------------------------
-- Mutations, Undo & Cross-File Refile
-- ---------------------------------------------------------------------------
local function still_selected(entry)
  local win = agenda_state.win
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == agenda_state.buf
    and agenda_state.rows[vim.api.nvim_win_get_cursor(win)[1]] == entry then return true end
  vim.notify("[Org] 选择已变化，请重新选择后重试", vim.log.levels.WARN)
  return false
end

local function mutate_agenda_item(entry, fn)
  local ctx = get_ctx()
  if not still_selected(entry) then return nil end
  local lines, loaded_b = ctx.read_file_lines(entry.file)
  if not lines or not vim.deep_equal(lines, entry.expected) then
    vim.notify("[Org] 任务已变化，请刷新后重试", vim.log.levels.WARN)
    refresh_agenda()
    return nil
  end
  local orig_lines = entry.expected
  local changed, extra = fn(lines, entry.task.lnum, entry, loaded_b)
  if changed then
    local updated = org_parser.update_cookies(lines, {
      skip_lnum = entry.task.lnum,
      changed_lnums = { [entry.task.lnum] = true },
    })
    if ctx.auto_clock_out_if_done then
      local force_ln = (type(extra) == "table" and extra.repeated) and entry.task.lnum or nil
      local _, clocked_lines = ctx.auto_clock_out_if_done(entry.file, updated, loaded_b, {
        in_place_only = true,
        force_lnum = force_ln,
      })
      updated = clocked_lines
    end
    if not ctx.persist_lines(entry.file, updated) then return nil end
    local diffs = {}
    for i = 1, math.max(#orig_lines, #updated) do
      if orig_lines[i] ~= updated[i] then
        diffs[#diffs + 1] = { lnum = i, before = orig_lines[i], after = updated[i] }
      end
    end
    agenda_state.undo_stack[#agenda_state.undo_stack + 1] = { kind = "edit", file = entry.file, diffs = diffs }
    if #agenda_state.undo_stack > 30 then table.remove(agenda_state.undo_stack, 1) end
    if loaded_b then ctx.refresh_buf_decorations(loaded_b) end
    refresh_agenda()
    return entry
  end
  return nil
end

local function agenda_undo_last()
  local ctx = get_ctx()
  local snap = agenda_state.undo_stack[#agenda_state.undo_stack]
  if not snap then
    vim.notify("[Org] No agenda change to undo.", vim.log.levels.INFO)
    return false
  end
  if snap.kind == "refile" then
    local ok, err = ctx.undo_move(snap)
    if not ok then
      vim.notify("[Org] 无法撤销 Refile: " .. err, vim.log.levels.ERROR)
      return false
    end
    table.remove(agenda_state.undo_stack)
    local b1 = ctx.find_loaded_buf(snap.src_path)
    local b2 = ctx.find_loaded_buf(snap.dst_path)
    if b1 then ctx.refresh_buf_decorations(b1) end
    if b2 and b2 ~= b1 then ctx.refresh_buf_decorations(b2) end
    refresh_agenda()
    vim.notify("[Org] 已撤销最近一次 Refile", vim.log.levels.INFO)
    return true
  end
  local lines, loaded_b = ctx.read_file_lines(snap.file)
  if not lines or type(snap.diffs) ~= "table" then return false end
  for _, d in ipairs(snap.diffs) do
    if lines[d.lnum] ~= d.after then return false end
  end
  for _, d in ipairs(snap.diffs) do
    lines[d.lnum] = d.before
  end
  if not ctx.persist_lines(snap.file, lines) then return false end
  table.remove(agenda_state.undo_stack)
  if loaded_b then ctx.refresh_buf_decorations(loaded_b) end
  refresh_agenda()
  vim.notify("[Org] Undid last agenda edit.", vim.log.levels.INFO)
  return true
end

--- Open Picker + ui.confirm to refile a heading or checkbox subtree to any target file/heading.
function M.refile_task(ctx, src_spec, on_done)
  local targets = ctx.collect_refile_targets(0, src_spec)
  if #targets == 0 then
    vim.notify("[Org] 没有可用的 Refile 目标位置", vim.log.levels.INFO)
    return false
  end
  local ok_p, picker = pcall(require, "inkstone.plugins.picker")
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if not ok_p or not ok_ui then return false end
  local items = {}
  for _, t in ipairs(targets) do
    items[#items + 1] = {
      text = t.label,
      path = t.file,
      lnum = t.heading_lnum or 1,
      target = t,
    }
  end
  local line_cnt = math.max(1, (src_spec.end_lnum or src_spec.start_lnum) - src_spec.start_lnum + 1)
  picker.open({
    items = items,
    title = "Refile -> 目标位置",
    on_choice = function(item)
      if not item or not item.target then return end
      local dst = item.target
      ui.confirm(
        string.format("将「%s」(%d 行) 移动至 %s？", tostring(src_spec.title or "任务"), line_cnt, dst.label),
        {
          confirm_label = "确认 Refile",
          cancel_label = "取消",
          cancel_msg = "[Org] 已取消 Refile",
          danger = true,
        },
        function(confirmed)
          if not confirmed then return end
          local ok, rec_or_err = ctx.move_subtree_tx(src_spec, dst)
          if not ok then
            vim.notify("[Org] Refile 失败: " .. tostring(rec_or_err), vim.log.levels.ERROR)
            return
          end
          vim.notify("[Org] 已 Refile 至 " .. dst.label, vim.log.levels.INFO)
          agenda_state.undo_stack[#agenda_state.undo_stack + 1] = rec_or_err
          if #agenda_state.undo_stack > 30 then table.remove(agenda_state.undo_stack, 1) end
          if type(on_done) == "function" then on_done(rec_or_err, dst) end
        end
      )
    end,
  })
  return true
end

-- ---------------------------------------------------------------------------
-- Open Agenda Dashboard
-- ---------------------------------------------------------------------------
function M.open(ctx, opts)
  opts = opts or {}
  agenda_state.ctx = ctx
  if agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win) then
    pcall(vim.api.nvim_win_close, agenda_state.win, true)
  end
  agenda_state.origin_win = vim.api.nvim_get_current_win()
  agenda_state.view_state = {}
  agenda_state.show_done_days = nil
  agenda_state.anchor_date = opts.anchor_date or org_parser.today_str(0)
  if opts.scope then agenda_state.scope = opts.scope end
  if opts.group_by then agenda_state.group_by = opts.group_by else agenda_state.group_by = "default" end
  if opts.view then
    set_view(opts.view)
  elseif opts.mode == "archived" then
    set_view("archived")
  else
    set_view("list")
  end
  if opts.filter ~= nil then agenda_state.filter = opts.filter end

  local lines, row_map, hls, empty_sections = build_agenda_content()
  agenda_state.rows = row_map
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if not ok_ui then return end
  local buf, win = ui.float_win(lines, {
    title = agenda_title_text(),
    filetype = "inkstone_help",
    width = math.min(math.max(84, vim.o.columns - 8), 128),
    height = math.min(math.max(16, #lines + 2), math.floor(vim.o.lines * 0.82)),
    cursorline = false,
    status_hints = agenda_status_hints(),
  })
  agenda_state.buf = buf
  agenda_state.win = win
  agenda_state.nav = ui.attach_item_navigation(buf, win, function(it)
    return it.file .. ":" .. (it.start_lnum or it.task.lnum)
  end)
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
  local function switch_view(target)
    close_agenda_preview()
    if win and vim.api.nvim_win_is_valid(win) then
      local saved = nil
      pcall(vim.api.nvim_win_call, win, function() saved = vim.fn.winsaveview() end)
      if saved then agenda_state.view_state[agenda_state.view] = saved end
    end
    set_view(target)
    local next_saved = agenda_state.view_state[agenda_state.view]
    refresh_agenda({ restore_view = next_saved, reset_cursor = next_saved == nil })
  end

  vim.keymap.set("n", "v", function()
    if agenda_state.view == "list" then switch_view("week")
    elseif agenda_state.view == "week" then switch_view("day")
    else switch_view("list") end
  end, o)
  vim.keymap.set("n", "1", function() switch_view("list") end, o)
  vim.keymap.set("n", "2", function() switch_view("week") end, o)
  vim.keymap.set("n", "3", function() switch_view("day") end, o)
  vim.keymap.set("n", "4", function() switch_view("archived") end, o)
  vim.keymap.set("n", "<Tab>", function()
    if agenda_state.view == "archived" then
      switch_view(agenda_state.prev_view or "list")
    else
      switch_view("archived")
    end
  end, o)
  vim.keymap.set("n", "[", function()
    if agenda_state.view == "week" then
      agenda_state.anchor_date = org_parser.shift_date_spec(agenda_state.anchor_date or org_parser.today_str(0), "d", -7)
      refresh_agenda({ reset_cursor = true })
    elseif agenda_state.view == "day" then
      agenda_state.anchor_date = org_parser.shift_date_spec(agenda_state.anchor_date or org_parser.today_str(0), "d", -1)
      refresh_agenda({ reset_cursor = true })
    end
  end, o)
  vim.keymap.set("n", "]", function()
    if agenda_state.view == "week" then
      agenda_state.anchor_date = org_parser.shift_date_spec(agenda_state.anchor_date or org_parser.today_str(0), "d", 7)
      refresh_agenda({ reset_cursor = true })
    elseif agenda_state.view == "day" then
      agenda_state.anchor_date = org_parser.shift_date_spec(agenda_state.anchor_date or org_parser.today_str(0), "d", 1)
      refresh_agenda({ reset_cursor = true })
    end
  end, o)
  vim.keymap.set("n", ".", function()
    if agenda_state.view == "week" or agenda_state.view == "day" then
      agenda_state.anchor_date = org_parser.today_str(0)
      refresh_agenda({ reset_cursor = true })
    end
  end, o)
  vim.keymap.set("n", "S", function()
    ui.choose("Agenda 分组/排序方式", {
      { id = "cancel", label = "取消" },
      { id = "default", label = "默认 (日期分区)" },
      { id = "priority", label = "按优先级 (#A-#C)" },
      { id = "file", label = "按文件/项目" },
      { id = "state", label = "按状态 (DOING/WAIT/TODO)" },
      { id = "tag", label = "按标签 (:tag:)" },
    }, { cancel_id = "cancel" }, function(id)
      if not id or id == "cancel" then return end
      agenda_state.group_by = id
      agenda_state.show_done_days = nil
      set_view("list")
      refresh_agenda({ reset_cursor = true })
    end)
  end, o)
  vim.keymap.set("n", "V", function()
    local choices = { { id = "cancel", label = "取消" } }
    local map = {}
    for _, p in ipairs(BUILTIN_PRESETS) do
      choices[#choices + 1] = { id = p.id, label = p.name }
      map[p.id] = p
    end
    local user_views = vim.g.inkstone_org_agenda_views
    if type(user_views) == "table" then
      for i, uv in ipairs(user_views) do
        if type(uv) == "table" and uv.name then
          local id = "user_" .. i
          choices[#choices + 1] = { id = id, label = "[自定义] " .. tostring(uv.name) }
          map[id] = uv
        end
      end
    end
    ui.choose("Agenda 视图预设", choices, { cancel_id = "cancel" }, function(id)
      local p = id and map[id] or nil
      if not p then return end
      agenda_state.scope = p.scope or "all"
      agenda_state.filter = p.filter or ""
      agenda_state.group_by = p.group_by or "default"
      agenda_state.show_done_days = p.show_done_days
      set_view(p.view or "list")
      refresh_agenda({ reset_cursor = true })
    end)
  end, o)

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
    local lines_cur = ctx.read_file_lines(entry.file)
    if not lines_cur or not lines_cur[entry.task.lnum] then return end
    local cur_tl = org_parser.task_line(lines_cur, entry.task.lnum)
    local nl, ch, next_state, rep_info = org_parser.cycle_todo_line(cur_tl)
    if not ch then return end
    local parsed_next = org_parser.parse_lines({ nl }, entry.file).tasks[1]
    local is_rep = rep_info and rep_info.repeated == true
    if ctx.enforce_dependencies() and ((parsed_next and parsed_next.state == "DONE") or is_rep) then
      local open_n = org_parser.incomplete_children_count(lines_cur, entry.task.lnum)
      if open_n > 0 then
        vim.notify(string.format("[Org] 还有 %d 个未完成子任务，无法将父任务标记为 DONE（请先完成或取消子任务）", open_n), vim.log.levels.WARN)
        return
      end
    end
    local confirm_msg
    if is_rep then
      confirm_msg = string.format("将周期任务「%s」标为完成并顺延至 %s？",
        tostring(entry.task.title or ""), rep_info.due or rep_info.sched or "下一次")
    else
      local next_lbl = (next_state and next_state ~= "") and next_state or "无状态"
      confirm_msg = string.format("将任务「%s」状态切换为 %s？", tostring(entry.task.title or ""), next_lbl)
    end
    ui.confirm(confirm_msg, {
      confirm_label = "确认切换", cancel_label = "取消", cancel_msg = "[Org] 已取消切换状态",
    }, function(confirmed)
      if not confirmed then return end
      mutate_agenda_item(entry, function(ls, lnum)
        local ok, _, meta = org_parser.edit_task(ls, lnum, org_parser.cycle_todo_line)
        if ok and meta and meta.repeated then
          vim.schedule(function()
            vim.notify("[Org] 周期任务已完成，已顺延至 " .. (meta.due or meta.sched or ""), vim.log.levels.INFO)
          end)
        end
        return ok, meta
      end)
    end)
  end, o)
  vim.keymap.set("n", "p", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task or agenda_state.mode == "archived" then return end
    local lines_cur = ctx.read_file_lines(entry.file)
    if not lines_cur or not lines_cur[entry.task.lnum] then return end
    local nl, ch = org_parser.cycle_priority_line(lines_cur[entry.task.lnum])
    if not ch then return end
    local parsed_next = org_parser.parse_lines({ nl }, entry.file).tasks[1]
    local next_lbl = (parsed_next and parsed_next.priority and parsed_next.priority ~= "") and ("#" .. parsed_next.priority) or "无优先级"
    ui.confirm(string.format("将任务「%s」优先级切换为 %s？", tostring(entry.task.title or ""), next_lbl), {
      confirm_label = "确认切换", cancel_label = "取消", cancel_msg = "[Org] 已取消切换优先级",
    }, function(confirmed)
      if not confirmed then return end
      mutate_agenda_item(entry, function(ls, lnum)
        local nline, changed = org_parser.cycle_priority_line(ls[lnum])
        if changed then ls[lnum] = nline end
        return changed
      end)
    end)
  end, o)
  vim.keymap.set("n", "d", function()
    if agenda_state.mode == "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry then return end
    local function commit_d(val)
      if val == nil then return end
      local resolved, err = org_parser.resolve_date_input(val)
      if err then vim.notify("[Org] " .. err, vim.log.levels.WARN); return end
      mutate_agenda_item(entry, function(ls, lnum)
        if not org_parser.edit_task(ls, lnum, function(line)
          return org_parser.set_date_on_line(line, "due", resolved)
        end) then return false end
        local nl = org_parser.task_line(ls, lnum)
        local due_sp = org_parser.extract_date_attr(nl, "due")
        local sched_sp = org_parser.extract_date_attr(nl, "sched")
        local ok_order, order_msg = ctx.check_sched_vs_due(due_sp and due_sp.raw, sched_sp and sched_sp.raw)
        if not ok_order then
          vim.schedule(function() pcall(vim.api.nvim_echo, { { "[Org] " .. order_msg, "ErrorMsg" } }, true, {}) end)
        end
        return true
      end)
    end
    ctx.open_date_picker(
      "Deadline (today/mon/sep 15/w39/+2w [HH:MM] [+1w]): ",
      entry.task.due_raw or entry.task.due or org_parser.today_str(0),
      commit_d,
      { kind = "due", other_date = entry.task.sched_raw or entry.task.sched }
    )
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
      mutate_agenda_item(entry, function(ls, lnum)
        if not org_parser.edit_task(ls, lnum, function(line)
          return org_parser.set_date_on_line(line, "sched", resolved)
        end) then return false end
        local nl = org_parser.task_line(ls, lnum)
        local due_sp = org_parser.extract_date_attr(nl, "due")
        local sched_sp = org_parser.extract_date_attr(nl, "sched")
        local ok_order, order_msg = ctx.check_sched_vs_due(due_sp and due_sp.raw, sched_sp and sched_sp.raw)
        if not ok_order then
          vim.schedule(function() pcall(vim.api.nvim_echo, { { "[Org] " .. order_msg, "ErrorMsg" } }, true, {}) end)
        end
        return true
      end)
    end
    ctx.open_date_picker(
      "Schedule (today/mon/sep 15/w39/+2w [HH:MM] [+1w]): ",
      entry.task.sched_raw or entry.task.sched or org_parser.today_str(0),
      commit_s,
      { kind = "sched", other_date = entry.task.due_raw or entry.task.due }
    )
  end, o)
  vim.keymap.set("n", "e", function()
    if agenda_state.mode == "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task then return end
    vim.ui.input({ prompt = "编辑任务标题: ", default = entry.task.title or "" }, function(val)
      if val == nil then return end
      local clean = vim.trim(val)
      if clean == "" or clean == entry.task.title then return end
      ui.confirm(string.format("将标题修改为「%s」？", clean), {
        confirm_label = "确认修改", cancel_label = "取消", cancel_msg = "[Org] 已取消编辑标题",
      }, function(confirmed)
        if not confirmed then return end
        mutate_agenda_item(entry, function(ls, lnum)
          local ok = org_parser.edit_task(ls, lnum, function(line)
            local old_t = entry.task.title or ""
            if old_t ~= "" then
              local s, e = line:find(old_t, 1, true)
              if s then return line:sub(1, s - 1) .. clean .. line:sub(e + 1), true end
            end
            return line, false
          end)
          return ok
        end)
      end)
    end)
  end, o)
  vim.keymap.set("n", "R", function()
    if agenda_state.mode == "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task then return end
    local lines_cur = ctx.read_file_lines(entry.file)
    if not lines_cur or not lines_cur[entry.task.lnum] then return end
    if not vim.deep_equal(lines_cur, entry.expected) then
      refresh_agenda()
      return
    end
    local s, e
    if entry.task.kind == "heading" then
      s, e = org_parser.subtree_range(lines_cur, entry.task.lnum)
    else
      s, e = org_parser.list_subtree_range(lines_cur, entry.task.lnum)
    end
    if not s or not e then return end
    M.refile_task(ctx, {
      file = entry.file, expected = lines_cur, start_lnum = s, end_lnum = e, kind = entry.task.kind, title = entry.task.title,
    }, function()
      refresh_agenda()
    end)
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
  if type(ui.attach_preview_scroll) == "function" then
    ui.attach_preview_scroll(buf, function() return agenda_state.preview_win end, close_agenda_preview)
  end
  vim.keymap.set("n", "I", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.task or agenda_state.mode == "archived" then return end
    ui.confirm(string.format("开始为「%s」计时打卡？", tostring(entry.task.title or "")), {
      confirm_label = "确认开始", cancel_label = "取消", cancel_msg = "[Org] 已取消计时打卡",
    }, function(confirmed)
      if not confirmed then return end
      ctx.clock_in_entry(entry)
      refresh_agenda()
    end)
  end, o)
  vim.keymap.set("n", "O", function()
    if not ctx.active_clock() then
      ctx.clock_out(false)
      refresh_agenda()
      return
    end
    ui.confirm("结束当前任务计时打卡？", {
      confirm_label = "确认结束", cancel_label = "取消", cancel_msg = "[Org] 继续计时",
    }, function(confirmed)
      if not confirmed then return end
      ctx.clock_out(false)
      refresh_agenda()
    end)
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
    local lines_chk = ctx.read_file_lines(entry.file)
    local s_chk, e_chk = nil, nil
    if lines_chk and lines_chk[entry.task.lnum] then
      s_chk, e_chk = org_parser.subtree_range(lines_chk, entry.task.lnum)
    end
    local line_cnt = (s_chk and e_chk) and (e_chk - s_chk + 1) or 1
    ui.confirm(string.format("归档子任务树 '%s'（共 %d 行）？", tostring(entry.task.title or ""), line_cnt), {
      confirm_label = "确认归档", cancel_label = "取消",
      cancel_msg = "[Org] 已取消归档",
      danger = true,
    }, function(confirmed)
      if not confirmed or not still_selected(entry) then return end
      local ls, loaded_b = ctx.read_file_lines(entry.file)
      if not ls or not vim.deep_equal(ls, entry.expected) then
        vim.notify("[Org] 任务已变化，请刷新后再归档", vim.log.levels.WARN)
        refresh_agenda()
        return
      end
      local s, e = org_parser.subtree_range(ls, entry.task.lnum)
      if not s then return end
      if not ctx.archive_block_from_file(entry.file, ls, s, e, loaded_b) then return end
      refresh_agenda()
    end)
  end, o)
  vim.keymap.set("n", "X", function()
    agenda_state.filter = ""
    agenda_state.show_done_days = nil
    refresh_agenda()
  end, o)
  vim.keymap.set("n", "u", function()
    if agenda_state.mode ~= "archived" then
      if #agenda_state.undo_stack == 0 then
        vim.notify("[Org] No agenda change to undo.", vim.log.levels.INFO)
        return
      end
      local snap = agenda_state.undo_stack[#agenda_state.undo_stack]
      ui.confirm("撤销上一次 Agenda 修改？", {
        confirm_label = "确认撤销", cancel_label = "取消", cancel_msg = "[Org] 已取消撤销", danger = true,
      }, function(confirmed)
        if confirmed and agenda_state.win == win and agenda_state.undo_stack[#agenda_state.undo_stack] == snap then
          agenda_undo_last()
        end
      end)
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.is_archived then return end
    ui.confirm(string.format("撤销归档并恢复「%s」？", tostring(entry.task and entry.task.title or "")), {
      confirm_label = "确认恢复", cancel_label = "取消", cancel_msg = "[Org] 已取消恢复", danger = true,
    }, function(confirmed)
      if not confirmed or not still_selected(entry) then return end
      if ctx.restore_archived_entry(entry) then refresh_agenda() end
    end)
  end, o)
  vim.keymap.set("n", "D", function()
    if agenda_state.mode ~= "archived" then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local entry = agenda_state.rows[row]
    if not entry or not entry.is_archived then return end
    ui.confirm("永久删除该归档记录？", {
      confirm_label = "确认删除", cancel_label = "取消",
      cancel_msg = "[Org] 已取消删除归档记录", danger = true,
    }, function(confirmed)
      if not confirmed or not still_selected(entry) then return end
      local arch_lines = vim.deepcopy(entry.expected)
      local s, e = entry.start_lnum, math.min(#arch_lines, entry.end_lnum)
      for i = e, s, -1 do table.remove(arch_lines, i) end
      local ok, err = ctx.replace_lines(entry.file, entry.expected, arch_lines)
      if ok then vim.notify("[Org] 已永久删除归档记录", vim.log.levels.INFO)
      else vim.notify("[Org] 删除失败: " .. tostring(err), vim.log.levels.WARN) end
      refresh_agenda()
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
      if pref == nil then return end
      local before = left:sub(1, #left - #pref - 1)
      local used = {}
      for t in before:gmatch(":([%w_%-]+)") do used[t:lower()] = true end
      local matches, matches_unused = {}, {}
      local lp = pref:lower()
      for _, tg in ipairs(ctx.collect_all_tags(0)) do
        local tl = tg:lower()
        if lp == "" or tl:sub(1, #lp) == lp then
          matches[#matches + 1] = tg
          if not used[tl] then matches_unused[#matches_unused + 1] = tg end
        end
      end
      local cands = #matches_unused > 0 and matches_unused or matches
      if #cands == 0 then return end
      if not is_auto and #cands == 1 then
        local new_left = before .. ":" .. cands[1]
        vim.api.nvim_buf_set_lines(inp_buf, 0, -1, false, { new_left .. right })
        pcall(vim.api.nvim_win_set_cursor, inp_win, { 1, #new_left })
        return
      end
      local pitems = {}
      for _, tg in ipairs(cands) do
        pitems[#pitems + 1] = { word = tg, abbr = ":" .. tg, kind = "[Tag]" }
      end
      pcall(vim.fn.complete, #left - #pref + 1, pitems)
    end
    vim.ui.input({
      prompt = "Agenda filter (空格=OR 逗号=AND :标签 -:排除 prio=A state=WAIT effort<=1h): ",
      default = agenda_state.filter,
      on_tab = function(inp_buf, inp_win, cur) complete_agenda_tags(inp_buf, inp_win, cur, false) end,
      on_change = function(inp_buf, inp_win, cur) complete_agenda_tags(inp_buf, inp_win, cur, true) end,
    }, function(val)
      if val ~= nil then agenda_state.filter = vim.trim(val) end
      if agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win) then
        vim.api.nvim_set_current_win(agenda_state.win)
        refresh_agenda()
      end
    end)
  end, o)
  vim.keymap.set("n", "c", function()
    ctx.open_capture({ on_saved = function() refresh_agenda() end })
  end, o)
  vim.keymap.set("n", "<C-s>", function()
    org_sync.confirm_sync(ctx.org_dir(), function() refresh_agenda() end)
  end, o)
  vim.keymap.set("n", "r", refresh_agenda, o)
end

function M.refresh()
  refresh_agenda()
end

function M.teardown()
  agenda_state.undo_stack = {}
  close_agenda_preview()
  if agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win) then
    pcall(vim.api.nvim_win_close, agenda_state.win, true)
  end
  agenda_state.win = nil
  agenda_state.buf = nil
end

M._ns = agenda_ns
M._active_ns = agenda_active_ns
M._buf = function() return (agenda_state.buf and vim.api.nvim_buf_is_valid(agenda_state.buf)) and agenda_state.buf or nil end
M._win = function() return (agenda_state.win and vim.api.nvim_win_is_valid(agenda_state.win)) and agenda_state.win or nil end
M._mode = function() return agenda_state.mode end
M._view = function() return agenda_state.view end
M._filter = function() return agenda_state.filter end
M._preview_win = function() return (agenda_state.preview_win and vim.api.nvim_win_is_valid(agenda_state.preview_win)) and agenda_state.preview_win or nil end
M._undo_count = function() return #agenda_state.undo_stack end
M._state = function() return agenda_state end

return M
