-- Stateless pure-Lua parser & structural transform engine for Org-flavored Markdown.
-- Zero external dependencies; fenced-code-aware and CJK display-width safe.
local M = {}

local HEADING_STATES = { "TODO", "DOING", "WAIT", "DONE", "CANCEL" }
local HEADING_STATE_SET = {
  TODO = true,
  DOING = true,
  WAIT = true,
  DONE = true,
  CANCEL = true,
}

local CHECKBOX_TO_STATE = {
  [" "] = "TODO",
  ["/"] = "DOING",
  ["x"] = "DONE",
  ["X"] = "DONE",
  ["-"] = "CANCEL",
}

local CHECKBOX_CYCLE = {
  [" "] = "/",
  ["/"] = "x",
  ["x"] = "-",
  ["X"] = "-",
  ["-"] = " ",
}

local PRIO_CYCLE = {
  A = "B",
  B = "C",
  C = nil,
}

function M.today_str(offset_days)
  local now = os.time() + (tonumber(offset_days) or 0) * 86400
  return os.date("%Y-%m-%d", now)
end

---@param str string|nil
---@return integer|nil epoch_midnight
function M.parse_date(str)
  if type(str) ~= "string" then
    return nil
  end
  local y, m, d = str:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then
    return nil
  end
  local yn, mn, dn = tonumber(y), tonumber(m), tonumber(d)
  if mn < 1 or mn > 12 or dn < 1 or dn > 31 then
    return nil
  end
  local ok, stamp = pcall(os.time, { year = yn, month = mn, day = dn, hour = 12 })
  if ok and stamp and os.date("%Y-%m-%d", stamp) == str then return stamp end
end

--- Resolve user date input: "today", "tomorrow", "+Nd", "+Nw", "YYYY-MM-DD", or "" (clear).
---@param input string|nil
---@return string|nil resolved (empty string means clear), string|nil err
function M.resolve_date_input(input)
  if input == nil then
    return nil, "empty"
  end
  local s = vim.trim(tostring(input)):lower()
  if s == "" or s == "clear" or s == "none" then
    return "", nil
  end
  if s == "today" or s == "0" then
    return M.today_str(0), nil
  end
  if s == "tomorrow" or s == "tmr" then
    return M.today_str(1), nil
  end
  local plus_d = s:match("^%+(%d+)d?$")
  if plus_d then
    return M.today_str(tonumber(plus_d)), nil
  end
  local plus_w = s:match("^%+(%d+)w$")
  if plus_w then
    return M.today_str(tonumber(plus_w) * 7), nil
  end
  if s:match("^%d%d%d%d%-%d%d%-%d%d$") and M.parse_date(s) then
    return s, nil
  end
  return nil, "invalid date (use YYYY-MM-DD, today, tomorrow, +3d, +1w, or empty to clear)"
end

---@param date_str string|nil
---@param base_date_str string|nil
---@return integer|nil days (negative = overdue, 0 = today, positive = future)
function M.days_diff(date_str, base_date_str)
  local t1 = M.parse_date(date_str)
  local t2 = M.parse_date(base_date_str or M.today_str(0))
  if not t1 or not t2 then
    return nil
  end
  return math.floor((t1 - t2) / 86400 + 0.5)
end

local function fence_marker(line)
  local marker = line:match("^%s*(```+)")
  if marker then
    return "`", #marker
  end
  marker = line:match("^%s*(~~~+)")
  if marker then
    return "~", #marker
  end
  return nil, 0
end

local function update_fence_state(line, fence_char, fence_len)
  local ch, len = fence_marker(line)
  if not ch then
    return fence_char, fence_len, fence_char ~= nil
  end
  if not fence_char then
    return ch, len, true
  end
  if ch == fence_char and len >= fence_len and line:match("^%s*" .. string.rep(ch, len) .. "+%s*$") then
    return nil, 0, true
  end
  return fence_char, fence_len, true
end

