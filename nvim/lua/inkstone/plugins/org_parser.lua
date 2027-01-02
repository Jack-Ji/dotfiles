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

local function add_days(date_str, delta_days)
  local t = M.parse_date(date_str)
  if not t then
    return nil
  end
  return os.date("%Y-%m-%d", t + (tonumber(delta_days) or 0) * 86400)
end

local function add_months(date_str, delta_months)
  local y, m, d = date_str:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then
    return nil
  end
  local total = tonumber(y) * 12 + (tonumber(m) - 1) + (tonumber(delta_months) or 0)
  local ny = math.floor(total / 12)
  local nm = (total % 12) + 1
  local nd = math.min(tonumber(d), days_in_month(ny, nm))
  return string.format("%04d-%02d-%02d", ny, nm, nd)
end

local function add_years(date_str, delta_years)
  return add_months(date_str, (tonumber(delta_years) or 0) * 12)
end

local WEEKDAY_MAP = {
  sun = 1, sunday = 1,
  mon = 2, monday = 2,
  tue = 3, tues = 3, tuesday = 3,
  wed = 4, wednesday = 4,
  thu = 5, thur = 5, thurs = 5, thursday = 5,
  fri = 6, friday = 6,
  sat = 7, saturday = 7,
}

local function valid_time_str(tm)
  if type(tm) ~= "string" then
    return nil
  end
  local h, m = tm:match("^(%d%d):(%d%d)$")
  if not h then
    return nil
  end
  local hn, mn = tonumber(h), tonumber(m)
  if hn < 0 or hn > 23 or mn < 0 or mn > 59 then
    return nil
  end
  return string.format("%02d:%02d", hn, mn)
end

local function parse_repeater_str(rep)
  if type(rep) ~= "string" then
    return nil
  end
  local kind, rest
  if rep:sub(1, 2) == ".+" then
    kind, rest = ".+", rep:sub(3)
  elseif rep:sub(1, 2) == "++" then
    kind, rest = "++", rep:sub(3)
  elseif rep:sub(1, 1) == "+" then
    kind, rest = "+", rep:sub(2)
  else
    return nil
  end
  local num, unit = rest:match("^(%d+)([dwmy])$")
  if not num then
    return nil
  end
  local n = tonumber(num)
  if not n or n < 1 then
    return nil
  end
  return kind, n, unit, (kind .. tostring(n) .. unit)
end

