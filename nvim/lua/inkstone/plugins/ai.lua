-- Backend-agnostic AI assistant (real-time analysis, bug hints, diff-preview refactoring,
-- and streaming Q&A) powered by any standard ACP server (default: `agy acp --stdio`).
local acp = require("inkstone.plugins.acp")
local platform = require("inkstone.core.platform")
local M = {}

local diag_ns = vim.api.nvim_create_namespace("InkstoneAi")
local popup_ns = vim.api.nvim_create_namespace("InkstoneAiPopup")

local config = {
  auto = true,
  debounce_ms = 3000,
  max_lines = 2500,
  max_turns_per_session = 6,
  default_model = "gemini-helium-medium",
}

local preferred_model = config.default_model

local function resolve_bufnr(bufnr)
  if not bufnr or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

local excluded_fts = {
  gitcommit = true,
  gitrebase = true,
  help = true,
  qf = true,
  man = true,
  lspinfo = true,
  markdown = true,
  text = true,
}

local spinner_frames = (platform.is_win and not platform.supports_truecolor())
  and { "|", "/", "-", "\\" }
  or { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local buf_state = {} -- bufnr -> { timer, last_hash, in_flight, req_seq, suggestions }
local analysis_session = { cwd = nil, sid = nil, turns = 0 }
local chat_session = { cwd = nil, sid = nil }
local active_ask_sid = nil
local ask_win = nil
local ask_buf = nil

local spinner_timer = nil
local spinner_idx = 1
local active_activity = nil -- "starting" | "analyzing" | "refactoring" | "asking" | nil
local hint_timer = nil
local hint_shown = false
local active_popup = nil
local status_popup = { buf = nil, win = nil }
local quota_job = nil
local quota_cache = {
  state = "idle", -- idle | loading | ready | error
  fetched_at = 0,
  updated_str = nil,
  groups = {},
  raw_error = nil,
}
local QUOTA_TTL_SEC = 60

local has_seen_ui = #vim.api.nvim_list_uis() > 0
local is_suspended = false
local pending_resume_notifies = {}
local pending_resume_actions = {}

local function is_interactive()
  return has_seen_ui or #vim.api.nvim_list_uis() > 0 or vim.g.inkstone_ai_headless == true
end

local function ui_ready_now()
  return (#vim.api.nvim_list_uis() > 0 or vim.g.inkstone_ai_headless == true) and not is_suspended
end

local function notify_or_defer(msg, level)
  if ui_ready_now() then
    vim.notify(msg, level)
    return
  end
  pending_resume_notifies[#pending_resume_notifies + 1] = { msg = msg, level = level }
  if #pending_resume_notifies > 5 then
    table.remove(pending_resume_notifies, 1)
  end
end

local function run_ui_or_defer(fn)
  if ui_ready_now() then
    fn()
    return
  end
  pending_resume_actions[#pending_resume_actions + 1] = fn
end

local function is_excluded_buf(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return true
  end
  local ft = vim.bo[bufnr].filetype
  if ft == "" or excluded_fts[ft] or ft:match("^inkstone_") then
    return true
  end
  return false
end

local function get_state(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local s = buf_state[bufnr]
  if not s then
    s = {
      timer = nil,
      last_hash = nil,
      in_flight = false,
      in_flight_opts = nil,
      seen_suspend = false,
      retry_on_resume = nil,
      req_seq = 0,
      suggestions = {},
    }
    buf_state[bufnr] = s
  end
  return s
end

local function stop_timer(timer)
  if timer then
    timer:stop()
    timer:close()
  end
  return nil
end

local function any_buf_in_flight()
  for _, s in pairs(buf_state) do
    if s.in_flight then
      return true
    end
  end
  return false
end

local function current_activity()
  if active_activity then
    return active_activity
  end
  if any_buf_in_flight() then
    return "analyzing"
  end
  if acp.status().state == "starting" then
    return "starting"
  end
  if acp.is_busy() then
    return "working"
  end
  return nil
end

local function refresh_statusline()
  vim.schedule(function()
    pcall(vim.cmd, "redrawstatus")
  end)
end

local function sync_spinner()
  local busy = current_activity() ~= nil
  if busy then
    if not spinner_timer then
      spinner_timer = vim.uv.new_timer()
      spinner_timer:start(120, 120, vim.schedule_wrap(function()
        if current_activity() == nil then
          spinner_timer = stop_timer(spinner_timer)
          pcall(vim.cmd, "redrawstatus")
          return
        end
        spinner_idx = (spinner_idx % #spinner_frames) + 1
        pcall(vim.cmd, "redrawstatus")
      end))
    end
  else
    if spinner_timer then
      spinner_timer = stop_timer(spinner_timer)
    end
  end
  refresh_statusline()
end

local function set_activity(activity)
  active_activity = activity
  sync_spinner()
end

local function find_root(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name ~= "" then
    local root = vim.fs.root(bufnr, { ".git", "go.mod", "Cargo.toml", "package.json", "pyproject.toml", "build.zig" })
    if root then
      return platform.normalize(root)
    end
    return platform.normalize(vim.fn.fnamemodify(name, ":p:h"))
  end
  return platform.normalize(vim.fn.getcwd())
end

local function get_visual_range()
  local mode = vim.fn.mode(1)
  if mode:match("[vV\22]") then
    local l1 = vim.fn.line("v")
    local l2 = vim.fn.line(".")
    if l1 > l2 then l1, l2 = l2, l1 end
    return l1, l2
  end
  local l1 = vim.fn.line("'<")
  local l2 = vim.fn.line("'>")
  if l1 > 0 and l2 >= l1 then
    return l1, l2
  end
  return nil, nil
end

local function model_tier(m)
  local hay = (tostring(m.id or "") .. " " .. tostring(m.name or "")):lower()
  if hay:find("helium", 1, true) or hay:find("flash", 1, true) or hay:find("lite", 1, true) then
    return { priority = 1, tag = "[Fast]" }
  end
  if hay:find("neon", 1, true)
    or hay:find("opus", 1, true)
    or hay:find("orchestrator", 1, true)
    or hay:find("carbon", 1, true)
    or hay:find("pro", 1, true) then
    return { priority = 2, tag = "[Expert]" }
  end
  return { priority = 3, tag = "[Balanced]" }
end

local function short_model_label(model_id)
  if type(model_id) ~= "string" or model_id == "" then
    return nil
  end
  local id = model_id:lower()
  if id:find("orchestrator", 1, true) then
    if id:find("neon", 1, true) then return "orch-neon" end
    if id:find("carbon", 1, true) then return "orch-carb" end
    return "orch"
  end
  local base = id
    :gsub("^gemini%-%d+%-", "")
    :gsub("^gemini%-", "")
    :gsub("^claude%-", "")
    :gsub("%-5%-5%-", "-")
  local suffix_map = {
    ["%-xhigh$"] = "-x",
    ["%-high$"] = "-h",
    ["%-medium$"] = "-m",
    ["%-low$"] = "-l",
  }
  for pat, rep in pairs(suffix_map) do
    local replaced, count = base:gsub(pat, rep)
    if count > 0 then
      base = replaced
      break
    end
  end
  if #base > 12 then
    base = base:sub(1, 12)
  end
  return base
end

local function resolve_model_candidate(available, target)
  if type(available) ~= "table" or #available == 0 then
    return nil
  end
  local want = type(target) == "string" and vim.trim(target):lower() or ""
  if want ~= "" then
    for _, m in ipairs(available) do
      if (m.id or ""):lower() == want then
        return m
      end
    end
    for _, m in ipairs(available) do
      local id_l = (m.id or ""):lower()
      local name_l = (m.name or ""):lower()
      if id_l:find(want, 1, true) or name_l:find(want, 1, true) then
        return m
      end
    end
  end
  if target == config.default_model then
    local best_med, best_low, best_any = nil, nil, nil
    for _, m in ipairs(available) do
      local id_l = (m.id or ""):lower()
      if id_l:find("helium", 1, true) then
        if not best_any then best_any = m end
        if id_l:find("medium", 1, true) then best_med = m end
        if id_l:find("low", 1, true) then best_low = m end
      end
    end
    return best_med or best_low or best_any
  end
  return nil
end

local function ensure_session(slot, cwd, refresh_after, cb)
  if slot.sid and slot.cwd == cwd and (not refresh_after or slot.turns < refresh_after) then
    cb(nil, slot.sid)
    return
  end
  acp.new_session(cwd, function(err, sid)
    if err then
      cb(err, nil)
      return
    end
    slot.cwd = cwd
    slot.sid = sid
    slot.turns = 0
    local cand = resolve_model_candidate(acp.models().available, preferred_model)
    if cand and cand.id ~= acp.models().current then
      acp.set_model(sid, cand.id, function()
        refresh_statusline()
        cb(nil, sid)
      end)
      return
    end
    refresh_statusline()
    cb(nil, sid)
  end)
end

local function severity_from_str(sev)
  local s = tostring(sev or "hint"):lower()
  if s == "error" or s == "err" or s == "bug" then
    return vim.diagnostic.severity.ERROR
  elseif s == "warn" or s == "warning" then
    return vim.diagnostic.severity.WARN
  elseif s == "info" or s == "information" then
    return vim.diagnostic.severity.INFO
  end
  return vim.diagnostic.severity.HINT
end

local function severity_label_upper(sev)
  if sev == vim.diagnostic.severity.ERROR then
    return "ERROR", "DiagnosticError", "InkstoneAiTargetError"
  elseif sev == vim.diagnostic.severity.WARN then
    return "WARN", "DiagnosticWarn", "InkstoneAiTargetWarn"
  elseif sev == vim.diagnostic.severity.INFO then
    return "INFO", "DiagnosticInfo", "InkstoneAiTargetInfo"
  end
  return "HINT", "DiagnosticHint", "InkstoneAiTargetHint"
end

local function extract_balanced_arrays(text)
  local arrays = {}
  local len = #text
  local i = 1
  while i <= len do
    local ch = text:sub(i, i)
    if ch == "[" then
      local depth = 0
      local in_str = false
      local escaped = false
      local j = i
      while j <= len do
        local c = text:sub(j, j)
        if in_str then
          if escaped then
            escaped = false
          elseif c == "\\" then
            escaped = true
          elseif c == '"' then
            in_str = false
          end
        else
          if c == '"' then
            in_str = true
          elseif c == "[" then
            depth = depth + 1
          elseif c == "]" then
            depth = depth - 1
            if depth == 0 then
              arrays[#arrays + 1] = text:sub(i, j)
              i = j
              break
            end
          end
        end
        j = j + 1
      end
    end
    i = i + 1
  end
  return arrays
end

local function extract_array_payload(decoded)
  if type(decoded) ~= "table" then
    return nil
  end
  if vim.islist and vim.islist(decoded) then
    return decoded
  end
  if decoded[1] ~= nil or next(decoded) == nil then
    return decoded
  end
  for _, key in ipairs({ "findings", "suggestions", "items" }) do
    if type(decoded[key]) == "table" then
      return decoded[key]
    end
  end
  return nil
end

local function try_decode_findings(candidate)
  if type(candidate) ~= "string" then
    return nil
  end
  local trimmed = vim.trim(candidate)
  if trimmed == "" then
    return nil
  end
  local ok, decoded = pcall(vim.json.decode, trimmed)
  if ok then
    return extract_array_payload(decoded)
  end
  return nil
end

--- Extract code block content from an LLM refactor response.
---@param text string
---@return string
function M._extract_code_block(text)
  if type(text) ~= "string" then
    return ""
  end
  local inner = text:match("```[%w_%-]*%s*\r?\n(.-)\r?\n```")
  if inner ~= nil then
    return (inner:gsub("\r\n", "\n"))
  end
  return (text:gsub("\r\n", "\n"))
end

--- Parse a JSON array (or wrapper object) of AI findings into validated records.
---@param text string
---@param max_line integer|nil
---@return table[], boolean
function M._parse_findings(text, max_line)
  if type(text) ~= "string" or vim.trim(text) == "" then
    return {}, false
  end

  local raw_items = nil
  for block in text:gmatch("```[%w_%-]*%s*\r?\n(.-)\r?\n```") do
    raw_items = try_decode_findings(block)
    if raw_items ~= nil then
      break
    end
  end
  if raw_items == nil then
    raw_items = try_decode_findings(text)
  end
  if raw_items == nil then
    for _, arr in ipairs(extract_balanced_arrays(text)) do
      raw_items = try_decode_findings(arr)
      if raw_items ~= nil then
        break
      end
    end
  end
  if raw_items == nil then
    return {}, false
  end

  local out = {}
  for _, item in ipairs(raw_items) do
    if type(item) == "table" and (item.message or item.title) then
      local l1 = math.max(1, tonumber(item.line) or 1)
      local l2 = math.max(l1, tonumber(item.end_line) or l1)
      if max_line and max_line > 0 then
        l1 = math.min(l1, max_line)
        l2 = math.min(l2, max_line)
      end
      out[#out + 1] = {
        line = l1,
        end_line = l2,
        severity = severity_from_str(item.severity),
        severity_label = tostring(item.severity or "hint"):lower(),
        category = tostring(item.category or "suggestion"):lower(),
        title = tostring(item.title or item.category or "Suggestion"),
        message = tostring(item.message or ""),
        suggestion = type(item.suggestion) == "string" and item.suggestion ~= "" and (item.suggestion:gsub("\r\n", "\n")) or nil,
      }
    end
  end
  return out, true
end

local function format_diag_message(f)
  local msg = string.format("[AI:%s] %s", f.category, f.title)
  if f.message ~= "" then
    msg = msg .. ": " .. f.message
  end
  if f.suggestion then
    msg = msg .. "  (<leader>af to preview fix)"
  end
  return msg
end

local function apply_diagnostics(bufnr, findings)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local s = get_state(bufnr)
  s.suggestions = findings or {}
  local diags = {}
  for _, f in ipairs(s.suggestions) do
    if not f.accepted then
      diags[#diags + 1] = {
        lnum = math.max(0, f.line - 1),
        end_lnum = math.max(0, f.end_line - 1),
        col = 0,
        severity = f.severity,
        source = "ai",
        message = format_diag_message(f),
        user_data = f,
      }
    end
  end
  vim.diagnostic.set(diag_ns, bufnr, diags, {})
  refresh_statusline()
end

local function fit_display_width(str, max_w)
  if vim.fn.strdisplaywidth(str) <= max_w then
    return str
  end
  if max_w <= 1 then
    return ""
  end
  local total = vim.fn.strchars(str)
  local target = max_w - 1
  local lo, hi = 0, total
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if vim.fn.strdisplaywidth(vim.fn.strcharpart(str, 0, mid)) <= target then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return vim.fn.strcharpart(str, 0, lo) .. "…"
end

--- Compute a non-intrusive command-line hint if the cursor line has a long/truncated
--- AI suggestion, multiple diagnostics, or an applicable fix.
---@param bufnr integer
---@param lnum integer  1-indexed line number
---@param win integer|nil
---@return string|nil
function M._line_hint(bufnr, lnum, win)
  bufnr = resolve_bufnr(bufnr)
  local s = buf_state[bufnr]
  if not s or #s.suggestions == 0 then
    return nil
  end
  win = win or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local info = vim.fn.getwininfo(win)[1]
  local win_width = info and info.width or vim.api.nvim_win_get_width(win)
  local textoff = info and info.textoff or 0
  local line_text = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
  local avail = win_width - textoff - vim.fn.strdisplaywidth(line_text) - 4
  local multi_diag = #vim.diagnostic.get(bufnr, { lnum = lnum - 1 }) > 1

  local needs_hint = false
  local has_fix = false
  for _, f in ipairs(s.suggestions) do
    if not f.accepted and lnum >= f.line and lnum <= f.end_line then
      local full_msg = format_diag_message(f)
      local msg_w = vim.fn.strdisplaywidth(full_msg)
      if f.suggestion then
        has_fix = true
        needs_hint = true
      elseif msg_w >= avail or msg_w > 50 or f.message:find("\n", 1, true) or multi_diag then
        needs_hint = true
      end
    end
  end

  if not needs_hint then
    return nil
  end
  local max_cols = math.max(24, vim.o.columns - 14)
  local full_hint = has_fix
    and "[AI] 内容未完整显示: <Space>d 详情 · <Space>af 预览修复 · <Space>al 建议列表"
    or "[AI] 内容未完整显示: <Space>d 完整详情 · <Space>al 建议列表"
  if vim.fn.strdisplaywidth(full_hint) <= max_cols then
    return full_hint
  end
  local compact_hint = has_fix
    and "[AI] <Space>d 详情 · <Space>af 修复 · <Space>al 列表"
    or "[AI] <Space>d 详情 · <Space>al 列表"
  return fit_display_width(compact_hint, max_cols)
end

local function clear_echo_hint()
  if hint_shown then
    hint_shown = false
    pcall(vim.api.nvim_echo, { { "" } }, false, {})
  end
end

local function update_cursor_hint()
  if vim.fn.mode(1) ~= "n" or active_popup ~= nil then
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local hint = M._line_hint(bufnr, lnum, win)
  if hint then
    hint_shown = true
    pcall(vim.api.nvim_echo, { { hint, "MoreMsg" } }, false, {})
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

local function normalize_suggestion_lines(text)
  local normalized_new = (text:gsub("\r\n", "\n"))
  local new_lines = vim.split(normalized_new, "\n", { plain = true })
  if #new_lines > 1 and new_lines[#new_lines] == "" then
    new_lines[#new_lines] = nil
  end
  return new_lines
end

local function apply_finding_fix(bufnr, finding, idx)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not finding or not finding.suggestion or finding.accepted then
    return false
  end
  local new_lines = normalize_suggestion_lines(finding.suggestion)
  local old_start = finding.line
  local old_end = finding.end_line
  local old_lines = vim.api.nvim_buf_get_lines(bufnr, old_start - 1, old_end, false)
  local delta = #new_lines - (old_end - old_start + 1)

  vim.api.nvim_buf_set_lines(bufnr, old_start - 1, old_end, false, new_lines)

  local s = get_state(bufnr)
  finding.accepted = true
  finding.orig_lines = old_lines
  finding.applied_lines = vim.deepcopy(new_lines)
  finding.end_line = old_start + math.max(1, #new_lines) - 1
  if delta ~= 0 then
    for _, other in ipairs(s.suggestions) do
      if other ~= finding and other.line > old_end then
        other.line = math.max(1, other.line + delta)
        other.end_line = math.max(other.line, other.end_line + delta)
      end
    end
  end
  s.last_hash = nil
  apply_diagnostics(bufnr, s.suggestions)
  vim.notify("AI fix applied (press 'u' to undo).", vim.log.levels.INFO)
  return true
end

local function lines_equal(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then
    return false
  end
  for i = 1, #a do
    if a[i] ~= b[i] then
      return false
    end
  end
  return true
end

local function revert_finding_fix(bufnr, finding)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not finding or not finding.accepted then
    return false
  end
  if type(finding.orig_lines) ~= "table" or type(finding.applied_lines) ~= "table" then
    return false
  end
  local old_start = finding.line
  local old_end = finding.end_line
  local cur_lines = vim.api.nvim_buf_get_lines(bufnr, old_start - 1, old_end, false)
  if not lines_equal(cur_lines, finding.applied_lines) then
    vim.notify("Unable to revert: lines changed since apply.", vim.log.levels.WARN)
    return false
  end

  local orig_lines = vim.deepcopy(finding.orig_lines)
  local delta = #orig_lines - (old_end - old_start + 1)
  vim.api.nvim_buf_set_lines(bufnr, old_start - 1, old_end, false, orig_lines)

  local s = get_state(bufnr)
  finding.accepted = false
  finding.end_line = old_start + math.max(1, #orig_lines) - 1
  finding.orig_lines = nil
  finding.applied_lines = nil
  if delta ~= 0 then
    for _, other in ipairs(s.suggestions) do
      if other ~= finding and other.line > old_end then
        other.line = math.max(1, other.line + delta)
        other.end_line = math.max(other.line, other.end_line + delta)
      end
    end
  end
  s.last_hash = nil
  apply_diagnostics(bufnr, s.suggestions)
  vim.notify("AI fix reverted.", vim.log.levels.INFO)
  return true
end

local function dismiss_finding(bufnr, finding, idx)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not finding then
    return false
  end
  local s = get_state(bufnr)
  local remove_i = nil
  if idx and s.suggestions[idx] == finding then
    remove_i = idx
  else
    for i, item in ipairs(s.suggestions) do
      if item == finding then
        remove_i = i
        break
      end
    end
  end
  if not remove_i then
    return false
  end
  table.remove(s.suggestions, remove_i)
  apply_diagnostics(bufnr, s.suggestions)
  return true
end

local function open_diff_preview(bufnr, start_line, end_line, new_text, title, on_applied)
  local old_lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local old_text = #old_lines > 0 and (table.concat(old_lines, "\n") .. "\n") or ""
  local new_lines = normalize_suggestion_lines(new_text)
  local new_joined = #new_lines > 0 and (table.concat(new_lines, "\n") .. "\n") or ""

  local ok, unified = pcall(vim.diff, old_text, new_joined, {
    result_type = "unified",
    ctxlen = 2,
  })
  local diff_lines
  if ok and type(unified) == "string" and unified ~= "" then
    diff_lines = vim.split(unified:gsub("\n$", ""), "\n", { plain = true })
  else
    diff_lines = { "(no textual diff)" }
  end

  local ui = require("inkstone.plugins.ui")
  local fbuf, fwin = ui.float_win(diff_lines, {
    title = title or "AI Diff (<CR>/a: apply, q: close)",
    filetype = "diff",
    width = math.min(math.max(52, vim.o.columns - 12), 100),
    height = math.min(math.max(6, #diff_lines), math.floor(vim.o.lines * 0.65)),
    cursorline = true,
  })

  local function apply()
    if vim.api.nvim_win_is_valid(fwin) then
      vim.api.nvim_win_close(fwin, true)
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    if on_applied then
      on_applied()
    else
      vim.api.nvim_buf_set_lines(bufnr, start_line - 1, end_line, false, new_lines)
      vim.notify("AI fix applied (press 'u' to undo).", vim.log.levels.INFO)
    end
  end

  local o = { buffer = fbuf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", apply, o)
  vim.keymap.set("n", "a", apply, o)
end

local function build_analysis_prompt(bufnr, start_line, end_line)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    path = "[unnamed]"
  end
  local ft = vim.bo[bufnr].filetype
  local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local numbered = {}
  for i, line in ipairs(lines) do
    numbered[i] = string.format("%4d | %s", start_line + i - 1, line)
  end

  local lsp_notes = {}
  for _, d in ipairs(vim.diagnostic.get(bufnr)) do
    if d.namespace ~= diag_ns then
      local ln = (d.lnum or 0) + 1
      if ln >= start_line and ln <= end_line then
        lsp_notes[#lsp_notes + 1] = string.format("L%d: %s", ln, (d.message or ""):gsub("\n", " "))
        if #lsp_notes >= 12 then
          break
        end
      end
    end
  end

  local parts = {
    "You are an inline code reviewer inside Neovim. Do NOT call any tools, do NOT read/edit files, do NOT run commands.",
    "Analyze the provided code for real bugs, edge cases, security/memory risks, performance issues, and high-value refactors.",
    "Do NOT duplicate existing LSP diagnostics unless adding deeper insight or a concrete fix.",
    "Return ONLY a JSON array (empty [] if no meaningful issues). Each item schema:",
    '{"line":<int>,"end_line":<int>,"severity":"error|warn|info|hint","category":"bug|perf|security|refactor","title":"<short>","message":"<concise Chinese explanation>","suggestion":"<optional exact replacement code for lines line..end_line, no markdown fences>"}',
    "",
    string.format("File: %s (filetype=%s, lines=%d..%d)", path, ft, start_line, end_line),
  }
  if #lsp_notes > 0 then
    parts[#parts + 1] = "Existing LSP diagnostics:\n" .. table.concat(lsp_notes, "\n")
  end
  parts[#parts + 1] = "```" .. ft .. "\n" .. table.concat(numbered, "\n") .. "\n```"
  return table.concat(parts, "\n")
end

--- Trigger code analysis for buffer or line range.
---@param bufnr integer|nil
---@param opts table|nil  { force = boolean, start_line = integer, end_line = integer, manual = boolean }
function M.analyze(bufnr, opts)
  bufnr = resolve_bufnr(bufnr)
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return
  end
  if not acp.is_available() then
    if opts.manual then
      vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    end
    return
  end
  if not opts.manual and not is_interactive() then
    return
  end
  if not opts.manual and is_excluded_buf(bufnr) then
    return
  end

  local total = vim.api.nvim_buf_line_count(bufnr)
  local start_line = opts.start_line or 1
  local end_line = opts.end_line or math.min(total, start_line + config.max_lines - 1)
  if total == 0 or start_line > end_line then
    return
  end

  local slice = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local hash = vim.fn.sha256(string.format("%d:%d:%s", start_line, end_line, table.concat(slice, "\n")))
  local s = get_state(bufnr)
  if not opts.force and s.last_hash == hash then
    return
  end

  s.timer = stop_timer(s.timer)
  if s.in_flight and analysis_session.sid then
    acp.cancel(analysis_session.sid)
  end

  s.req_seq = s.req_seq + 1
  local my_seq = s.req_seq
  local my_tick = vim.b[bufnr].changedtick
  s.in_flight = true
  s.in_flight_opts = { start_line = start_line, end_line = end_line, manual = opts.manual }
  s.seen_suspend = is_suspended
  s.retry_on_resume = nil
  set_activity("analyzing")

  local cwd = find_root(bufnr)
  local prompt = build_analysis_prompt(bufnr, start_line, end_line)
  ensure_session(analysis_session, cwd, config.max_turns_per_session, function(serr, sid)
    if s.req_seq ~= my_seq then
      return
    end
    if serr then
      local was_susp = s.seen_suspend or is_suspended or (#vim.api.nvim_list_uis() == 0 and has_seen_ui)
      s.in_flight = false
      s.in_flight_opts = nil
      s.seen_suspend = false
      set_activity(nil)
      if was_susp then
        local ropts = { force = true, manual = opts.manual, start_line = start_line, end_line = end_line }
        if is_suspended then
          s.retry_on_resume = ropts
        else
          vim.schedule(function()
            if vim.api.nvim_buf_is_valid(bufnr) and not s.in_flight then
              M.analyze(bufnr, ropts)
            end
          end)
        end
      elseif opts.manual then
        notify_or_defer("AI analysis failed: " .. tostring(serr.message or serr), vim.log.levels.ERROR)
      end
      return
    end
    analysis_session.turns = analysis_session.turns + 1
    acp.prompt(sid, prompt, {
      on_done = function(perr, full_text)
        vim.schedule(function()
          if s.req_seq ~= my_seq then
            return
          end
          local was_susp = s.seen_suspend or is_suspended or (#vim.api.nvim_list_uis() == 0 and has_seen_ui)
          s.in_flight = false
          s.in_flight_opts = nil
          s.seen_suspend = false
          set_activity(nil)
          if perr then
            if was_susp then
              local ropts = { force = true, manual = opts.manual, start_line = start_line, end_line = end_line }
              if is_suspended then
                s.retry_on_resume = ropts
              else
                vim.schedule(function()
                  if vim.api.nvim_buf_is_valid(bufnr) and not s.in_flight then
                    M.analyze(bufnr, ropts)
                  end
                end)
              end
            elseif opts.manual then
              notify_or_defer("AI analysis error: " .. tostring(perr.message or perr), vim.log.levels.ERROR)
            end
            return
          end
          if not vim.api.nvim_buf_is_valid(bufnr) then
            return
          end
          if vim.b[bufnr].changedtick ~= my_tick then
            local cur_slice = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
            local cur_hash = vim.fn.sha256(string.format("%d:%d:%s", start_line, end_line, table.concat(cur_slice, "\n")))
            if cur_hash ~= hash then
              return
            end
          end
          s.last_hash = hash
          local line_count = vim.api.nvim_buf_line_count(bufnr)
          local findings, ok_parsed = M._parse_findings(full_text, line_count)
          if not ok_parsed and vim.trim(full_text or "") ~= "" then
            if opts.manual then
              notify_or_defer("AI analysis returned unparseable output.", vim.log.levels.WARN)
            end
            return
          end
          apply_diagnostics(bufnr, findings)
          if opts.manual then
            notify_or_defer(string.format("AI analysis done: %d suggestion(s).", #findings), vim.log.levels.INFO)
          elseif bufnr == vim.api.nvim_get_current_buf() then
            schedule_cursor_hint(0)
          end
        end)
      end,
    })
  end)
end

local function find_suggestion_near_cursor(bufnr)
  local s = get_state(bufnr)
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local best, best_idx, best_dist = nil, nil, math.huge
  for i, f in ipairs(s.suggestions) do
    if f.suggestion and not f.accepted then
      local dist = 0
      if line < f.line then
        dist = f.line - line
      elseif line > f.end_line then
        dist = line - f.end_line
      end
      if dist <= 2 and dist < best_dist then
        best = f
        best_idx = i
        best_dist = dist
      end
    end
  end
  return best, best_idx
end

function M.fix_at_cursor()
  local bufnr = vim.api.nvim_get_current_buf()
  local f, idx = find_suggestion_near_cursor(bufnr)
  if not f then
    vim.notify("No AI fix suggestion near cursor.", vim.log.levels.INFO)
    return
  end
  open_diff_preview(
    bufnr,
    f.line,
    f.end_line,
    f.suggestion,
    string.format("AI Fix: %s (<CR>/a: apply, q: close)", f.title),
    function()
      apply_finding_fix(bufnr, f, idx)
    end
  )
end

local function close_win_with_sbar(win)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.close_scrollbar(win)
  end
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function close_suggestions_popup()
  local p = active_popup
  if not p then
    return
  end
  active_popup = nil
  p.preview_timer = stop_timer(p.preview_timer)
  close_win_with_sbar(p.prompt_win)
  close_win_with_sbar(p.list_win)
  close_win_with_sbar(p.detail_win)
  close_win_with_sbar(p.preview_win)
  pcall(vim.cmd.stopinsert)
  if p.origin_win and vim.api.nvim_win_is_valid(p.origin_win) then
    pcall(vim.api.nvim_set_current_win, p.origin_win)
  end
end

local function build_preview_data(src_lines, f)
  local total = #src_lines
  local l1 = math.max(1, math.min(total > 0 and total or 1, f.line))
  local l2 = math.max(l1, math.min(total > 0 and total or 1, f.end_line))
  local range_label = l1 == l2 and string.format("L%d", l1) or string.format("L%d–L%d", l1, l2)
  local lines = {}
  local marks = {}

  if f.accepted then
    local ctx_start = math.max(1, l1 - 12)
    local ctx_end = math.min(total, l2 + 16)
    for ln = ctx_start, ctx_end do
      lines[#lines + 1] = src_lines[ln] or ""
      if ln >= l1 and ln <= l2 then
        marks[#marks + 1] = {
          gutter = string.format("✓ %4d │ ", ln),
          gutter_hl = "InkstoneGitAdd",
          line_hl = "DiffAdd",
        }
      else
        marks[#marks + 1] = {
          gutter = string.format("  %4d │ ", ln),
          gutter_hl = "LineNr",
        }
      end
    end
    return {
      lines = #lines > 0 and lines or { "" },
      marks = marks,
      focus_row = math.max(1, l1 - ctx_start + 1),
      title = string.format(" Applied Preview (%s) ", range_label),
    }
  end

  if f.suggestion then
    local ctx = 8
    local ctx_start = math.max(1, l1 - ctx)
    local ctx_end = math.min(total, l2 + ctx)

    for ln = ctx_start, l1 - 1 do
      lines[#lines + 1] = src_lines[ln] or ""
      marks[#marks + 1] = {
        gutter = string.format("  %4d │ ", ln),
        gutter_hl = "LineNr",
      }
    end

    local old_slice = {}
    for ln = l1, l2 do
      old_slice[#old_slice + 1] = src_lines[ln] or ""
    end
    local new_lines = normalize_suggestion_lines(f.suggestion)
    local old_joined = #old_slice > 0 and (table.concat(old_slice, "\n") .. "\n") or ""
    local new_joined = #new_lines > 0 and (table.concat(new_lines, "\n") .. "\n") or ""
    local ok, hunks = pcall(vim.diff, old_joined, new_joined, { result_type = "indices" })
    local first_diff_row = nil

    if ok and type(hunks) == "table" and #hunks > 0 then
      local cur_old = 1
      local cur_new = 1
      for _, h in ipairs(hunks) do
        local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
        local unchanged_end = count_a > 0 and (start_a - 1) or start_a
        while cur_old <= unchanged_end and cur_old <= #old_slice do
          lines[#lines + 1] = old_slice[cur_old]
          marks[#marks + 1] = {
            gutter = string.format("  %4d │ ", l1 + cur_old - 1),
            gutter_hl = "LineNr",
          }
          cur_old = cur_old + 1
          cur_new = cur_new + 1
        end
        if count_a > 0 then
          for i = start_a, start_a + count_a - 1 do
            if not first_diff_row then
              first_diff_row = #lines + 1
            end
            lines[#lines + 1] = old_slice[i] or ""
            marks[#marks + 1] = {
              gutter = string.format("- %4d │ ", l1 + i - 1),
              gutter_hl = "InkstoneGitDelete",
              line_hl = "DiffDelete",
            }
          end
          cur_old = start_a + count_a
        end
        if count_b > 0 then
          for i = start_b, start_b + count_b - 1 do
            if not first_diff_row then
              first_diff_row = #lines + 1
            end
            lines[#lines + 1] = new_lines[i] or ""
            marks[#marks + 1] = {
              gutter = string.format("+ %4d │ ", l1 + i - 1),
              gutter_hl = "InkstoneGitAdd",
              line_hl = "DiffAdd",
            }
          end
          cur_new = start_b + count_b
        end
      end
      while cur_old <= #old_slice do
        lines[#lines + 1] = old_slice[cur_old]
        marks[#marks + 1] = {
          gutter = string.format("  %4d │ ", l1 + cur_old - 1),
          gutter_hl = "LineNr",
        }
        cur_old = cur_old + 1
      end
    else
      for i, l in ipairs(old_slice) do
        lines[#lines + 1] = l
        marks[#marks + 1] = {
          gutter = string.format("  %4d │ ", l1 + i - 1),
          gutter_hl = "LineNr",
        }
      end
    end

    for ln = l2 + 1, ctx_end do
      lines[#lines + 1] = src_lines[ln] or ""
      marks[#marks + 1] = {
        gutter = string.format("  %4d │ ", ln),
        gutter_hl = "LineNr",
      }
    end

    return {
      lines = #lines > 0 and lines or { "" },
      marks = marks,
      focus_row = first_diff_row or math.max(1, l1 - ctx_start + 1),
      title = string.format(" Diff Preview (%s) ", range_label),
    }
  end

  local _, diag_hl, target_hl = severity_label_upper(f.severity)
  local ctx_start = math.max(1, l1 - 15)
  local ctx_end = math.min(total, l2 + 25)
  for ln = ctx_start, ctx_end do
    lines[#lines + 1] = src_lines[ln] or ""
    if ln >= l1 and ln <= l2 then
      marks[#marks + 1] = {
        gutter = string.format("▎ %4d │ ", ln),
        gutter_hl = diag_hl,
        line_hl = target_hl,
      }
    else
      marks[#marks + 1] = {
        gutter = string.format("  %4d │ ", ln),
        gutter_hl = "LineNr",
      }
    end
  end

  return {
    lines = #lines > 0 and lines or { "" },
    marks = marks,
    focus_row = math.max(1, l1 - ctx_start + 1),
    title = string.format(" Code Preview (%s) ", range_label),
  }
end

local function can_apply(rec)
  return rec ~= nil and rec.finding ~= nil and rec.finding.suggestion ~= nil and not rec.finding.accepted
end

local function can_revert(rec)
  return rec ~= nil and rec.finding ~= nil and rec.finding.accepted == true and type(rec.finding.orig_lines) == "table"
end

local function update_prompt_title(p)
  if not p or not p.prompt_win or not vim.api.nvim_win_is_valid(p.prompt_win) then
    return
  end
  local mode = vim.fn.mode(1)
  local rec = p.filtered[p.cursor]
  local title
  if mode:sub(1, 1) == "i" then
    title = " > AI Filter [SEARCH] (<Esc>: 返回操作) "
  elseif can_apply(rec) then
    title = " > AI Filter (/: 检索  Y/y: 同意  D/d: 删除) "
  elseif can_revert(rec) then
    title = " > AI Filter (/: 检索  U/u: 回退  D/d: 删除) "
  else
    title = " > AI Filter (/: 检索  D/d: 删除) "
  end
  if p.last_prompt_title ~= title then
    p.last_prompt_title = title
    pcall(vim.api.nvim_win_set_config, p.prompt_win, { title = title, title_pos = "left" })
  end
end

local function render_popup_detail(p, rec)
  if not p.detail_buf or not vim.api.nvim_buf_is_valid(p.detail_buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(p.detail_buf, popup_ns, 0, -1)
  if not rec then
    vim.bo[p.detail_buf].modifiable = true
    vim.api.nvim_buf_set_lines(p.detail_buf, 0, -1, false, {
      #p.records == 0 and "  (all suggestions resolved)" or "  (no matching suggestion)",
    })
    vim.bo[p.detail_buf].modifiable = false
    update_prompt_title(p)
    return
  end

  local f = rec.finding
  local sev_text, sev_hl = severity_label_upper(f.severity)
  local range_text = f.line == f.end_line
    and string.format("(L%d)", f.line)
    or string.format("(L%d–L%d)", f.line, f.end_line)
  local badge = string.format("[%s · %s]", sev_text, f.category)
  local header = string.format("%s %s  %s", badge, f.title, range_text)
  local sep = string.rep("─", math.max(10, p.left_w))

  local lines = { header, sep }
  local msg_text = f.message ~= "" and f.message or "(no detail message)"
  for _, ml in ipairs(vim.split(msg_text:gsub("\r\n", "\n"), "\n", { plain = true })) do
    lines[#lines + 1] = ml
  end

  local status_row = nil
  local confirm_row = nil
  lines[#lines + 1] = ""
  if f.accepted then
    status_row = #lines
    lines[#lines + 1] = "✓ 已同意并应用修改（按 U/u 可回退，D/d 可清理）"
  elseif f.suggestion then
    status_row = #lines
    lines[#lines + 1] = "✓ 已生成修复建议（右侧已展示 Diff）"
  end

  if p.pending_confirm and p.pending_confirm.id == rec.id then
    confirm_row = #lines
    if p.pending_confirm.action == "apply" then
      lines[#lines + 1] = "⚠ 再按 y 确认应用此修复，按其他键取消"
    elseif p.pending_confirm.action == "revert" then
      lines[#lines + 1] = "⚠ 再按 u 确认回退此修改，按其他键取消"
    else
      lines[#lines + 1] = "⚠ 再按 d 确认删除此建议，按其他键取消"
    end
  end

  local footer_row = #lines
  if can_apply(rec) then
    lines[#lines + 1] = "Y 同意  y 确认同意  D 删除  d 确认删除  / 检索  <CR> 跳转  q 退出"
  elseif can_revert(rec) then
    lines[#lines + 1] = "U 回退  u 确认回退  D 删除  d 确认删除  / 检索  <CR> 跳转  q 退出"
  else
    lines[#lines + 1] = "D 删除  d 确认删除  / 检索  <CR> 跳转  q 退出"
  end

  vim.bo[p.detail_buf].modifiable = true
  vim.api.nvim_buf_set_lines(p.detail_buf, 0, -1, false, lines)
  vim.bo[p.detail_buf].modifiable = false

  local badge_end = #badge
  local title_start = badge_end + 1
  local title_end = title_start + #f.title
  local range_start = #header - #range_text
  vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, sev_hl, 0, 0, badge_end)
  vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, "Title", 0, title_start, title_end)
  vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, "LineNr", 0, range_start, #header)
  vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, "LineNr", 1, 0, -1)
  if status_row then
    vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, "InkstoneGitAdd", status_row, 0, -1)
  end
  if confirm_row then
    vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, "WarningMsg", confirm_row, 0, -1)
  end
  vim.api.nvim_buf_add_highlight(p.detail_buf, popup_ns, "FloatFooter", footer_row, 0, -1)

  if p.detail_win and vim.api.nvim_win_is_valid(p.detail_win) then
    pcall(vim.api.nvim_win_set_cursor, p.detail_win, { 1, 0 })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(p.detail_win)
    end
  end
  update_prompt_title(p)
end

local function apply_popup_preview(p, rec)
  if active_popup ~= p or not p.preview_win or not vim.api.nvim_win_is_valid(p.preview_win) then
    return
  end
  vim.api.nvim_buf_clear_namespace(p.preview_buf, popup_ns, 0, -1)
  if not rec then
    vim.bo[p.preview_buf].modifiable = true
    vim.api.nvim_buf_set_lines(p.preview_buf, 0, -1, false, { "" })
    vim.bo[p.preview_buf].modifiable = false
    pcall(vim.api.nvim_win_set_config, p.preview_win, { title = " Code Preview ", title_pos = "center" })
    return
  end

  if not rec.preview_cache then
    rec.preview_cache = build_preview_data(p.src_lines, rec.finding)
  end
  local cache = rec.preview_cache
  vim.bo[p.preview_buf].modifiable = true
  vim.api.nvim_buf_set_lines(p.preview_buf, 0, -1, false, cache.lines)
  vim.bo[p.preview_buf].modifiable = false

  for i, mark in ipairs(cache.marks) do
    local opts = {
      virt_text = { { mark.gutter, mark.gutter_hl } },
      virt_text_pos = "inline",
    }
    if mark.line_hl then
      opts.line_hl_group = mark.line_hl
    end
    pcall(vim.api.nvim_buf_set_extmark, p.preview_buf, popup_ns, i - 1, 0, opts)
  end

  pcall(vim.api.nvim_win_set_config, p.preview_win, { title = cache.title, title_pos = "center" })
  local target_row = math.max(1, math.min(#cache.lines, cache.focus_row or 1))
  pcall(vim.api.nvim_win_set_cursor, p.preview_win, { target_row, 0 })
  vim.api.nvim_win_call(p.preview_win, function()
    vim.cmd("normal! zz")
  end)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.update_scrollbar(p.preview_win)
  end
end

local function update_popup_selection_views(p)
  local rec = p.filtered[p.cursor]
  local next_id = rec and rec.id or nil
  if next_id == p.selected_id then
    return
  end
  p.selected_id = next_id
  render_popup_detail(p, rec)

  p.preview_timer = stop_timer(p.preview_timer)
  if not p.preview_win or not vim.api.nvim_win_is_valid(p.preview_win) then
    return
  end
  if not rec or rec.preview_cache then
    apply_popup_preview(p, rec)
    return
  end
  p.preview_timer = vim.uv.new_timer()
  p.preview_timer:start(16, 0, vim.schedule_wrap(function()
    if active_popup ~= p then
      return
    end
    p.preview_timer = stop_timer(p.preview_timer)
    apply_popup_preview(p, rec)
  end))
end

local function highlight_literal_tokens(buf, row, text, tokens)
  local lower = text:lower()
  for _, tok in ipairs(tokens) do
    local pos = 1
    while true do
      local s, e = lower:find(tok, pos, true)
      if not s then
        break
      end
      pcall(vim.api.nvim_buf_add_highlight, buf, popup_ns, "InkstonePickerMatch", row, s - 1, e)
      pos = e + 1
    end
  end
end

local function render_popup_list(p)
  if not p.list_buf or not vim.api.nvim_buf_is_valid(p.list_buf) then
    return
  end
  local lines = {}
  for i, rec in ipairs(p.filtered) do
    lines[i] = rec.list_line
  end
  if #lines == 0 then
    lines = { #p.records == 0 and "  (all suggestions resolved)" or "  (no matches)" }
  end

  vim.bo[p.list_buf].modifiable = true
  vim.api.nvim_buf_set_lines(p.list_buf, 0, -1, false, lines)
  vim.bo[p.list_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(p.list_buf, popup_ns, 0, -1)

  if #p.filtered > 0 then
    p.cursor = math.max(1, math.min(p.cursor, #p.filtered))
    for i, rec in ipairs(p.filtered) do
      if rec.finding.accepted then
        local hl = (i == p.cursor) and "InkstoneAiAcceptedCursor" or "InkstoneAiAccepted"
        pcall(vim.api.nvim_buf_add_highlight, p.list_buf, popup_ns, hl, i - 1, 0, -1)
      else
        if #p.tokens > 0 and not p.fuzzy_mode then
          highlight_literal_tokens(p.list_buf, i - 1, rec.list_line, p.tokens)
        elseif p.match_pos[i] then
          for _, col in ipairs(p.match_pos[i]) do
            pcall(vim.api.nvim_buf_add_highlight, p.list_buf, popup_ns, "InkstonePickerMatch", i - 1, col, col + 1)
          end
        end
        if i == p.cursor then
          pcall(vim.api.nvim_buf_add_highlight, p.list_buf, popup_ns, "InkstonePickerCursor", i - 1, 0, -1)
        end
      end
    end
    if p.list_win and vim.api.nvim_win_is_valid(p.list_win) then
      pcall(vim.api.nvim_win_set_cursor, p.list_win, { p.cursor, 0 })
    end
  else
    p.cursor = 1
  end

  if p.list_win and vim.api.nvim_win_is_valid(p.list_win) then
    local title = string.format(" AI Suggestions (%d/%d) ", #p.filtered, #p.records)
    pcall(vim.api.nvim_win_set_config, p.list_win, { title = title, title_pos = "center" })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(p.list_win)
    end
  end

  update_popup_selection_views(p)
end

local function build_popup_records(suggestions, version)
  local records = {}
  for i, f in ipairs(suggestions or {}) do
    local list_line
    local search_tag
    if f.accepted then
      list_line = string.format("✓ L%-4d [%-8s] %s [APPLIED]", f.line, f.category, f.title)
      search_tag = "applied accepted"
    elseif f.suggestion then
      list_line = string.format("  L%-4d [%-8s] %s [FIX]", f.line, f.category, f.title)
      search_tag = "fix"
    else
      list_line = string.format("  L%-4d [%-8s] %s", f.line, f.category, f.title)
      search_tag = ""
    end
    local search_lower = table.concat({
      tostring(f.line),
      f.severity_label or "",
      f.category or "",
      f.title or "",
      f.message or "",
      search_tag,
    }, " "):lower()
    records[#records + 1] = {
      id = string.format("%d:%d", version or 1, i),
      idx = i,
      finding = f,
      list_line = list_line,
      search_lower = search_lower,
      preview_cache = nil,
    }
  end
  return records
end

local function filter_popup(p, query, keep_cursor)
  p.query = query or ""
  p.tokens = {}
  p.match_pos = {}
  p.fuzzy_mode = false

  local trimmed = vim.trim(p.query)
  if trimmed == "" then
    p.filtered = p.records
    p.cursor = keep_cursor and math.max(1, math.min(keep_cursor, math.max(1, #p.filtered))) or 1
    render_popup_list(p)
    return
  end

  for tok in trimmed:lower():gmatch("%S+") do
    p.tokens[#p.tokens + 1] = tok
  end

  local matched = {}
  for _, rec in ipairs(p.records) do
    local ok = true
    for _, tok in ipairs(p.tokens) do
      if not rec.search_lower:find(tok, 1, true) then
        ok = false
        break
      end
    end
    if ok then
      matched[#matched + 1] = rec
    end
  end

  -- Fuzzy fallback on single-token queries with no literal hit.
  if #matched == 0 and #p.tokens == 1 then
    local texts = {}
    local lookup = {}
    for i, rec in ipairs(p.records) do
      texts[i] = rec.list_line
      if not lookup[rec.list_line] then
        lookup[rec.list_line] = {}
      end
      lookup[rec.list_line][#lookup[rec.list_line] + 1] = rec
    end
    local ok, res = pcall(vim.fn.matchfuzzypos, texts, trimmed, { limit = 200 })
    if ok and type(res) == "table" and type(res[1]) == "table" then
      local used = {}
      for i, t in ipairs(res[1]) do
        local u = (used[t] or 0) + 1
        used[t] = u
        local bucket = lookup[t]
        if bucket and bucket[u] then
          matched[#matched + 1] = bucket[u]
          p.match_pos[#matched] = res[2] and res[2][i] or nil
        end
      end
      p.fuzzy_mode = #matched > 0
    end
  end

  p.filtered = matched
  p.cursor = keep_cursor and math.max(1, math.min(keep_cursor, math.max(1, #p.filtered))) or 1
  render_popup_list(p)
end

local function scroll_win_by(win, buf, delta)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    view.topline = math.max(1, view.topline + delta)
    view.lnum = math.max(1, math.min(vim.api.nvim_buf_line_count(buf), view.lnum + delta))
    vim.fn.winrestview(view)
  end)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.update_scrollbar(win)
  end
end

function M.list_suggestions()
  local bufnr = vim.api.nvim_get_current_buf()
  local s = get_state(bufnr)
  if #s.suggestions == 0 then
    vim.notify("No AI suggestions for current buffer.", vim.log.levels.INFO)
    return
  end

  close_suggestions_popup()
  clear_echo_hint()

  local origin_win = vim.api.nvim_get_current_win()
  local src_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local src_ft = vim.bo[bufnr].filetype
  local records = build_popup_records(s.suggestions, 1)

  local show_preview = vim.o.columns >= 80
  local total_w = math.min(math.floor(vim.o.columns * 0.90), 150)
  local total_h = math.min(math.floor(vim.o.lines * 0.80), 42)
  local left_w = show_preview and math.floor(total_w * 0.46) or (total_w - 2)
  local right_w = show_preview and math.max(24, total_w - left_w - 4) or 0
  local outer_w = show_preview and (left_w + right_w + 4) or (left_w + 2)
  local start_col = math.max(0, math.floor((vim.o.columns - outer_w) / 2))

  local inner_h = math.max(8, total_h - 7)
  local detail_h = math.max(4, math.min(12, math.floor(inner_h * 0.44)))
  local list_h = math.max(4, inner_h - detail_h)
  local outer_h = list_h + detail_h + 7
  local start_row = math.max(0, math.floor((vim.o.lines - outer_h) / 2))

  local prompt_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[prompt_buf].bufhidden = "wipe"

  local list_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[list_buf].bufhidden = "wipe"
  vim.bo[list_buf].modifiable = false

  local detail_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[detail_buf].bufhidden = "wipe"
  vim.bo[detail_buf].modifiable = false

  local list_win = vim.api.nvim_open_win(list_buf, false, {
    relative = "editor",
    row = start_row + 3,
    col = start_col,
    width = left_w,
    height = list_h,
    style = "minimal",
    border = "rounded",
    title = " AI Suggestions ",
    title_pos = "center",
  })
  vim.wo[list_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"
  vim.wo[list_win].wrap = false
  vim.w[list_win].inkstone_scroll_hint = "<C-n>/<C-p>"

  local detail_win = vim.api.nvim_open_win(detail_buf, false, {
    relative = "editor",
    row = start_row + 5 + list_h,
    col = start_col,
    width = left_w,
    height = detail_h,
    style = "minimal",
    border = "rounded",
    title = " Suggestion Detail ",
    title_pos = "center",
  })
  vim.wo[detail_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"
  vim.wo[detail_win].wrap = true
  vim.wo[detail_win].linebreak = true
  vim.wo[detail_win].breakindent = true
  vim.w[detail_win].inkstone_scroll_hint = "<M-n>/<M-p>"

  local preview_buf, preview_win
  if show_preview then
    preview_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[preview_buf].bufhidden = "wipe"
    vim.bo[preview_buf].modifiable = false
    vim.bo[preview_buf].filetype = src_ft
    preview_win = vim.api.nvim_open_win(preview_buf, false, {
      relative = "editor",
      row = start_row,
      col = start_col + left_w + 2,
      width = right_w,
      height = list_h + detail_h + 5,
      style = "minimal",
      border = "rounded",
      title = " Code Preview ",
      title_pos = "center",
    })
    vim.wo[preview_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"
    vim.wo[preview_win].number = false
    vim.wo[preview_win].signcolumn = "no"
    vim.wo[preview_win].wrap = false
    vim.w[preview_win].inkstone_scroll_hint = "<M-j>/<M-k>"
  end

  local prompt_win = vim.api.nvim_open_win(prompt_buf, true, {
    relative = "editor",
    row = start_row,
    col = start_col,
    width = left_w,
    height = 1,
    style = "minimal",
    border = "rounded",
    title = " > AI Filter ",
    title_pos = "left",
  })
  vim.wo[prompt_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:InkstonePickerPrompt"

  local p = {
    bufnr = bufnr,
    origin_win = origin_win,
    src_lines = src_lines,
    src_ft = src_ft,
    left_w = left_w,
    right_w = right_w,
    prompt_buf = prompt_buf,
    prompt_win = prompt_win,
    list_buf = list_buf,
    list_win = list_win,
    detail_buf = detail_buf,
    detail_win = detail_win,
    preview_buf = preview_buf,
    preview_win = preview_win,
    records = records,
    record_ver = 1,
    filtered = records,
    tokens = {},
    match_pos = {},
    fuzzy_mode = false,
    cursor = 1,
    query = "",
    selected_id = nil,
    pending_confirm = nil,
    last_prompt_title = nil,
    preview_timer = nil,
  }
  active_popup = p

  local function clear_confirm(announce)
    if p.pending_confirm ~= nil then
      p.pending_confirm = nil
      render_popup_detail(p, p.filtered[p.cursor])
      if announce then
        pcall(vim.api.nvim_echo, { { "[AI] 已取消确认", "Comment" } }, false, {})
      else
        pcall(vim.api.nvim_echo, { { "" } }, false, {})
      end
    end
  end

  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    if type(ui.lock_float_keys) == "function" then
      ui.lock_float_keys(prompt_buf, {
        mode = "strict",
        on_fallback = function()
          if p.pending_confirm ~= nil then
            clear_confirm(true)
          end
        end,
      })
    end
    if type(ui.attach_readline) == "function" then
      ui.attach_readline(prompt_buf, {
        on_change = function(line)
          if active_popup == p then
            p.pending_confirm = nil
            filter_popup(p, line)
          end
        end,
      })
    end
  end

  local function move_selection(delta)
    if #p.filtered == 0 then
      return
    end
    p.pending_confirm = nil
    p.cursor = p.cursor + delta
    if p.cursor < 1 then
      p.cursor = #p.filtered
    elseif p.cursor > #p.filtered then
      p.cursor = 1
    end
    render_popup_list(p)
  end

  local function refresh_popup_records(keep_cursor)
    if not vim.api.nvim_buf_is_valid(bufnr) then
      close_suggestions_popup()
      return
    end
    p.src_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    p.record_ver = (p.record_ver or 1) + 1
    p.records = build_popup_records(get_state(bufnr).suggestions, p.record_ver)
    p.selected_id = nil
    filter_popup(p, p.query, keep_cursor)
  end

  local function jump_to_selected()
    local rec = p.filtered[p.cursor]
    close_suggestions_popup()
    if rec and vim.api.nvim_buf_is_valid(bufnr) then
      vim.cmd("normal! m'")
      if vim.api.nvim_get_current_buf() ~= bufnr then
        vim.api.nvim_set_current_buf(bufnr)
      end
      pcall(vim.api.nvim_win_set_cursor, 0, { rec.finding.line, 0 })
      vim.cmd("normal! zz")
      schedule_cursor_hint(0)
    end
  end

  local function apply_selected_fix()
    local rec = p.filtered[p.cursor]
    if not can_apply(rec) then
      return
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
      close_suggestions_popup()
      return
    end
    p.pending_confirm = nil
    local prev_cursor = p.cursor
    local target_line = rec.finding.line
    if not apply_finding_fix(bufnr, rec.finding, rec.idx) then
      return
    end
    if p.origin_win and vim.api.nvim_win_is_valid(p.origin_win)
      and vim.api.nvim_win_get_buf(p.origin_win) == bufnr then
      vim.api.nvim_win_call(p.origin_win, function()
        pcall(vim.api.nvim_win_set_cursor, p.origin_win, { target_line, 0 })
        vim.cmd("normal! zz")
      end)
    end
    refresh_popup_records(prev_cursor)
  end

  local function revert_selected_fix()
    local rec = p.filtered[p.cursor]
    if not can_revert(rec) then
      return
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
      close_suggestions_popup()
      return
    end
    p.pending_confirm = nil
    local prev_cursor = p.cursor
    local target_line = rec.finding.line
    if not revert_finding_fix(bufnr, rec.finding) then
      return
    end
    if p.origin_win and vim.api.nvim_win_is_valid(p.origin_win)
      and vim.api.nvim_win_get_buf(p.origin_win) == bufnr then
      vim.api.nvim_win_call(p.origin_win, function()
        pcall(vim.api.nvim_win_set_cursor, p.origin_win, { target_line, 0 })
        vim.cmd("normal! zz")
      end)
    end
    refresh_popup_records(prev_cursor)
  end

  local function delete_selected_suggestion()
    local rec = p.filtered[p.cursor]
    if not rec then
      return
    end
    p.pending_confirm = nil
    local prev_cursor = p.cursor
    if dismiss_finding(bufnr, rec.finding, rec.idx) then
      refresh_popup_records(prev_cursor)
    end
  end

  local function enter_search_mode()
    clear_confirm(false)
    local line = vim.api.nvim_buf_get_lines(prompt_buf, 0, 1, false)[1] or ""
    pcall(vim.api.nvim_win_set_cursor, prompt_win, { 1, #line })
    vim.cmd.startinsert({ bang = true })
    update_prompt_title(p)
  end

  local o = { buffer = prompt_buf, silent = true, nowait = true }
  -- Normal mode: action-first workflow (Y/y apply, U/u revert, D/d delete, / search).
  -- During any pending confirmation, pressing any non-matching key only cancels confirmation.
  vim.keymap.set("n", "<Esc>", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    close_suggestions_popup()
  end, o)
  vim.keymap.set("n", "q", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    close_suggestions_popup()
  end, o)
  vim.keymap.set({ "i", "n" }, "<C-c>", function()
    if vim.fn.mode(1):sub(1, 1) == "n" and p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    close_suggestions_popup()
  end, o)
  vim.keymap.set("i", "<Esc>", "<C-\\><C-n>", o)

  vim.keymap.set({ "i", "n" }, "<C-n>", function() move_selection(1) end, o)
  vim.keymap.set({ "i", "n" }, "<Down>", function() move_selection(1) end, o)
  vim.keymap.set({ "i", "n" }, "<Tab>", function() move_selection(1) end, o)
  vim.keymap.set("n", "j", function() move_selection(1) end, o)

  vim.keymap.set({ "i", "n" }, "<C-p>", function() move_selection(-1) end, o)
  vim.keymap.set({ "i", "n" }, "<Up>", function() move_selection(-1) end, o)
  vim.keymap.set({ "i", "n" }, "<S-Tab>", function() move_selection(-1) end, o)
  vim.keymap.set("n", "k", function() move_selection(-1) end, o)

  local function scroll_preview(delta)
    scroll_win_by(p.preview_win, p.preview_buf, delta)
  end
  local function scroll_detail(delta)
    scroll_win_by(p.detail_win, p.detail_buf, delta)
  end

  vim.keymap.set({ "i", "n" }, "<M-j>", function() scroll_preview(8) end, o)
  vim.keymap.set({ "i", "n" }, "<A-j>", function() scroll_preview(8) end, o)
  vim.keymap.set({ "i", "n" }, "<PageDown>", function() scroll_preview(8) end, o)
  vim.keymap.set({ "i", "n" }, "<C-Down>", function() scroll_preview(8) end, o)

  vim.keymap.set({ "i", "n" }, "<M-k>", function() scroll_preview(-8) end, o)
  vim.keymap.set({ "i", "n" }, "<A-k>", function() scroll_preview(-8) end, o)
  vim.keymap.set({ "i", "n" }, "<PageUp>", function() scroll_preview(-8) end, o)
  vim.keymap.set({ "i", "n" }, "<C-Up>", function() scroll_preview(-8) end, o)

  vim.keymap.set({ "i", "n" }, "<M-n>", function() scroll_detail(4) end, o)
  vim.keymap.set({ "i", "n" }, "<A-n>", function() scroll_detail(4) end, o)
  vim.keymap.set({ "i", "n" }, "<S-Down>", function() scroll_detail(4) end, o)

  vim.keymap.set({ "i", "n" }, "<M-p>", function() scroll_detail(-4) end, o)
  vim.keymap.set({ "i", "n" }, "<A-p>", function() scroll_detail(-4) end, o)
  vim.keymap.set({ "i", "n" }, "<S-Up>", function() scroll_detail(-4) end, o)

  vim.keymap.set("n", "<CR>", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    jump_to_selected()
  end, o)
  vim.keymap.set("i", "<CR>", jump_to_selected, o)
  vim.keymap.set("i", "<M-a>", apply_selected_fix, o)
  vim.keymap.set("i", "<A-a>", apply_selected_fix, o)
  vim.keymap.set("i", "<C-g>", apply_selected_fix, o)

  local function guard_search_mode()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    enter_search_mode()
  end
  vim.keymap.set("n", "/", guard_search_mode, o)
  vim.keymap.set("n", "i", guard_search_mode, o)
  vim.keymap.set("n", "a", guard_search_mode, o)

  vim.keymap.set("n", "Y", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    apply_selected_fix()
  end, o)
  vim.keymap.set("n", "y", function()
    local rec = p.filtered[p.cursor]
    if p.pending_confirm ~= nil then
      if rec and p.pending_confirm.id == rec.id and p.pending_confirm.action == "apply" and can_apply(rec) then
        apply_selected_fix()
        return
      end
      clear_confirm(true)
      return
    end
    if not can_apply(rec) then
      return
    end
    p.pending_confirm = { id = rec.id, action = "apply" }
    render_popup_detail(p, rec)
    pcall(vim.api.nvim_echo, {
      { string.format('[AI] 确认应用修复 "%s" (L%d)？再按 y 确认，其他键取消', rec.finding.title, rec.finding.line), "WarningMsg" },
    }, false, {})
  end, o)

  vim.keymap.set("n", "U", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    revert_selected_fix()
  end, o)
  vim.keymap.set("n", "u", function()
    local rec = p.filtered[p.cursor]
    if p.pending_confirm ~= nil then
      if rec and p.pending_confirm.id == rec.id and p.pending_confirm.action == "revert" and can_revert(rec) then
        revert_selected_fix()
        return
      end
      clear_confirm(true)
      return
    end
    if not can_revert(rec) then
      return
    end
    p.pending_confirm = { id = rec.id, action = "revert" }
    render_popup_detail(p, rec)
    pcall(vim.api.nvim_echo, {
      { string.format('[AI] 确认回退修改 "%s" (L%d)？再按 u 确认，其他键取消', rec.finding.title, rec.finding.line), "WarningMsg" },
    }, false, {})
  end, o)

  vim.keymap.set("n", "D", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    delete_selected_suggestion()
  end, o)
  vim.keymap.set("n", "d", function()
    local rec = p.filtered[p.cursor]
    if p.pending_confirm ~= nil then
      if rec and p.pending_confirm.id == rec.id and p.pending_confirm.action == "delete" then
        delete_selected_suggestion()
        return
      end
      clear_confirm(true)
      return
    end
    if not rec then
      return
    end
    p.pending_confirm = { id = rec.id, action = "delete" }
    render_popup_detail(p, rec)
    pcall(vim.api.nvim_echo, {
      { string.format('[AI] 确认删除建议 "%s" (L%d)？再按 d 确认，其他键取消', rec.finding.title, rec.finding.line), "WarningMsg" },
    }, false, {})
  end, o)

  vim.api.nvim_create_autocmd({ "InsertEnter", "InsertLeave" }, {
    buffer = prompt_buf,
    callback = function()
      if active_popup == p then
        vim.schedule(function()
          if active_popup == p then
            update_prompt_title(p)
          end
        end)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
    buffer = prompt_buf,
    callback = function()
      if active_popup ~= p then
        return
      end
      p.pending_confirm = nil
      local line = vim.api.nvim_buf_get_lines(prompt_buf, 0, 1, false)[1] or ""
      filter_popup(p, line)
    end,
  })

  vim.api.nvim_create_autocmd("BufLeave", {
    buffer = prompt_buf,
    once = true,
    callback = function()
      if active_popup == p then
        vim.schedule(function()
          if active_popup == p then
            close_suggestions_popup()
          end
        end)
      end
    end,
  })

  filter_popup(p, "")
  update_prompt_title(p)
end

function M.refactor(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local start_line, end_line
  if opts.start_line and opts.end_line then
    start_line, end_line = opts.start_line, opts.end_line
  else
    local l1, l2 = get_visual_range()
    local total = vim.api.nvim_buf_line_count(bufnr)
    if l1 and l2 and opts.visual then
      start_line, end_line = l1, l2
    else
      local cur = vim.api.nvim_win_get_cursor(0)[1]
      start_line = math.max(1, cur - 20)
      end_line = math.min(total, cur + 20)
    end
  end

  local function run_refactor(instruction)
    if not instruction or vim.trim(instruction) == "" then
      instruction = "优化重构、修复潜在 bug 并提升可读性"
    end
    local ft = vim.bo[bufnr].filetype
    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    local prompt = table.concat({
      "You are a refactoring assistant inside Neovim. Do NOT call any tools or modify files.",
      "Instruction: " .. instruction,
      "Return ONLY the replacement code wrapped inside a single markdown code block (```" .. ft .. " ... ```), preserving indentation style.",
      "",
      "File: " .. vim.api.nvim_buf_get_name(bufnr),
      "```" .. ft,
      table.concat(lines, "\n"),
      "```",
    }, "\n")

    local cwd = find_root(bufnr)
    set_activity("refactoring")
    ensure_session(chat_session, cwd, nil, function(serr, sid)
      if serr then
        set_activity(nil)
        vim.notify("AI refactor failed: " .. tostring(serr.message or serr), vim.log.levels.ERROR)
        return
      end
      acp.prompt(sid, prompt, {
        on_done = function(perr, full_text)
          vim.schedule(function()
            set_activity(nil)
            if perr then
              vim.notify("AI refactor error: " .. tostring(perr.message or perr), vim.log.levels.ERROR)
              return
            end
            local code = M._extract_code_block(full_text)
            if code == "" then
              notify_or_defer("AI returned empty refactor output.", vim.log.levels.WARN)
              return
            end
            run_ui_or_defer(function()
              if vim.api.nvim_buf_is_valid(bufnr) then
                open_diff_preview(bufnr, start_line, end_line, code, "AI Refactor (<CR>/a: apply, q: close)")
              end
            end)
          end)
        end,
      })
    end)
  end

  if opts.instruction then
    run_refactor(opts.instruction)
  else
    vim.ui.input({ prompt = "AI refactor instruction", default = "优化重构并修复潜在 bug" }, run_refactor)
  end
end

function M.ask(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end

  local start_line, end_line
  if opts.start_line and opts.end_line then
    start_line, end_line = opts.start_line, opts.end_line
  elseif opts.visual then
    start_line, end_line = get_visual_range()
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  if not start_line or not end_line then
    local cur = vim.api.nvim_win_get_cursor(0)[1]
    start_line = math.max(1, cur - 30)
    end_line = math.min(total, cur + 30)
  end

  local function run_ask(question)
    if not question or vim.trim(question) == "" then
      return
    end
    local ft = vim.bo[bufnr].filetype
    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    local prompt = table.concat({
      "Answer concisely in Chinese without calling file-edit tools.",
      "Question: " .. question,
      "",
      string.format("Context (%s:%d-%d):", vim.api.nvim_buf_get_name(bufnr), start_line, end_line),
      "```" .. ft,
      table.concat(lines, "\n"),
      "```",
    }, "\n")

    local ui = require("inkstone.plugins.ui")
    if ask_win and vim.api.nvim_win_is_valid(ask_win) then
      pcall(vim.api.nvim_win_close, ask_win, true)
    end
    ask_buf, ask_win = ui.float_win({ "Thinking..." }, {
      title = "AI Ask (<C-c>: cancel, q: close)",
      filetype = "markdown",
      wrap = true,
      width = math.min(82, math.max(40, vim.o.columns - 10)),
      height = math.min(20, math.max(8, math.floor(vim.o.lines * 0.55))),
    })
    vim.keymap.set("n", "<C-c>", function()
      M.cancel()
    end, { buffer = ask_buf, silent = true, nowait = true, desc = "Cancel AI request" })

    local acc = ""
    local cwd = find_root(bufnr)
    set_activity("asking")
    ensure_session(chat_session, cwd, nil, function(serr, sid)
      if serr then
        set_activity(nil)
        if ask_buf and vim.api.nvim_buf_is_valid(ask_buf) then
          vim.bo[ask_buf].modifiable = true
          vim.api.nvim_buf_set_lines(ask_buf, 0, -1, false, { "Error: " .. tostring(serr.message or serr) })
          vim.bo[ask_buf].modifiable = false
        end
        return
      end
      active_ask_sid = sid
      acp.prompt(sid, prompt, {
        on_chunk = function(chunk, kind)
          if kind ~= "agent_message_chunk" or chunk == "" then
            return
          end
          acc = acc .. chunk
          vim.schedule(function()
            if not ask_buf or not vim.api.nvim_buf_is_valid(ask_buf) then
              return
            end
            local render_lines = vim.split(acc:gsub("\r\n", "\n"), "\n", { plain = true })
            vim.bo[ask_buf].modifiable = true
            vim.api.nvim_buf_set_lines(ask_buf, 0, -1, false, render_lines)
            vim.bo[ask_buf].modifiable = false
            if ask_win and vim.api.nvim_win_is_valid(ask_win) then
              ui.update_scrollbar(ask_win)
            end
          end)
        end,
        on_done = function(perr)
          active_ask_sid = nil
          set_activity(nil)
          if perr then
            vim.schedule(function()
              if ask_buf and vim.api.nvim_buf_is_valid(ask_buf) then
                vim.bo[ask_buf].modifiable = true
                vim.api.nvim_buf_set_lines(ask_buf, -1, -1, false, { "", "Error: " .. tostring(perr.message or perr) })
                vim.bo[ask_buf].modifiable = false
              end
            end)
          end
        end,
      })
    end)
  end

  if opts.question then
    run_ask(opts.question)
  else
    vim.ui.input({ prompt = "Ask AI" }, run_ask)
  end
end

function M.toggle_auto()
  config.auto = not config.auto
  vim.notify("AI auto-analysis: " .. (config.auto and "ON" or "OFF"), vim.log.levels.INFO)
  refresh_statusline()
end

function M.clear(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local s = buf_state[bufnr]
  if s then
    s.timer = stop_timer(s.timer)
    s.suggestions = {}
    s.last_hash = nil
  end
  vim.diagnostic.reset(diag_ns, bufnr)
  clear_echo_hint()
  refresh_statusline()
end

function M.cancel()
  if active_ask_sid then
    acp.cancel(active_ask_sid)
  end
  if analysis_session.sid then
    acp.cancel(analysis_session.sid)
  end
  for _, s in pairs(buf_state) do
    s.timer = stop_timer(s.timer)
    s.in_flight = false
  end
  set_activity(nil)
end

function M.select_model(query)
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local clean_query = type(query) == "string" and vim.trim(query) or ""

  local function apply_model_choice(model)
    preferred_model = model.id
    local sids = {}
    if analysis_session.sid then
      sids[#sids + 1] = analysis_session.sid
    end
    if chat_session.sid and chat_session.sid ~= analysis_session.sid then
      sids[#sids + 1] = chat_session.sid
    end
    if #sids == 0 then
      refresh_statusline()
      vim.notify(string.format("AI model set to: %s (%s)", model.name, model.id), vim.log.levels.INFO)
      return
    end
    local remaining = #sids
    local first_err = nil
    for _, sid in ipairs(sids) do
      acp.set_model(sid, model.id, function(err)
        if err and not first_err then
          first_err = err
        end
        remaining = remaining - 1
        if remaining == 0 then
          vim.schedule(function()
            refresh_statusline()
            if first_err then
              vim.notify("Failed to switch AI model: " .. tostring(first_err.message or first_err), vim.log.levels.ERROR)
            else
              vim.notify(string.format("AI model switched to: %s (%s)", model.name, model.id), vim.log.levels.INFO)
            end
          end)
        end
      end)
    end
  end

  local function open_or_apply()
    local m = acp.models()
    if #m.available == 0 then
      vim.notify("ACP backend did not expose selectable models.", vim.log.levels.INFO)
      return
    end
    if clean_query ~= "" then
      local cand = resolve_model_candidate(m.available, clean_query)
      if not cand then
        vim.notify("No matching AI model for: " .. clean_query, vim.log.levels.WARN)
        return
      end
      apply_model_choice(cand)
      return
    end
    local sorted = {}
    for i, item in ipairs(m.available) do
      sorted[#sorted + 1] = { item = item, idx = i, tier = model_tier(item) }
    end
    table.sort(sorted, function(a, b)
      if a.tier.priority ~= b.tier.priority then
        return a.tier.priority < b.tier.priority
      end
      return a.idx < b.idx
    end)
    local items = {}
    for _, entry in ipairs(sorted) do
      local item = entry.item
      local mark = (item.id == m.current) and "● " or "  "
      items[#items + 1] = {
        model = item,
        display = string.format("%s%-28s %-10s (%s)", mark, item.name, entry.tier.tag, item.id),
      }
    end
    require("inkstone.plugins.picker").open({
      title = "AI Models (Fast: Helium / Expert: Neon·Opus)",
      preview = false,
      items = items,
      on_choice = function(choice)
        apply_model_choice(choice.model)
      end,
    })
  end

  if #acp.models().available == 0 then
    set_activity("starting")
    ensure_session(analysis_session, find_root(resolve_bufnr(0)), config.max_turns_per_session, function(err)
      vim.schedule(function()
        set_activity(nil)
        if err then
          vim.notify("Failed to start ACP session: " .. tostring(err.message or err), vim.log.levels.ERROR)
          return
        end
        open_or_apply()
      end)
    end)
    return
  end
  open_or_apply()
end

local function format_reset_time(iso)
  if type(iso) ~= "string" or iso == "" then
    return ""
  end
  local y, m, d, H, M, S = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
  if not y then
    return iso
  end
  local now = os.time()
  local local_t = os.date("*t", now)
  local utc_t = os.date("!*t", now)
  utc_t.isdst = local_t.isdst
  local offset = os.difftime(os.time(local_t), os.time(utc_t))
  local utc_epoch = os.time({
    year = tonumber(y),
    month = tonumber(m),
    day = tonumber(d),
    hour = tonumber(H),
    min = tonumber(M),
    sec = tonumber(S),
  })
  if not utc_epoch then
    return iso
  end
  return os.date("%Y-%m-%d %H:%M", utc_epoch + offset)
end

local function render_quota_bar(used_pct, width)
  width = width or 16
  local clamped = math.max(0, math.min(100, used_pct))
  local filled = math.floor(clamped / 100 * width + 0.5)
  return string.rep("█", filled) .. string.rep("░", width - filled)
end

local function parse_usage_json(stdout)
  if type(stdout) ~= "string" or vim.trim(stdout) == "" then
    return nil, "empty usage output"
  end
  local ok, decoded = pcall(vim.json.decode, stdout)
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid usage JSON"
  end
  local groups_in = decoded.command and decoded.command.data and decoded.command.data.groups
  if type(groups_in) == "table" and #groups_in > 0 then
    local groups = {}
    for _, g in ipairs(groups_in) do
      if type(g) == "table" then
        local buckets = {}
        for _, b in ipairs(g.buckets or {}) do
          if type(b) == "table" then
            local rem = tonumber(b.remaining_fraction)
            if rem then
              rem = math.max(0, math.min(1, rem))
              local rem_pct = math.floor(rem * 100 + 0.5)
              local used_pct = 100 - rem_pct
              local win_label = tostring(b.window or b.name or b.id or "?")
              if win_label == "weekly" then
                win_label = "Weekly"
              elseif win_label == "5h" then
                win_label = "5-Hour"
              end
              buckets[#buckets + 1] = {
                label = win_label,
                used_pct = used_pct,
                remaining_pct = rem_pct,
                reset = format_reset_time(b.reset_time),
              }
            end
          end
        end
        groups[#groups + 1] = {
          name = tostring(g.name or "Quota"),
          buckets = buckets,
        }
      end
    end
    return groups, nil
  end
  if type(decoded.response) == "string" and decoded.response ~= "" then
    local by_name = {}
    local order = {}
    for line in decoded.response:gmatch("[^\r\n]+") do
      local gname, bname, pct_str, reset_iso = line:match("^([^\t]+)\t([^\t]+)\t(%d+)%%\t?(.*)$")
      if gname and pct_str then
        if not by_name[gname] then
          by_name[gname] = { name = gname, buckets = {} }
          order[#order + 1] = by_name[gname]
        end
        local rem_pct = math.max(0, math.min(100, tonumber(pct_str) or 0))
        by_name[gname].buckets[#by_name[gname].buckets + 1] = {
          label = bname,
          used_pct = 100 - rem_pct,
          remaining_pct = rem_pct,
          reset = format_reset_time(reset_iso),
        }
      end
    end
    if #order > 0 then
      return order, nil
    end
  end
  return nil, "no quota groups found"
end

local function get_usage_cmd()
  local cfg = vim.g.inkstone_ai_usage_cmd
  if type(cfg) == "table" and #cfg > 0 then
    if vim.fn.executable(cfg[1]) == 1 then
      return cfg
    end
    return nil
  end
  if type(cfg) == "string" and cfg ~= "" then
    if vim.fn.executable(cfg) == 1 then
      return { cfg }
    end
    return nil
  end
  local acp_cmd = acp.status().cmd
  local bin = acp_cmd and acp_cmd[1] or "agy"
  local base = vim.fn.fnamemodify(bin, ":t"):lower():gsub("%.exe$", "")
  if base == "agy" and vim.fn.executable(bin) == 1 then
    return { bin, "usage", "--json" }
  end
  return nil
end

local function build_status_lines()
  local st = acp.status()
  local cur_model_label = tostring(st.current_model or "(default)")
  if st.current_model then
    for _, m in ipairs(st.available_models or {}) do
      if m.id == st.current_model then
        cur_model_label = string.format("%s (%s)", m.name, m.id)
        break
      end
    end
  end
  local lines = {
    "AI (ACP) Status",
    string.rep("-", 60),
    "Available:      " .. tostring(st.available),
    "Process state:  " .. tostring(st.state),
    "Busy:           " .. tostring(current_activity() or "idle"),
    "Command:        " .. table.concat(st.cmd, " "),
    "Model:          " .. cur_model_label,
    "Preferred:      " .. tostring(preferred_model or "(backend default)"),
    "Auto-analysis:  " .. (config.auto and "ON" or "OFF") .. string.format(" (debounce=%dms)", config.debounce_ms),
    "Agent:          " .. (st.agent_info and (tostring(st.agent_info.name) .. " " .. tostring(st.agent_info.version)) or "(not initialized)"),
    "Last error:     " .. tostring(st.last_error or "none"),
    "Analysis SID:   " .. tostring(analysis_session.sid or "none"),
    "Chat SID:       " .. tostring(chat_session.sid or "none"),
  }

  local u = st.usage
  if type(u) == "table" and (u.turns or 0) > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Session Usage:"
    if (u.total_tokens or 0) > 0 or (u.input_tokens or 0) > 0 then
      lines[#lines + 1] = string.format(
        "  Turns: %d   Tokens: total=%d  in=%d  out=%d  think=%d",
        u.turns or 0, u.total_tokens or 0, u.input_tokens or 0, u.output_tokens or 0, u.thinking_tokens or 0
      )
    else
      lines[#lines + 1] = string.format("  Turns: %d  (backend did not report token counts)", u.turns or 0)
    end
  end

  lines[#lines + 1] = ""
  local q_title = "Quota Usage:"
  if quota_cache.updated_str then
    q_title = q_title .. "  (updated " .. quota_cache.updated_str .. ", R: refresh)"
  else
    q_title = q_title .. "  (R: refresh)"
  end
  lines[#lines + 1] = q_title
  if quota_cache.state == "loading" then
    lines[#lines + 1] = "  Fetching quota usage..."
  elseif quota_cache.state == "error" then
    lines[#lines + 1] = "  Unavailable: " .. tostring(quota_cache.raw_error or "error")
  elseif quota_cache.state == "ready" and #quota_cache.groups > 0 then
    for _, g in ipairs(quota_cache.groups) do
      lines[#lines + 1] = "  " .. g.name
      for _, b in ipairs(g.buckets or {}) do
        local bar = render_quota_bar(b.used_pct, 16)
        local reset_str = (b.reset and b.reset ~= "") and ("  reset " .. b.reset) or ""
        lines[#lines + 1] = string.format(
          "    %-8s %s  %3d%% used (%3d%% left)%s",
          b.label, bar, b.used_pct, b.remaining_pct, reset_str
        )
      end
    end
  elseif not get_usage_cmd() then
    lines[#lines + 1] = "  (quota command unavailable for current ACP backend)"
  else
    lines[#lines + 1] = "  Press R to fetch quota usage."
  end

  if #st.stderr_tail > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Recent stderr:"
    local start = math.max(1, #st.stderr_tail - 10)
    for i = start, #st.stderr_tail do
      lines[#lines + 1] = "  " .. st.stderr_tail[i]
    end
  end
  return lines
end

local function refresh_status_popup()
  if not status_popup.buf or not vim.api.nvim_buf_is_valid(status_popup.buf) then
    return
  end
  local lines = build_status_lines()
  vim.bo[status_popup.buf].modifiable = true
  vim.api.nvim_buf_set_lines(status_popup.buf, 0, -1, false, lines)
  vim.bo[status_popup.buf].modifiable = false
  if status_popup.win and vim.api.nvim_win_is_valid(status_popup.win) then
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(status_popup.win)
    end
  end
end

local function fetch_quota(force)
  local cmd = get_usage_cmd()
  if not cmd then
    return
  end
  local now = os.time()
  if not force and quota_cache.state == "loading" then
    return
  end
  if not force and quota_cache.state == "ready" and (now - quota_cache.fetched_at) < QUOTA_TTL_SEC then
    return
  end
  quota_cache.state = "loading"
  quota_cache.raw_error = nil
  refresh_status_popup()
  if quota_job then
    pcall(function() quota_job:kill("sigkill") end)
    quota_job = nil
  end
  local this_job
  this_job = vim.system(platform.resolve_cmd(cmd), { text = true }, function(res)
    vim.schedule(function()
      if quota_job == this_job then
        quota_job = nil
      end
      if res.code ~= 0 then
        quota_cache.state = "error"
        quota_cache.raw_error = vim.trim(res.stderr or ("exit code " .. tostring(res.code)))
        refresh_status_popup()
        return
      end
      local groups, err = parse_usage_json(res.stdout or "")
      if err then
        quota_cache.state = "error"
        quota_cache.raw_error = err
      else
        quota_cache.state = "ready"
        quota_cache.groups = groups
        quota_cache.fetched_at = os.time()
        quota_cache.updated_str = os.date("%H:%M:%S")
      end
      refresh_status_popup()
    end)
  end)
  quota_job = this_job
end

function M.show_status()
  if status_popup.win and vim.api.nvim_win_is_valid(status_popup.win) then
    pcall(vim.api.nvim_win_close, status_popup.win, true)
  end
  local lines = build_status_lines()
  local buf, win = require("inkstone.plugins.ui").float_win(lines, {
    title = "AI (ACP) Status (R: refresh quota, q: close)",
    filetype = "inkstone_help",
    width = math.min(math.max(66, vim.o.columns - 10), 96),
    height = math.min(math.max(12, #lines + 6), math.floor(vim.o.lines * 0.75)),
  })
  status_popup.buf = buf
  status_popup.win = win
  vim.keymap.set("n", "R", function()
    fetch_quota(true)
  end, { buffer = buf, silent = true, nowait = true, desc = "Refresh AI quota usage" })
  fetch_quota(false)
end

--- Lightweight pure-memory statusline badge descriptor with animated spinner while ACP works.
---@param bufnr integer
---@return table|nil  { text = string, hl = string }
function M.status_badge(bufnr)
  bufnr = resolve_bufnr(bufnr)
  if not acp.is_available() then
    return nil
  end
  local activity = current_activity()
  if activity then
    local frame = spinner_frames[spinner_idx] or spinner_frames[1]
    return { text = frame .. " ACP:" .. activity, hl = "InkstoneAiBusy" }
  end
  if not config.auto then
    return { text = "AI:off", hl = "InkstoneStatusMuted" }
  end
  local short = short_model_label(acp.models().current)
  local prefix = short and ("AI(" .. short .. ")") or "AI"
  local s = buf_state[bufnr]
  local n = 0
  if s then
    for _, f in ipairs(s.suggestions) do
      if not f.accepted then
        n = n + 1
      end
    end
  end
  if n > 0 then
    return { text = prefix .. ":" .. n, hl = "InkstoneAiBadge" }
  end
  return { text = prefix, hl = "InkstoneStatusMuted" }
end

local function schedule_auto(bufnr)
  if not config.auto or not is_interactive() or is_excluded_buf(bufnr) then
    return
  end
  if vim.fn.pumvisible() == 1 then
    return
  end
  local s = get_state(bufnr)
  s.timer = stop_timer(s.timer)
  s.timer = vim.uv.new_timer()
  s.timer:start(config.debounce_ms, 0, vim.schedule_wrap(function()
    s.timer = stop_timer(s.timer)
    M.analyze(bufnr, { force = false, manual = false })
  end))
end

function M.setup()
  if vim.g.inkstone_ai_auto ~= nil then
    config.auto = vim.g.inkstone_ai_auto == true or vim.g.inkstone_ai_auto == 1
  end
  if tonumber(vim.g.inkstone_ai_debounce_ms) then
    config.debounce_ms = tonumber(vim.g.inkstone_ai_debounce_ms)
  end
  if type(vim.g.inkstone_ai_model) == "string" and vim.trim(vim.g.inkstone_ai_model) ~= "" then
    config.default_model = vim.trim(vim.g.inkstone_ai_model)
    preferred_model = config.default_model
  end

  acp.on_busy_change(function()
    sync_spinner()
  end)

  acp.on_exit(function()
    analysis_session = { cwd = nil, sid = nil, turns = 0 }
    chat_session = { cwd = nil, sid = nil }
    active_ask_sid = nil
    local detached = is_suspended or (#vim.api.nvim_list_uis() == 0 and has_seen_ui)
    for _, s in pairs(buf_state) do
      if s.in_flight and (detached or s.seen_suspend) then
        local fo = s.in_flight_opts
        s.retry_on_resume = {
          force = true,
          manual = fo and fo.manual or false,
          start_line = fo and fo.start_line or nil,
          end_line = fo and fo.end_line or nil,
        }
      end
      s.in_flight = false
      s.in_flight_opts = nil
      s.seen_suspend = false
    end
    set_activity(nil)
  end)

  local group = vim.api.nvim_create_augroup("InkstoneAi", { clear = true })
  vim.api.nvim_create_autocmd({ "VimSuspend", "UILeave" }, {
    group = group,
    callback = function()
      is_suspended = true
      for _, s in pairs(buf_state) do
        if s.in_flight then
          s.seen_suspend = true
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "UIEnter", "VimResume" }, {
    group = group,
    callback = function()
      has_seen_ui = true
      is_suspended = false
      vim.schedule(function()
        if is_suspended then
          return
        end
        local notifies = pending_resume_notifies
        pending_resume_notifies = {}
        for _, n in ipairs(notifies) do
          vim.notify(n.msg, n.level)
        end
        local actions = pending_resume_actions
        pending_resume_actions = {}
        for _, fn in ipairs(actions) do
          pcall(fn)
        end
        local cur_buf = vim.api.nvim_get_current_buf()
        if vim.api.nvim_buf_is_valid(cur_buf) then
          pcall(vim.diagnostic.show, diag_ns, cur_buf)
        end
        sync_spinner()
        pcall(vim.cmd, "redrawstatus")
        schedule_cursor_hint(0)
        for bufnr, s in pairs(buf_state) do
          if s.retry_on_resume and vim.api.nvim_buf_is_valid(bufnr) then
            local ropts = s.retry_on_resume
            s.retry_on_resume = nil
            M.analyze(bufnr, ropts)
          end
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
    group = group,
    callback = function(ev)
      schedule_auto(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(ev)
      if not config.auto or not is_interactive() or is_excluded_buf(ev.buf) then
        return
      end
      local s = get_state(ev.buf)
      s.timer = stop_timer(s.timer)
      M.analyze(ev.buf, { force = false, manual = false })
    end,
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      schedule_cursor_hint(60)
    end,
  })
  vim.api.nvim_create_autocmd({ "InsertEnter", "CmdlineEnter" }, {
    group = group,
    callback = function()
      hint_timer = stop_timer(hint_timer)
      clear_echo_hint()
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      local s = buf_state[ev.buf]
      if s then
        s.timer = stop_timer(s.timer)
        buf_state[ev.buf] = nil
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      spinner_timer = stop_timer(spinner_timer)
      hint_timer = stop_timer(hint_timer)
      for _, s in pairs(buf_state) do
        s.timer = stop_timer(s.timer)
      end
      if active_popup and active_popup.preview_timer then
        active_popup.preview_timer = stop_timer(active_popup.preview_timer)
      end
      if quota_job then
        pcall(function() quota_job:kill("sigkill") end)
        quota_job = nil
      end
    end,
  })

  -- Backend-agnostic user commands (:Ai*)
  vim.api.nvim_create_user_command("AiAnalyze", function(args)
    if args.range > 0 then
      M.analyze(0, { force = true, manual = true, start_line = args.line1, end_line = args.line2 })
    else
      M.analyze(0, { force = true, manual = true })
    end
  end, { range = true, desc = "Analyze buffer or selection via ACP" })
  vim.api.nvim_create_user_command("AiFix", M.fix_at_cursor, { desc = "Preview and apply AI fix at cursor" })
  vim.api.nvim_create_user_command("AiList", M.list_suggestions, { desc = "List AI suggestions in picker" })
  vim.api.nvim_create_user_command("AiRefactor", function(args)
    local opts = {}
    if args.range > 0 then
      opts.start_line = args.line1
      opts.end_line = args.line2
    end
    if args.args ~= "" then
      opts.instruction = args.args
    end
    M.refactor(opts)
  end, { nargs = "?", range = true, desc = "Refactor selection or block via ACP" })
  vim.api.nvim_create_user_command("AiAsk", function(args)
    local opts = {}
    if args.range > 0 then
      opts.start_line = args.line1
      opts.end_line = args.line2
    end
    if args.args ~= "" then
      opts.question = args.args
    end
    M.ask(opts)
  end, { nargs = "?", range = true, desc = "Ask AI about current code (streaming float)" })
  vim.api.nvim_create_user_command("AiToggle", M.toggle_auto, { desc = "Toggle real-time AI auto-analysis" })
  vim.api.nvim_create_user_command("AiModel", function(args)
    M.select_model(args.args)
  end, { nargs = "?", desc = "Select or switch ACP model (default: Helium)" })
  vim.api.nvim_create_user_command("AiClear", function() M.clear(0) end, { desc = "Clear AI diagnostics" })
  vim.api.nvim_create_user_command("AiCancel", M.cancel, { desc = "Cancel in-flight ACP request" })
  vim.api.nvim_create_user_command("AiStatus", M.show_status, { desc = "Show ACP server status" })
  vim.api.nvim_create_user_command("AiRestart", function()
    acp.restart(function(err)
      if err then
        vim.notify("ACP restart failed: " .. tostring(err.message or err), vim.log.levels.ERROR)
      else
        vim.notify("ACP restarted.", vim.log.levels.INFO)
      end
    end)
  end, { desc = "Restart ACP server" })

  -- Keymaps (<leader>a* namespace — verified conflict-free)
  local map = vim.keymap.set
  map("n", "<leader>aa", function() M.analyze(0, { force = true, manual = true }) end, { desc = "AI: analyze buffer" })
  map("v", "<leader>aa", function()
    local l1, l2 = get_visual_range()
    M.analyze(0, { force = true, manual = true, start_line = l1, end_line = l2 })
  end, { desc = "AI: analyze selection" })
  map("n", "<leader>af", M.fix_at_cursor, { desc = "AI: preview & apply fix" })
  map("n", "<leader>al", M.list_suggestions, { desc = "AI: list suggestions" })
  map("n", "<leader>ar", function() M.refactor({ visual = false }) end, { desc = "AI: refactor block" })
  map("v", "<leader>ar", function() M.refactor({ visual = true }) end, { desc = "AI: refactor selection" })
  map("n", "<leader>ac", function() M.ask({ visual = false }) end, { desc = "AI: ask about code" })
  map("v", "<leader>ac", function() M.ask({ visual = true }) end, { desc = "AI: ask about selection" })
  map("n", "<leader>at", M.toggle_auto, { desc = "AI: toggle auto-analysis" })
  map("n", "<leader>am", function() M.select_model() end, { desc = "AI: switch model" })
  map("n", "<leader>ax", function() M.clear(0) end, { desc = "AI: clear diagnostics" })
  map("n", "<leader>as", M.show_status, { desc = "AI: ACP status" })
end

-- Expose internals for headless testing.
M._diag_ns = diag_ns
M._ask_win = function() return (ask_win and vim.api.nvim_win_is_valid(ask_win)) and ask_win or nil end
M._ask_buf = function() return (ask_buf and vim.api.nvim_buf_is_valid(ask_buf)) and ask_buf or nil end
M._spinner_running = function() return spinner_timer ~= nil end
M._suggestions_popup = function() return active_popup end
M._get_suggestions = function(bufnr) return get_state(bufnr).suggestions end
M._close_suggestions_popup = close_suggestions_popup
M._build_preview_data = build_preview_data
M._short_model_label = short_model_label
M._resolve_model_candidate = resolve_model_candidate
M._parse_usage_json = parse_usage_json
M._status_buf = function() return (status_popup.buf and vim.api.nvim_buf_is_valid(status_popup.buf)) and status_popup.buf or nil end
M._apply_popup_preview_now = function(p)
  if p and active_popup == p then
    p.preview_timer = stop_timer(p.preview_timer)
    apply_popup_preview(p, p.filtered[p.cursor])
  end
end

return M