local function extract_meta(text)
  local tags = {}
  local due = text:match("@due%((%d%d%d%d%-%d%d%-%d%d)%)")
  local sched = text:match("@sched%((%d%d%d%d%-%d%d%-%d%d)%)")
  local done = text:match("@done%((%d%d%d%d%-%d%d%-%d%d)%)")
  local tag_block = text:match("%s(:[%w_%-:]+:)%s*$") or text:match("%s(:[%w_%-:]+:)%s+@")
  if tag_block then
    for t in tag_block:gmatch(":([%w_%-]+)") do
      if t ~= "" then
        tags[#tags + 1] = t
      end
    end
  end
  local clean = text
    :gsub("%s*@due%(%d%d%d%d%-%d%d%-%d%d%)", "")
    :gsub("%s*@sched%(%d%d%d%d%-%d%d%-%d%d%)", "")
    :gsub("%s*@done%(%d%d%d%d%-%d%d%-%d%d%)", "")
    :gsub("%s*@archived%(%d%d%d%d%-%d%d%-%d%d%)", "")
    :gsub("%s*:[%w_%-:]+:%s*$", "")
  clean = vim.trim(clean)
  return clean, tags, due, sched, done
end

local function parse_heading(line, lnum, file_path)
  local hashes, rest = line:match("^(#+)%s+(.*)$")
  if not hashes or #hashes > 6 then
    return nil
  end
  local level = #hashes
  local cursor = rest
  local kw = nil
  local first_word, after_kw = cursor:match("^(%u+)%s+(.*)$")
  if first_word and HEADING_STATE_SET[first_word] then
    kw = first_word
    cursor = after_kw
  elseif HEADING_STATE_SET[vim.trim(cursor)] then
    kw = vim.trim(cursor)
    cursor = ""
  end

  local prio = nil
  local p, after_p = cursor:match("^%[#([ABC])%]%s*(.*)$")
  if p then
    prio = p
    cursor = after_p
  end

  local cookie = cursor:match("%[(%d+/%d+)%]")
    or cursor:match("%[(%d+%%)%]")
    or cursor:match("%[(/)%]")
    or cursor:match("%[(%%)%]")
  local title_no_cookie = vim.trim(
    cursor
      :gsub("%s*%[%d+/%d+%]", "")
      :gsub("%s*%[%d+%%%]", "")
      :gsub("%s*%[/%]", "")
      :gsub("%s*%[%%%]", "")
  )
  local title, tags, due, sched, done = extract_meta(title_no_cookie)

  return {
    kind = "heading",
    level = level,
    lnum = lnum,
    file = file_path,
    raw = line,
    state = kw,
    priority = prio,
    cookie = cookie,
    title = title ~= "" and title or vim.trim(rest),
    tags = tags,
    due = due,
    sched = sched,
    done = done,
  }
end

local function line_indent_cols(line)
  local ws = (line or ""):match("^(%s*)") or ""
  return #(ws:gsub("\t", "    "))
end

local function list_item_indent(line)
  local ws = (line or ""):match("^(%s*)[%-%*%+]%s+")
  if not ws then
    ws = (line or ""):match("^(%s*)%d+%.%s+")
  end
  if ws then
    return line_indent_cols(ws)
  end
  return nil
end

local function parse_checkbox(line, lnum, file_path)
  local indent, marker, mark, rest = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s+(.*)$")
  if not indent then
    indent, marker, mark, rest = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s+(.*)$")
  end
  if not indent then
    return nil
  end
  local st = CHECKBOX_TO_STATE[mark] or "TODO"
  local cursor = rest
  local prio = nil
  local p, after_p = cursor:match("^%[#([ABC])%]%s*(.*)$")
  if p then
    prio = p
    cursor = after_p
  end
  local cookie = cursor:match("%[(%d+/%d+)%]")
    or cursor:match("%[(%d+%%)%]")
    or cursor:match("%[(/)%]")
    or cursor:match("%[(%%)%]")
  local title_no_cookie = vim.trim(
    cursor
      :gsub("%s*%[%d+/%d+%]", "")
      :gsub("%s*%[%d+%%%]", "")
      :gsub("%s*%[/%]", "")
      :gsub("%s*%[%%%]", "")
  )
  local title, tags, due, sched, done = extract_meta(title_no_cookie)
  return {
    kind = "checkbox",
    indent = line_indent_cols(indent),
    marker = marker,
    mark = mark,
    lnum = lnum,
    file = file_path,
    raw = line,
    state = st,
    priority = prio,
    cookie = cookie,
    title = title,
    tags = tags,
    due = due,
    sched = sched,
    done = done,
  }
end

local function collect_links(line, lnum, file_path, out)
  local pos = 1
  while true do
    local s, e, inner = line:find("%[%[([^%]]+)%]%]", pos)
    if not s then
      break
    end
    local target_part, alias = inner:match("^(.-)|(.*)$")
    local raw_target = vim.trim(target_part or inner)
    local target, heading = raw_target:match("^(.-)#(.+)$")
    out[#out + 1] = {
      kind = "wiki",
      target = vim.trim(target or raw_target),
      heading = heading and vim.trim(heading) or nil,
      alias = alias and vim.trim(alias) or nil,
      lnum = lnum,
      col_s = s - 1,
      col_e = e,
      file = file_path,
    }
    pos = e + 1
  end
end

--- Count CJK characters + Latin/numeric words, ignoring fenced code blocks.
---@param lines string[]
---@return table { words: integer, chars: integer, read_min: integer }
function M.count_words(lines)
  local words = 0
  local chars = 0
  local fence_char, fence_len = nil, 0

  for _, line in ipairs(lines or {}) do
    local in_fence
    fence_char, fence_len, in_fence = update_fence_state(line, fence_char, fence_len)
    if not in_fence then
      local stripped = line
        :gsub("@%a+%b()", "")
        :gsub("https?://%S+", "x")
        :gsub("^#+%s+", "")
      local cjk_n = 0
      -- Count UTF-8 3-byte / 4-byte characters (CJK & common wide symbols)
      local rest = stripped:gsub("[\224-\244][\128-\191]+", function(ch)
        -- Exclude common CJK punctuation (fullwidth/ideographic punctuation)
        if ch ~= "。" and ch ~= "，" and ch ~= "、" and ch ~= "；"
          and ch ~= "：" and ch ~= "？" and ch ~= "！" and ch ~= "（"
          and ch ~= "）" and ch ~= "【" and ch ~= "】" and ch ~= "《"
          and ch ~= "》" and ch ~= "“" and ch ~= "”" and ch ~= "—"
          and ch ~= "·"
        then
          cjk_n = cjk_n + 1
        end
        return " "
      end)
      local latin_n = 0
      for _ in rest:gmatch("[%w_]+") do
        latin_n = latin_n + 1
      end
      words = words + cjk_n + latin_n
      chars = chars + vim.fn.strchars(vim.trim(stripped))
    end
  end

  return {
    words = words,
    chars = chars,
    read_min = math.max(1, math.ceil(words / 300)),
  }
end

--- Parse full document lines into headings, tasks, wiki links, and word count.
---@param lines string[]
---@param file_path string|nil
---@return table
function M.parse_lines(lines, file_path)
  local headings = {}
  local tasks = {}
  local links = {}
  local fence_char, fence_len = nil, 0

  for i, line in ipairs(lines or {}) do
    local in_fence
    fence_char, fence_len, in_fence = update_fence_state(line, fence_char, fence_len)
    if not in_fence then
      local h = parse_heading(line, i, file_path)
      if h then
        headings[#headings + 1] = h
        if h.state then
          tasks[#tasks + 1] = h
        end
      else
        local cb = parse_checkbox(line, i, file_path)
        if cb then
          tasks[#tasks + 1] = cb
        end
      end
      local task = h or tasks[#tasks]
      if task and task.lnum == i and line:find("\\", 1, true) then
        local last = M.task_title_end(lines, i)
        if last > i then
          local _, _, due, sched, done = extract_meta(lines[last])
          task.due, task.sched, task.done = due or task.due, sched or task.sched, done or task.done
        end
      end
      collect_links(line, i, file_path, links)
    end
  end

  return {
    headings = headings,
    tasks = tasks,
    links = links,
    word_count = M.count_words(lines),
  }
end

--- Build nested heading tree compatible with outline.lua.
---@param lines string[]
---@return table[]
function M.build_heading_tree(lines)
  local parsed = M.parse_lines(lines)
  local total = #(lines or {})
  local root = { children = {} }
  local stack = { { level = 0, node = root } }

  for _, h in ipairs(parsed.headings) do
    local label = h.title
    if h.state then
      label = h.state .. " " .. label
    end
    local node = {
      id = string.format("h%d:%d:%s", h.level, h.lnum, h.title),
      name = label,
      kind = "H" .. h.level,
      lnum = h.lnum,
      end_lnum = total,
      col = 1,
      depth = 0,
      children = {},
    }
    while #stack > 1 and stack[#stack].level >= h.level do
      local popped = table.remove(stack)
      popped.node.end_lnum = math.max(popped.node.lnum, h.lnum - 1)
    end
    local parent = stack[#stack].node
    node.depth = #stack - 1
    parent.children[#parent.children + 1] = node
    stack[#stack + 1] = { level = h.level, node = node }
  end
  return root.children
end

--- Return subtree line bounds (start_lnum, end_lnum, level) for the heading at or enclosing lnum.
---@param lines string[]
---@param lnum integer 1-indexed
---@return integer|nil, integer|nil, integer|nil
function M.subtree_range(lines, lnum)
  local parsed = M.parse_lines(lines)
  local target_idx = nil
  for i, h in ipairs(parsed.headings) do
    if h.lnum <= lnum then
      target_idx = i
    else
      break
    end
  end
  if not target_idx then
    return nil, nil, nil
  end
  local h = parsed.headings[target_idx]
  local end_lnum = #lines
  for i = target_idx + 1, #parsed.headings do
    if parsed.headings[i].level <= h.level then
      end_lnum = parsed.headings[i].lnum - 1
      break
    end
  end
  return h.lnum, end_lnum, h.level
end

--- Compute Vim foldexpr strings (">N" for headings & parent list/checkbox tasks, "N" inside sections, ignoring code fences).
---@param lines string[]
---@return string[]
function M.compute_fold_levels(lines)
  local n = #(lines or {})
  local out = {}
  if n == 0 then
    return out
  end

  local in_fence = {}
  local is_fence_open = {}
  local is_blank = {}
  local raw_ind = {}
  local is_heading = {}
  local list_ind = {}
  local fence_char, fence_len = nil, 0

  for i = 1, n do
    local line = lines[i] or ""
    local prev_fence = fence_char
    local inf
    fence_char, fence_len, inf = update_fence_state(line, fence_char, fence_len)
    in_fence[i] = inf
    is_fence_open[i] = prev_fence == nil and fence_char ~= nil
    is_blank[i] = vim.trim(line) == ""
    raw_ind[i] = line_indent_cols(line)
    if not inf then
      local hashes = line:match("^(#+)%s+")
      if hashes and #hashes <= 6 then
        is_heading[i] = #hashes
      else
        list_ind[i] = list_item_indent(line)
      end
    end
  end

  local next_nonblank = {}
  local nxt = nil
  for i = n, 1, -1 do
    next_nonblank[i] = nxt
    if not is_blank[i] then
      nxt = i
    end
  end

  local cur_h = 0
  local list_stack = {}
  local function pop_to(col)
    while #list_stack > 0 and list_stack[#list_stack].indent >= col do
      table.remove(list_stack)
    end
  end
  local function cur_level()
    if #list_stack > 0 then
      return list_stack[#list_stack].level
    end
    return cur_h
  end

  for i = 1, n do
    if in_fence[i] then
      if is_fence_open[i] then
        pop_to(raw_ind[i])
      end
      out[i] = tostring(cur_level())
    elseif is_heading[i] then
      cur_h = is_heading[i]
      list_stack = {}
      out[i] = ">" .. cur_h
    elseif is_blank[i] then
      local j = next_nonblank[i]
      if not j or is_heading[j] then
        list_stack = {}
        out[i] = tostring(cur_h)
      else
        pop_to(raw_ind[j])
        out[i] = tostring(cur_level())
      end
    elseif list_ind[i] ~= nil then
      pop_to(list_ind[i])
      local j = next_nonblank[i]
      local has_child = j ~= nil and not is_heading[j] and raw_ind[j] > list_ind[i]
      if has_child then
        local lvl = cur_h + #list_stack + 1
        out[i] = ">" .. lvl
        list_stack[#list_stack + 1] = { indent = list_ind[i], level = lvl }
      else
        out[i] = tostring(cur_level())
      end
    else
      pop_to(raw_ind[i])
      out[i] = tostring(cur_level())
    end
  end
  return out
end

local function range_set(s, e)
  local out = {}
  for i = s, e do
    out[i] = true
  end
  return out
end

local function strip_leading_cols(line, drop_cols)
  if drop_cols <= 0 then
    return line
  end
  local ws, rest = line:match("^(%s*)(.*)$")
  local expanded = (ws or ""):gsub("\t", "    ")
  if #expanded <= drop_cols then
    return rest
  end
  return string.rep(" ", #expanded - drop_cols) .. rest
end

--- Return list/checkbox subtree range (start_lnum, end_lnum, base_indent_cols) for line lnum.
---@param lines string[]
---@param lnum integer 1-indexed
---@return integer|nil, integer|nil, integer|nil
function M.list_subtree_range(lines, lnum)
  if not lines or type(lnum) ~= "number" or lnum < 1 or lnum > #lines then
    return nil, nil, nil
  end
  local fence_char, fence_len = nil, 0
  for i = 1, lnum do
    local inf
    fence_char, fence_len, inf = update_fence_state(lines[i] or "", fence_char, fence_len)
    if i == lnum and inf then
      return nil, nil, nil
    end
  end
  local base_ind = list_item_indent(lines[lnum] or "")
  if base_ind == nil then
    return nil, nil, nil
  end
  local n = #lines
  local end_lnum = lnum
  local i = lnum + 1
  while i <= n do
    local line = lines[i] or ""
    local prev_fence = fence_char
    local inf
    fence_char, fence_len, inf = update_fence_state(line, fence_char, fence_len)
    local is_open = prev_fence == nil and fence_char ~= nil
    if inf then
      if is_open and line_indent_cols(line) <= base_ind then
        break
      end
      end_lnum = i
    elseif line:match("^#+%s+") then
      break
    elseif vim.trim(line) == "" then
      local j = i + 1
      while j <= n and vim.trim(lines[j] or "") == "" do
        j = j + 1
      end
      if j > n or (lines[j] or ""):match("^#+%s+") or line_indent_cols(lines[j] or "") <= base_ind then
        break
      end
      -- Blank line is strictly inside the subtree; keep scanning and let j update end_lnum.
    elseif line_indent_cols(line) <= base_ind then
      break
    else
      end_lnum = i
    end
    i = i + 1
  end
  return lnum, end_lnum, base_ind
end

--- Count incomplete (non-DONE, non-CANCEL) descendant tasks under heading/checkbox at lnum.
---@param lines string[]
---@param lnum integer 1-indexed
---@return integer
function M.incomplete_children_count(lines, lnum)
  if not lines or type(lnum) ~= "number" or lnum < 1 or lnum > #lines then
    return 0
  end
  local fence_char, fence_len = nil, 0
  for i = 1, lnum do
    local inf
    fence_char, fence_len, inf = update_fence_state(lines[i] or "", fence_char, fence_len)
    if i == lnum and inf then
      return 0
    end
  end
  local s, e
  if parse_heading(lines[lnum] or "", lnum) then
    s, e = M.subtree_range(lines, lnum)
    if s ~= lnum then
      return 0
    end
  elseif parse_checkbox(lines[lnum] or "", lnum) then
    s, e = M.list_subtree_range(lines, lnum)
    if s ~= lnum then
      return 0
    end
  else
    return 0
  end
  if not s or not e or e <= s then
    return 0
  end
  local count = 0
  local skip_until = M.task_title_end(lines, s)
  for i = s + 1, e do
    local line = lines[i] or ""
    local inf
    fence_char, fence_len, inf = update_fence_state(line, fence_char, fence_len)
    if not inf and i > skip_until then
      local h = parse_heading(line, i)
      if h then
        if h.state ~= nil and h.state ~= "DONE" and h.state ~= "CANCEL" then
          count = count + 1
        end
        local last_ln = M.task_title_end(lines, i)
        if last_ln > skip_until then skip_until = last_ln end
      else
        local cb = parse_checkbox(line, i)
        if cb then
          if cb.state ~= "DONE" and cb.state ~= "CANCEL" then
            count = count + 1
          end
          local last_ln = M.task_title_end(lines, i)
          if last_ln > skip_until then skip_until = last_ln end
        end
      end
    end
  end
  return count
end

--- Repair ordered list numbering (1., 2., 3. ...) while preserving intentional custom starts like 12./13.
---@param lines string[]
---@param opts table|nil  { changed_lnums = table<integer, boolean>|nil, force_from_one = boolean|nil }
---@return string[], boolean
function M.renumber_ordered_lists(lines, opts)
  opts = opts or {}
  local changed_lnums = type(opts.changed_lnums) == "table" and next(opts.changed_lnums) ~= nil and opts.changed_lnums or nil
  local force_from_one = opts.force_from_one == true
  local n = #(lines or {})
  if n == 0 then
    return lines, false
  end

  local in_fence = {}
  local is_blank = {}
  local raw_ind = {}
  local is_heading = {}
  local fence_char, fence_len = nil, 0
  for i = 1, n do
    local line = lines[i] or ""
    local inf
    fence_char, fence_len, inf = update_fence_state(line, fence_char, fence_len)
    in_fence[i] = inf
    is_blank[i] = vim.trim(line) == ""
    raw_ind[i] = line_indent_cols(line)
    if not inf then
      local hashes = line:match("^(#+)%s+")
      if hashes and #hashes <= 6 then
        is_heading[i] = true
      end
    end
  end

  local next_nonblank = {}
  local nxt = nil
  for i = n, 1, -1 do
    next_nonblank[i] = nxt
    if not is_blank[i] then
      nxt = i
    end
  end

  local all_groups = {}
  local active_groups = {}
  local skip_until = 0
  for i = 1, n do
    if not in_fence[i] and i > skip_until then
      local line = lines[i] or ""
      if is_heading[i] then
        active_groups = {}
      elseif is_blank[i] then
        local j = next_nonblank[i]
        if not j or is_heading[j] then
          active_groups = {}
        else
          while #active_groups > 0 and active_groups[#active_groups].indent > raw_ind[j] do
            table.remove(active_groups)
          end
        end
      else
        local ws, num_str = line:match("^(%s*)(%d+)%.%s+")
        if ws and num_str then
          local ind = line_indent_cols(ws)
          while #active_groups > 0 and active_groups[#active_groups].indent > ind do
            table.remove(active_groups)
          end
          local item = { lnum = i, num = tonumber(num_str) or 1 }
          local top = active_groups[#active_groups]
          if top and top.indent == ind then
            top.items[#top.items + 1] = item
          else
            local grp = { indent = ind, items = { item } }
            active_groups[#active_groups + 1] = grp
            all_groups[#all_groups + 1] = grp
          end
          local last_ln = M.task_title_end(lines, i)
          if last_ln > skip_until then skip_until = last_ln end
        else
          local u_ws = line:match("^(%s*)[%-%*%+]%s+")
          local cmp_ind = u_ws and line_indent_cols(u_ws) or raw_ind[i]
          while #active_groups > 0 and active_groups[#active_groups].indent >= cmp_ind do
            table.remove(active_groups)
          end
        end
      end
    end
  end

  local copy = nil
  local changed = false
  for _, grp in ipairs(all_groups) do
    local items = grp.items
    local touched = not changed_lnums
    if changed_lnums then
      local lo = math.max(1, items[1].lnum - 1)
      local hi = math.min(n, items[#items].lnum + 1)
      for ln in pairs(changed_lnums) do
        if ln >= lo and ln <= hi then
          touched = true
          break
        end
      end
    end
    if touched then
      local consecutive = true
      local min_n = items[1].num
      for idx = 1, #items do
        if items[idx].num < min_n then
          min_n = items[idx].num
        end
        if items[idx].num ~= items[1].num + idx - 1 then
          consecutive = false
        end
      end
      local should_renumber = (not consecutive) or items[1].num == 2 or (force_from_one and items[1].num ~= 1)
      if should_renumber then
        local start_n = (items[1].num <= 2 or min_n == 1 or force_from_one) and 1 or items[1].num
        for idx, it in ipairs(items) do
          local target_n = start_n + idx - 1
          if it.num ~= target_n then
            copy = copy or vim.deepcopy(lines)
            local ok = M.edit_task(copy, it.lnum, function(l)
              local nl = l:gsub("^(%s*)%d+(%.%s+)", "%1" .. tostring(target_n) .. "%2", 1)
              return nl, nl ~= l
            end)
            if ok then
              changed = true
            end
          end
        end
      end
    end
  end
  return copy or lines, changed
end

--- Promote (delta=-1) or demote (delta=+1) the heading or list/checkbox subtree at lnum.
---@param lines string[]
---@param lnum integer
---@param delta integer
---@param opts table|nil  { shiftwidth = integer|nil }
---@return string[], boolean
function M.promote_subtree(lines, lnum, delta, opts)
  local ls, le, base_ind = M.list_subtree_range(lines, lnum)
  if ls ~= nil then
    local sw = math.max(1, tonumber(opts and opts.shiftwidth) or 2)
    if delta < 0 and base_ind == 0 then
      return lines, false
    end
    local drop = delta < 0 and math.min(base_ind, sw) or 0
    local copy = vim.deepcopy(lines)
    for i = ls, le do
      if vim.trim(copy[i] or "") ~= "" then
        if delta > 0 then
          copy[i] = string.rep(" ", sw) .. copy[i]
        else
          copy[i] = strip_leading_cols(copy[i], drop)
        end
      end
    end
    copy = M.renumber_ordered_lists(copy, { changed_lnums = range_set(ls, le), force_from_one = true })
    return copy, true
  end

  local s, e, lvl = M.subtree_range(lines, lnum)
  if not s then
    return lines, false
  end
  if (lvl + delta) < 1 or (lvl + delta) > 6 then
    return lines, false
  end
  local copy = vim.deepcopy(lines)
  local fence_char, fence_len = nil, 0
  local changed = false
  for i = s, e do
    local in_fence
    fence_char, fence_len, in_fence = update_fence_state(copy[i], fence_char, fence_len)
    if not in_fence then
      local hashes, rest = copy[i]:match("^(#+)%s+(.*)$")
      if hashes and #hashes <= 6 then
        local nl = math.max(1, math.min(6, #hashes + delta))
        if nl ~= #hashes then
          copy[i] = string.rep("#", nl) .. " " .. rest
          changed = true
        end
      end
    end
  end
  return copy, changed
end

--- Move the heading or list/checkbox subtree containing lnum up (dir=-1) or down (dir=+1) past its adjacent sibling.
---@param lines string[]
---@param lnum integer
---@param dir integer
---@return string[], integer, boolean
function M.move_subtree(lines, lnum, dir)
  local ls1, le1, base_ind = M.list_subtree_range(lines, lnum)
  if ls1 ~= nil then
    local n = #lines
    local in_fence = {}
    local fc, fl = nil, 0
    for i = 1, n do
      fc, fl, in_fence[i] = update_fence_state(lines[i] or "", fc, fl)
    end
    -- Find contiguous block of sibling list items at exact base_ind inside the same parent.
    local bound_s = ls1
    for i = ls1 - 1, 1, -1 do
      if not in_fence[i] then
        local line = lines[i] or ""
        if line:match("^#+%s+") then
          break
        elseif vim.trim(line) ~= "" and line_indent_cols(line) < base_ind then
          break
        end
      end
      bound_s = i
    end
    local bound_e = le1
    for i = le1 + 1, n do
      if not in_fence[i] then
        local line = lines[i] or ""
        if line:match("^#+%s+") then
          break
        elseif vim.trim(line) ~= "" and line_indent_cols(line) < base_ind then
          break
        end
      end
      bound_e = i
    end
    local siblings = {}
    local i = bound_s
    while i <= bound_e do
      if not in_fence[i] and list_item_indent(lines[i] or "") == base_ind then
        local ss, ee = M.list_subtree_range(lines, i)
        if ss then
          siblings[#siblings + 1] = { s = ss, e = ee }
          i = ee + 1
        else
          i = i + 1
        end
      else
        i = i + 1
      end
    end
    local cur_k = nil
    for k, sib in ipairs(siblings) do
      if sib.s == ls1 then
        cur_k = k
        break
      end
    end
    local sib = cur_k and siblings[cur_k + dir] or nil
    if not sib then
      return lines, lnum, false
    end
    local copy = {}
    local function append_range(a, b)
      for idx = a, b do
        copy[#copy + 1] = lines[idx]
      end
    end
    local new_start
    local offset = lnum - ls1
    if dir < 0 then
      append_range(1, sib.s - 1)
      new_start = #copy + 1
      append_range(ls1, le1)
      append_range(sib.e + 1, ls1 - 1)
      append_range(sib.s, sib.e)
      append_range(le1 + 1, n)
    else
      append_range(1, ls1 - 1)
      append_range(sib.s, sib.e)
      append_range(le1 + 1, sib.s - 1)
      new_start = #copy + 1
      append_range(ls1, le1)
      append_range(sib.e + 1, n)
    end
    copy = M.renumber_ordered_lists(copy, {
      changed_lnums = range_set(math.min(ls1, sib.s), math.max(le1, sib.e)),
    })
    return copy, new_start + offset, true
  end

  local parsed = M.parse_lines(lines)
  local hs = parsed.headings
  local cur_idx = nil
  for i, h in ipairs(hs) do
    if h.lnum <= lnum then
      cur_idx = i
    else
      break
    end
  end
  if not cur_idx then
    return lines, lnum, false
  end

  local cur_level = hs[cur_idx].level
  local s1, e1 = M.subtree_range(lines, hs[cur_idx].lnum)
  local sib_idx = nil

  if dir < 0 then
    for i = cur_idx - 1, 1, -1 do
      if hs[i].level < cur_level then
        break
      elseif hs[i].level == cur_level then
        sib_idx = i
        break
      end
    end
  else
    for i = cur_idx + 1, #hs do
      if hs[i].level < cur_level then
        break
      elseif hs[i].level == cur_level then
        sib_idx = i
        break
      end
    end
  end

  if not sib_idx then
    return lines, lnum, false
  end

  local s2, e2 = M.subtree_range(lines, hs[sib_idx].lnum)
  local function split_core_blanks(a, b)
    local end_core = b
    while end_core >= a and vim.trim(lines[end_core] or "") == "" do
      end_core = end_core - 1
    end
    local core = {}
    for i = a, end_core do
      core[#core + 1] = lines[i]
    end
    local blanks = {}
    for i = end_core + 1, b do
      blanks[#blanks + 1] = lines[i]
    end
    return core, blanks
  end

  local core1, blanks1 = split_core_blanks(s1, e1)
  local core2, blanks2 = split_core_blanks(s2, e2)
  local copy = {}
  local offset = math.min(lnum - s1, math.max(0, #core1 - 1))

  local function append_range(a, b)
    for i = a, b do
      copy[#copy + 1] = lines[i]
    end
  end
  local function append_list(list)
    for i = 1, #list do
      copy[#copy + 1] = list[i]
    end
  end

  if dir < 0 then
    append_range(1, s2 - 1)
    local new_start = #copy + 1
    append_list(core1)
    copy[#copy + 1] = ""
    append_list(core2)
    append_list(blanks1)
    append_range(e1 + 1, #lines)
    return copy, new_start + offset, true
  else
    append_range(1, s1 - 1)
    append_list(core2)
    copy[#copy + 1] = ""
    local new_start = #copy + 1
    append_list(core1)
    append_list(blanks2)
    append_range(e2 + 1, #lines)
    return copy, new_start + offset, true
  end
end

local function update_done_stamp(line, is_done)
  local cleaned = line:gsub("%s*@done%(%d%d%d%d%-%d%d%-%d%d%)", "")
  if is_done then
    return cleaned .. " @done(" .. M.today_str(0) .. ")"
  end
  return cleaned
end

--- Cycle TODO/DOING/WAIT/DONE/CANCEL on headings, or [ ]/[/]/[x]/[-] on checkboxes.
---@param line string
---@return string new_line, boolean changed, string|nil new_state
function M.cycle_todo_line(line)
  -- Checkbox list item
  local indent, marker, mark, rest = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s+(.*)$")
  if not indent then
    indent, marker, mark, rest = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s+(.*)$")
  end
  if indent then
    local next_mark = CHECKBOX_CYCLE[mark] or " "
    local next_state = CHECKBOX_TO_STATE[next_mark]
    local out = string.format("%s%s [%s] %s", indent, marker, next_mark, rest)
    out = update_done_stamp(out, next_state == "DONE")
    return out, true, next_state
  end

  -- Heading line
  local hashes, hrest = line:match("^(#+)%s+(.*)$")
  if hashes and #hashes <= 6 then
    local first_word, after = hrest:match("^(%u+)%s+(.*)$")
    local cur_state = nil
    local body = hrest
    if first_word and HEADING_STATE_SET[first_word] then
      cur_state = first_word
      body = after
    elseif HEADING_STATE_SET[vim.trim(hrest)] then
      cur_state = vim.trim(hrest)
      body = ""
    end

    local next_state = nil
    if not cur_state then
      next_state = HEADING_STATES[1]
    else
      for i, st in ipairs(HEADING_STATES) do
        if st == cur_state then
          next_state = HEADING_STATES[i + 1] -- nil after CANCEL
          break
        end
      end
    end

    local out
    if next_state then
      out = body ~= "" and (hashes .. " " .. next_state .. " " .. body) or (hashes .. " " .. next_state)
    else
      out = hashes .. " " .. body
    end
    out = update_done_stamp(out, next_state == "DONE")
    return out, true, next_state
  end

  return line, false, nil
end

--- Cycle priority [#A] -> [#B] -> [#C] -> none on headings or checkboxes.
---@param line string
---@return string new_line, boolean changed, string|nil new_prio
function M.cycle_priority_line(line)
  local prefix, rest
  local indent, marker, mark, r = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s+(.*)$")
  if not indent then
    indent, marker, mark, r = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s+(.*)$")
  end
  if indent then
    prefix = string.format("%s%s [%s] ", indent, marker, mark)
    rest = r
  else
    local hashes, hr = line:match("^(#+)%s+(.*)$")
    if not hashes or #hashes > 6 then
      return line, false, nil
    end
    local fw, after = hr:match("^(%u+)%s+(.*)$")
    if fw and HEADING_STATE_SET[fw] then
      prefix = hashes .. " " .. fw .. " "
      rest = after
    else
      prefix = hashes .. " "
      rest = hr
    end
  end

  local cur_p, after_p = rest:match("^%[#([ABC])%]%s*(.*)$")
  local next_p
  if not cur_p then
    next_p = "A"
    after_p = rest
  else
    next_p = PRIO_CYCLE[cur_p]
  end

  if next_p then
    return prefix .. "[#" .. next_p .. "] " .. after_p, true, next_p
  end
  return prefix .. after_p, true, nil
end

--- Set, replace, or clear @due(YYYY-MM-DD) or @sched(YYYY-MM-DD) on a line.
---@param line string
---@param kind "due"|"sched"
---@param date_str string  "" clears the date
---@return string
function M.set_date_on_line(line, kind, date_str)
  local tag = kind == "sched" and "sched" or "due"
  local cleaned = line:gsub("%s*@" .. tag .. "%(%d%d%d%d%-%d%d%-%d%d%)", "")
  if date_str and date_str ~= "" then
    return cleaned .. " @" .. tag .. "(" .. date_str .. ")"
  end
  return cleaned
end

--- Recalculate [x/y], [/], [p%], and [%] progress cookies on headings and parent checkboxes (#59).
---@param lines string[]
---@return string[], boolean
local function split_checkbox_prefix(line)
  if type(line) ~= "string" then
    return "", ""
  end
  local pfx, rest = line:match("^(%s*[%-%*%+]%s+%[[%s/xX%-]%])(.*)$")
  if not pfx then
    pfx, rest = line:match("^(%s*%d+%.%s+%[[%s/xX%-]%])(.*)$")
  end
  if pfx then
    return pfx, rest
  end
  return "", line
end

local function replace_cookie_token(orig_line, done_n, total_n)
  local pfx, body = split_checkbox_prefix(orig_line)
  local pct = total_n > 0 and math.floor(done_n / total_n * 100 + 0.5) or 0
  local frac_str = string.format("[%d/%d]", done_n, total_n)
  local pct_str = string.format("[%d%%%%]", pct)
  local updated = body
    :gsub("%[%d+/%d+%]", frac_str)
    :gsub("%[/%]", frac_str)
    :gsub("%[%d+%%%]", pct_str)
    :gsub("%[%%%]", pct_str)
  if updated ~= body then
    return pfx .. updated
  end
  return orig_line
end

local function has_cookie_token(line)
  local _, body = split_checkbox_prefix(line)
  return body ~= "" and (
    body:find("%[%d+/%d+%]") ~= nil
    or body:find("%[/%]") ~= nil
    or body:find("%[%d+%%%]") ~= nil
    or body:find("%[%%%]") ~= nil
  )
end

M.has_cookie_token = has_cookie_token

--- Normalize malformed Markdown checkbox lines while editing (#59 #F1).
--- Returns: new_line, changed, col_delta
---@param line string
---@param opts table|nil  { insert_mode = boolean, col0 = integer }
---@return string, boolean, integer
function M.normalize_checkbox_line(line, opts)
  opts = opts or {}
  if type(line) ~= "string" then
    return line, false, 0
  end
  local col0 = tonumber(opts.col0) or #line
  local is_ins = opts.insert_mode == true

  if line:match("^%s*[%-%*%+]%s*%b[][%(%[]") or line:match("^%s*%d+%.%s*%b[][%(%[]") then
    return line, false, 0
  end

  -- 1) Leading `-[]` / `*[]` / `+[]` / `1.[]` -> `- [ ] `
  local indent, marker, rest = line:match("^(%s*)([%-%*%+])%[%](.*)$")
  if not indent then
    indent, marker, rest = line:match("^(%s*)(%d+%.)%[%](.*)$")
  end
  if indent then
    local end_b = #indent + #marker + 2
    if is_ins and col0 < end_b then
      return line, false, 0
    end
    local tail = rest:gsub("^%s*", "")
    local nl = indent .. marker .. " [ ] " .. tail
    return nl, true, #nl - #line
  end

  -- 2) Leading `- []` / `* []` / `+ []` / `1. []` -> `- [ ] `
  indent, marker, rest = line:match("^(%s*)([%-%*%+])%s+%[%](.*)$")
  if not indent then
    indent, marker, rest = line:match("^(%s*)(%d+%.)%s+%[%](.*)$")
  end
  if indent then
    local end_b = #indent + #marker + 3
    if is_ins and col0 < end_b then
      return line, false, 0
    end
    local tail = rest:gsub("^%s*", "")
    local nl = indent .. marker .. " [ ] " .. tail
    return nl, true, #nl - #line
  end

  -- 3) Double-char typo inside brackets: `[x ]` / `[ x]` / `[/ ]` / `[ /]` / `[- ]` / `[ -]` / `[  ]`
  -- Also handles typing a replacement mark next to an existing one in Insert mode (`[x/]` / `[/x]`, #203 #F1).
  local pfx, inner, after = line:match("^(%s*[%-%*%+]%s+%[)([%s/xX%-][%s/xX%-])(%].*)$")
  if not pfx then
    pfx, inner, after = line:match("^(%s*%d+%.%s+%[)([%s/xX%-][%s/xX%-])(%].*)$")
  end
  if pfx then
    local fixed_mark = nil
    local col_delta = nil
    local c1, c2 = inner:sub(1, 1), inner:sub(2, 2)
    if c1 ~= " " and c2 ~= " " and (is_ins or opts.col0 ~= nil) then
      if is_ins then
        if col0 == #pfx + 1 then
          fixed_mark = c1:lower()
          col_delta = 0
        else
          fixed_mark = c2:lower()
          col_delta = -1
        end
      elseif col0 == #pfx then
        fixed_mark = c1:lower()
        col_delta = 0
      elseif col0 == #pfx + 1 then
        fixed_mark = c2:lower()
        col_delta = -1
      end
    end
    if not fixed_mark then
      if inner:find("[xX]") then fixed_mark = "x"
      elseif inner:find("/") then fixed_mark = "/"
      elseif inner:find("%-") then fixed_mark = "-"
      elseif inner == "  " then fixed_mark = " "
      end
    end
    if fixed_mark then
      local nl = pfx .. fixed_mark .. after
      return nl, true, col_delta ~= nil and col_delta or (#nl - #line)
    end
  end

  -- 4) Missing space between marker and checkbox: `-[ ]` / `-[x]` / `-[/]` / `-[-]`
  local ind4, mk4, state4, rest4 = line:match("^(%s*)([%-%*%+])%[([%s/xX%-])%](.*)$")
  if not ind4 then
    ind4, mk4, state4, rest4 = line:match("^(%s*)(%d+%.)%[([%s/xX%-])%](.*)$")
  end
  if ind4 then
    local tail = rest4:gsub("^%s*", "")
    local nl = ind4 .. mk4 .. " [" .. state4 .. "] " .. tail
    return nl, true, #nl - #line
  end

  -- 5) Missing space after `]`: `- [x]foo` / `- [ ]foo`
  local pfx5, rest5 = line:match("^(%s*[%-%*%+]%s+%[[%s/xX%-]%])(%S.*)$")
  if not pfx5 then
    pfx5, rest5 = line:match("^(%s*%d+%.%s+%[[%s/xX%-]%])(%S.*)$")
  end
  if pfx5 then
    local nl = pfx5 .. " " .. rest5
    return nl, true, 1
  end

  return line, false, 0
end

local function derive_parent_state(child_states, is_heading)
  local active_n, done_n, doing_n, wait_n = 0, 0, 0, 0
  for _, st in ipairs(child_states) do
    if st ~= "CANCEL" then
      active_n = active_n + 1
      if st == "DONE" then
        done_n = done_n + 1
      elseif st == "DOING" then
        doing_n = doing_n + 1
      elseif st == "WAIT" then
        wait_n = wait_n + 1
      end
    end
  end
  if active_n == 0 then
    return "CANCEL"
  elseif done_n == active_n then
    return "DONE"
  elseif done_n > 0 or doing_n > 0 then
    return "DOING"
  elseif wait_n == active_n and is_heading then
    return "WAIT"
  end
  return "TODO"
end

--- Recalculate parent task states (bottom-up), sync @done stamps, refresh cookies, and optionally renumber lists (#59, #203).
---@param lines string[]
---@param opts table|nil  { skip_lnum = integer|nil, stamp_done_lnums = table<integer, boolean>|nil, in_insert = boolean|nil, changed_lnums = table<integer, boolean>|nil, renumber_lists = boolean|nil }
---@return string[], boolean
function M.update_cookies(lines, opts)
  opts = opts or {}
  local skip_lnum = tonumber(opts.skip_lnum)
  local stamp_done_lnums = type(opts.stamp_done_lnums) == "table" and opts.stamp_done_lnums or nil
  local in_insert = opts.in_insert == true
  local changed_lnums = type(opts.changed_lnums) == "table" and next(opts.changed_lnums) ~= nil and opts.changed_lnums or nil
  local copy = vim.deepcopy(lines)
  local changed = false
  local all_nodes = {}
  local node_by_lnum = {}
  local enclosing_at = {}
  local heading_stack = {}
  local cb_stack = {}
  local fence_char, fence_len = nil, 0
  local skip_until = 0

  for ln = 1, #lines do
    local line = lines[ln]
    local in_fence
    fence_char, fence_len, in_fence = update_fence_state(line, fence_char, fence_len)
    if not in_fence and ln > skip_until then
      local h = parse_heading(line, ln)
      if h then
        cb_stack = {}
        while #heading_stack > 0 and heading_stack[#heading_stack].level >= h.level do
          table.remove(heading_stack)
        end
        local parent_h = heading_stack[#heading_stack]
        local node = {
          kind = "heading",
          lnum = ln,
          level = h.level,
          state = h.state,
          has_cookie = h.cookie ~= nil,
          parent = parent_h,
          direct_cbs = {},
          child_task_headings = {},
        }
        if node.state ~= nil and parent_h then
          parent_h.child_task_headings[#parent_h.child_task_headings + 1] = node
        end
        heading_stack[#heading_stack + 1] = node
        all_nodes[#all_nodes + 1] = node
        node_by_lnum[ln] = node
        enclosing_at[ln] = node
        local last_ln = M.task_title_end(lines, ln)
        if last_ln > skip_until then skip_until = last_ln end
      else
        local cb = parse_checkbox(line, ln)
        if cb then
          local ind = tonumber(cb.indent) or 0
          while #cb_stack > 0 and cb_stack[#cb_stack].indent >= ind do
            table.remove(cb_stack)
          end
          local parent_cb = cb_stack[#cb_stack]
          local parent_h = heading_stack[#heading_stack]
          local node = {
            kind = "checkbox",
            lnum = ln,
            indent = ind,
            state = cb.state,
            has_cookie = has_cookie_token(line),
            parent = parent_cb or parent_h,
            children = {},
          }
          if parent_cb then
            parent_cb.children[#parent_cb.children + 1] = node
          elseif parent_h then
            parent_h.direct_cbs[#parent_h.direct_cbs + 1] = node
          end
          cb_stack[#cb_stack + 1] = node
          all_nodes[#all_nodes + 1] = node
          node_by_lnum[ln] = node
          enclosing_at[ln] = node
          local last_ln = M.task_title_end(lines, ln)
          if last_ln > skip_until then skip_until = last_ln end
        elseif vim.trim(line) ~= "" then
          local raw_ind = line_indent_cols(line)
          while #cb_stack > 0 and cb_stack[#cb_stack].indent >= raw_ind do
            table.remove(cb_stack)
          end
          enclosing_at[ln] = cb_stack[#cb_stack] or heading_stack[#heading_stack]
        else
          enclosing_at[ln] = cb_stack[#cb_stack] or heading_stack[#heading_stack]
        end
      end
    else
      enclosing_at[ln] = cb_stack[#cb_stack] or heading_stack[#heading_stack]
    end
  end

  local allowed_rollup = nil
  if changed_lnums then
    allowed_rollup = {}
    for ln in pairs(changed_lnums) do
      local clamped = math.max(1, math.min(#lines, ln))
      local cur = node_by_lnum[clamped] or enclosing_at[clamped]
      while cur do
        allowed_rollup[cur.lnum] = true
        cur = cur.parent
      end
    end
  end

  local function count_done_active(nodes)
    local done_n, total_n = 0, 0
    for _, ch in ipairs(nodes) do
      if ch.state ~= "CANCEL" then
        total_n = total_n + 1
        if ch.state == "DONE" then
          done_n = done_n + 1
        end
      end
    end
    return done_n, total_n
  end

  local function sync_node_done_stamp(node)
    local tl = M.task_line(copy, node.lnum)
    local has_done = tl:match("@done%(%d%d%d%d%-%d%d%-%d%d%)") ~= nil
    if node.state ~= "DONE" and has_done then
      if node.kind == "checkbox" or node.state ~= nil or not in_insert then
        local ok = M.edit_task(copy, node.lnum, function(l)
          return update_done_stamp(l, false)
        end)
        if ok then
          changed = true
        end
      end
    elseif node.state == "DONE" and not has_done and stamp_done_lnums and stamp_done_lnums[node.lnum] then
      local ok = M.edit_task(copy, node.lnum, function(l)
        return update_done_stamp(l, true)
      end)
      if ok then
        changed = true
      end
    end
  end

  for i = #all_nodes, 1, -1 do
    local node = all_nodes[i]
    if node.kind == "checkbox" then
      if #node.children > 0 then
        local states = {}
        for _, ch in ipairs(node.children) do
          states[#states + 1] = ch.state
        end
        local target = derive_parent_state(states, false)
        if (not allowed_rollup or allowed_rollup[node.lnum]) and node.lnum ~= skip_lnum and target ~= node.state then
          local ok = M.edit_task(copy, node.lnum, function(l)
            return M.set_state_on_line(l, target)
          end)
          if ok then
            changed = true
            node.state = target
          end
        end
      end
      sync_node_done_stamp(node)
      if node.has_cookie then
        local done_n, total_n = count_done_active(node.children)
        local orig_line = copy[node.lnum]
        local new_line = replace_cookie_token(orig_line, done_n, total_n)
        if new_line ~= orig_line then
          copy[node.lnum] = new_line
          changed = true
        end
      end
    else
      local child_nodes = {}
      for _, ch in ipairs(node.direct_cbs) do
        child_nodes[#child_nodes + 1] = ch
      end
      for _, ch in ipairs(node.child_task_headings) do
        child_nodes[#child_nodes + 1] = ch
      end
      if node.state ~= nil and #child_nodes > 0 then
        local states = {}
        for _, ch in ipairs(child_nodes) do
          states[#states + 1] = ch.state
        end
        local target = derive_parent_state(states, true)
        if (not allowed_rollup or allowed_rollup[node.lnum]) and node.lnum ~= skip_lnum and target ~= node.state then
          local ok = M.edit_task(copy, node.lnum, function(l)
            return M.set_state_on_line(l, target)
          end)
          if ok then
            changed = true
            node.state = target
          end
        end
      end
      sync_node_done_stamp(node)
      if node.has_cookie then
        local done_n, total_n = count_done_active(child_nodes)
        local orig_line = copy[node.lnum]
        local new_line = replace_cookie_token(orig_line, done_n, total_n)
        if new_line ~= orig_line then
          copy[node.lnum] = new_line
          changed = true
        end
      end
    end
  end

  if opts.renumber_lists == true and not in_insert then
    local ren_copy, ren_ch = M.renumber_ordered_lists(copy, { changed_lnums = changed_lnums })
    if ren_ch then
      copy = ren_copy
      changed = true
    end
  end

  return copy, changed
end

local function is_table_line(line)
  local t = vim.trim(line or "")
  return t:sub(1, 1) == "|" and t:find("|", 2, true) ~= nil
end

local function is_pipe_candidate(line)
  local t = vim.trim(line or "")
  return t ~= "" and t:find("|", 1, true) ~= nil
end

local function pipe_positions(line)
  local pos, escaped, ticks = {}, false, 0
  local i = 1
  while i <= #line do
    local ch = line:sub(i, i)
    if escaped then
      escaped = false
    elseif ch == "\\" then
      escaped = true
    elseif ch == "`" then
      local run = #line:match("^`+", i)
      if ticks == run then ticks = 0
      elseif ticks == 0 and line:find(string.rep("`", run), i + run, true) then ticks = run end
      i = i + run - 1
    elseif ch == "|" and ticks == 0 then
      pos[#pos + 1] = i
    end
    i = i + 1
  end
  return pos
end

local function split_table_cells(line)
  local t = vim.trim(line)
  local cells, start = {}, 1
  for _, idx in ipairs(pipe_positions(t)) do
    if idx > 1 then cells[#cells + 1] = vim.trim(t:sub(start, idx - 1)) end
    start = idx + 1
  end
  if start <= #t then cells[#cells + 1] = vim.trim(t:sub(start)) end
  return cells
end

local function is_sep_row(cells)
  if #cells == 0 then return false end
  for _, c in ipairs(cells) do
    if not c:match("^:?%-+:?$") then
      return false
    end
  end
  return true
end

local function cell_align(sep_cell)
  local l = sep_cell:sub(1, 1) == ":"
  local r = sep_cell:sub(-1) == ":"
  if l and r then return "center" end
  if r then return "right" end
  return "left"
end

local function pad_cell(text, target_w, align)
  local w = vim.fn.strdisplaywidth(text)
  local gap = math.max(0, target_w - w)
  if align == "right" then
    return string.rep(" ", gap) .. text
  elseif align == "center" then
    local left_g = math.floor(gap / 2)
    return string.rep(" ", left_g) .. text .. string.rep(" ", gap - left_g)
  end
  return text .. string.rep(" ", gap)
end

local function format_table_block(block_lines, indent)
  indent = indent or ""
  local rows = {}
  local cols = 0
  for _, line in ipairs(block_lines) do
    local cells = split_table_cells(line)
    local sep = is_sep_row(cells)
    rows[#rows + 1] = { cells = cells, is_sep = sep }
    if #cells > cols then cols = #cells end
  end

  local widths = {}
  local aligns = {}
  for c = 1, cols do
    widths[c] = 3
    aligns[c] = "left"
  end

  for _, r in ipairs(rows) do
    for c = 1, cols do
      local val = r.cells[c] or ""
      if r.is_sep then
        if val ~= "" then
          aligns[c] = cell_align(val)
        end
      else
        local w = vim.fn.strdisplaywidth(val)
        if w > widths[c] then widths[c] = w end
      end
    end
  end

  local out = {}
  for _, r in ipairs(rows) do
    local parts = {}
    for c = 1, cols do
      if r.is_sep then
        local a = aligns[c]
        local inner = string.rep("-", widths[c])
        if a == "center" then
          parts[#parts + 1] = ":" .. string.rep("-", math.max(1, widths[c] - 2)) .. ":"
        elseif a == "right" then
          parts[#parts + 1] = string.rep("-", math.max(1, widths[c] - 1)) .. ":"
        else
          parts[#parts + 1] = inner
        end
      else
        parts[#parts + 1] = pad_cell(r.cells[c] or "", widths[c], aligns[c])
      end
    end
    out[#out + 1] = indent .. "| " .. table.concat(parts, " | ") .. " |"
  end
  return out
end

local function block_has_sep_row(block_lines)
  if #block_lines < 2 then
    return false
  end
  for i = 2, #block_lines do
    local cells = split_table_cells(block_lines[i])
    if is_sep_row(cells) then
      local hdr = split_table_cells(block_lines[i - 1])
      local hdr_trim = vim.trim(block_lines[i - 1] or "")
      if #hdr >= 2 or hdr_trim:sub(1, 1) == "|" then
        return true
      end
    end
  end
  return false
end

--- Format the Markdown pipe table containing lnum using CJK-safe display widths.
---@param lines string[]
---@param lnum integer 1-indexed
---@return integer|nil start_lnum, integer|nil end_lnum, string[]|nil formatted_lines
function M.format_table(lines, lnum)
  if not lines or not is_table_line(lines[lnum]) then
    return nil, nil, nil
  end
  local s = lnum
  while s > 1 and is_table_line(lines[s - 1]) do
    s = s - 1
  end
  local e = lnum
  while e < #lines and is_table_line(lines[e + 1]) do
    e = e + 1
  end

  local block = {}
  for i = s, e do
    block[#block + 1] = lines[i]
  end
  local indent = (block[1]:match("^(%s*)") or "")
  return s, e, format_table_block(block, indent)
end

--- Format all Markdown tables in lines using CJK-safe display widths, skipping fenced code blocks.
---@param lines string[]
---@return string[] formatted_lines, boolean changed
function M.format_all_tables(lines)
  local src = lines or {}
  local out = {}
  local changed = false
  local fence_char, fence_len = nil, 0
  local i = 1
  local n = #src

  while i <= n do
    local line = src[i]
    local in_fence
    fence_char, fence_len, in_fence = update_fence_state(line, fence_char, fence_len)
    if in_fence or not is_pipe_candidate(line) then
      out[#out + 1] = line
      i = i + 1
    else
      local block = {}
      local j = i
      while j <= n do
        local next_line = src[j]
        local fc, fl, nf = update_fence_state(next_line, fence_char, fence_len)
        if nf or not is_pipe_candidate(next_line) then
          break
        end
        fence_char, fence_len = fc, fl
        block[#block + 1] = next_line
        j = j + 1
      end
      if #block >= 2 and block_has_sep_row(block) then
        local indent = (block[1]:match("^(%s*)") or "")
        local formatted = format_table_block(block, indent)
        for k, fline in ipairs(formatted) do
          if fline ~= block[k] then
            changed = true
          end
          out[#out + 1] = fline
        end
      else
        for _, orig in ipairs(block) do
          out[#out + 1] = orig
        end
      end
      i = j
    end
  end

  return out, changed
end

--- Return link/reference descriptor at cursor column (0-indexed) on line.
---@param line string
---@param col0 integer
---@return table|nil { kind = "wiki"|"path", target, heading, line }
function M.link_at_cursor(line, col0)
  if type(line) ~= "string" then
    return nil
  end
  local col1 = (tonumber(col0) or 0) + 1
  -- 1) Check [[wiki-link]] spans
  local pos = 1
  while true do
    local s, e, inner = line:find("%[%[([^%]]+)%]%]", pos)
    if not s then
      break
    end
    if col1 >= s and col1 <= e then
      local target_part = inner:match("^(.-)|") or inner
      local raw_t = vim.trim(target_part)
      local file_t, head_t = raw_t:match("^(.-)#(.+)$")
      return {
        kind = "wiki",
        target = vim.trim(file_t or raw_t),
        heading = head_t and vim.trim(head_t) or nil,
      }
    end
    pos = e + 1
  end

  -- 2) Check path:line reference (supports ~/, Windows drive paths, @/+, skips URLs)
  pos = 1
  while true do
    local s, e, tok = line:find("([%a%d_./\\:%-~@+]+)", pos)
    if not s then
      break
    end
    if col1 >= s and col1 <= e and not tok:match("^%a+://") then
      local p, ln = tok:match("^(%a:[^:]+):(%d+)$")
      if not p then
        p, ln = tok:match("^([^:]+):(%d+)$")
      end
      if p and ln and (p:find("/", 1, true) or p:find("\\", 1, true) or p:find(".", 1, true)) then
        return {
          kind = "path",
          target = p,
          line = tonumber(ln) or 1,
        }
      end
    end
    pos = e + 1
  end
  return nil
end

local CHECKBOX_BY_STATE = {
  TODO = " ",
  DOING = "/",
  WAIT = "/",
  DONE = "x",
  CANCEL = "-",
}

--- Force a task line (heading or checkbox) to a specific state (`TODO`/`DOING`/`WAIT`/`DONE`/`CANCEL`).
---@param line string
---@param target_state string
---@return string new_line, boolean changed
function M.set_state_on_line(line, target_state)
  if type(line) ~= "string" or not CHECKBOX_BY_STATE[target_state] then
    return line, false
  end
  local indent, bullet, mark, rest = line:match("^(%s*)([%-%*%+])%s+%[([ /xX%-])%]%s*(.*)$")
  if not indent then
    indent, bullet, mark, rest = line:match("^(%s*)(%d+%.)%s+%[([ /xX%-])%]%s*(.*)$")
  end
  if indent then
    local nmark = CHECKBOX_BY_STATE[target_state]
    if mark == nmark then
      return line, false
    end
    local out = string.format("%s%s [%s] %s", indent, bullet, nmark, rest)
    out = update_done_stamp(out, target_state == "DONE")
    return out, out ~= line
  end
  local hashes, kw, hrest = line:match("^(#+)%s+([A-Z]+)%s+(.*)$")
  if hashes and CHECKBOX_BY_STATE[kw] then
    if kw == target_state then
      return line, false
    end
    local out = string.format("%s %s %s", hashes, target_state, hrest)
    out = update_done_stamp(out, target_state == "DONE")
    return out, out ~= line
  end
  local h_only, kw_only = line:match("^(#+)%s+([A-Z]+)%s*$")
  if h_only and CHECKBOX_BY_STATE[kw_only] then
    if kw_only == target_state then
      return line, false
    end
    local out = string.format("%s %s", h_only, target_state)
    out = update_done_stamp(out, target_state == "DONE")
    return out, out ~= line
  end
  local h2, r2 = line:match("^(#+)%s+(.*)$")
  if h2 and r2 then
    local out = string.format("%s %s %s", h2, target_state, r2)
    out = update_done_stamp(out, target_state == "DONE")
    return out, out ~= line
  end
  return line, false
end

local function format_clock_compact(sec)
  sec = math.max(1, math.floor(tonumber(sec) or 0))
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  local s = sec % 60
  if h > 0 then
    return m > 0 and string.format("%dh%dm", h, m) or string.format("%dh", h)
  elseif m > 0 then
    return string.format("%dm", m)
  end
  return string.format("%ds", s)
end

local function parse_clock_compact(str)
  local total = 0
  local h = str:match("(%d+)h")
  local m = str:match("(%d+)m")
  local s = str:match("(%d+)s")
  if h then total = total + tonumber(h) * 3600 end
  if m then total = total + tonumber(m) * 60 end
  if s then total = total + tonumber(s) end
  return total
end

--- Append or accumulate `@clock(<duration>)` on a task line (`#33`, `#50`).
---@param line string
---@param add_sec integer
---@return string new_line, integer total_sec
function M.add_clock_on_line(line, add_sec)
  add_sec = math.max(1, math.floor(tonumber(add_sec) or 0))
  if type(line) ~= "string" then
    return tostring(line or ""), add_sec
  end
  local prev = line:match("@clock%(([^%)]+)%)")
  local total = (prev and parse_clock_compact(prev) or 0) + add_sec
  local tag = "@clock(" .. format_clock_compact(total) .. ")"
  if prev then
    return (line:gsub("@clock%([^%)]+%)", tag, 1)), total
  end
  local clean = line:gsub("%s+$", "")
  return clean .. " " .. tag, total
end

--- Return true when `line` looks like a Markdown table row (`| a | b |`).
---@param line string
---@return boolean
function M.is_table_line(line)
  if type(line) ~= "string" then
    return false
  end
  local t = vim.trim(line)
  return t:sub(1, 1) == "|" and t:find("|", 2, true) ~= nil
end

--- Return true when `line` looks like a Markdown table separator row (`| --- | :---: |`).
---@param line string
---@return boolean
function M.is_table_sep_line(line)
  if not M.is_table_line(line) then
    return false
  end
  return is_sep_row(split_table_cells(line))
end

function M.continuation_indent(line)
  -- An unescaped Markdown hard break continues the body, not the list marker.
  local slashes = line:match("(\\+)%s*$")
  if slashes and #slashes % 2 == 1 then
    local prefix = line:match("^%s*[%-%*%+]%s+") or line:match("^%s*%d+%.%s+")
    if prefix then
      local box = line:sub(#prefix + 1):match("^%[[ /xX%-]%]%s*")
      return ((prefix .. (box or "")):gsub("%S", " "))
    end
    local heading, state = line:match("^(#+%s+(%u+)%s+)")
    if CHECKBOX_BY_STATE[state] then return string.rep(" ", #heading) end
    local indent = line:match("^(%s+)")
    if indent and not line:match("^%s*>") then return indent end
  end
end

function M.list_template(line)
  local indent, bullet, rest = line:match("^(%s*)([%-%*%+])%s+%[[ /xX%-]%]%s*(.*)$")
  if indent then
    if vim.trim(rest) == "" then return "" end
    return indent .. bullet .. " [ ] "
  end
  local h = line:match("^#+%s+([A-Z]+)%s+")
  if CHECKBOX_BY_STATE[h] then
    -- `#16`: Under a task heading, create a concrete subtask checkbox instead of another heading.
    return "- [ ] "
  end
  local bi, bb, br = line:match("^(%s*)([%-%*%+])%s+(.*)$")
  if bi then
    if vim.trim(br) == "" then return "" end
    if br:match("^%[%[") then
      return bi .. bb .. " [["
    end
    return bi .. bb .. " "
  end
  local oi, on, or_ = line:match("^(%s*)(%d+)%.%s+(.*)$")
  if oi then
    if vim.trim(or_) == "" then return "" end
    local box = or_:match("^%[[ /xX%-]%]") and "[ ] " or ""
    return string.format("%s%d. %s", oi, tonumber(on) + 1, box)
  end
end

local task_tags = { done = true, clock = true, due = true, sched = true,
  archived = true, src = true, src_line = true }

local function split_task_tags(line)
  local tags = {}
  local clean = line:gsub("(%s+)@([%w_]+)(%b())", function(_, name, value)
    if not task_tags[name] then return nil end
    tags[#tags + 1] = " @" .. name .. value
    return ""
  end)
  return clean, table.concat(tags)
end

--- Follow only aligned hard breaks, stopping before notes and nested lists.
function M.task_title_end(lines, first)
  local row = first
  while lines[row + 1] do
    local line = lines[row] or ""
    if row == first and line:find("\\", 1, true) then
      -- State changes and archival may append metadata after the hard break.
      line = split_task_tags(line)
    end
    local indent = M.continuation_indent(line)
    local next_line = lines[row + 1]
    if not indent or next_line:match("^(%s+)%S") ~= indent or M.list_template(next_line) then break end
    row = row + 1
  end
  return row
end

--- Present the first line and final metadata to the single-line transforms.
function M.task_line(lines, first)
  local last = M.task_title_end(lines, first)
  local line = lines[first] or ""
  if last == first then return line, last end
  local tail, tags = split_task_tags(lines[last])
  return line .. tags, last, tail
end

function M.edit_task(lines, first, transform)
  local line, last, tail = M.task_line(lines, first)
  local updated, changed = transform(line)
  if not updated or changed == false or updated == line then return false, last end
  if tail then
    local head, tags = split_task_tags(updated)
    lines[last] = tail .. tags
    -- A heading keyword can change width (TODO -> DOING).
    local indent = M.continuation_indent(head)
    if indent and indent ~= lines[last]:match("^%s*") then
      for i = first + 1, last do lines[i] = lines[i]:gsub("^%s*", indent) end
    end
    lines[first] = head
  else
    lines[first] = updated
  end
  return true, last
end

--- Return contextual auto-prefix template for a new line created after `line` (`#27`, `#16`).
---@param line string
---@return string|nil prefix
function M.smart_newline_template(line)
  if type(line) ~= "string" then
    return nil
  end
  if M.is_table_line(line) then
    local cols = #split_table_cells(line)
    local cells = {}
    for _ = 1, cols do cells[#cells + 1] = "  " end
    return "|" .. table.concat(cells, "|") .. "|"
  end
  local prefix = M.continuation_indent(line) or M.list_template(line)
  if prefix then return prefix end
  local qi, qr = line:match("^(%s*>%s*)(.*)$")
  if qi then
    if vim.trim(qr) == "" then return "" end
    return qi
  end
  return nil
end

--- Format the table at `lnum` and compute cursor column for next/prev cell (`#27`).
--- When stepping forward past the last column, appends a new empty column across the table.
---@param lines string[]
---@param lnum integer  1-indexed
---@param col0 integer  0-indexed
---@param dir integer   1 = next cell, -1 = previous cell
---@return string[] new_lines, integer target_lnum, integer target_col0, boolean changed
--- Move to the next/previous cell in a Markdown table.
--- By default (`extend_col = true`), Insert `<Tab>` past the last column extends a new column.
--- With `extend_col = false` (Normal mode `#101`), `<Tab>`/`<S-Tab>` wraps across non-separator rows without mutating columns.
---@param lines string[]
---@param lnum integer 1-indexed
---@param col0 integer 0-indexed
---@param dir integer 1 or -1
---@param opts table|nil { extend_col = boolean|nil }
function M.table_cell_step(lines, lnum, col0, dir, opts)
  dir = dir or 1
  opts = opts or {}
  local extend_col = opts.extend_col ~= false
  local cur_line = lines[lnum] or ""
  if not M.is_table_line(cur_line) then
    return lines, lnum, col0, false
  end
  local s, e = lnum, lnum
  while s > 1 and M.is_table_line(lines[s - 1]) do s = s - 1 end
  while e < #lines and M.is_table_line(lines[e + 1]) do e = e + 1 end

  local function count_cells(row)
    return math.max(1, #split_table_cells(row))
  end
  local function step_data_row(from, step)
    local span = e - s + 1
    if span <= 1 then return from end
    local r = from
    for _ = 1, span do
      r = r + step
      if r > e then r = s end
      if r < s then r = e end
      if not M.is_table_sep_line(lines[r]) then
        return r
      end
    end
    return from
  end

  local pipes = pipe_positions(cur_line)
  local cur_cell = 1
  local col1 = (tonumber(col0) or 0) + 1
  for i = 1, #pipes - 1 do
    if col1 >= pipes[i] and col1 < pipes[i + 1] then
      cur_cell = i
      break
    elseif col1 >= pipes[#pipes] then
      cur_cell = math.max(1, #pipes - 1)
    end
  end
  local max_cells = count_cells(cur_line)
  local target_cell = cur_cell + dir
  local target_lnum = lnum

  local working = vim.deepcopy(lines)
  local changed = false
  if opts.next_row == true then
    local next_r = nil
    for r = lnum + 1, e do
      if not M.is_table_sep_line(working[r]) then
        next_r = r
        break
      end
    end
    if next_r then
      target_lnum = next_r
      target_cell = 1
    else
      local fs, fe, fblock = M.format_table(working, lnum)
      if fs and fe and fblock then
        for i = fs, fe do
          local new_row = fblock[i - fs + 1]
          if new_row and new_row ~= working[i] then
            working[i] = new_row
            changed = true
          end
        end
      end
      if e < #working then
        local below = working[e + 1] or ""
        local nb = below:find("%S")
        return working, e + 1, nb and (nb - 1) or 0, changed
      end
      return working, lnum, math.min(#(working[lnum] or ""), col0), changed
    end
  elseif dir > 0 and target_cell > max_cells then
    if extend_col then
      -- Extend every row in the table with one new column.
      for r = s, e do
        local trimmed = working[r]:gsub("%s+$", "")
        if trimmed:match("^|%s*[-: |]+%s*|$") then
          working[r] = trimmed .. " --- |"
        else
          working[r] = trimmed .. "     |"
        end
      end
      changed = true
      target_cell = max_cells + 1
    else
      target_lnum = step_data_row(lnum, 1)
      target_cell = 1
    end
  elseif dir < 0 and target_cell < 1 then
    target_lnum = step_data_row(lnum, -1)
    target_cell = count_cells(working[target_lnum] or cur_line)
  end

  local fs, fe, fblock = M.format_table(working, target_lnum)
  if fs and fe and fblock then
    for i = fs, fe do
      local new_row = fblock[i - fs + 1]
      if new_row and new_row ~= working[i] then
        working[i] = new_row
        changed = true
      end
    end
  end
  local new_pipes = pipe_positions(working[target_lnum] or "")
  local target_col0 = 0
  if new_pipes[target_cell] then
    -- Land right after `| ` (1-based pipe + 2 -> 0-based pipe + 1).
    target_col0 = math.min(#(working[target_lnum] or ""), new_pipes[target_cell] + 1)
  end
  return working, target_lnum, target_col0, changed
end

--- Return supported date candidates matching `resolve_date_input()` (`#17` / `#28`).
---@param prefix string|nil
---@return string[]
function M.date_candidates(prefix)
  local today = M.today_str(0)
  local base = {
    today,
    M.today_str(1),
    M.today_str(3),
    M.today_str(7),
    "today",
    "tomorrow",
    "+1d",
    "+3d",
    "+7d",
    "+14d",
    "+1w",
  }
  local p = vim.trim(tostring(prefix or "")):lower()
  if p == "" then
    return base
  end
  local out = {}
  for _, c in ipairs(base) do
    if c:lower():sub(1, #p) == p then
      out[#out + 1] = c
    end
  end
  return #out > 0 and out or base
end

return M