--- Parse a full Org date spec: "YYYY-MM-DD [HH:MM] [+|.++|++<N><d|w|m|y>]".
---@param raw string|nil
---@return table|nil
function M.parse_date_spec(raw)
  if type(raw) ~= "string" then
    return nil
  end
  local s = vim.trim(raw):gsub("%s+", " ")
  if s == "" then
    return nil
  end
  local parts = vim.split(s, " ", { trimempty = true })
  if #parts < 1 or #parts > 3 then
    return nil
  end
  local d = parts[1]
  if not M.parse_date(d) then
    return nil
  end
  local tm, rep, rkind, rnum, runit = nil, nil, nil, nil, nil
  for idx = 2, #parts do
    local tok = parts[idx]
    if not tm and tok:match("^%d%d:%d%d$") then
      tm = valid_time_str(tok)
      if not tm then
        return nil
      end
    elseif not rep and tok:match("^[%.%+]+%d+[dwmy]$") then
      local k, n, u, norm = parse_repeater_str(tok)
      if not k then
        return nil
      end
      rkind, rnum, runit, rep = k, n, u, norm
    else
      return nil
    end
  end
  local norm_parts = { d }
  if tm then norm_parts[#norm_parts + 1] = tm end
  if rep then norm_parts[#norm_parts + 1] = rep end
  return {
    raw = table.concat(norm_parts, " "),
    date = d,
    time = tm,
    repeater = rep,
    repeater_kind = rkind,
    repeater_num = rnum,
    repeater_unit = runit,
  }
end

local MONTH_MAP = {
  jan = 1, january = 1,
  feb = 2, february = 2,
  mar = 3, march = 3,
  apr = 4, april = 4,
  may = 5,
  jun = 6, june = 6,
  jul = 7, july = 7,
  aug = 8, august = 8,
  sep = 9, sept = 9, september = 9,
  oct = 10, october = 10,
  nov = 11, november = 11,
  dec = 12, december = 12,
}

--- Compute ISO 8601 week year and week number (Monday start, week 1 contains Jan 4).
---@param date_str string|nil
---@return integer|nil iso_year, integer|nil iso_week
function M.iso_week(date_str)
  local ts = M.parse_date(date_str)
  if not ts then
    return nil, nil
  end
  local wd = tonumber(os.date("%w", ts)) -- 0=Sun..6=Sat
  local iso_wd = wd == 0 and 7 or wd -- 1=Mon..7=Sun
  local thu_ts = ts + (4 - iso_wd) * 86400
  local iso_year = tonumber(os.date("%Y", thu_ts))
  local yday = tonumber(os.date("%j", thu_ts))
  local week = math.floor((yday - 1) / 7) + 1
  return iso_year, week
end

local function iso_week_monday(year, week)
  if not year or not week or week < 1 or week > 53 then
    return nil
  end
  local jan4 = string.format("%04d-01-04", year)
  local jan4_ts = M.parse_date(jan4)
  if not jan4_ts then
    return nil
  end
  local wd = tonumber(os.date("%w", jan4_ts))
  local iso_wd = wd == 0 and 7 or wd
  local mon_ts = jan4_ts - (iso_wd - 1) * 86400 + (week - 1) * 7 * 86400
  local out = os.date("%Y-%m-%d", mon_ts)
  local iy, iw = M.iso_week(out)
  if iy == year and iw == week then
    return out
  end
  return nil
end

--- Shift only the date portion of a date spec, preserving existing HH:MM and repeater.
--- Adapted from xheisenbugx/org.nvim (MIT License).
---@param spec_str string|nil
---@param unit "d"|"w"|"m"|"y"
---@param delta integer
---@return string|nil new_spec_str
function M.shift_date_spec(spec_str, unit, delta)
  local sp = M.parse_date_spec(spec_str)
  if not sp then
    return nil
  end
  local n = tonumber(delta) or 0
  local next_d = sp.date
  if unit == "d" then
    next_d = add_days(sp.date, n)
  elseif unit == "w" then
    next_d = add_days(sp.date, n * 7)
  elseif unit == "m" then
    next_d = add_months(sp.date, n)
  elseif unit == "y" then
    next_d = add_years(sp.date, n)
  else
    return nil
  end
  if not next_d then
    return nil
  end
  local out = { next_d }
  if sp.time then out[#out + 1] = sp.time end
  if sp.repeater then out[#out + 1] = sp.repeater end
  return table.concat(out, " ")
end

--- Resolve user date input with optional time & repeater.
--- Adapted in part from xheisenbugx/org.nvim (MIT License).
--- Supports: today, tomorrow, yesterday, +/-Nd, +/-Nw, +/-Nm, +/-Ny, weekdays (mon / next fri),
--- month/day (sep 15 / 15 sep / 2028 sep 15), ISO weeks (w39 / 2027-w05),
--- YYYY-MM-DD, optional HH:MM, optional repeater (+1w, .+2d, ++1m), or "" / clear / none.
---@param input string|nil
---@param base_date_str string|nil  Optional YYYY-MM-DD reference date (defaults to today)
---@return string|nil resolved (empty string means clear), string|nil err
function M.resolve_date_input(input, base_date_str)
  if input == nil then
    return nil, "empty"
  end
  local s = vim.trim(tostring(input)):lower():gsub("%s+", " ")
  if s == "" or s == "clear" or s == "none" then
    return "", nil
  end
  local base = (base_date_str and M.parse_date(base_date_str)) and base_date_str or M.today_str(0)
  local base_ts = M.parse_date(base)

  -- Extract optional trailing repeater (only when separated by whitespace so "+1w" alone is a date offset).
  local rep_norm = nil
  local head, tail_rep = s:match("^(.-)%s+([%.%+]+%d+[dwmy])$")
  if tail_rep then
    local k, _, _, rn = parse_repeater_str(tail_rep)
    if not k then
      return nil, "invalid repeater (use +1d, .+2d, ++1w, +1m, +1y)"
    end
    rep_norm = rn
    s = vim.trim(head)
  end

  -- Extract optional trailing HH:MM time.
  local tm_norm = nil
  local head2, tail_tm = s:match("^(.-)%s+(%d%d:%d%d)$")
  if tail_tm then
    tm_norm = valid_time_str(tail_tm)
    if not tm_norm then
      return nil, "invalid time (use HH:MM, 00:00..23:59)"
    end
    s = vim.trim(head2)
  end

  local resolved_date = nil
  if s == "today" or s == "0" then
    resolved_date = base
  elseif s == "tomorrow" or s == "tmr" then
    resolved_date = add_days(base, 1)
  elseif s == "yesterday" then
    resolved_date = add_days(base, -1)
  elseif s:match("^([%+%-])(%d+)d?$") then
    local sign, num = s:match("^([%+%-])(%d+)d?$")
    local delta = tonumber(num) * (sign == "-" and -1 or 1)
    resolved_date = add_days(base, delta)
  elseif s:match("^([%+%-])(%d+)w$") then
    local sign, num = s:match("^([%+%-])(%d+)w$")
    local delta = tonumber(num) * 7 * (sign == "-" and -1 or 1)
    resolved_date = add_days(base, delta)
  elseif s:match("^([%+%-])(%d+)m$") then
    local sign, num = s:match("^([%+%-])(%d+)m$")
    local delta = tonumber(num) * (sign == "-" and -1 or 1)
    resolved_date = add_months(base, delta)
  elseif s:match("^([%+%-])(%d+)y$") then
    local sign, num = s:match("^([%+%-])(%d+)y$")
    local delta = tonumber(num) * (sign == "-" and -1 or 1)
    resolved_date = add_years(base, delta)
  elseif s:match("^next%s+(%a+)$") then
    local wd_name = s:match("^next%s+(%a+)$")
    local target_wday = WEEKDAY_MAP[wd_name]
    if target_wday and base_ts then
      local cur_wday = tonumber(os.date("%w", base_ts)) + 1 -- 1=Sun..7=Sat
      local cur_mon_idx = (cur_wday + 5) % 7 -- 0=Mon..6=Sun
      local tgt_mon_idx = (target_wday + 5) % 7
      local delta = (7 - cur_mon_idx) + tgt_mon_idx
      resolved_date = add_days(base, delta)
    end
  elseif WEEKDAY_MAP[s] and base_ts then
    local target_wday = WEEKDAY_MAP[s]
    local cur_wday = tonumber(os.date("%w", base_ts)) + 1
    local delta = (target_wday - cur_wday) % 7
    if delta == 0 then
      delta = 7
    end
    resolved_date = add_days(base, delta)
  elseif s:match("^%d%d%d%d%-%d%d%-%d%d$") and M.parse_date(s) then
    resolved_date = s
  elseif s:match("^w(%d%d?)$") then
    local wk = tonumber(s:match("^w(%d%d?)$"))
    local by = tonumber(base:sub(1, 4))
    resolved_date = iso_week_monday(by, wk)
  elseif s:match("^(%d%d%d%d)%-w(%d%d?)$") then
    local yr, wk = s:match("^(%d%d%d%d)%-w(%d%d?)$")
    resolved_date = iso_week_monday(tonumber(yr), tonumber(wk))
  else
    local y_opt, mon_s, day_s = s:match("^(%d%d%d%d)%s+(%a+)%s+(%d%d?)$")
    if not mon_s then
      mon_s, day_s, y_opt = s:match("^(%a+)%s+(%d%d?)%s+(%d%d%d%d)$")
    end
    if not mon_s then
      mon_s, day_s = s:match("^(%a+)%s+(%d%d?)$")
    end
    if not mon_s then
      day_s, mon_s, y_opt = s:match("^(%d%d?)%s+(%a+)%s*(%d*)$")
      if y_opt == "" then y_opt = nil end
    end
    local mn = mon_s and MONTH_MAP[mon_s] or nil
    local dn = day_s and tonumber(day_s) or nil
    if mn and dn and dn >= 1 and dn <= 31 then
      local yr = y_opt and tonumber(y_opt) or tonumber(base:sub(1, 4))
      local cand = string.format("%04d-%02d-%02d", yr, mn, dn)
      if M.parse_date(cand) then
        if not y_opt and cand < base then
          local next_cand = string.format("%04d-%02d-%02d", yr + 1, mn, dn)
          if M.parse_date(next_cand) then
            cand = next_cand
          end
        end
        resolved_date = cand
      end
    end
  end

  if not resolved_date then
    return nil, "invalid date (use YYYY-MM-DD, today, tomorrow, yesterday, mon/next fri, +3d/+1w/+1m/+1y, optional HH:MM and +1w repeater)"
  end
  local out = { resolved_date }
  if tm_norm then out[#out + 1] = tm_norm end
  if rep_norm then out[#out + 1] = rep_norm end
  return table.concat(out, " "), nil
end

--- Advance a repeating Org date spec according to Emacs Org repeater rules (`+`, `.+`, `++`).
---@param date_spec_str string|nil
---@param base_date_str string|nil  Reference completion date (defaults to today)
---@return string|nil new_spec_str, string|nil next_date
function M.advance_repeater_date(date_spec_str, base_date_str)
  local spec = M.parse_date_spec(date_spec_str)
  if not spec or not spec.repeater then
    return nil, nil
  end
  local base = (base_date_str and M.parse_date(base_date_str)) and base_date_str or M.today_str(0)
  local function step(d)
    if spec.repeater_unit == "d" then
      return add_days(d, spec.repeater_num)
    elseif spec.repeater_unit == "w" then
      return add_days(d, spec.repeater_num * 7)
    elseif spec.repeater_unit == "m" then
      return add_months(d, spec.repeater_num)
    elseif spec.repeater_unit == "y" then
      return add_years(d, spec.repeater_num)
    end
    return nil
  end

  local next_d = nil
  if spec.repeater_kind == ".+" then
    next_d = step(base)
  elseif spec.repeater_kind == "++" then
    next_d = step(spec.date)
    local guard = 0
    while next_d and next_d <= base and guard < 5000 do
      next_d = step(next_d)
      guard = guard + 1
    end
  else
    next_d = step(spec.date)
  end
  if not next_d then
    return nil, nil
  end
  local out = { next_d }
  if spec.time then out[#out + 1] = spec.time end
  out[#out + 1] = spec.repeater
  return table.concat(out, " "), next_d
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

--- Scan optional YAML frontmatter at top of document (lines 1..N closed by --- or ...).
--- Returns nil immediately when line 1 is not `---`, or when no closing delimiter exists.
---@param lines string[]
---@return table|nil { start_lnum = 1, end_lnum = integer, fields = table<string,string> }
local function scan_frontmatter(lines)
  if not lines or not lines[1] or not lines[1]:match("^%-%-%-%s*$") then
    return nil
  end
  local close_idx = nil
  for i = 2, #lines do
    local l = lines[i] or ""
    if l:match("^%-%-%-%s*$") or l:match("^%.%.%.%s*$") then
      close_idx = i
      break
    end
  end
  if not close_idx then
    return nil
  end
  local fields = {}
  for i = 2, close_idx - 1 do
    local l = lines[i] or ""
    if not l:match("^%s*$") and not l:match("^%s*#") then
      local k, v = l:match("^([%w_%-]+)%s*:%s*(.*)$")
      if k then
        fields[k] = vim.trim(v)
      end
    end
  end
  return { start_lnum = 1, end_lnum = close_idx, fields = fields }
end

--- Byte-preserving inline code span masker. Replaces matched backtick spans with ASCII spaces
--- so byte offsets outside inline code remain 1-to-1 with the original line.
---@param line string
---@return string
function M.mask_inline_code(line)
  if type(line) ~= "string" or not line:find("`", 1, true) then
    return line
  end
  local n = #line
  local out = {}
  local i = 1
  while i <= n do
    local ch = line:sub(i, i)
    if ch == "\\" and i < n and line:sub(i + 1, i + 1) == "`" then
      out[#out + 1] = "\\`"
      i = i + 2
    elseif ch == "`" then
      local j = i
      while j <= n and line:sub(j, j) == "`" do
        j = j + 1
      end
      local run_len = j - i
      local close_end = nil
      local k = j
      while k <= n do
        if line:sub(k, k) == "`" then
          local m = k
          while m <= n and line:sub(m, m) == "`" do
            m = m + 1
          end
          if (m - k) == run_len then
            close_end = m - 1
            break
          end
          k = m
        else
          k = k + 1
        end
      end
      if close_end then
        out[#out + 1] = string.rep(" ", close_end - i + 1)
        i = close_end + 1
      else
        out[#out + 1] = line:sub(i, j - 1)
        i = j
      end
    else
      local nxt = line:find("[\\`]", i)
      if nxt then
        out[#out + 1] = line:sub(i, nxt - 1)
        i = nxt
      else
        out[#out + 1] = line:sub(i)
        break
      end
    end
  end
  return table.concat(out)
end

local function fence_marker(line, is_opening)
  local ticks, rest = line:match("^%s*(```+)(.*)$")
  if ticks then
    if is_opening and rest:find("`", 1, true) then
      return nil, 0
    end
    return "`", #ticks
  end
  local tildes = line:match("^%s*(~~~+)")
  if tildes then
    return "~", #tildes
  end
  return nil, 0
end

local function update_fence_state(line, fence_char, fence_len)
  local ch, len = fence_marker(line, fence_char == nil)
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

--- Return true when `target_lnum` lies inside YAML frontmatter or a fenced code block.
---@param lines string[]
---@param target_lnum integer
---@return boolean
function M.is_ignored_line(lines, target_lnum)
  if not lines or type(target_lnum) ~= "number" or target_lnum < 1 or target_lnum > #lines then
    return false
  end
  local fm = scan_frontmatter(lines)
  local start_i = 1
  if fm then
    if target_lnum <= fm.end_lnum then
      return true
    end
    start_i = fm.end_lnum + 1
  end
  local fence_char, fence_len = nil, 0
  for i = start_i, math.min(#lines, target_lnum) do
    local inf
    fence_char, fence_len, inf = update_fence_state(lines[i] or "", fence_char, fence_len)
    if i == target_lnum then
      return inf
    end
  end
  return false
end

local CJK_PUNCT_SET = {
  ["。"] = true, ["，"] = true, ["、"] = true, ["；"] = true,
  ["："] = true, ["？"] = true, ["！"] = true, ["（"] = true,
  ["）"] = true, ["【"] = true, ["】"] = true, ["《"] = true,
  ["》"] = true, ["“"] = true, ["”"] = true, ["‘"] = true,
  ["’"] = true, ["—"] = true, ["…"] = true, ["·"] = true,
  ["　"] = true,
}

local function is_valid_tag(tag)
  if type(tag) ~= "string" or tag == "" then
    return false
  end
  local i, n = 1, #tag
  while i <= n do
    local b = tag:byte(i)
    if b < 0x80 then
      local ch = tag:sub(i, i)
      if not ch:match("[%w_%-]") then
        return false
      end
      i = i + 1
    else
      local len = 2
      if b >= 0xF0 then len = 4
      elseif b >= 0xE0 then len = 3 end
      if i + len - 1 > n then
        return false
      end
      local utf8_ch = tag:sub(i, i + len - 1)
      if CJK_PUNCT_SET[utf8_ch] then
        return false
      end
      i = i + len
    end
  end
  return true
end

--- Parse `@effort(...)` duration string (e.g. "2h", "30m", "1h30m", "0:45", "1:30").
---@param str string|nil
---@return string|nil normalized, integer|nil seconds
function M.parse_effort(str)
  if type(str) ~= "string" then
    return nil, nil
  end
  local s = vim.trim(str):lower()
  if s == "" then
    return nil, nil
  end
  local hh, mm = s:match("^(%d+):(%d%d)$")
  if hh then
    local hn, mn = tonumber(hh), tonumber(mm)
    if mn >= 60 then
      return nil, nil
    end
    local total = hn * 3600 + mn * 60
    if total <= 0 then return nil, nil end
    if hn > 0 then
      return (mn > 0 and string.format("%dh%dm", hn, mn) or string.format("%dh", hn)), total
    end
    return string.format("%dm", mn), total
  end
  local total = 0
  local rest = s
  local h = s:match("(%d+)h")
  if h then total = total + tonumber(h) * 3600; rest = rest:gsub("%d+h", "", 1) end
  local m = s:match("(%d+)m")
  if m then total = total + tonumber(m) * 60; rest = rest:gsub("%d+m", "", 1) end
  local sec = s:match("(%d+)s")
  if sec then total = total + tonumber(sec); rest = rest:gsub("%d+s", "", 1) end
  if total <= 0 or vim.trim(rest) ~= "" then
    return nil, nil
  end
  local ch = math.floor(total / 3600)
  local cm = math.floor((total % 3600) / 60)
  local cs = total % 60
  if ch > 0 then
    return (cm > 0 and string.format("%dh%dm", ch, cm) or string.format("%dh", ch)), total
  elseif cm > 0 then
    return string.format("%dm", cm), total
  end
  return string.format("%ds", cs), total
end

--- Extract `@due(...)`, `@sched(...)`, or `@done(...)` outside inline code spans.
---@param line string|nil
---@param kind "due"|"sched"|"done"
---@return table|nil spec (from parse_date_spec)
function M.extract_date_attr(line, kind)
  if type(line) ~= "string" then
    return nil
  end
  local masked = M.mask_inline_code(line)
  local inner = masked:match("@" .. kind .. "%(([^%)]+)%)")
  if not inner then
    return nil
  end
  return M.parse_date_spec(inner)
end

local function extract_meta_and_cookies_single_pass(text, lnum, base_offset, span_out, skip_cookies)
  local masked = M.mask_inline_code(text)
  local tags = {}
  local due_spec, sched_spec, done_spec = nil, nil, nil
  local clock_val, effort_val = nil, nil
  local first_cookie = nil
  local strip_ranges = {}

  local function record_strip(s, e)
    local ls = s
    while ls > 1 and masked:sub(ls - 1, ls - 1):match("%s") do
      ls = ls - 1
    end
    strip_ranges[#strip_ranges + 1] = { ls, e }
  end

  if not skip_cookies and masked:find("[", 1, true) then
    for _, pat in ipairs({ "%[%d+/%d+%]", "%[%d+%%%]", "%[/%]", "%[%%%]" }) do
      local pos = 1
      while true do
        local s, e = masked:find(pat, pos)
        if not s then
          break
        end
        if not first_cookie then
          first_cookie = masked:sub(s + 1, e - 1)
        end
        record_strip(s, e)
        if span_out then
          span_out[#span_out + 1] = {
            lnum = lnum,
            col_s = base_offset + s - 1,
            col_e = base_offset + e,
            kind = "cookie",
            value = masked:sub(s + 1, e - 1),
          }
        end
        pos = e + 1
      end
    end
  end

  if masked:find("@", 1, true) then
    local pos = 1
    while true do
      local s, e, name, inner = masked:find("@([%w_]+)%(([^%)]*)%)", pos)
      if not s then
        break
      end
      if name == "due" then
        local sp = M.parse_date_spec(inner)
        if sp then
          due_spec = sp
          record_strip(s, e)
          if span_out then
            span_out[#span_out + 1] = {
              lnum = lnum, col_s = base_offset + s - 1, col_e = base_offset + e,
              kind = "due", date = sp.date, raw = sp.raw,
            }
          end
        end
      elseif name == "sched" then
        local sp = M.parse_date_spec(inner)
        if sp then
          sched_spec = sp
          record_strip(s, e)
          if span_out then
            span_out[#span_out + 1] = {
              lnum = lnum, col_s = base_offset + s - 1, col_e = base_offset + e,
              kind = "sched", date = sp.date, raw = sp.raw,
            }
          end
        end
      elseif name == "done" then
        local sp = M.parse_date_spec(inner)
        if sp then
          done_spec = sp
          record_strip(s, e)
          if span_out then
            span_out[#span_out + 1] = {
              lnum = lnum, col_s = base_offset + s - 1, col_e = base_offset + e,
              kind = "done", date = sp.date, raw = sp.raw,
            }
          end
        end
      elseif name == "archived" then
        local sp = M.parse_date_spec(inner)
        if sp then
          record_strip(s, e)
        end
      elseif name == "clock" then
        if inner ~= "" then
          clock_val = inner
          if span_out then
            span_out[#span_out + 1] = {
              lnum = lnum, col_s = base_offset + s - 1, col_e = base_offset + e,
              kind = "clock", value = inner,
            }
          end
        end
      elseif name == "effort" then
        local eff = M.parse_effort(inner)
        if eff then
          effort_val = eff
          record_strip(s, e)
          if span_out then
            span_out[#span_out + 1] = {
              lnum = lnum, col_s = base_offset + s - 1, col_e = base_offset + e,
              kind = "effort", value = eff,
            }
          end
        end
      end
      pos = e + 1
    end
  end

  if masked:find(":", 1, true) then
    local search_p = 1
    while true do
      local s, e, block = masked:find("(:[^%s@\\]+:)", search_p)
      if not s then
        break
      end
      local prev_ok = (s == 1) or masked:sub(s - 1, s - 1):match("%s") ~= nil
      local after = masked:sub(e + 1)
      local next_ok = after:match("^%s*$") ~= nil
        or after:match("^%s+@") ~= nil
        or after:match("^%s*\\%s*$") ~= nil
        or after:match("^\\%s*$") ~= nil
      if prev_ok and next_ok and #block >= 3 then
        local candidate_tags = {}
        local all_ok = true
        local inner_block = block:sub(2, -2)
        for seg in (inner_block .. ":"):gmatch("([^:]*):") do
          if not is_valid_tag(seg) then
            all_ok = false
            break
          end
          candidate_tags[#candidate_tags + 1] = seg
        end
        if all_ok and #candidate_tags > 0 then
          tags = candidate_tags
          record_strip(s, e)
          if span_out then
            span_out[#span_out + 1] = {
              lnum = lnum, col_s = base_offset + s - 1, col_e = base_offset + e,
              kind = "tag", value = block,
            }
          end
          break
        end
      end
      search_p = s + 1
    end
  end

  local clean = text
  if #strip_ranges > 0 then
    table.sort(strip_ranges, function(a, b) return a[1] < b[1] end)
    local parts = {}
    local cur = 1
    for _, r in ipairs(strip_ranges) do
      if r[1] > cur then
        parts[#parts + 1] = text:sub(cur, r[1] - 1)
      end
      if r[2] + 1 > cur then
        cur = r[2] + 1
      end
    end
    if cur <= #text then
      parts[#parts + 1] = text:sub(cur)
    end
    clean = table.concat(parts)
  end
  clean = vim.trim(clean)
  return clean, first_cookie, tags, due_spec, sched_spec, done_spec, clock_val, effort_val
end

local function parse_heading(line, lnum, file_path, span_out)
  local hashes, rest = line:match("^(#+)%s+(.*)$")
  if not hashes or #hashes > 6 then
    return nil
  end
  local level = #hashes
  local offset = #line - #rest
  local cursor = rest
  local kw = nil
  local first_word, after_kw = cursor:match("^(%u+)%s+(.*)$")
  if first_word and HEADING_STATE_SET[first_word] then
    kw = first_word
    if span_out then
      span_out[#span_out + 1] = {
        lnum = lnum,
        col_s = offset,
        col_e = offset + #kw,
        kind = "state",
        state = kw,
      }
    end
    offset = offset + (#cursor - #after_kw)
    cursor = after_kw
  elseif HEADING_STATE_SET[vim.trim(cursor)] then
    kw = vim.trim(cursor)
    local ks = cursor:find(kw, 1, true) or 1
    if span_out then
      span_out[#span_out + 1] = {
        lnum = lnum,
        col_s = offset + ks - 1,
        col_e = offset + ks - 1 + #kw,
        kind = "state",
        state = kw,
      }
    end
    cursor = ""
  end

  local prio = nil
  local p, after_p = cursor:match("^%[#([ABC])%]%s*(.*)$")
  if p then
    prio = p
    if span_out then
      span_out[#span_out + 1] = {
        lnum = lnum,
        col_s = offset,
        col_e = offset + 4,
        kind = "priority",
        value = p,
      }
    end
    offset = offset + (#cursor - #after_p)
    cursor = after_p
  end

  local clean_title, cookie, tags, due_spec, sched_spec, done_spec, clock_val, effort_val =
    extract_meta_and_cookies_single_pass(cursor, lnum, offset, span_out)

  return {
    kind = "heading",
    level = level,
    lnum = lnum,
    end_lnum = lnum,
    file = file_path,
    raw = line,
    state = kw,
    priority = prio,
    cookie = cookie,
    title = clean_title ~= "" and clean_title or vim.trim(rest),
    tags = tags,
    due = due_spec and due_spec.date or nil,
    due_raw = due_spec and due_spec.raw or nil,
    due_time = due_spec and due_spec.time or nil,
    due_repeater = due_spec and due_spec.repeater or nil,
    sched = sched_spec and sched_spec.date or nil,
    sched_raw = sched_spec and sched_spec.raw or nil,
    sched_time = sched_spec and sched_spec.time or nil,
    sched_repeater = sched_spec and sched_spec.repeater or nil,
    done = done_spec and done_spec.date or nil,
    clock = clock_val,
    effort = effort_val,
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

local function parse_checkbox(line, lnum, file_path, span_out)
  local indent, marker, mark, rest = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s+(.*)$")
  if not indent then
    indent, marker, mark, rest = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s+(.*)$")
  end
  if not indent then
    indent, marker, mark = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s*$")
    if not indent then
      indent, marker, mark = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s*$")
    end
    if not indent then
      return nil
    end
    rest = ""
  end
  local st = CHECKBOX_TO_STATE[mark] or "TODO"
  if span_out then
    local cb_start = line:find("[" .. mark .. "]", #indent + #marker + 1, true)
    if cb_start then
      span_out[#span_out + 1] = {
        lnum = lnum,
        col_s = cb_start - 1,
        col_e = cb_start + 2,
        kind = "checkbox",
        state = st,
      }
    end
  end
  local offset = #line - #rest
  local cursor = rest
  local prio = nil
  local p, after_p = cursor:match("^%[#([ABC])%]%s*(.*)$")
  if p then
    prio = p
    if span_out then
      span_out[#span_out + 1] = {
        lnum = lnum,
        col_s = offset,
        col_e = offset + 4,
        kind = "priority",
        value = p,
      }
    end
    offset = offset + (#cursor - #after_p)
    cursor = after_p
  end
  local clean_title, cookie, tags, due_spec, sched_spec, done_spec, clock_val, effort_val =
    extract_meta_and_cookies_single_pass(cursor, lnum, offset, span_out)
  return {
    kind = "checkbox",
    indent = line_indent_cols(indent),
    marker = marker,
    mark = mark,
    lnum = lnum,
    end_lnum = lnum,
    file = file_path,
    raw = line,
    state = st,
    priority = prio,
    cookie = cookie,
    title = clean_title,
    tags = tags,
    due = due_spec and due_spec.date or nil,
    due_raw = due_spec and due_spec.raw or nil,
    due_time = due_spec and due_spec.time or nil,
    due_repeater = due_spec and due_spec.repeater or nil,
    sched = sched_spec and sched_spec.date or nil,
    sched_raw = sched_spec and sched_spec.raw or nil,
    sched_time = sched_spec and sched_spec.time or nil,
    sched_repeater = sched_spec and sched_spec.repeater or nil,
    done = done_spec and done_spec.date or nil,
    clock = clock_val,
    effort = effort_val,
  }
end

local function collect_links(line, lnum, file_path, out)
  local masked = M.mask_inline_code(line)
  local pos = 1
  while true do
    local s, e, inner = masked:find("%[%[([^%]]+)%]%]", pos)
    if not s then
      break
    end
    local orig_inner = line:sub(s + 2, e - 2)
    local target_part, alias = orig_inner:match("^(.-)|(.*)$")
    local raw_target = vim.trim(target_part or orig_inner)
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

--- Count CJK characters + Latin/numeric words, ignoring YAML frontmatter and fenced code blocks.
---@param lines string[]
---@return table { words: integer, chars: integer, read_min: integer }
function M.count_words(lines)
  local words = 0
  local chars = 0
  local fence_char, fence_len = nil, 0
  local fm = scan_frontmatter(lines)
  local start_i = fm and (fm.end_lnum + 1) or 1

  for i = start_i, #(lines or {}) do
    local line = lines[i]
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
        if not CJK_PUNCT_SET[ch] then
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

local function merge_tags_unique(dst, src)
  if not src or #src == 0 then
    return
  end
  local seen = {}
  for _, t in ipairs(dst) do seen[t] = true end
  for _, t in ipairs(src) do
    if not seen[t] then
      seen[t] = true
      dst[#dst + 1] = t
    end
  end
end

--- Parse full document lines into headings, tasks, wiki links, spans, frontmatter, and word count.
---@param lines string[]
---@param file_path string|nil
---@return table
function M.parse_lines(lines, file_path)
  local headings = {}
  local tasks = {}
  local links = {}
  local spans = {}
  local fence_char, fence_len = nil, 0
  local fm = scan_frontmatter(lines)
  local start_i = fm and (fm.end_lnum + 1) or 1
  local skip_until = 0

  for i = start_i, #(lines or {}) do
    local line = lines[i]
    local in_fence
    fence_char, fence_len, in_fence = update_fence_state(line, fence_char, fence_len)
    if not in_fence then
      if i > skip_until then
        local h = parse_heading(line, i, file_path, spans)
        local task = nil
        if h then
          headings[#headings + 1] = h
          if h.state then
            tasks[#tasks + 1] = h
          end
          task = h
        else
          local cb = parse_checkbox(line, i, file_path, spans)
          if cb then
            tasks[#tasks + 1] = cb
            task = cb
          end
        end
        if task and line:find("\\", 1, true) then
          local last = M.task_title_end(lines, i)
          task.end_lnum = last
          if last > i then
            task.title = vim.trim(task.title:gsub("%s*\\%s*$", ""))
            local tail_tags, due_spec, sched_spec, done_spec, clock_val, effort_val
            _, _, tail_tags, due_spec, sched_spec, done_spec, clock_val, effort_val =
              extract_meta_and_cookies_single_pass(lines[last], last, 0, spans, true)
            merge_tags_unique(task.tags, tail_tags)
            if due_spec then
              task.due = due_spec.date
              task.due_raw = due_spec.raw
              task.due_time = due_spec.time
              task.due_repeater = due_spec.repeater
            end
            if sched_spec then
              task.sched = sched_spec.date
              task.sched_raw = sched_spec.raw
              task.sched_time = sched_spec.time
              task.sched_repeater = sched_spec.repeater
            end
            if done_spec then
              task.done = done_spec.date
            end
            if clock_val then
              task.clock = clock_val
            end
            if effort_val then
              task.effort = effort_val
            end
            skip_until = last
          end
        end
        collect_links(line, i, file_path, links)
      else
        collect_links(line, i, file_path, links)
      end
    end
  end

  return {
    frontmatter = fm,
    headings = headings,
    tasks = tasks,
    links = links,
    spans = spans,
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
  local fm = scan_frontmatter(lines)
  local fm_end = fm and fm.end_lnum or 0
  local fence_char, fence_len = nil, 0

  for i = 1, n do
    local line = lines[i] or ""
    if i <= fm_end then
      in_fence[i] = true
      is_fence_open[i] = false
      is_blank[i] = false
      raw_ind[i] = 0
    else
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
  local fm = scan_frontmatter(lines)
  local fm_end = fm and fm.end_lnum or 0
  if lnum <= fm_end then
    return nil, nil, nil
  end
  local fence_char, fence_len = nil, 0
  for i = fm_end + 1, lnum do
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
  local fm = scan_frontmatter(lines)
  local fm_end = fm and fm.end_lnum or 0
  if lnum <= fm_end then
    return 0
  end
  local fence_char, fence_len = nil, 0
  for i = fm_end + 1, lnum do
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
  local fm = scan_frontmatter(lines)
  local fm_end = fm and fm.end_lnum or 0
  local fence_char, fence_len = nil, 0
  for i = 1, n do
    local line = lines[i] or ""
    if i <= fm_end then
      in_fence[i] = true
      is_blank[i] = false
      raw_ind[i] = 0
    else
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

local function replace_attr_outside_code(line, attr_name, replacement)
  local masked = M.mask_inline_code(line)
  local pat = "@" .. attr_name .. "%b()"
  local ranges = {}
  local pos = 1
  while true do
    local s, e = masked:find(pat, pos)
    if not s then
      break
    end
    local ls = s
    if replacement == nil then
      while ls > 1 and masked:sub(ls - 1, ls - 1):match("%s") do
        ls = ls - 1
      end
    end
    ranges[#ranges + 1] = { ls, e }
    pos = e + 1
  end
  if #ranges == 0 then
    return line, false
  end
  local out = {}
  local cur = 1
  local replaced_first = false
  for _, r in ipairs(ranges) do
    if r[1] > cur then
      out[#out + 1] = line:sub(cur, r[1] - 1)
    end
    if replacement ~= nil and not replaced_first then
      out[#out + 1] = replacement
      replaced_first = true
    end
    cur = r[2] + 1
  end
  if cur <= #line then
    out[#out + 1] = line:sub(cur)
  end
  return table.concat(out), true
end

local function update_done_stamp(line, is_done)
  local cleaned = (replace_attr_outside_code(line, "done", nil)):gsub("%s+$", "")
  if is_done then
    return cleaned .. " @done(" .. M.today_str(0) .. ")"
  end
  return cleaned
end

local function apply_repeaters_on_line(line, base_date)
  local masked = M.mask_inline_code(line)
  local info = nil
  local out = line
  for _, kind in ipairs({ "due", "sched" }) do
    local inner = masked:match("@" .. kind .. "%(([^%)]+)%)")
    if inner then
      local next_spec = M.advance_repeater_date(inner, base_date)
      if next_spec then
        out = replace_attr_outside_code(out, kind, "@" .. kind .. "(" .. next_spec .. ")")
        masked = M.mask_inline_code(out)
        info = info or { repeated = true }
        info[kind] = next_spec
      end
    end
  end
  if info then
    return out, true, info
  end
  return line, false, nil
end

--- Cycle TODO/DOING/WAIT/DONE/CANCEL on headings, or [ ]/[/]/[x]/[-] on checkboxes.
--- When transitioning to DONE on a repeating task, advances repeating dates and keeps state TODO.
---@param line string
---@param opts table|nil { no_repeat = boolean|nil, base_date = string|nil }
---@return string new_line, boolean changed, string|nil new_state, table|nil info
function M.cycle_todo_line(line, opts)
  opts = opts or {}
  -- Checkbox list item
  local indent, marker, mark, rest = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s+(.*)$")
  if not indent then
    indent, marker, mark, rest = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s+(.*)$")
  end
  local has_space = true
  if not indent then
    indent, marker, mark = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s*$")
    if not indent then
      indent, marker, mark = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s*$")
    end
    rest = ""
    has_space = false
  end
  if indent then
    local next_mark = CHECKBOX_CYCLE[mark] or " "
    local next_state = CHECKBOX_TO_STATE[next_mark]
    local tail = has_space and (" " .. rest) or ""
    local out = string.format("%s%s [%s]%s", indent, marker, next_mark, tail)
    if next_state == "DONE" and not opts.no_repeat then
      local rep_out, did_rep, rep_info = apply_repeaters_on_line(out, opts.base_date)
      if did_rep then
        rep_out = string.format("%s%s [ ]%s", indent, marker,
          has_space and (" " .. (rep_out:match("^%s*[%-%*%+]%s+%[.%][%s]*(.*)$") or rep_out:match("^%s*%d+%.%s+%[.%][%s]*(.*)$") or rest)) or "")
        rep_out = update_done_stamp(rep_out, false)
        return rep_out, true, "TODO", rep_info
      end
    end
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
    if next_state == "DONE" and not opts.no_repeat then
      local rep_out, did_rep, rep_info = apply_repeaters_on_line(out, opts.base_date)
      if did_rep then
        local rep_body = rep_out:match("^#+%s+DONE%s+(.*)$") or body
        rep_out = hashes .. " TODO " .. rep_body
        rep_out = update_done_stamp(rep_out, false)
        return rep_out, true, "TODO", rep_info
      end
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
  if not indent then
    indent, marker, mark = line:match("^(%s*)([%-%*%+])%s+%[([%s/xX%-])%]%s*$")
    if not indent then
      indent, marker, mark = line:match("^(%s*)(%d+%.)%s+%[([%s/xX%-])%]%s*$")
    end
    r = ""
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

--- Set, replace, or clear @due(...) or @sched(...) outside inline code spans.
---@param line string
---@param kind "due"|"sched"
---@param date_str string  "" clears the date
---@return string
function M.set_date_on_line(line, kind, date_str)
  local tag = kind == "sched" and "sched" or "due"
  local cleaned = (replace_attr_outside_code(line, tag, nil)):gsub("%s+$", "")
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
  local masked = M.mask_inline_code(body)
  local pct = total_n > 0 and math.floor(done_n / total_n * 100 + 0.5) or 0
  local frac_str = string.format("[%d/%d]", done_n, total_n)
  local pct_str = string.format("[%d%%]", pct)
  local reps = {}
  for _, spec in ipairs({
    { "%[%d+/%d+%]", frac_str },
    { "%[/%]", frac_str },
    { "%[%d+%%%]", pct_str },
    { "%[%%%]", pct_str },
  }) do
    local pos = 1
    while true do
      local s, e = masked:find(spec[1], pos)
      if not s then break end
      reps[#reps + 1] = { s, e, spec[2] }
      pos = e + 1
    end
  end
  if #reps == 0 then
    return orig_line
  end
  table.sort(reps, function(a, b) return a[1] < b[1] end)
  local out = {}
  local cur = 1
  for _, r in ipairs(reps) do
    if r[1] >= cur then
      if r[1] > cur then
        out[#out + 1] = body:sub(cur, r[1] - 1)
      end
      out[#out + 1] = r[3]
      cur = r[2] + 1
    end
  end
  if cur <= #body then
    out[#out + 1] = body:sub(cur)
  end
  local updated = table.concat(out)
  if updated ~= body then
    return pfx .. updated
  end
  return orig_line
end

local function has_cookie_token(line)
  local _, body = split_checkbox_prefix(line)
  if body == "" then
    return false
  end
  local masked = M.mask_inline_code(body)
  return masked:find("%[%d+/%d+%]") ~= nil
    or masked:find("%[/%]") ~= nil
    or masked:find("%[%d+%%%]") ~= nil
    or masked:find("%[%%%]") ~= nil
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
  local fm = scan_frontmatter(lines)
  local fm_end = fm and fm.end_lnum or 0
  local fence_char, fence_len = nil, 0
  local skip_until = 0

  for ln = fm_end + 1, #lines do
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
    local has_done = M.extract_date_attr(tl, "done") ~= nil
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

--- Format the Markdown pipe table containing lnum (delegates to org_table).
---@param lines string[]
---@param lnum integer 1-indexed
---@return integer|nil start_lnum, integer|nil end_lnum, string[]|nil formatted_lines
function M.format_table(lines, lnum)
  return require("inkstone.plugins.org_table").format_table(lines, lnum)
end

--- Format all Markdown tables in lines (delegates to org_table).
---@param lines string[]
---@return string[] formatted_lines, boolean changed
function M.format_all_tables(lines)
  return require("inkstone.plugins.org_table").format_all_tables(lines)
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
  local masked = M.mask_inline_code(line)
  -- 1) Check [[wiki-link]] spans outside inline code
  local pos = 1
  while true do
    local s, e = masked:find("%[%[([^%]]+)%]%]", pos)
    if not s then
      break
    end
    if col1 >= s and col1 <= e then
      local inner = line:sub(s + 2, e - 2)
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

  -- 2) Check path:line reference (supports ~/, Windows drive paths, @/+, skips URLs and inline code)
  pos = 1
  while true do
    local s, e, tok = masked:find("([%a%d_./\\:%-~@+]+)", pos)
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
---@param opts table|nil { no_repeat = boolean|nil, base_date = string|nil }
---@return string new_line, boolean changed, table|nil info
function M.set_state_on_line(line, target_state, opts)
  opts = opts or {}
  if type(line) ~= "string" or not CHECKBOX_BY_STATE[target_state] then
    return line, false
  end
  local indent, bullet, mark, rest = line:match("^(%s*)([%-%*%+])%s+%[([ /xX%-])%]%s+(.*)$")
  if not indent then
    indent, bullet, mark, rest = line:match("^(%s*)(%d+%.)%s+%[([ /xX%-])%]%s+(.*)$")
  end
  local has_space = true
  if not indent then
    indent, bullet, mark = line:match("^(%s*)([%-%*%+])%s+%[([ /xX%-])%]%s*$")
    if not indent then
      indent, bullet, mark = line:match("^(%s*)(%d+%.)%s+%[([ /xX%-])%]%s*$")
    end
    rest = ""
    has_space = false
  end
  if indent then
    local nmark = CHECKBOX_BY_STATE[target_state]
    if target_state == "DONE" and not opts.no_repeat then
      local tail = has_space and (" " .. rest) or ""
      local cand = string.format("%s%s [x]%s", indent, bullet, tail)
      local rep_out, did_rep, rep_info = apply_repeaters_on_line(cand, opts.base_date)
      if did_rep then
        local rep_rest = has_space and (rep_out:match("^%s*[%-%*%+]%s+%[.%][%s]*(.*)$") or rep_out:match("^%s*%d+%.%s+%[.%][%s]*(.*)$") or rest) or ""
        local out = string.format("%s%s [ ]%s", indent, bullet, has_space and (" " .. rep_rest) or "")
        out = update_done_stamp(out, false)
        return out, true, rep_info
      end
    end
    if mark == nmark then
      return line, false
    end
    local tail = has_space and (" " .. rest) or ""
    local out = string.format("%s%s [%s]%s", indent, bullet, nmark, tail)
    out = update_done_stamp(out, target_state == "DONE")
    return out, out ~= line
  end
  local hashes, kw, hrest = line:match("^(#+)%s+([A-Z]+)%s+(.*)$")
  if hashes and CHECKBOX_BY_STATE[kw] then
    if target_state == "DONE" and not opts.no_repeat then
      local cand = string.format("%s DONE %s", hashes, hrest)
      local rep_out, did_rep, rep_info = apply_repeaters_on_line(cand, opts.base_date)
      if did_rep then
        local rep_body = rep_out:match("^#+%s+DONE%s+(.*)$") or hrest
        local out = string.format("%s TODO %s", hashes, rep_body)
        out = update_done_stamp(out, false)
        return out, true, rep_info
      end
    end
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
    if target_state == "DONE" and not opts.no_repeat then
      local cand = string.format("%s DONE %s", h2, r2)
      local rep_out, did_rep, rep_info = apply_repeaters_on_line(cand, opts.base_date)
      if did_rep then
        local rep_body = rep_out:match("^#+%s+DONE%s+(.*)$") or r2
        local out = string.format("%s TODO %s", h2, rep_body)
        out = update_done_stamp(out, false)
        return out, true, rep_info
      end
    end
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
  local masked = M.mask_inline_code(line)
  local prev = masked:match("@clock%(([^%)]+)%)")
  local total = (prev and parse_clock_compact(prev) or 0) + add_sec
  local tag = "@clock(" .. format_clock_compact(total) .. ")"
  if prev then
    local updated = replace_attr_outside_code(line, "clock", tag)
    return updated, total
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

local task_tags = { done = true, clock = true, effort = true, due = true, sched = true,
  archived = true, src = true, src_line = true }

local function split_task_tags(line)
  local masked = M.mask_inline_code(line)
  local ranges = {}
  local tags = {}
  local pos = 1
  while true do
    local s, e, ws, name, value = masked:find("(%s+)@([%w_]+)(%b())", pos)
    if not s then
      break
    end
    if task_tags[name] then
      ranges[#ranges + 1] = { s, e }
      tags[#tags + 1] = " @" .. name .. line:sub(s + #ws + 1 + #name, e)
    end
    pos = e + 1
  end
  if #ranges == 0 then
    return line, ""
  end
  local out = {}
  local cur = 1
  for _, r in ipairs(ranges) do
    if r[1] > cur then
      out[#out + 1] = line:sub(cur, r[1] - 1)
    end
    cur = r[2] + 1
  end
  if cur <= #line then
    out[#out + 1] = line:sub(cur)
  end
  return table.concat(out), table.concat(tags)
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
  local updated, changed, r3, r4 = transform(line)
  if not updated or changed == false or updated == line then return false, last, nil end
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
  local meta = type(r4) == "table" and r4 or (type(r3) == "table" and r3 or nil)
  return true, last, meta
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
  return require("inkstone.plugins.org_table").table_cell_step(lines, lnum, col0, dir, opts)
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
    "yesterday",
    "mon",
    "+1d",
    "+3d",
    "+7d",
    "+14d",
    "+1w",
    "+1m",
    "+1y",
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
