-- Pure-Lua Markdown table manager & safe spreadsheet formula evaluator for Inkstone Org.
-- Adapted in part from xheisenbugx/org.nvim (MIT License) for sorting, CSV parsing & calc semantics.
-- Zero external dependencies, ZERO load/loadstring, CJK display-width safe.
local org_parser = require("inkstone.plugins.org_parser")

local M = {}

local is_table_line = org_parser.is_table_line

local function is_pipe_candidate(line)
  local t = vim.trim(line or "")
  return t ~= "" and t:find("|", 1, true) ~= nil
end

local pipe_positions = org_parser.pipe_positions
local split_table_cells = org_parser.split_table_cells
local is_sep_row = org_parser.is_sep_row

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

local function sep_token_for(align)
  if align == "center" then return ":---:" end
  if align == "right" then return "---:" end
  return ":---"
end

local function format_range_into(lines, s, e)
  local block = {}
  for i = s, e do
    block[#block + 1] = lines[i]
  end
  local indent = (block[1]:match("^(%s*)") or "")
  local fmt = format_table_block(block, indent)
  local changed = false
  for i = s, e do
    local new_row = fmt[i - s + 1]
    if new_row ~= lines[i] then
      lines[i] = new_row
      changed = true
    end
  end
  return changed
end

local function cell_start_col0(line, col_idx)
  local pipes = pipe_positions(line or "")
  local p = pipes[col_idx]
  if not p then return 0 end
  return math.min(#(line or ""), p + 1)
end

-- ---------------------------------------------------------------------------
-- Core Public Predicates & Formatting
-- ---------------------------------------------------------------------------
M.is_table_line = is_table_line

M.is_table_sep_line = org_parser.is_table_sep_line

--- Return table line bounds (start_lnum, end_lnum, sep_lnum) around `lnum`.
---@param lines string[]
---@param lnum integer
---@return integer|nil start_lnum, integer|nil end_lnum, integer|nil sep_lnum
function M.table_bounds(lines, lnum)
  if not lines or type(lnum) ~= "number" or lnum < 1 or lnum > #lines then
    return nil, nil, nil
  end
  if org_parser.is_ignored_line(lines, lnum) or not is_table_line(lines[lnum]) then
    return nil, nil, nil
  end
  local s, e = lnum, lnum
  while s > 1 and not org_parser.is_ignored_line(lines, s - 1) and is_table_line(lines[s - 1]) do
    s = s - 1
  end
  while e < #lines and not org_parser.is_ignored_line(lines, e + 1) and is_table_line(lines[e + 1]) do
    e = e + 1
  end
  local sep = nil
  for i = s, e do
    if M.is_table_sep_line(lines[i]) then
      sep = i
      break
    end
  end
  return s, e, sep
end

--- Return 1-based column index at 0-based `col0` on a table line.
function M.current_cell_index(line, col0)
  local pipes = pipe_positions(line or "")
  local col1 = (tonumber(col0) or 0) + 1
  for i = 1, #pipes - 1 do
    if col1 >= pipes[i] and col1 < pipes[i + 1] then
      return i
    end
  end
  if #pipes > 1 and col1 >= pipes[#pipes] then
    return math.max(1, #pipes - 1)
  end
  return 1
end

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

function M.format_all_tables(lines)
  local src = lines or {}
  local out = {}
  local changed = false
  local n = #src
  local i = 1
  while i <= n do
    if org_parser.is_ignored_line(src, i) or not is_pipe_candidate(src[i]) then
      out[#out + 1] = src[i]
      i = i + 1
    else
      local block = {}
      local j = i
      while j <= n and not org_parser.is_ignored_line(src, j) and is_pipe_candidate(src[j]) do
        block[#block + 1] = src[j]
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

function M.table_cell_step(lines, lnum, col0, dir, opts)
  dir = dir or 1
  opts = opts or {}
  local extend_col = opts.extend_col ~= false
  local cur_line = lines[lnum] or ""
  if not is_table_line(cur_line) then
    return lines, lnum, col0, false
  end
  local s, e = lnum, lnum
  while s > 1 and is_table_line(lines[s - 1]) do s = s - 1 end
  while e < #lines and is_table_line(lines[e + 1]) do e = e + 1 end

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

  local cur_cell = M.current_cell_index(cur_line, col0)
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
      if format_range_into(working, s, e) then changed = true end
      if e < #working then
        local below = working[e + 1] or ""
        local nb = below:find("%S")
        return working, e + 1, nb and (nb - 1) or 0, changed
      end
      return working, lnum, math.min(#(working[lnum] or ""), col0), changed
    end
  elseif dir > 0 and target_cell > max_cells then
    if extend_col then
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

  if format_range_into(working, s, e) then changed = true end
  return working, target_lnum, cell_start_col0(working[target_lnum], target_cell), changed
end

-- ---------------------------------------------------------------------------
-- Row / Column Manipulation & Creation
-- ---------------------------------------------------------------------------
local function parse_table_matrix(lines, s, e)
  local indent = (lines[s]:match("^(%s*)") or "")
  local rows = {}
  local cols = 0
  for i = s, e do
    local cells = split_table_cells(lines[i])
    local is_sep = is_sep_row(cells)
    rows[#rows + 1] = { cells = cells, is_sep = is_sep }
    if #cells > cols then cols = #cells end
  end
  for _, r in ipairs(rows) do
    while #r.cells < cols do
      r.cells[#r.cells + 1] = r.is_sep and "---" or ""
    end
  end
  return rows, cols, indent
end

local function write_matrix(lines, s, e, rows, indent)
  local raw = {}
  for _, r in ipairs(rows) do
    raw[#raw + 1] = indent .. "| " .. table.concat(r.cells, " | ") .. " |"
  end
  local fmt = format_table_block(raw, indent)
  local out = vim.deepcopy(lines)
  for i = e, s, -1 do
    table.remove(out, i)
  end
  for i = #fmt, 1, -1 do
    table.insert(out, s, fmt[i])
  end
  return out
end

local function calc_comment_line(lines, e)
  if e < #lines then
    local nxt = lines[e + 1] or ""
    local body = nxt:match("^%s*<!%-%-%s*calc%s*:%s*(.-)%s*%-%->%s*$")
    if body then
      return body, e + 1
    end
  end
  return nil, nil
end

local function calc_has_last_target(calc_body)
  if not calc_body then return false end
  return calc_body:find("@last%$%d+") ~= nil
end

function M.insert_row(lines, lnum, dir)
  local s, e, sep = M.table_bounds(lines, lnum)
  if not s then return lines, lnum, 0, false end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  local rel = lnum - s + 1
  local insert_rel = (dir and dir < 0) and rel or (rel + 1)
  if sep and rel == (sep - s) and (not dir or dir > 0) then
    insert_rel = (sep - s + 1) + 1
  elseif sep and rel == (sep - s + 1) then
    insert_rel = (dir and dir < 0) and rel or (rel + 1)
  end
  local empty = {}
  for c = 1, cols do empty[c] = "" end
  table.insert(rows, insert_rel, { cells = empty, is_sep = false })
  local out = write_matrix(lines, s, e, rows, indent)
  local target_l = s + insert_rel - 1
  return out, target_l, cell_start_col0(out[target_l], 1), true
end

function M.delete_row(lines, lnum)
  local s, e = M.table_bounds(lines, lnum)
  if not s then return lines, lnum, 0, false end
  if M.is_table_sep_line(lines[lnum]) then
    return lines, lnum, 0, false
  end
  local rows, _, indent = parse_table_matrix(lines, s, e)
  local non_sep = 0
  for _, r in ipairs(rows) do if not r.is_sep then non_sep = non_sep + 1 end end
  if non_sep <= 1 then
    return lines, lnum, 0, false
  end
  local rel = lnum - s + 1
  table.remove(rows, rel)
  local out = write_matrix(lines, s, e, rows, indent)
  local target_l = math.max(s, math.min(s + #rows - 1, lnum))
  return out, target_l, cell_start_col0(out[target_l], 1), true
end

function M.move_row(lines, lnum, dir)
  local s, e, sep = M.table_bounds(lines, lnum)
  if not s or not dir or dir == 0 then return lines, lnum, 0, false end
  local first_data = sep and (sep + 1) or s
  if lnum < first_data then return lines, lnum, 0, false end
  local target = lnum + (dir > 0 and 1 or -1)
  if target < first_data or target > e then return lines, lnum, 0, false end
  local out = vim.deepcopy(lines)
  out[lnum], out[target] = out[target], out[lnum]
  format_range_into(out, s, e)
  return out, target, cell_start_col0(out[target], 1), true
end

function M.insert_col(lines, lnum, col0, dir)
  local s, e = M.table_bounds(lines, lnum)
  if not s then return lines, lnum, col0 or 0, false end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  local cur_c = math.max(1, math.min(cols, M.current_cell_index(lines[lnum], col0)))
  local ins_c = (dir and dir < 0) and cur_c or (cur_c + 1)
  for _, r in ipairs(rows) do
    table.insert(r.cells, ins_c, r.is_sep and "---" or "")
  end
  local out = write_matrix(lines, s, e, rows, indent)
  return out, lnum, cell_start_col0(out[lnum], ins_c), true
end

function M.delete_col(lines, lnum, col0)
  local s, e = M.table_bounds(lines, lnum)
  if not s then return lines, lnum, col0 or 0, false end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  if cols <= 1 then return lines, lnum, col0 or 0, false end
  local cur_c = math.max(1, math.min(cols, M.current_cell_index(lines[lnum], col0)))
  for _, r in ipairs(rows) do
    table.remove(r.cells, cur_c)
  end
  local target_c = math.max(1, math.min(cols - 1, cur_c))
  local out = write_matrix(lines, s, e, rows, indent)
  return out, lnum, cell_start_col0(out[lnum], target_c), true
end

function M.move_col(lines, lnum, col0, dir)
  local s, e = M.table_bounds(lines, lnum)
  if not s or not dir or dir == 0 then return lines, lnum, col0 or 0, false end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  local cur_c = math.max(1, math.min(cols, M.current_cell_index(lines[lnum], col0)))
  local tgt_c = cur_c + (dir > 0 and 1 or -1)
  if tgt_c < 1 or tgt_c > cols then return lines, lnum, col0 or 0, false end
  for _, r in ipairs(rows) do
    r.cells[cur_c], r.cells[tgt_c] = r.cells[tgt_c], r.cells[cur_c]
  end
  local out = write_matrix(lines, s, e, rows, indent)
  return out, lnum, cell_start_col0(out[lnum], tgt_c), true
end

function M.cycle_col_align(lines, lnum, col0)
  local s, e, sep = M.table_bounds(lines, lnum)
  if not s or not sep then return lines, lnum, col0 or 0, false end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  local cur_c = math.max(1, math.min(cols, M.current_cell_index(lines[lnum], col0)))
  local sep_row = rows[sep - s + 1]
  local cur_a = cell_align(sep_row.cells[cur_c] or "---")
  local next_a = cur_a == "left" and "center" or (cur_a == "center" and "right" or "left")
  sep_row.cells[cur_c] = sep_token_for(next_a)
  local out = write_matrix(lines, s, e, rows, indent)
  return out, lnum, cell_start_col0(out[lnum], cur_c), true
end

function M.create_table(cols, rows, indent)
  cols = math.max(1, math.min(20, math.floor(tonumber(cols) or 3)))
  rows = math.max(1, math.min(50, math.floor(tonumber(rows) or 3)))
  indent = indent or ""
  local hdr, sep, body = {}, {}, {}
  for c = 1, cols do
    hdr[c] = "Col " .. c
    sep[c] = "---"
    body[c] = ""
  end
  local raw = {
    indent .. "| " .. table.concat(hdr, " | ") .. " |",
    indent .. "| " .. table.concat(sep, " | ") .. " |",
  }
  for _ = 1, rows do
    raw[#raw + 1] = indent .. "| " .. table.concat(body, " | ") .. " |"
  end
  return format_table_block(raw, indent)
end

-- ---------------------------------------------------------------------------
-- Multi-type Table Sorting (Adapted from xheisenbugx/org.nvim, MIT License)
-- ---------------------------------------------------------------------------
local function strip_inline_markup(s)
  local out = tostring(s or "")
  out = out:gsub("%[%[(.-)|([^%]]+)%]%]", "%2")
  out = out:gsub("%[%[([^%]]+)%]%]", "%1")
  out = out:gsub("%[([^%]]+)%]%b()", "%1")
  out = out:gsub("%*%*(.-)%*%*", "%1")
  out = out:gsub("%*(.-)%*", "%1")
  out = out:gsub("`(.-)`", "%1")
  return vim.trim(out)
end

local function parse_number_lenient(s)
  if type(s) ~= "string" then return nil end
  local t = vim.trim(strip_inline_markup(s))
  if t == "" then return nil end
  local is_pct = t:sub(-1) == "%"
  if is_pct then t = vim.trim(t:sub(1, -2)) end
  t = t:gsub("^[¥$€£]", "")
  t = t:gsub(",", "")
  t = vim.trim(t)
  local n = tonumber(t)
  if not n then return nil end
  return n
end

local function parse_duration_sec(s)
  local t = strip_inline_markup(s)
  if t == "" then return nil end
  local _, sec = org_parser.parse_effort(t)
  return sec
end

local function parse_date_key(s)
  local t = strip_inline_markup(s)
  local sp = org_parser.parse_date_spec(t)
  if not sp then return nil end
  return sp.date .. " " .. (sp.time or "00:00")
end

local function detect_sort_mode(data_rows, col_idx)
  local non_empty = 0
  local all_date, all_dur, all_num = true, true, true
  for _, r in ipairs(data_rows) do
    local v = vim.trim(r.cells[col_idx] or "")
    if v ~= "" then
      non_empty = non_empty + 1
      if all_date and not parse_date_key(v) then all_date = false end
      if all_dur and not parse_duration_sec(v) then all_dur = false end
      if all_num and not parse_number_lenient(v) then all_num = false end
    end
  end
  if non_empty == 0 then return "alpha" end
  if all_date then return "date" end
  if all_dur then return "duration" end
  if all_num then return "num" end
  return "alpha"
end

function M.sort_table(lines, lnum, col0, opts)
  opts = opts or {}
  local s, e, sep = M.table_bounds(lines, lnum)
  if not s then return lines, lnum, col0 or 0, false end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  local col_idx = math.max(1, math.min(cols, M.current_cell_index(lines[lnum], col0)))
  local header_count = sep and (sep - s + 1) or 0
  local head_rows, data_rows = {}, {}
  for i = 1, header_count do head_rows[#head_rows + 1] = rows[i] end
  for i = header_count + 1, #rows do data_rows[#data_rows + 1] = rows[i] end

  local calc_body = calc_comment_line(lines, e)
  local tail_summary = nil
  if calc_has_last_target(calc_body) and #data_rows >= 2 then
    tail_summary = table.remove(data_rows)
  end
  if #data_rows <= 1 then
    return lines, lnum, col0 or 0, false
  end

  local mode = opts.mode or "auto"
  if mode == "auto" then
    mode = detect_sort_mode(data_rows, col_idx)
  end
  local desc = opts.desc == true

  for i, r in ipairs(data_rows) do r._orig_idx = i end
  local function sort_key(r)
    local raw = r.cells[col_idx] or ""
    if mode == "num" then
      return parse_number_lenient(raw)
    elseif mode == "duration" then
      return parse_duration_sec(raw)
    elseif mode == "date" then
      return parse_date_key(raw)
    elseif mode == "alpha_case" then
      return strip_inline_markup(raw)
    end
    return strip_inline_markup(raw):lower()
  end

  table.sort(data_rows, function(a, b)
    local ka, kb = sort_key(a), sort_key(b)
    if ka == nil and kb == nil then return a._orig_idx < b._orig_idx end
    if ka == nil then return false end
    if kb == nil then return true end
    if ka == kb then return a._orig_idx < b._orig_idx end
    if desc then return ka > kb end
    return ka < kb
  end)

  local merged = {}
  for _, r in ipairs(head_rows) do merged[#merged + 1] = r end
  for _, r in ipairs(data_rows) do r._orig_idx = nil; merged[#merged + 1] = r end
  if tail_summary then merged[#merged + 1] = tail_summary end
  local out = write_matrix(lines, s, e, merged, indent)
  local changed = false
  for i = s, e do
    if out[i] ~= lines[i] then changed = true; break end
  end
  return out, lnum, cell_start_col0(out[lnum], col_idx), changed
end

-- ---------------------------------------------------------------------------
-- CSV / TSV Conversion (RFC4180 Quoted Field Parsing)
-- ---------------------------------------------------------------------------
-- A quoted field can span physical lines. Markdown cells use <br> for LF.
local function parse_records(lines, delim)
  local rows, row, field = {}, {}, {}
  local quoted, closed = false, false
  local function finish_field()
    local value = table.concat(field):gsub("&", "&amp;"):gsub("<br>", "&lt;br&gt;")
    row[#row + 1] = value:gsub("\n", "<br>"):gsub("|", "\\|")
    field, closed = {}, false
  end
  for _, raw in ipairs(lines) do
    local line = raw:gsub("\r$", "")
    if not (not quoted and line == "" and #row == 0 and #field == 0) then
      local i = 1
      while i <= #line do
        local ch = line:sub(i, i)
        if quoted then
          if ch ~= '"' then
            field[#field + 1] = ch
          elseif line:sub(i + 1, i + 1) == '"' then
            field[#field + 1] = '"'
            i = i + 1
          else
            quoted, closed = false, true
          end
        elseif ch == delim then
          finish_field()
        elseif closed then
          return nil, "引号后存在多余字符"
        elseif ch == '"' and #field == 0 then
          quoted = true
        else
          field[#field + 1] = ch
        end
        i = i + 1
      end
      if quoted then
        field[#field + 1] = "\n"
      else
        finish_field()
        rows[#rows + 1] = row
        row = {}
      end
    end
  end
  if quoted then return nil, "引号未闭合" end
  return rows
end

function M.from_delimited(src_lines, delim)
  if not src_lines or #src_lines == 0 then return {} end
  if not delim then
    local sample = ""
    for _, l in ipairs(src_lines) do
      if vim.trim(l) ~= "" then sample = l; break end
    end
    local header = sample:gsub('"[^"]*"', "")
    delim = header:find("\t", 1, true) and "\t" or ","
  end
  local rows, err = parse_records(src_lines, delim)
  if not rows then return nil, err end
  if #rows == 0 then return {} end
  local cols = 0
  for _, row in ipairs(rows) do cols = math.max(cols, #row) end
  local raw = {}
  for idx, fs in ipairs(rows) do
    while #fs < cols do fs[#fs + 1] = "" end
    raw[#raw + 1] = "| " .. table.concat(fs, " | ") .. " |"
    if idx == 1 then
      local sep = {}
      for _ = 1, cols do sep[#sep + 1] = "---" end
      raw[#raw + 1] = "| " .. table.concat(sep, " | ") .. " |"
    end
  end
  return format_table_block(raw, "")
end

function M.to_delimited(lines, lnum, delim)
  delim = delim or ","
  local s, e = M.table_bounds(lines, lnum)
  if not s then return {} end
  local out = {}
  for i = s, e do
    if not M.is_table_sep_line(lines[i]) then
      local cells = split_table_cells(lines[i])
      local esc = {}
      for _, c in ipairs(cells) do
        local v = c:gsub("\\|", "|"):gsub("<br>", "\n"):gsub("&lt;br&gt;", "<br>"):gsub("&amp;", "&")
        if v:find("\n", 1, true) or v:find(delim, 1, true) or v:find('"', 1, true) then
          v = '"' .. v:gsub('"', '""') .. '"'
        end
        esc[#esc + 1] = v
      end
      out[#out + 1] = table.concat(esc, delim)
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Safe Pure-Lua Spreadsheet Formula Evaluator (<!-- calc: ... -->)
-- ZERO load/loadstring; recursive-descent parser for arithmetic + aggregates.
-- ---------------------------------------------------------------------------
local function parse_calc_rules(calc_body)
  local rules = {}
  local raw_parts = {}
  for seg in calc_body:gmatch("[^|]+") do
    local t = vim.trim(seg)
    if t ~= "" then raw_parts[#raw_parts + 1] = t end
  end
  -- Further split any segment containing multiple `<target> =` assignments separated by `;`
  for _, seg in ipairs(raw_parts) do
    local sub_parts = {}
    for sp in seg:gmatch("[^;]+") do
      local st = vim.trim(sp)
      if st ~= "" then sub_parts[#sub_parts + 1] = st end
    end
    local idx = 1
    while idx <= #sub_parts do
      local part = sub_parts[idx]
      local target, expr = part:match("^([@%$%w%-]+)%s*=%s*(.+)$")
      if target and expr then
        local fmt = nil
        if sub_parts[idx + 1] and sub_parts[idx + 1]:match("^%%[%-%+0 #%.%d]*[fdeEgG]%%?$") then
          fmt = sub_parts[idx + 1]
          idx = idx + 1
        end
        rules[#rules + 1] = { target = target, expr = vim.trim(expr), fmt = fmt }
      else
        rules[#rules + 1] = { raw = part, err = "invalid rule syntax: " .. part }
      end
      idx = idx + 1
    end
  end
  return rules
end

local function tokenize_expr(expr)
  local tokens = {}
  local i, n = 1, #expr
  while i <= n do
    local ch = expr:sub(i, i)
    if ch:match("%s") then
      i = i + 1
    elseif ch == "." and expr:sub(i, i + 1) == ".." then
      tokens[#tokens + 1] = { kind = "DOTDOT", val = ".." }
      i = i + 2
    elseif ch == "@" then
      local s, e, rref, cref = nil, nil, nil, nil
      rref, cref = expr:match("^@(last)%$(%d+)", i)
      if rref then
        e = i + #rref + 1 + #cref
        s = i
      else
        rref, cref = expr:match("^@(%-)%$(%d+)", i)
        if rref then
          e = i + 2 + #cref
          s = i
        else
          rref, cref = expr:match("^@(%d+)%$(%d+)", i)
          if rref then
            e = i + #rref + 1 + #cref
            s = i
          end
        end
      end
      if not s then return nil, "invalid cell ref near " .. expr:sub(i, i + 8) end
      tokens[#tokens + 1] = { kind = "CELL", row = rref, col = tonumber(cref) }
      i = e + 1
    elseif ch == "$" then
      local c = expr:match("^%$(%d+)", i)
      if not c then return nil, "invalid column ref near " .. expr:sub(i, i + 6) end
      tokens[#tokens + 1] = { kind = "CELL", row = "cur", col = tonumber(c) }
      i = i + 1 + #c
    elseif ch:match("[%d]") or (ch == "." and expr:sub(i + 1, i + 1):match("%d")) then
      local num_s = expr:match("^%d+%.?%d*", i) or expr:match("^%.%d+", i)
      tokens[#tokens + 1] = { kind = "NUM", val = tonumber(num_s) }
      i = i + #num_s
    elseif ch:match("[%a_]") then
      local id = expr:match("^[%a_][%w_]*", i)
      tokens[#tokens + 1] = { kind = "IDENT", val = id:upper() }
      i = i + #id
    elseif ch == "+" or ch == "-" or ch == "*" or ch == "/" or ch == "%" or ch == "(" or ch == ")" or ch == "," then
      tokens[#tokens + 1] = { kind = ch, val = ch }
      i = i + 1
    else
      return nil, "unexpected char '" .. ch .. "'"
    end
  end
  return tokens, nil
end

local function eval_expr(expr, data_rows, cur_r, exclude_last)
  local tokens, terr = tokenize_expr(expr)
  if not tokens then return nil, terr end
  local pos = 1
  local function peek() return tokens[pos] end
  local function take() local t = tokens[pos]; pos = pos + 1; return t end

  local function read_cell(row_spec, col_idx)
    local r = cur_r
    if row_spec == "last" then r = #data_rows
    elseif row_spec == "-" then
      r = cur_r - 1
      if r < 1 then return 0, true end
    elseif row_spec ~= "cur" then r = tonumber(row_spec) end
    if not r or r < 1 or r > #data_rows then return nil, true end
    local raw = data_rows[r].cells[col_idx]
    if raw == nil then return nil, true end
    local num = parse_number_lenient(raw)
    if num == nil then
      return 0, vim.trim(raw) == ""
    end
    return num, false
  end

  local function collect_range_vals(t1, t2)
    local vals = {}
    if t2 then
      local r1 = t1.row == "last" and #data_rows or (t1.row == "cur" and 1 or tonumber(t1.row))
      local r2 = t2.row == "last" and #data_rows or (t2.row == "cur" and #data_rows or tonumber(t2.row))
      if not r1 or not r2 or r1 < 1 or r2 < 1 then return nil, "invalid range" end
      local c = t1.col
      for r = math.min(r1, r2), math.max(r1, r2) do
        if data_rows[r] and data_rows[r].cells[c] ~= nil then
          local num = parse_number_lenient(data_rows[r].cells[c])
          if num ~= nil then vals[#vals + 1] = num end
        end
      end
    else
      local limit = (exclude_last and cur_r == #data_rows) and (#data_rows - 1) or #data_rows
      local c = t1.col
      for r = 1, math.max(0, limit) do
        if data_rows[r] and data_rows[r].cells[c] ~= nil then
          local num = parse_number_lenient(data_rows[r].cells[c])
          if num ~= nil then vals[#vals + 1] = num end
        end
      end
    end
    return vals, nil
  end

  local parse_add
  local function parse_primary()
    local t = peek()
    if not t then return nil, "unexpected end of expression" end
    if t.kind == "NUM" then
      take(); return t.val, nil
    elseif t.kind == "CELL" then
      take()
      local v = read_cell(t.row, t.col)
      if v == nil then return nil, "cell out of bounds" end
      return v, nil
    elseif t.kind == "(" then
      take()
      local v, err = parse_add()
      if err then return nil, err end
      if not peek() or peek().kind ~= ")" then return nil, "missing ')'" end
      take(); return v, nil
    elseif t.kind == "IDENT" then
      local fn = take().val
      if not peek() or peek().kind ~= "(" then return nil, "expected '(' after " .. fn end
      take()
      if fn == "SUM" or fn == "AVG" or fn == "MIN" or fn == "MAX" or fn == "COUNT" then
        local first = peek()
        if not first or first.kind ~= "CELL" then return nil, fn .. " expects column or range ref" end
        take()
        local second = nil
        if peek() and peek().kind == "DOTDOT" then
          take()
          second = peek()
          if not second or second.kind ~= "CELL" then return nil, "invalid range end" end
          take()
        end
        if not peek() or peek().kind ~= ")" then return nil, "missing ')' in " .. fn end
        take()
        local vals, rerr = collect_range_vals(first, second)
        if rerr then return nil, rerr end
        if fn == "COUNT" then return #vals, nil end
        if #vals == 0 then return 0, nil end
        if fn == "SUM" then
          local s = 0; for _, x in ipairs(vals) do s = s + x end; return s, nil
        elseif fn == "AVG" then
          local s = 0; for _, x in ipairs(vals) do s = s + x end; return s / #vals, nil
        elseif fn == "MIN" then
          local m = vals[1]; for i = 2, #vals do if vals[i] < m then m = vals[i] end end; return m, nil
        elseif fn == "MAX" then
          local m = vals[1]; for i = 2, #vals do if vals[i] > m then m = vals[i] end end; return m, nil
        end
      elseif fn == "ABS" then
        local v, err = parse_add()
        if err then return nil, err end
        if not peek() or peek().kind ~= ")" then return nil, "missing ')'" end
        take(); return math.abs(v), nil
      elseif fn == "ROUND" then
        local v, err = parse_add()
        if err then return nil, err end
        local digits = 0
        if peek() and peek().kind == "," then
          take()
          local d, derr = parse_add()
          if derr then return nil, derr end
          digits = math.floor(d)
        end
        if not peek() or peek().kind ~= ")" then return nil, "missing ')'" end
        take()
        local p = 10 ^ digits
        return math.floor(v * p + 0.5) / p, nil
      end
      return nil, "unknown function " .. fn
    end
    return nil, "unexpected token " .. tostring(t.val)
  end

  local function parse_unary()
    local t = peek()
    if t and t.kind == "-" then
      take()
      local v, err = parse_unary()
      if err then return nil, err end
      return -v, nil
    elseif t and t.kind == "+" then
      take()
      return parse_unary()
    end
    return parse_primary()
  end

  local function parse_mul()
    local left, err = parse_unary()
    if err then return nil, err end
    while peek() and (peek().kind == "*" or peek().kind == "/" or peek().kind == "%") do
      local op = take().kind
      local right, rerr = parse_unary()
      if rerr then return nil, rerr end
      if op == "*" then left = left * right
      elseif op == "/" then
        if right == 0 then return nil, "division by zero" end
        left = left / right
      elseif op == "%" then
        if right == 0 then return nil, "modulo by zero" end
        left = left % right
      end
    end
    return left, nil
  end

  parse_add = function()
    local left, err = parse_mul()
    if err then return nil, err end
    while peek() and (peek().kind == "+" or peek().kind == "-") do
      local op = take().kind
      local right, rerr = parse_mul()
      if rerr then return nil, rerr end
      left = op == "+" and (left + right) or (left - right)
    end
    return left, nil
  end

  local val, err = parse_add()
  if err then return nil, err end
  if peek() ~= nil then return nil, "trailing token " .. tostring(peek().val) end
  return val, nil
end

local function format_calc_value(val, fmt)
  if fmt then
    local ok, s = pcall(string.format, fmt, val)
    if ok then return s end
  end
  if math.floor(val) == val and math.abs(val) < 1e12 then
    return string.format("%d", val)
  end
  local s = string.format("%.4f", val):gsub("0+$", ""):gsub("%.$", "")
  return s
end

--- Evaluate `<!-- calc: ... -->` formula line directly beneath the table at `lnum`.
---@param lines string[]
---@param lnum integer
---@return string[] new_lines, boolean changed, string[] errors
function M.recalc_table(lines, lnum)
  local s, e, sep = M.table_bounds(lines, lnum)
  if not s then return lines, false, { "当前光标不在表格内" } end
  local calc_body = calc_comment_line(lines, e)
  if not calc_body then return lines, false, { "表格下方未找到 <!-- calc: ... --> 公式注释" } end
  local rows, cols, indent = parse_table_matrix(lines, s, e)
  local header_count = sep and (sep - s + 1) or 0
  local data_rows = {}
  for i = header_count + 1, #rows do data_rows[#data_rows + 1] = rows[i] end
  if #data_rows == 0 then return lines, false, { "表格没有可计算的数据行" } end

  local rules = parse_calc_rules(calc_body)
  local has_last = calc_has_last_target(calc_body)
  local errors = {}

  for _, rule in ipairs(rules) do
    if rule.err then
      errors[#errors + 1] = rule.err
    else
      local col_only = rule.target:match("^%$(%d+)$")
      local last_col = rule.target:match("^@last%$(%d+)$")
      local row_i, row_col = rule.target:match("^@(%d+)%$(%d+)$")
      if col_only then
        local c = tonumber(col_only)
        if c < 1 or c > cols then
          errors[#errors + 1] = "target col out of bounds: " .. rule.target
        else
          local max_r = has_last and (#data_rows - 1) or #data_rows
          for r = 1, max_r do
            local v, err = eval_expr(rule.expr, data_rows, r, false)
            if err then
              data_rows[r].cells[c] = "#ERR"
              errors[#errors + 1] = string.format("%s row %d: %s", rule.target, r, err)
            else
              data_rows[r].cells[c] = format_calc_value(v, rule.fmt)
            end
          end
        end
      elseif last_col then
        local c = tonumber(last_col)
        if c < 1 or c > cols then
          errors[#errors + 1] = "target col out of bounds: " .. rule.target
        else
          local v, err = eval_expr(rule.expr, data_rows, #data_rows, true)
          if err then
            data_rows[#data_rows].cells[c] = "#ERR"
            errors[#errors + 1] = string.format("%s: %s", rule.target, err)
          else
            data_rows[#data_rows].cells[c] = format_calc_value(v, rule.fmt)
          end
        end
      elseif row_i and row_col then
        local r, c = tonumber(row_i), tonumber(row_col)
        if r < 1 or r > #data_rows or c < 1 or c > cols then
          errors[#errors + 1] = "target out of bounds: " .. rule.target
        else
          local v, err = eval_expr(rule.expr, data_rows, r, false)
          if err then
            data_rows[r].cells[c] = "#ERR"
            errors[#errors + 1] = string.format("%s: %s", rule.target, err)
          else
            data_rows[r].cells[c] = format_calc_value(v, rule.fmt)
          end
        end
      else
        errors[#errors + 1] = "invalid target: " .. rule.target
      end
    end
  end

  local out = write_matrix(lines, s, e, rows, indent)
  local changed = false
  for i = s, e do
    if out[i] ~= lines[i] then changed = true; break end
  end
  return out, changed, errors
end

-- ---------------------------------------------------------------------------
-- Buffer Operations, Menu & :Org table Command Dispatch
-- ---------------------------------------------------------------------------
local function apply_buf_op(bufnr, fn)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then return false end
  local win = vim.api.nvim_get_current_win()
  local pos = (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr)
    and vim.api.nvim_win_get_cursor(win) or { 1, 0 }
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local nl, tl, tc, ch = fn(lines, pos[1], pos[2])
  if ch and nl then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, nl)
    pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, math.min(#nl, tl or pos[1])), math.max(0, tc or 0) })
    return true
  end
  if tl and tc then
    pcall(vim.api.nvim_win_set_cursor, win, { tl, tc })
  end
  return false
end

local function confirm_op(bufnr, label, danger, apply)
  local tick = vim.b[bufnr].changedtick
  local win = vim.api.nvim_get_current_win()
  local pos = vim.api.nvim_win_get_cursor(win)
  require("inkstone.plugins.ui").confirm("表格操作 " .. label .. "？", {
    confirm_label = "执行", danger = danger,
  }, function(ok)
    if not ok then return end
    if vim.api.nvim_get_current_win() ~= win or vim.api.nvim_get_current_buf() ~= bufnr
      or vim.b[bufnr].changedtick ~= tick or not vim.deep_equal(vim.api.nvim_win_get_cursor(win), pos) then
      vim.notify("[Org Table] 编辑位置已变化，请重试", vim.log.levels.WARN)
      return
    end
    apply()
  end)
end

function M._get_clip()
  local ok, val = pcall(vim.fn.getreg, "+")
  if ok and type(val) == "string" then return val end
  return ""
end

function M._set_clip(val)
  return pcall(vim.fn.setreg, "+", val)
end

local function is_in_table(bufnr)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  return M.table_bounds(lines, row) ~= nil
end

local function run_command(bufnr, sub, rest)
  if sub == "create" then
    local c, r = rest:match("^(%d+)%s*[xX×,%s]%s*(%d+)$")
    c, r = tonumber(c) or 3, tonumber(r) or 3
    local win = vim.api.nvim_get_current_win()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local tbl = M.create_table(c, r, "")
    vim.api.nvim_buf_set_lines(bufnr, row, row, false, tbl)
    pcall(vim.api.nvim_win_set_cursor, win, { row + 1, 2 })
  elseif sub == "align" then
    local ok = apply_buf_op(bufnr, function(lines, row, col0)
      local s, e, fmt = M.format_table(lines, row)
      if not s then return lines, row, col0, false end
      local out = vim.deepcopy(lines)
      local ch = false
      for i = s, e do
        if fmt[i - s + 1] ~= out[i] then out[i] = fmt[i - s + 1]; ch = true end
      end
      return out, row, col0, ch
    end)
    if not ok then vim.notify("[Org Table] 当前光标不在表格内", vim.log.levels.INFO) end
  elseif sub == "sort" then
    local desc = rest:lower():find("desc", 1, true) ~= nil
    local mode = "auto"
    for _, m in ipairs({ "alpha_case", "alpha", "num", "date", "duration" }) do
      if rest:lower():find(m, 1, true) then mode = m; break end
    end
    local ok = apply_buf_op(bufnr, function(lines, row, col0)
      return M.sort_table(lines, row, col0, { mode = mode, desc = desc })
    end)
    if ok then vim.notify("[Org Table] 已排序 (" .. mode .. (desc and ", 降序" or ", 升序") .. ")", vim.log.levels.INFO) end
  elseif sub == "calc" then
    local errs = {}
    local ok = apply_buf_op(bufnr, function(lines, row, col0)
      local nl, ch, e = M.recalc_table(lines, row)
      errs = e or {}
      return nl, row, col0, ch
    end)
    if #errs > 0 then
      vim.notify("[Org Table] 公式提示: " .. table.concat(errs, "; "), vim.log.levels.WARN)
    elseif ok then
      vim.notify("[Org Table] 表格公式已重算", vim.log.levels.INFO)
    end
  elseif sub == "csv" then
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    if M.table_bounds(lines, row) then
      local csv_lines = M.to_delimited(lines, row, rest == "tsv" and "\t" or ",")
      M._set_clip(table.concat(csv_lines, "\n"))
      vim.notify("[Org Table] 已导出 " .. #csv_lines .. " 行至系统剪贴板", vim.log.levels.INFO)
    else
      local clip = M._get_clip()
      if clip and vim.trim(clip) ~= "" then
        local src = vim.split(clip:gsub("\r\n", "\n"):gsub("\n+$", ""), "\n", { plain = true })
        local tbl, err = M.from_delimited(src, rest == "tsv" and "\t" or nil)
        if not tbl then vim.notify("[Org Table] " .. err, vim.log.levels.WARN); return end
        if #tbl > 0 then
          vim.api.nvim_buf_set_lines(bufnr, row, row, false, tbl)
          vim.notify("[Org Table] 已从剪贴板导入表格", vim.log.levels.INFO)
        end
      else
        vim.notify("[Org Table] 请在表格内导出，或先复制 CSV/TSV 内容再导入", vim.log.levels.INFO)
      end
    end
  else
    vim.notify("Usage: :Org table [menu|create|align|sort|calc|csv]", vim.log.levels.WARN)
  end
end

function M.handle_command(bufnr, sub, rest)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not sub or sub == "" or sub == "menu" then return M.open_menu(bufnr) end
  rest = vim.trim(rest or "")
  if sub == "csv" then
    if is_in_table(bufnr) or vim.trim(M._get_clip() or "") == "" then
      run_command(bufnr, sub, rest)
    else
      confirm_op(bufnr, "从剪贴板导入表格", false, function()
        run_command(bufnr, sub, rest)
      end)
    end
    return
  end
  if sub == "create" or sub == "align" or sub == "sort" or sub == "calc" then
    confirm_op(bufnr, sub .. (rest ~= "" and (" " .. rest) or ""), sub == "calc", function()
      run_command(bufnr, sub, rest)
    end)
    return
  end
  run_command(bufnr, sub, rest)
end

function M.move(bufnr, axis, delta)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  apply_buf_op(bufnr, function(lines, row, col)
    if axis == "move_col" then return M.move_col(lines, row, col, delta) end
    return M.move_row(lines, row, delta)
  end)
end

function M.open_menu(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if not ok_ui or type(ui.choose) ~= "function" then
    vim.notify("[Org Table] UI 模块不可用", vim.log.levels.WARN)
    return
  end
  local choices = {
    { id = "cancel", label = "取消" },
    { id = "ins_row_below", label = "在下方插入行" },
    { id = "ins_row_above", label = "在上方插入行" },
    { id = "del_row", label = "删除当前行" },
    { id = "ins_col_right", label = "在右侧插入列" },
    { id = "ins_col_left", label = "在左侧插入列" },
    { id = "del_col", label = "删除当前列" },
    { id = "align_col", label = "切换当前列对齐 (左/中/右)" },
    { id = "sort_asc", label = "按当前列升序排序 (auto)" },
    { id = "sort_desc", label = "按当前列降序排序 (auto)" },
    { id = "calc", label = "重算公式 (<!-- calc: -->)" },
    { id = "create", label = "在下方新建 3x3 表格" },
    { id = "csv", label = "表格导出 / 剪贴板 CSV 导入" },
  }
  ui.choose("Org 表格操作", choices, { cancel_id = "cancel" }, function(id)
    if not id or id == "cancel" then return end
    if id == "csv" then
      if is_in_table(bufnr) or vim.trim(M._get_clip() or "") == "" then
        run_command(bufnr, "csv", "")
      else
        confirm_op(bufnr, "从剪贴板导入表格", false, function()
          run_command(bufnr, "csv", "")
        end)
      end
      return
    end
    local label = id
    for _, choice in ipairs(choices) do
      if choice.id == id then label = choice.label end
    end
    confirm_op(bufnr, label, id == "del_row" or id == "del_col" or id == "calc", function()
      if id == "ins_row_below" then apply_buf_op(bufnr, function(ls, r) return M.insert_row(ls, r, 1) end)
      elseif id == "ins_row_above" then apply_buf_op(bufnr, function(ls, r) return M.insert_row(ls, r, -1) end)
      elseif id == "del_row" then apply_buf_op(bufnr, function(ls, r) return M.delete_row(ls, r) end)
      elseif id == "ins_col_right" then apply_buf_op(bufnr, function(ls, r, c) return M.insert_col(ls, r, c, 1) end)
      elseif id == "ins_col_left" then apply_buf_op(bufnr, function(ls, r, c) return M.insert_col(ls, r, c, -1) end)
      elseif id == "del_col" then apply_buf_op(bufnr, function(ls, r, c) return M.delete_col(ls, r, c) end)
      elseif id == "align_col" then apply_buf_op(bufnr, function(ls, r, c) return M.cycle_col_align(ls, r, c) end)
      elseif id == "sort_asc" then run_command(bufnr, "sort", "auto")
      elseif id == "sort_desc" then run_command(bufnr, "sort", "auto desc")
      elseif id == "calc" then run_command(bufnr, "calc", "")
      elseif id == "create" then run_command(bufnr, "create", "3x3")
      end
    end)
  end)
end

return M
