-- Backend-agnostic AI assistant (real-time analysis, bug hints, diff-preview refactoring,
-- and streaming Q&A) powered by any standard ACP server (default: `agy acp --stdio`).
local acp = require("inkstone.plugins.acp")
local ai_context = require("inkstone.plugins.ai_context")
local ai_chat = require("inkstone.plugins.ai_chat")
local ai_store = require("inkstone.plugins.ai_store")
local platform = require("inkstone.core.platform")
local M = {}

local function telemetry_call(fn_name, ...)
  local ok, tel = pcall(require, "inkstone.plugins.telemetry")
  if ok and type(tel[fn_name]) == "function" then
    pcall(tel[fn_name], ...)
  end
end

local diag_ns = vim.api.nvim_create_namespace("InkstoneAi")
local popup_ns = vim.api.nvim_create_namespace("InkstoneAiPopup")

local config = {
  auto = true,
  debounce_ms = 3000,
  max_lines = 2500,
  max_turns_per_session = 6,
  default_model = "gemini-helium-high",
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
local review_session = { cwd = nil, sid = nil, turns = 0 }
local chat_session = { cwd = nil, sid = nil }
local rules_injected_sids = {} -- sid -> true
local review_findings = { root = nil, mode = nil, items = {} } -- workspace multi-file review store
local review_loaded_roots = {} -- path_key(root) -> true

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
      restored_from_store = false,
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

local function is_telemetry_analyzing()
  local tel = package.loaded["inkstone.plugins.telemetry"]
  return type(tel) == "table" and type(tel.is_analyzing) == "function" and tel.is_analyzing() == true
end

function M.is_analyse_busy()
  return active_activity == "analyzing"
    or active_activity == "reviewing"
    or active_activity == "refactoring"
    or any_buf_in_flight()
end

local function current_activity()
  if M.is_analyse_busy() then
    return nil
  end
  if active_activity then
    return active_activity
  end
  if acp.status().state == "starting" then
    return "starting"
  end
  if acp.is_busy()
    and not (type(ai_chat.is_busy) == "function" and ai_chat.is_busy())
    and not is_telemetry_analyzing()
  then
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
  local stl = package.loaded["inkstone.plugins.statusline"]
  if type(stl) == "table" and type(stl.notify_activity_change) == "function" then
    pcall(stl.notify_activity_change)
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
    local best_high, best_med, best_low, best_any = nil, nil, nil, nil
    for _, m in ipairs(available) do
      local id_l = (m.id or ""):lower()
      if id_l:find("helium", 1, true) then
        if not best_any then best_any = m end
        if id_l:find("%-high$") then best_high = m end
        if id_l:find("medium", 1, true) then best_med = m end
        if id_l:find("low", 1, true) then best_low = m end
      end
    end
    return best_high or best_med or best_low or best_any
  end
  return nil
end

local function ensure_session(slot, cwd, refresh_after, cb, opts)
  if slot.sid and slot.cwd == cwd and (not refresh_after or slot.turns < refresh_after) then
    if opts and opts.allow_read_tools then
      acp.set_session_policy(slot.sid, { allow_read_tools = true })
    end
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
    if opts and opts.allow_read_tools then
      acp.set_session_policy(sid, { allow_read_tools = true })
    end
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

local function extract_balanced_containers(text, open_ch, close_ch)
  local containers = {}
  local len = #text
  local i = 1
  while i <= len do
    local ch = text:sub(i, i)
    if ch == open_ch then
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
          elseif c == open_ch then
            depth = depth + 1
          elseif c == close_ch then
            depth = depth - 1
            if depth == 0 then
              containers[#containers + 1] = text:sub(i, j)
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
  return containers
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
  for _, key in ipairs({ "findings", "suggestions", "items", "issues", "results" }) do
    if type(decoded[key]) == "table" then
      return decoded[key]
    end
  end
  if decoded.message ~= nil or decoded.title ~= nil then
    return { decoded }
  end
  return nil
end

local function escape_control_chars_in_strings(s)
  local out = {}
  local in_str = false
  local escaped = false
  local len = #s
  for i = 1, len do
    local c = s:sub(i, i)
    if in_str then
      if escaped then
        out[#out + 1] = c
        escaped = false
      elseif c == "\\" then
        out[#out + 1] = c
        escaped = true
      elseif c == '"' then
        out[#out + 1] = c
        in_str = false
      elseif c == "\n" then
        out[#out + 1] = "\\n"
      elseif c == "\r" then
        out[#out + 1] = "\\r"
      elseif c == "\t" then
        out[#out + 1] = "\\t"
      else
        out[#out + 1] = c
      end
    else
      if c == '"' then
        in_str = true
      end
      out[#out + 1] = c
    end
  end
  return table.concat(out)
end

local function clean_json_candidate(candidate)
  if type(candidate) ~= "string" then
    return ""
  end
  local s = candidate:gsub("^\239\187\191", "")
  s = escape_control_chars_in_strings(s)
  -- Remove trailing commas right before closing ] or } (common LLM formatting mistake).
  s = s:gsub(",(%s*[%]}])", "%1")
  return s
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
  local cleaned = clean_json_candidate(trimmed)
  if cleaned ~= trimmed then
    local ok2, decoded2 = pcall(vim.json.decode, cleaned)
    if ok2 then
      return extract_array_payload(decoded2)
    end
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

local function find_loaded_buf_by_path(abs_path)
  if not abs_path or abs_path == "" then
    return nil
  end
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

local function resolve_finding_abs(raw_file, root)
  if type(raw_file) ~= "string" or vim.trim(raw_file) == "" then
    return nil, nil
  end
  local clean = vim.trim(raw_file)
  local abs
  if clean:match("^/") or clean:match("^%a:[/\\]") then
    abs = platform.normalize(vim.fn.fnamemodify(clean, ":p"))
  else
    local base = (root and root ~= "") and root or vim.fn.getcwd()
    abs = platform.normalize(vim.fn.fnamemodify(platform.join(base, clean), ":p"))
  end
  local rel = (root and root ~= "") and platform.relative_to(abs, root) or abs
  return abs, rel
end

--- Parse a JSON array (or wrapper object) of AI findings into validated records.
---@param text string
---@param max_line integer|nil
---@param opts table|nil { root = string, default_file = string }
---@return table[], boolean
function M._parse_findings(text, max_line, opts)
  opts = opts or {}
  if type(text) ~= "string" or vim.trim(text) == "" then
    return {}, false
  end

  local raw_items = nil
  local blocks = {}
  for block in text:gmatch("```[%w_%-]*%s*(.-)```") do
    blocks[#blocks + 1] = block
  end
  for i = #blocks, 1, -1 do
    raw_items = try_decode_findings(blocks[i])
    if raw_items ~= nil then
      break
    end
  end
  if raw_items == nil then
    raw_items = try_decode_findings(text)
  end
  if raw_items == nil then
    local arrays = extract_balanced_containers(text, "[", "]")
    for i = #arrays, 1, -1 do
      raw_items = try_decode_findings(arrays[i])
      if raw_items ~= nil then
        break
      end
    end
  end
  if raw_items == nil then
    local objs = extract_balanced_containers(text, "{", "}")
    for i = #objs, 1, -1 do
      raw_items = try_decode_findings(objs[i])
      if raw_items ~= nil then
        break
      end
    end
  end
  if raw_items == nil then
    return {}, false
  end

  local default_abs = opts.default_file and platform.normalize(opts.default_file) or nil
  local default_key = default_abs and platform.path_key(default_abs) or nil

  local out = {}
  for _, item in ipairs(raw_items) do
    if type(item) == "table" and (item.message or item.title) then
      local abs_file, rel_file = resolve_finding_abs(item.file, opts.root)
      if not abs_file and default_abs then
        abs_file = default_abs
        rel_file = opts.root and platform.relative_to(default_abs, opts.root) or default_abs
      end
      local l1 = math.max(1, tonumber(item.line) or 1)
      local l2 = math.max(l1, tonumber(item.end_line) or l1)

      local clamp_max = nil
      if abs_file then
        local loaded = find_loaded_buf_by_path(abs_file)
        if loaded then
          clamp_max = vim.api.nvim_buf_line_count(loaded)
        elseif default_key and platform.path_key(abs_file) == default_key then
          clamp_max = max_line
        end
      else
        clamp_max = max_line
      end
      if clamp_max and clamp_max > 0 then
        l1 = math.min(l1, clamp_max)
        l2 = math.min(l2, clamp_max)
      end

      out[#out + 1] = {
        file = abs_file,
        rel_file = rel_file,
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

local function sync_diagnostics_for_buf(bufnr)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local bname = vim.api.nvim_buf_get_name(bufnr)
  local bkey = bname ~= "" and platform.path_key(bname) or nil
  local seen = {}
  local diags = {}

  local function push_finding(f)
    if f.accepted then
      return
    end
    local dedup_key = string.format("%d:%d:%s", f.line, f.end_line, f.title or "")
    if seen[dedup_key] then
      return
    end
    seen[dedup_key] = true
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

  local s = buf_state[bufnr]
  if s then
    for _, f in ipairs(s.suggestions) do
      push_finding(f)
    end
  end
  if bkey and #review_findings.items > 0 then
    for _, f in ipairs(review_findings.items) do
      if f.file and platform.path_key(f.file) == bkey then
        push_finding(f)
      end
    end
  end
  vim.diagnostic.set(diag_ns, bufnr, diags, {})
end

local function sync_all_loaded_diagnostics()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" then
      sync_diagnostics_for_buf(b)
    end
  end
  refresh_statusline()
end

local function load_lines_for_path(abs_path, fallback_bufnr)
  if abs_path and abs_path ~= "" then
    local loaded = find_loaded_buf_by_path(abs_path)
    if loaded then
      return vim.api.nvim_buf_get_lines(loaded, 0, -1, false)
    end
  end
  if fallback_bufnr and vim.api.nvim_buf_is_valid(fallback_bufnr) then
    local bname = vim.api.nvim_buf_get_name(fallback_bufnr)
    if not abs_path or abs_path == "" or (bname ~= "" and platform.path_key(bname) == platform.path_key(abs_path)) then
      return vim.api.nvim_buf_get_lines(fallback_bufnr, 0, -1, false)
    end
  end
  if abs_path and abs_path ~= "" and vim.fn.filereadable(abs_path) == 1 then
    local ok, lines = pcall(vim.fn.readfile, abs_path)
    if ok and type(lines) == "table" then
      return lines
    end
  end
  return nil
end

local function ensure_review_loaded(root)
  local norm_root = platform.normalize(root or vim.fn.getcwd())
  local rkey = platform.path_key(norm_root)
  if review_loaded_roots[rkey] then
    return
  end
  review_loaded_roots[rkey] = true
  if #review_findings.items > 0 then
    return
  end
  local rev = ai_store.get_review(norm_root)
  if rev and type(rev.items) == "table" and #rev.items > 0 then
    local valid = {}
    for _, f in ipairs(rev.items) do
      local lines = load_lines_for_path(f.file, nil)
      if lines then
        local ok_list = ai_store.validate_restored_findings({ f }, lines)
        if #ok_list > 0 then
          valid[#valid + 1] = ok_list[1]
        end
      end
    end
    if #valid > 0 then
      review_findings = {
        root = norm_root,
        mode = rev.mode,
        items = valid,
      }
      sync_all_loaded_diagnostics()
    end
  end
end

local function restore_buf_from_store(bufnr)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return
  end
  local bname = vim.api.nvim_buf_get_name(bufnr)
  if bname == "" then
    return
  end
  local abs_path = platform.normalize(bname)
  local root = find_root(bufnr)
  ensure_review_loaded(root)
  local s = get_state(bufnr)
  if s.restored_from_store or #s.suggestions > 0 or s.in_flight then
    return
  end
  s.restored_from_store = true
  local rec = ai_store.get_file_record(root, abs_path)
  if not rec or type(rec.suggestions) ~= "table" or #rec.suggestions == 0 then
    return
  end
  local cur_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local cur_hash = ai_store.lines_hash(cur_lines)
  if rec.hash and rec.hash == cur_hash then
    s.suggestions = vim.deepcopy(rec.suggestions)
    s.last_hash = vim.fn.sha256(string.format("1:%d:%s", #cur_lines, table.concat(cur_lines, "\n")))
  else
    s.suggestions = ai_store.validate_restored_findings(rec.suggestions, cur_lines)
    s.last_hash = nil
  end
  sync_diagnostics_for_buf(bufnr)
  refresh_statusline()
end

local function persist_after_mutation(bufnr, root)
  local norm_root = platform.normalize(root or (bufnr and vim.api.nvim_buf_is_valid(bufnr) and find_root(bufnr)) or vim.fn.getcwd())
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) and buf_state[bufnr] ~= nil then
    local bname = vim.api.nvim_buf_get_name(bufnr)
    if bname ~= "" then
      local abs_path = platform.normalize(bname)
      local s = buf_state[bufnr]
      if #s.suggestions > 0 then
        local cur_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        ai_store.set_file_record(norm_root, abs_path, ai_store.lines_hash(cur_lines), s.suggestions)
      else
        ai_store.clear_file_record(norm_root, abs_path)
      end
    end
  end
  if review_findings.root then
    if #review_findings.items > 0 then
      ai_store.set_review(review_findings.root, review_findings.mode, review_findings.items)
    else
      ai_store.clear_review(review_findings.root)
    end
  end
end

local function apply_diagnostics(bufnr, findings)
  bufnr = resolve_bufnr(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local s = get_state(bufnr)
  s.suggestions = findings or {}
  sync_diagnostics_for_buf(bufnr)
  refresh_statusline()
end

local function pending_counts(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local local_n = 0
  local seen = {}
  local bname = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ""
  local bkey = bname ~= "" and platform.path_key(bname) or nil

  local s = buf_state[bufnr]
  if s then
    for _, f in ipairs(s.suggestions) do
      if not f.accepted then
        local_n = local_n + 1
        if bkey then
          seen[bkey .. ":" .. f.line .. ":" .. (f.title or "")] = true
        end
      end
    end
  end
  if bkey then
    for _, f in ipairs(review_findings.items) do
      if not f.accepted and f.file and platform.path_key(f.file) == bkey then
        local dk = bkey .. ":" .. f.line .. ":" .. (f.title or "")
        if not seen[dk] then
          local_n = local_n + 1
          seen[dk] = true
        end
      end
    end
  end

  local total_n = 0
  local seen_all = {}
  for b, bs in pairs(buf_state) do
    local bn = vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b) or ""
    local bk = bn ~= "" and platform.path_key(bn) or ("buf:" .. b)
    for _, f in ipairs(bs.suggestions) do
      if not f.accepted then
        local dk = bk .. ":" .. f.line .. ":" .. (f.title or "")
        if not seen_all[dk] then
          seen_all[dk] = true
          total_n = total_n + 1
        end
      end
    end
  end
  for _, f in ipairs(review_findings.items) do
    if not f.accepted then
      local fk = f.file and platform.path_key(f.file) or "ws"
      local dk = fk .. ":" .. f.line .. ":" .. (f.title or "")
      if not seen_all[dk] then
        seen_all[dk] = true
        total_n = total_n + 1
      end
    end
  end
  return local_n, total_n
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

local function shift_sibling_findings(target_bufnr, target_file, changed_finding, after_line, delta)
  if delta == 0 then
    return
  end
  local s = buf_state[target_bufnr]
  if s then
    for _, other in ipairs(s.suggestions) do
      if other ~= changed_finding and other.line > after_line then
        other.line = math.max(1, other.line + delta)
        other.end_line = math.max(other.line, other.end_line + delta)
      end
    end
  end
  local tkey = target_file and platform.path_key(target_file) or nil
  if tkey then
    for _, other in ipairs(review_findings.items) do
      if other ~= changed_finding and other.file and platform.path_key(other.file) == tkey and other.line > after_line then
        other.line = math.max(1, other.line + delta)
        other.end_line = math.max(other.line, other.end_line + delta)
      end
    end
  end
end

local function ensure_finding_buffer(target)
  if target.bufnr and vim.api.nvim_buf_is_valid(target.bufnr) then
    return target.bufnr
  end
  if not target.path or target.path == "" then
    return nil
  end
  local existing = find_loaded_buf_by_path(target.path)
  if existing then
    return existing
  end
  if vim.fn.filereadable(target.path) == 0 then
    return nil
  end
  local b = vim.fn.bufadd(target.path)
  pcall(vim.fn.bufload, b)
  if vim.api.nvim_buf_is_valid(b) then
    return b
  end
  return nil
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
  local tfile = finding.file or vim.api.nvim_buf_get_name(bufnr)
  shift_sibling_findings(bufnr, tfile, finding, old_end, delta)
  s.last_hash = nil
  persist_after_mutation(bufnr, find_root(bufnr))
  telemetry_call("record_ai_feedback", "applied", finding, vim.bo[bufnr].filetype)
  sync_diagnostics_for_buf(bufnr)
  refresh_statusline()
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
  local tfile = finding.file or vim.api.nvim_buf_get_name(bufnr)
  shift_sibling_findings(bufnr, tfile, finding, old_end, delta)
  s.last_hash = nil
  persist_after_mutation(bufnr, find_root(bufnr))
  telemetry_call("record_ai_feedback", "reverted", finding, vim.bo[bufnr].filetype)
  sync_diagnostics_for_buf(bufnr)
  refresh_statusline()
  vim.notify("AI fix reverted.", vim.log.levels.INFO)
  return true
end

local function dismiss_finding(bufnr, finding, idx)
  if not finding then
    return false
  end
  local in_review = false
  for _, item in ipairs(review_findings.items) do
    if item == finding then
      in_review = true
      break
    end
  end
  local abs_p = finding.file
  if (not abs_p or abs_p == "") and bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local bname = vim.api.nvim_buf_get_name(bufnr)
    if bname ~= "" then
      abs_p = platform.normalize(bname)
    end
  end
  local root = (in_review and review_findings.root)
    or (bufnr and vim.api.nvim_buf_is_valid(bufnr) and find_root(bufnr))
    or platform.normalize(vim.fn.getcwd())
  local lines = load_lines_for_path(abs_p, bufnr)
  ai_store.add_dismissed(root, abs_p, finding, lines)

  local removed = false
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local s = get_state(bufnr)
    if idx and s.suggestions[idx] == finding then
      table.remove(s.suggestions, idx)
      removed = true
    else
      for i, item in ipairs(s.suggestions) do
        if item == finding then
          table.remove(s.suggestions, i)
          removed = true
          break
        end
      end
    end
  end
  for i, item in ipairs(review_findings.items) do
    if item == finding then
      table.remove(review_findings.items, i)
      removed = true
      break
    end
  end
  if removed then
    local ft = (bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype) or ""
    telemetry_call("record_ai_feedback", "dismissed", finding, ft)
    persist_after_mutation(bufnr, root)
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      sync_diagnostics_for_buf(bufnr)
    end
    refresh_statusline()
  end
  return removed
end

local function open_diff_preview(bufnr, start_line, end_line, new_text, title, on_applied)
  local old_lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local old_text = #old_lines > 0 and (table.concat(old_lines, "\n") .. "\n") or ""
  local new_lines = normalize_suggestion_lines(new_text)
  local new_joined = #new_lines > 0 and (table.concat(new_lines, "\n") .. "\n") or ""

  local ok, unified = pcall(vim.text.diff, old_text, new_joined, {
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

local function build_analysis_prompt(bufnr, start_line, end_line, opts)
  opts = opts or {}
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
    "Return ONLY a raw JSON array starting with '[' and ending with ']' (no prose, no markdown fences). If there are no meaningful issues, output exact literal [] and nothing else. Escape all newlines inside JSON string values as \\n. Each item schema:",
    '{"line":<int>,"end_line":<int>,"severity":"error|warn|info|hint","category":"bug|perf|security|refactor","title":"<short>","message":"<concise Chinese explanation>","suggestion":"<optional exact replacement code for lines line..end_line, no markdown fences>"}',
    "",
  }
  if opts.include_project_brief and opts.cwd then
    local rules = ai_context.project_rules(opts.cwd, bufnr, 2500)
    if rules.text then
      parts[#parts + 1] = "Project rules (keep brief in mind):\n" .. rules.text .. "\n"
    end
  end
  parts[#parts + 1] = string.format("File: %s (filetype=%s, lines=%d..%d)", path, ft, start_line, end_line)
  if start_line > 1 then
    local hdr = ai_context.file_header(bufnr, { max_chars = 1500, exclude_from_line = start_line })
    if hdr then
      parts[#parts + 1] = "File header / imports:\n" .. hdr
    end
  end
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
  local end_line = opts.end_line
  if not end_line then
    if not opts.manual and not opts.start_line then
      local auto_max = math.max(120, tonumber(vim.g.inkstone_ai_auto_max_lines) or 600)
      if total > auto_max then
        local cur_win = vim.api.nvim_get_current_win()
        local cur_line = (vim.api.nvim_win_get_buf(cur_win) == bufnr) and vim.api.nvim_win_get_cursor(cur_win)[1] or 1
        local half = math.floor(auto_max / 2)
        start_line = math.max(1, cur_line - half)
        end_line = math.min(total, start_line + auto_max - 1)
        start_line = math.max(1, end_line - auto_max + 1)
      else
        end_line = total
      end
    else
      end_line = math.min(total, start_line + config.max_lines - 1)
    end
  end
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
  local req_start_hr = vim.uv.hrtime()
  s.in_flight = true
  s.in_flight_opts = { start_line = start_line, end_line = end_line, manual = opts.manual }
  s.seen_suspend = is_suspended
  s.retry_on_resume = nil
  set_activity("analyzing")

  local cwd = find_root(bufnr)
  local need_brief = not analysis_session.sid or analysis_session.cwd ~= cwd or not rules_injected_sids[analysis_session.sid]
  local prompt = build_analysis_prompt(bufnr, start_line, end_line, {
    cwd = cwd,
    include_project_brief = need_brief,
  })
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
    rules_injected_sids[sid] = true
    analysis_session.turns = analysis_session.turns + 1
    acp.prompt(sid, prompt, {
      replace_queued = true,
      on_done = function(perr, full_text, res)
        vim.schedule(function()
          if s.req_seq ~= my_seq then
            return
          end
          local was_susp = s.seen_suspend or is_suspended or (#vim.api.nvim_list_uis() == 0 and has_seen_ui)
          s.in_flight = false
          s.in_flight_opts = nil
          s.seen_suspend = false
          set_activity(nil)
          local elapsed_ms = (vim.uv.hrtime() - req_start_hr) / 1e6
          if type(res) == "table" and res.stopReason == "cancelled" then
            telemetry_call("record_ai_call", "analyze", elapsed_ms, { cancelled = true })
            return
          end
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
            else
              telemetry_call("record_ai_call", "analyze", elapsed_ms, { err = perr.message or tostring(perr) })
              if opts.manual then
                notify_or_defer("AI analysis error: " .. tostring(perr.message or perr), vim.log.levels.ERROR)
              end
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
          s.restored_from_store = true
          local line_count = vim.api.nvim_buf_line_count(bufnr)
          local findings, ok_parsed = M._parse_findings(full_text, line_count)
          if not ok_parsed and vim.trim(full_text or "") ~= "" then
            local detail = string.format(
              "len=%d stop=%s fence=%s arr=%s obj=%s",
              #full_text,
              tostring(type(res) == "table" and res.stopReason or "none"),
              tostring(full_text:find("```", 1, true) ~= nil),
              tostring(full_text:find("[", 1, true) ~= nil),
              tostring(full_text:find("{", 1, true) ~= nil)
            )
            telemetry_call("record_ai_call", "analyze", elapsed_ms, { parse_error = true, detail = detail })
            if opts.manual then
              notify_or_defer("AI analysis returned unparseable output.", vim.log.levels.WARN)
            end
            return
          end
          telemetry_call("record_ai_call", "analyze", elapsed_ms, {})
          local full_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
          local bname = vim.api.nvim_buf_get_name(bufnr)
          local abs_path = bname ~= "" and platform.normalize(bname) or nil
          local filtered, suppressed = ai_store.filter_dismissed(cwd, abs_path, findings, function()
            return full_lines
          end)
          if abs_path and start_line == 1 and end_line == line_count then
            if #filtered > 0 then
              ai_store.set_file_record(cwd, abs_path, ai_store.lines_hash(full_lines), filtered)
            else
              ai_store.clear_file_record(cwd, abs_path)
            end
          end
          apply_diagnostics(bufnr, filtered)
          if opts.manual then
            local suffix = suppressed > 0 and string.format(" (%d dismissed hidden)", suppressed) or ""
            notify_or_defer(string.format("AI analysis done: %d suggestion(s).%s", #filtered, suffix), vim.log.levels.INFO)
          elseif bufnr == vim.api.nvim_get_current_buf() then
            schedule_cursor_hint(0)
          end
        end)
      end,
    })
  end)
end

local function run_deep_review(bufnr, root, mode, opts, diff_text, changed_files)
  opts = opts or {}
  local focus = type(opts.focus) == "string" and vim.trim(opts.focus) or ""
  local parsed = ai_context.parse_mentions(focus, root)
  set_activity("reviewing")

  ai_context.build_bundle({
    bufnr = bufnr,
    root = root,
    start_line = 1,
    end_line = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_line_count(bufnr) or 1,
    mode = "review",
    extra_mentions = parsed.items,
    include_tray = true,
    include_rules = true,
    include_repo_map = true,
    include_lsp = mode == "review",
    include_header = false,
    diag_ns = diag_ns,
  }, function(bundle)
    local cur_path = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ""
    local cur_rel = cur_path ~= "" and platform.relative_to(platform.normalize(cur_path), root) or ""
    local parts = {
      "You are a senior architecture & code reviewer inside Neovim.",
      "You may use read-only file/search tools (fs/read_text_file, read/search) to explore related files across the repository. Do NOT edit files, do NOT run mutating shell commands.",
      "Review for real cross-file bugs, edge cases, contract mismatches, security/concurrency issues, and high-value refactors.",
      "Return ONLY a raw JSON array starting with '[' and ending with ']' (no prose, no markdown fences). If there are no meaningful issues, output exact literal [] and nothing else. Escape all newlines inside JSON string values as \\n. Each item schema:",
      '{"file":"<repo-relative path>","line":<int>,"end_line":<int>,"severity":"error|warn|info|hint","category":"bug|perf|security|refactor","title":"<short>","message":"<concise Chinese explanation>","suggestion":"<optional exact replacement code for lines line..end_line, no markdown fences>"}',
      "",
    }
    if focus ~= "" then
      parts[#parts + 1] = "Review focus: " .. focus
    end
    if bundle and bundle.text ~= "" then
      parts[#parts + 1] = "\n--- Context Bundle ---\n" .. bundle.text
    end
    if mode == "diff" then
      if changed_files and #changed_files > 0 then
        parts[#parts + 1] = "\nChanged files:\n- " .. table.concat(changed_files, "\n- ")
      end
      parts[#parts + 1] = "\nGit Diff:\n```diff\n" .. diff_text .. "\n```"
    elseif vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buftype == "" then
      local total = vim.api.nvim_buf_line_count(bufnr)
      local end_l = math.min(total, config.max_lines)
      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, end_l, false)
      local numbered = {}
      for i, l in ipairs(lines) do
        numbered[i] = string.format("%4d | %s", i, l)
      end
      parts[#parts + 1] = string.format(
        "\nPrimary File: %s (lines=1..%d)\n```%s\n%s\n```",
        cur_rel ~= "" and cur_rel or cur_path, end_l, vim.bo[bufnr].filetype, table.concat(numbered, "\n")
      )
    end
    local prompt = table.concat(parts, "\n")
    local rev_start_hr = vim.uv.hrtime()

    ensure_session(review_session, root, 4, function(serr, sid)
      if serr then
        set_activity(nil)
        telemetry_call("record_ai_call", "review", (vim.uv.hrtime() - rev_start_hr) / 1e6, { err = serr.message or tostring(serr) })
        notify_or_defer("AI review failed: " .. tostring(serr.message or serr), vim.log.levels.ERROR)
        return
      end
      review_session.turns = review_session.turns + 1
      rules_injected_sids[sid] = true
      acp.prompt(sid, prompt, {
        on_done = function(perr, full_text, res)
          vim.schedule(function()
            set_activity(nil)
            local rev_elapsed = (vim.uv.hrtime() - rev_start_hr) / 1e6
            if type(res) == "table" and res.stopReason == "cancelled" then
              telemetry_call("record_ai_call", "review", rev_elapsed, { cancelled = true })
              return
            end
            if perr then
              telemetry_call("record_ai_call", "review", rev_elapsed, { err = perr.message or tostring(perr) })
              notify_or_defer("AI review error: " .. tostring(perr.message or perr), vim.log.levels.ERROR)
              return
            end
            local default_file = (cur_path ~= "" and platform.normalize(cur_path)) or nil
            local max_line = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_line_count(bufnr) or nil
            local findings, ok_parsed = M._parse_findings(full_text, max_line, {
              root = root,
              default_file = default_file,
            })
            if not ok_parsed and vim.trim(full_text or "") ~= "" then
              local detail = string.format(
                "len=%d stop=%s fence=%s arr=%s obj=%s",
                #full_text,
                tostring(type(res) == "table" and res.stopReason or "none"),
                tostring(full_text:find("```", 1, true) ~= nil),
                tostring(full_text:find("[", 1, true) ~= nil),
                tostring(full_text:find("{", 1, true) ~= nil)
              )
              telemetry_call("record_ai_call", "review", rev_elapsed, { parse_error = true, detail = detail })
              notify_or_defer("AI review returned unparseable output.", vim.log.levels.WARN)
              return
            end
            telemetry_call("record_ai_call", "review", rev_elapsed, {})
            local filtered, suppressed = ai_store.filter_dismissed(root, default_file, findings, function(abs_p)
              return load_lines_for_path(abs_p, bufnr)
            end)
            review_findings = {
              root = root,
              mode = mode,
              items = filtered,
            }
            review_loaded_roots[platform.path_key(root)] = true
            ai_store.set_review(root, mode, filtered)
            sync_all_loaded_diagnostics()
            local file_set = {}
            for _, f in ipairs(filtered) do
              file_set[f.file or "current"] = true
            end
            local suffix = suppressed > 0 and string.format(" (%d dismissed hidden)", suppressed) or ""
            notify_or_defer(
              string.format("AI %s review done: %d finding(s) across %d file(s).%s (<Space>al to review)",
                mode == "diff" and "diff" or "deep", #filtered, vim.tbl_count(file_set), suffix),
              vim.log.levels.INFO
            )
          end)
        end,
      })
    end, { allow_read_tools = true })
  end)
end

--- Deep holistic code review with read-only codebase exploration (:AiReview / <leader>aA).
---@param opts table|nil { focus = string }
function M.review(opts)
  opts = opts or {}
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local bufnr = resolve_bufnr(0)
  local root = find_root(bufnr)
  run_deep_review(bufnr, root, "review", opts, nil, nil)
end

--- Full git diff multi-file review (:AiReviewDiff / <leader>aD).
---@param opts table|nil { focus = string }
function M.review_diff(opts)
  opts = opts or {}
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local bufnr = resolve_bufnr(0)
  local root = find_root(bufnr)
  local unstaged, u_files = ai_context.git_diff(root, false, 30000)
  local staged, s_files = ai_context.git_diff(root, true, 30000)
  if not unstaged and not staged then
    vim.notify("No uncommitted git diff to review.", vim.log.levels.INFO)
    return
  end
  local diff_parts = {}
  if staged then
    diff_parts[#diff_parts + 1] = "# Staged changes\n" .. staged
  end
  if unstaged then
    diff_parts[#diff_parts + 1] = "# Unstaged changes\n" .. unstaged
  end
  local file_seen = {}
  local all_files = {}
  for _, list in ipairs({ s_files, u_files }) do
    for _, f in ipairs(list) do
      if not file_seen[f] then
        file_seen[f] = true
        all_files[#all_files + 1] = f
      end
    end
  end
  run_deep_review(bufnr, root, "diff", opts, table.concat(diff_parts, "\n\n"), all_files)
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
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok and ui.pop_modal and p.modal_id then
    ui.pop_modal(p.modal_id)
  end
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

local function resolve_finding_target(f, default_bufnr, default_root)
  local abs_path = f.file
  local b = nil
  if abs_path and abs_path ~= "" then
    abs_path = platform.normalize(abs_path)
    b = find_loaded_buf_by_path(abs_path)
  elseif default_bufnr and vim.api.nvim_buf_is_valid(default_bufnr) then
    b = default_bufnr
    local name = vim.api.nvim_buf_get_name(default_bufnr)
    if name ~= "" then
      abs_path = platform.normalize(name)
    end
  end
  local root = default_root or review_findings.root or (b and find_root(b)) or platform.normalize(vim.fn.getcwd())
  local rel_path = f.rel_file
  if not rel_path or rel_path == "" then
    rel_path = abs_path and platform.relative_to(abs_path, root) or "[buffer]"
  end
  return {
    bufnr = b,
    path = abs_path,
    rel_path = rel_path,
  }
end

local function load_target_lines(target, fallback_lines, fallback_ft)
  if target.bufnr and vim.api.nvim_buf_is_valid(target.bufnr) then
    return vim.api.nvim_buf_get_lines(target.bufnr, 0, -1, false), vim.bo[target.bufnr].filetype or ""
  end
  if target.path and target.path ~= "" and vim.fn.filereadable(target.path) == 1 then
    local ok, lines = pcall(vim.fn.readfile, target.path)
    if ok and type(lines) == "table" then
      local ft = vim.filetype.match({ filename = target.path }) or ""
      return lines, ft
    end
  end
  return fallback_lines or { "" }, fallback_ft or ""
end

local function build_preview_data(src_lines, f, rel_label)
  local total = #src_lines
  local l1 = math.max(1, math.min(total > 0 and total or 1, f.line))
  local l2 = math.max(l1, math.min(total > 0 and total or 1, f.end_line))
  local range_label = l1 == l2 and string.format("L%d", l1) or string.format("L%d–L%d", l1, l2)
  if rel_label and rel_label ~= "" then
    range_label = rel_label .. ":" .. range_label
  end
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
    local ok, hunks = pcall(vim.text.diff, old_joined, new_joined, { result_type = "indices" })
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
  if p.multi_file and rec.target and rec.target.rel_path then
    range_text = string.format("(%s:%s)", rec.target.rel_path, f.line == f.end_line and ("L" .. f.line) or string.format("L%d–L%d", f.line, f.end_line))
  end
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
  local scope_hint = p.has_workspace_findings and "  S 切换范围" or ""
  if can_apply(rec) then
    lines[#lines + 1] = "Y 同意  y 确认同意  D 删除  d 确认删除  / 检索  <CR> 跳转" .. scope_hint .. "  q 退出"
  elseif can_revert(rec) then
    lines[#lines + 1] = "U 回退  u 确认回退  D 删除  d 确认删除  / 检索  <CR> 跳转" .. scope_hint .. "  q 退出"
  else
    lines[#lines + 1] = "D 删除  d 确认删除  / 检索  <CR> 跳转" .. scope_hint .. "  q 退出"
  end

  vim.bo[p.detail_buf].modifiable = true
  vim.api.nvim_buf_set_lines(p.detail_buf, 0, -1, false, lines)
  vim.bo[p.detail_buf].modifiable = false

  local badge_end = #badge
  local title_start = badge_end + 1
  local title_end = title_start + #f.title
  local range_start = #header - #range_text
  local ui_hl = require("inkstone.plugins.ui")
  ui_hl.add_hl(p.detail_buf, popup_ns, sev_hl, 0, 0, badge_end)
  ui_hl.add_hl(p.detail_buf, popup_ns, "Title", 0, title_start, title_end)
  ui_hl.add_hl(p.detail_buf, popup_ns, "LineNr", 0, range_start, #header)
  ui_hl.add_hl(p.detail_buf, popup_ns, "LineNr", 1, 0, -1)
  if status_row then
    ui_hl.add_hl(p.detail_buf, popup_ns, "InkstoneGitAdd", status_row, 0, -1)
  end
  if confirm_row then
    ui_hl.add_hl(p.detail_buf, popup_ns, "WarningMsg", confirm_row, 0, -1)
  end
  ui_hl.add_hl(p.detail_buf, popup_ns, "FloatFooter", footer_row, 0, -1)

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
    local target_lines, target_ft = load_target_lines(rec.target, p.src_lines, p.src_ft)
    local rel_label = p.multi_file and rec.target and rec.target.rel_path or nil
    rec.preview_cache = build_preview_data(target_lines, rec.finding, rel_label)
    rec.preview_cache.ft = target_ft
  end
  local cache = rec.preview_cache
  local next_ft = cache.ft or ""
  if vim.bo[p.preview_buf].filetype ~= next_ft then
    vim.bo[p.preview_buf].filetype = next_ft
  end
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
  local ui_hl = require("inkstone.plugins.ui")
  for _, tok in ipairs(tokens) do
    local pos = 1
    while true do
      local s, e = lower:find(tok, pos, true)
      if not s then
        break
      end
      ui_hl.add_hl(buf, popup_ns, "InkstonePickerMatch", row, s - 1, e)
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
    local ui_hl = require("inkstone.plugins.ui")
    p.cursor = math.max(1, math.min(p.cursor, #p.filtered))
    for i, rec in ipairs(p.filtered) do
      if rec.finding.accepted then
        local hl = (i == p.cursor) and "InkstoneAiAcceptedCursor" or "InkstoneAiAccepted"
        ui_hl.add_hl(p.list_buf, popup_ns, hl, i - 1, 0, -1)
      else
        if #p.tokens > 0 and not p.fuzzy_mode then
          highlight_literal_tokens(p.list_buf, i - 1, rec.list_line, p.tokens)
        elseif p.match_pos[i] then
          for _, col in ipairs(p.match_pos[i]) do
            ui_hl.add_hl(p.list_buf, popup_ns, "InkstonePickerMatch", i - 1, col, col + 1)
          end
        end
        if i == p.cursor then
          ui_hl.add_hl(p.list_buf, popup_ns, "InkstonePickerCursor", i - 1, 0, -1)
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
    local scope_tag = p.scope == "all" and "Workspace" or "Buffer"
    local title = p.has_workspace_findings
      and string.format(" AI Suggestions [%s] (%d/%d) ", scope_tag, #p.filtered, #p.records)
      or string.format(" AI Suggestions (%d/%d) ", #p.filtered, #p.records)
    pcall(vim.api.nvim_win_set_config, p.list_win, { title = title, title_pos = "center" })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(p.list_win)
    end
  end

  update_popup_selection_views(p)
end

local function collect_scope_findings(bufnr, scope)
  local out = {}
  local seen = {}
  local root = review_findings.root or find_root(bufnr)
  local bname = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ""
  local bkey = bname ~= "" and platform.path_key(bname) or nil

  local function push_item(f, default_b)
    local target = resolve_finding_target(f, default_b, root)
    local tkey = target.path and platform.path_key(target.path) or ("buf:" .. tostring(target.bufnr))
    local dk = string.format("%s:%d:%d:%s", tkey, f.line, f.end_line, f.title or "")
    if seen[dk] then
      return
    end
    seen[dk] = true
    out[#out + 1] = { finding = f, target = target, buf_idx = nil }
  end

  local s = get_state(bufnr)
  if scope == "buffer" then
    for i, f in ipairs(s.suggestions) do
      local target = resolve_finding_target(f, bufnr, root)
      local tkey = target.path and platform.path_key(target.path) or ("buf:" .. tostring(target.bufnr))
      seen[string.format("%s:%d:%d:%s", tkey, f.line, f.end_line, f.title or "")] = true
      out[#out + 1] = { finding = f, target = target, buf_idx = i }
    end
    if bkey then
      for _, f in ipairs(review_findings.items) do
        if f.file and platform.path_key(f.file) == bkey then
          push_item(f, bufnr)
        end
      end
    end
  else
    -- Workspace scope: include review_findings + any loaded buf_state suggestions
    for _, f in ipairs(review_findings.items) do
      push_item(f, bufnr)
    end
    for i, f in ipairs(s.suggestions) do
      local target = resolve_finding_target(f, bufnr, root)
      local tkey = target.path and platform.path_key(target.path) or ("buf:" .. tostring(target.bufnr))
      local dk = string.format("%s:%d:%d:%s", tkey, f.line, f.end_line, f.title or "")
      if not seen[dk] then
        seen[dk] = true
        out[#out + 1] = { finding = f, target = target, buf_idx = i }
      end
    end
    for b, bs in pairs(buf_state) do
      if b ~= bufnr and vim.api.nvim_buf_is_valid(b) then
        for i, f in ipairs(bs.suggestions) do
          local target = resolve_finding_target(f, b, root)
          local tkey = target.path and platform.path_key(target.path) or ("buf:" .. tostring(target.bufnr))
          local dk = string.format("%s:%d:%d:%s", tkey, f.line, f.end_line, f.title or "")
          if not seen[dk] then
            seen[dk] = true
            out[#out + 1] = { finding = f, target = target, buf_idx = i }
          end
        end
      end
    end
  end

  local file_set = {}
  for _, entry in ipairs(out) do
    file_set[entry.target.rel_path or ""] = true
  end
  return out, vim.tbl_count(file_set) > 1
end

local function build_popup_records(entries, version, multi_file)
  local records = {}
  for i, entry in ipairs(entries or {}) do
    local f = entry.finding
    local target = entry.target
    local loc_str
    if multi_file and target and target.rel_path then
      local short_rel = target.rel_path
      if #short_rel > 22 then
        short_rel = "…" .. short_rel:sub(-21)
      end
      loc_str = string.format("%s:%d", short_rel, f.line)
    else
      loc_str = string.format("L%-4d", f.line)
    end
    local list_line
    local search_tag
    if f.accepted then
      list_line = string.format("✓ %s [%-8s] %s [APPLIED]", loc_str, f.category, f.title)
      search_tag = "applied accepted"
    elseif f.suggestion then
      list_line = string.format("  %s [%-8s] %s [FIX]", loc_str, f.category, f.title)
      search_tag = "fix"
    else
      list_line = string.format("  %s [%-8s] %s", loc_str, f.category, f.title)
      search_tag = ""
    end
    local search_lower = table.concat({
      (multi_file and target and target.rel_path) or "",
      tostring(f.line),
      f.severity_label or "",
      f.category or "",
      f.title or "",
      f.message or "",
      search_tag,
    }, " "):lower()
    records[#records + 1] = {
      id = string.format("%d:%d", version or 1, i),
      idx = entry.buf_idx,
      finding = f,
      target = target,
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

function M.list_suggestions(opts)
  opts = opts or {}
  telemetry_call("record_feature", "ai_list")
  local bufnr = vim.api.nvim_get_current_buf()
  restore_buf_from_store(bufnr)
  ensure_review_loaded(find_root(bufnr))
  local s = get_state(bufnr)
  local has_ws = #review_findings.items > 0
  local scope = opts.scope
  if not scope then
    if has_ws or (#s.suggestions == 0 and select(2, pending_counts(bufnr)) > 0) then
      scope = "all"
    else
      scope = "buffer"
    end
  end
  local entries, multi_file = collect_scope_findings(bufnr, scope)
  if #entries == 0 and scope == "buffer" and has_ws then
    scope = "all"
    entries, multi_file = collect_scope_findings(bufnr, scope)
  end
  if #entries == 0 then
    vim.notify("No AI suggestions for current buffer.", vim.log.levels.INFO)
    return
  end

  close_suggestions_popup()
  clear_echo_hint()

  local origin_win = vim.api.nvim_get_current_win()
  local src_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local src_ft = vim.bo[bufnr].filetype
  local records = build_popup_records(entries, 1, multi_file)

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
  vim.b[prompt_buf].inkstone_status_hints = {
    label = "AI Suggestions",
    normal = {
      { "<C-n>/<C-p>", "选" },
      { "Y/y", "应用" },
      { "U/u", "回退" },
      { "D/d", "删" },
      { "S", "范围" },
      { "/", "检索" },
      { "<CR>", "跳转" },
      { "q", "关闭" },
    },
    insert = {
      { "<C-n>/<C-p>", "选" },
      { "<M-j>/<M-k>", "预览" },
      { "<Esc>", "操作态" },
    },
  }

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
    scope = scope,
    multi_file = multi_file,
    has_workspace_findings = has_ws,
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
    if type(ui.push_modal) == "function" then
      p.modal_id = ui.push_modal({ wins = { prompt_win }, primary_win = prompt_win, restore_insert = false })
    end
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
    if vim.api.nvim_buf_is_valid(bufnr) then
      p.src_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    end
    p.has_workspace_findings = #review_findings.items > 0
    local next_entries, next_multi = collect_scope_findings(bufnr, p.scope)
    p.multi_file = next_multi
    p.record_ver = (p.record_ver or 1) + 1
    p.records = build_popup_records(next_entries, p.record_ver, p.multi_file)
    p.selected_id = nil
    filter_popup(p, p.query, keep_cursor)
  end

  local function jump_to_selected()
    local rec = p.filtered[p.cursor]
    close_suggestions_popup()
    if not rec then
      return
    end
    local target = rec.target
    vim.cmd("normal! m'")
    if target and target.bufnr and vim.api.nvim_buf_is_valid(target.bufnr) then
      if vim.api.nvim_get_current_buf() ~= target.bufnr then
        vim.api.nvim_set_current_buf(target.bufnr)
      end
    elseif target and target.path and target.path ~= "" then
      local cur = vim.api.nvim_buf_get_name(0)
      if cur == "" or platform.path_key(cur) ~= platform.path_key(target.path) then
        vim.cmd("edit " .. vim.fn.fnameescape(target.path))
      end
    elseif vim.api.nvim_buf_is_valid(bufnr) then
      if vim.api.nvim_get_current_buf() ~= bufnr then
        vim.api.nvim_set_current_buf(bufnr)
      end
    end
    local max_l = math.max(1, vim.api.nvim_buf_line_count(0))
    pcall(vim.api.nvim_win_set_cursor, 0, { math.min(rec.finding.line, max_l), 0 })
    vim.cmd("normal! zz")
    schedule_cursor_hint(0)
  end

  local function apply_selected_fix()
    local rec = p.filtered[p.cursor]
    if not can_apply(rec) then
      return
    end
    local target_bufnr = ensure_finding_buffer(rec.target)
    if not target_bufnr or not vim.api.nvim_buf_is_valid(target_bufnr) then
      vim.notify("Target file is not readable.", vim.log.levels.WARN)
      return
    end
    rec.target.bufnr = target_bufnr
    p.pending_confirm = nil
    local prev_cursor = p.cursor
    local target_line = rec.finding.line
    if not apply_finding_fix(target_bufnr, rec.finding, rec.idx) then
      return
    end
    if p.origin_win and vim.api.nvim_win_is_valid(p.origin_win)
      and vim.api.nvim_win_get_buf(p.origin_win) == target_bufnr then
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
    local target_bufnr = ensure_finding_buffer(rec.target)
    if not target_bufnr or not vim.api.nvim_buf_is_valid(target_bufnr) then
      vim.notify("Target file is not readable.", vim.log.levels.WARN)
      return
    end
    rec.target.bufnr = target_bufnr
    p.pending_confirm = nil
    local prev_cursor = p.cursor
    local target_line = rec.finding.line
    if not revert_finding_fix(target_bufnr, rec.finding) then
      return
    end
    if p.origin_win and vim.api.nvim_win_is_valid(p.origin_win)
      and vim.api.nvim_win_get_buf(p.origin_win) == target_bufnr then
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
    local target_bufnr = (rec.target and rec.target.bufnr) or find_loaded_buf_by_path(rec.target and rec.target.path)
    if dismiss_finding(target_bufnr, rec.finding, rec.idx) then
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

  vim.keymap.set("n", "S", function()
    if p.pending_confirm ~= nil then
      clear_confirm(true)
      return
    end
    p.scope = (p.scope == "all") and "buffer" or "all"
    refresh_popup_records(1)
  end, o)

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

  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(prompt_win),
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
  telemetry_call("record_feature", "ai_refactor")
  local bufnr = vim.api.nvim_get_current_buf()
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local start_line, end_line, scope_label
  if opts.start_line and opts.end_line then
    start_line, end_line = opts.start_line, opts.end_line
    scope_label = "selection"
  else
    local l1, l2 = get_visual_range()
    if l1 and l2 and opts.visual then
      start_line, end_line = l1, l2
      scope_label = "selection"
    else
      local cur = vim.api.nvim_win_get_cursor(0)[1]
      local sem = ai_context.semantic_range(bufnr, cur)
      start_line, end_line = sem.start_line, sem.end_line
      scope_label = sem.kind .. (sem.name and (":" .. sem.name) or "")
    end
  end

  local function run_refactor(instruction)
    if not instruction or vim.trim(instruction) == "" then
      instruction = "优化重构、修复潜在 bug 并提升可读性"
    end
    local ft = vim.bo[bufnr].filetype
    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    local cwd = find_root(bufnr)
    local parsed = ai_context.parse_mentions(instruction, cwd)
    set_activity("refactoring")

    ai_context.build_bundle({
      bufnr = bufnr,
      root = cwd,
      start_line = start_line,
      end_line = end_line,
      mode = "refactor",
      extra_mentions = parsed.items,
      include_tray = true,
      include_rules = true,
      include_repo_map = false,
      include_lsp = true,
      include_header = true,
      diag_ns = diag_ns,
    }, function(bundle)
      local parts = {
        "You are a refactoring assistant inside Neovim. Do NOT call any tools or modify files.",
        "Instruction: " .. instruction,
        "Return ONLY the replacement code wrapped inside a single markdown code block (```" .. ft .. " ... ```), preserving indentation style.",
        "",
      }
      if bundle and bundle.text ~= "" then
        parts[#parts + 1] = "--- Context Bundle ---\n" .. bundle.text .. "\n"
      end
      parts[#parts + 1] = string.format(
        "File: %s (lines %d..%d, scope=%s)",
        vim.api.nvim_buf_get_name(bufnr), start_line, end_line, scope_label
      )
      parts[#parts + 1] = "```" .. ft
      parts[#parts + 1] = table.concat(lines, "\n")
      parts[#parts + 1] = "```"
      local prompt = table.concat(parts, "\n")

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
    end)
  end

  if opts.instruction then
    run_refactor(opts.instruction)
  else
    vim.ui.input({ prompt = "AI refactor instruction (supports @file/@diff/@refs)", default = "优化重构并修复潜在 bug" }, run_refactor)
  end
end

function M.ask(opts)
  opts = opts or {}
  telemetry_call("record_feature", "ai_chat")
  if opts.visual and (not opts.start_line or not opts.end_line) then
    local l1, l2 = get_visual_range()
    if l1 and l2 then
      opts.start_line = l1
      opts.end_line = l2
    end
  end
  ai_chat.open(opts)
end

function M.toggle_auto()
  config.auto = not config.auto
  vim.notify("AI auto-analysis: " .. (config.auto and "ON" or "OFF"), vim.log.levels.INFO)
  refresh_statusline()
end

function M.clear(bufnr, clear_all)
  if clear_all then
    local roots = {}
    local seen_r = {}
    local function add_root(r)
      if not r or r == "" then return end
      local nr = platform.normalize(r)
      local rk = platform.path_key(nr)
      if not seen_r[rk] then
        seen_r[rk] = true
        roots[#roots + 1] = nr
      end
    end
    add_root(review_findings.root)
    local cur_b = resolve_bufnr(bufnr)
    if vim.api.nvim_buf_is_valid(cur_b) then
      add_root(find_root(cur_b))
    end
    add_root(vim.fn.getcwd())

    for b, s in pairs(buf_state) do
      s.timer = stop_timer(s.timer)
      s.suggestions = {}
      s.last_hash = nil
      s.restored_from_store = false
      if vim.api.nvim_buf_is_valid(b) then
        vim.diagnostic.reset(diag_ns, b)
      end
    end
    review_findings = { root = nil, mode = nil, items = {} }
    review_loaded_roots = {}
    for _, r in ipairs(roots) do
      ai_store.clear_workspace(r, true)
    end
    clear_echo_hint()
    refresh_statusline()
    return
  end
  bufnr = resolve_bufnr(bufnr)
  local root = find_root(bufnr)
  local s = buf_state[bufnr]
  if s then
    s.timer = stop_timer(s.timer)
    s.suggestions = {}
    s.last_hash = nil
  end
  local bname = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ""
  if bname ~= "" then
    ai_store.clear_file_record(root, platform.normalize(bname))
  end
  if bname ~= "" and #review_findings.items > 0 then
    local bkey = platform.path_key(bname)
    local kept = {}
    for _, f in ipairs(review_findings.items) do
      if not f.file or platform.path_key(f.file) ~= bkey then
        kept[#kept + 1] = f
      end
    end
    review_findings.items = kept
    if review_findings.root then
      if #kept > 0 then
        ai_store.set_review(review_findings.root, review_findings.mode, kept)
      else
        ai_store.clear_review(review_findings.root)
      end
    end
  end
  vim.diagnostic.reset(diag_ns, bufnr)
  clear_echo_hint()
  refresh_statusline()
end

function M.cancel()
  telemetry_call("record_ai_call", "cancel", 0, { cancelled = true })
  ai_chat.cancel()
  if review_session.sid then
    acp.cancel(review_session.sid)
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

function M.select_model(query_or_opts)
  local opts = type(query_or_opts) == "table" and query_or_opts or { query = query_or_opts }
  local clean_query = type(opts.query) == "string" and vim.trim(opts.query) or ""
  local on_done = opts.on_done
  local on_select = opts.on_select
  local on_cancel = opts.on_cancel
  local picker_title = opts.title or "AI Models (Fast: Helium / Expert: Neon·Opus)"

  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    if on_cancel then pcall(on_cancel) end
    return
  end

  local function apply_model_choice(model)
    if on_select then
      pcall(on_select, model)
      return
    end
    preferred_model = model.id
    ai_chat.sync_default_model(model.id)
    local sids = {}
    local seen_sid = {}
    local all = { analysis_session.sid, review_session.sid, chat_session.sid }
    for _, csid in ipairs(ai_chat.non_custom_sids()) do
      all[#all + 1] = csid
    end
    for _, sid in ipairs(all) do
      if sid and not seen_sid[sid] then
        seen_sid[sid] = true
        sids[#sids + 1] = sid
      end
    end
    if #sids == 0 then
      refresh_statusline()
      ai_chat.refresh_ui()
      vim.notify(string.format("AI model set to: %s (%s)", model.name, model.id), vim.log.levels.INFO)
      if on_done then pcall(on_done, model) end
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
            ai_chat.refresh_ui()
            if first_err then
              vim.notify("Failed to switch AI model: " .. tostring(first_err.message or first_err), vim.log.levels.ERROR)
            else
              vim.notify(string.format("AI model switched to: %s (%s)", model.name, model.id), vim.log.levels.INFO)
            end
            if on_done then pcall(on_done, model) end
          end)
        end
      end)
    end
  end

  local function build_model_picker_items(models_list, active_m)
    local sorted = {}
    for i, item in ipairs(models_list) do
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
      local mark = (item.id == active_m) and "● " or "  "
      items[#items + 1] = {
        model = item,
        display = string.format("%s%-28s %-10s (%s)", mark, item.name, entry.tier.tag, item.id),
      }
    end
    return items
  end

  local function open_or_apply(models_list, active_m)
    if #models_list == 0 then
      vim.notify("ACP backend did not expose selectable models.", vim.log.levels.INFO)
      if on_cancel then pcall(on_cancel) end
      return nil
    end
    if clean_query ~= "" then
      local cand = resolve_model_candidate(models_list, clean_query)
      if not cand then
        vim.notify("No matching AI model for: " .. clean_query, vim.log.levels.WARN)
        if on_cancel then pcall(on_cancel) end
        return nil
      end
      apply_model_choice(cand)
      return nil
    end
    local items = build_model_picker_items(models_list, active_m)
    return require("inkstone.plugins.picker").open({
      title = picker_title,
      preview = false,
      items = items,
      on_choice = function(choice)
        apply_model_choice(choice.model)
      end,
      on_cancel = on_cancel,
    })
  end

  local live = acp.models()
  if #live.available > 0 then
    open_or_apply(live.available, opts.current_model or live.current)
    return
  end

  local cached = acp.cached_models()
  local picker = require("inkstone.plugins.picker")
  if clean_query ~= "" and #cached > 0 then
    open_or_apply(cached, opts.current_model or preferred_model)
    return
  end

  if #cached > 0 then
    local pstate = open_or_apply(cached, opts.current_model or preferred_model)
    -- Quietly warm up ACP and refresh items live if the user is still browsing.
    ensure_session(analysis_session, find_root(resolve_bufnr(0)), config.max_turns_per_session, function(err)
      if err then
        return
      end
      vim.schedule(function()
        local fresh = acp.models()
        if #fresh.available > 0 and pstate and picker._active() == pstate then
          picker.set_items(pstate, build_model_picker_items(fresh.available, opts.current_model or fresh.current))
        end
      end)
    end)
    return
  end

  -- True cold miss (no live or cached models yet): open picker immediately in loading state
  -- so the UI never freezes and <Esc> cancels cleanly back to chat.
  local pstate = nil
  if clean_query == "" then
    pstate = picker.open({
      title = picker_title,
      preview = false,
      items = {},
      loading = true,
      on_choice = function(choice)
        apply_model_choice(choice.model)
      end,
      on_cancel = on_cancel,
    })
  end
  set_activity("starting")
  ensure_session(analysis_session, find_root(resolve_bufnr(0)), config.max_turns_per_session, function(err)
    vim.schedule(function()
      set_activity(nil)
      if err then
        vim.notify("Failed to start ACP session: " .. tostring(err.message or err), vim.log.levels.ERROR)
        if pstate and picker._active() == pstate then
          picker.close()
        elseif on_cancel then
          pcall(on_cancel)
        end
        return
      end
      local fresh = acp.models()
      if clean_query ~= "" then
        open_or_apply(fresh.available, opts.current_model or fresh.current)
      elseif pstate and picker._active() == pstate then
        if #fresh.available > 0 then
          picker.set_items(pstate, build_model_picker_items(fresh.available, opts.current_model or fresh.current))
        else
          vim.notify("ACP backend did not expose selectable models.", vim.log.levels.INFO)
          picker.close()
        end
      end
    end)
  end)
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
    "Review SID:     " .. tostring(review_session.sid or "none"),
    string.format(
      "Chat Sessions:  %d (active=#%d model=%s sid=%s)",
      ai_chat.get_state().session_count,
      ai_chat.get_state().active_session_id,
      tostring(short_model_label(ai_chat.get_state().active_model) or "default"),
      tostring(ai_chat.get_state().active_acp_sid or "none")
    ),
    string.format(
      "Context Tray:   %d item(s) (budget=%d chars / ~%d tok)",
      #ai_context.tray_items(),
      ai_context.budget_chars(),
      ai_context.estimate_tokens(ai_context.budget_chars())
    ),
    "Review Store:   " .. tostring(#review_findings.items) .. " finding(s)",
    "Dismissed:      " .. tostring(ai_store.dismissed_count(find_root(resolve_bufnr(0)))) .. " fingerprint(s)",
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
  local local_n, total_n = pending_counts(bufnr)
  if total_n > local_n then
    return { text = prefix .. ":" .. local_n .. "/" .. total_n, hl = "InkstoneAiBadge" }
  end
  if local_n > 0 then
    return { text = prefix .. ":" .. local_n, hl = "InkstoneAiBadge" }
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

  local function finish_chat_session(sid, desired_model, mode, cb)
    acp.set_session_policy(sid, { allow_read_tools = true })
    local cand = resolve_model_candidate(acp.models().available, desired_model or preferred_model)
    if cand and cand.id ~= acp.session_model(sid) then
      acp.set_model(sid, cand.id, function()
        refresh_statusline()
        cb(nil, sid, mode)
      end, { session_only = true })
      return
    end
    refresh_statusline()
    cb(nil, sid, mode)
  end

  local function create_chat_session(cwd, desired_model, mode, cb)
    acp.new_session(cwd, function(err, sid)
      if err then
        cb(err, nil, mode)
        return
      end
      finish_chat_session(sid, desired_model, mode, cb)
    end)
  end

  ai_chat.setup({
    default_model = function()
      return acp.models().current or preferred_model
    end,
    warm_up = function()
      if #vim.api.nvim_list_uis() > 0 and acp.is_available() and acp.status().state == "stopped" then
        acp.ensure_ready(function() end)
      end
    end,
    new_chat_session = function(cwd, desired_model, cb)
      create_chat_session(cwd, desired_model, "new", cb)
    end,
    attach_chat_session = function(cwd, saved_sid, desired_model, cb)
      acp.ensure_ready(function(rerr)
        if rerr then
          cb(rerr, nil, nil)
          return
        end
        local caps = acp.capabilities()
        local function try_load()
          if caps.load then
            acp.load_session(saved_sid, cwd, {
              on_done = function(lerr)
                if not lerr then
                  finish_chat_session(saved_sid, desired_model, "loaded", cb)
                else
                  create_chat_session(cwd, desired_model, "fallback", cb)
                end
              end,
            })
          else
            create_chat_session(cwd, desired_model, "fallback", cb)
          end
        end
        if caps.resume then
          acp.resume_session(saved_sid, cwd, function(res_err)
            if not res_err then
              finish_chat_session(saved_sid, desired_model, "resumed", cb)
            else
              try_load()
            end
          end)
        else
          try_load()
        end
      end)
    end,
    set_activity = set_activity,
    short_model_label = short_model_label,
    select_model = M.select_model,
    find_root = find_root,
    diag_ns = diag_ns,
  })

  acp.on_busy_change(function()
    sync_spinner()
  end)

  acp.on_exit(function()
    analysis_session = { cwd = nil, sid = nil, turns = 0 }
    review_session = { cwd = nil, sid = nil, turns = 0 }
    chat_session = { cwd = nil, sid = nil }
    rules_injected_sids = {}
    ai_chat.on_acp_exit()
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
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter" }, {
    group = group,
    callback = function(ev)
      if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].buftype == "" then
        restore_buf_from_store(ev.buf)
        if #review_findings.items > 0 then
          sync_diagnostics_for_buf(ev.buf)
        end
      end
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
      pcall(ai_chat.flush)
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

  -- Consolidated backend-agnostic command (:AI) — frequent actions live on <leader>a*
  local ai_subcmds = { "status", "clear", "cancel", "restart", "model", "chat", "context", "review", "diff" }
  vim.api.nvim_create_user_command("AI", function(args)
    local raw = vim.trim(args.args or "")
    local sub, rest = raw:match("^(%S+)%s*(.*)$")
    sub = sub or "status"
    rest = vim.trim(rest or "")
    if sub == "status" then
      M.show_status()
    elseif sub == "clear" or sub == "clear!" then
      M.clear(0, args.bang or sub == "clear!")
    elseif sub == "cancel" then
      M.cancel()
    elseif sub == "restart" then
      acp.restart(function(err)
        if err then
          vim.notify("ACP restart failed: " .. tostring(err.message or err), vim.log.levels.ERROR)
        else
          vim.notify("ACP restarted.", vim.log.levels.INFO)
        end
      end)
    elseif sub == "model" then
      M.select_model(rest)
    elseif sub == "chat" then
      local opts = {}
      if args.range > 0 then
        opts.start_line = args.line1
        opts.end_line = args.line2
      end
      if rest ~= "" then
        opts.question = rest
      end
      M.ask(opts)
    elseif sub == "context" then
      local b = resolve_bufnr(0)
      ai_context.open_tray({ bufnr = b, root = find_root(b), diag_ns = diag_ns })
    elseif sub == "review" then
      M.review({ focus = rest ~= "" and rest or nil })
    elseif sub == "diff" then
      M.review_diff({ focus = rest ~= "" and rest or nil })
    else
      vim.notify("Usage: :AI [status|clear|cancel|restart|model|chat|context|review|diff]", vim.log.levels.WARN)
    end
  end, {
    bang = true,
    nargs = "*",
    range = true,
    complete = function(arg_lead, cmd_line)
      local words = vim.split(vim.trim(cmd_line), "%s+", { trimempty = true })
      if #words <= 1 or (#words == 2 and arg_lead ~= "") then
        return vim.tbl_filter(function(s)
          return s:sub(1, #arg_lead) == arg_lead
        end, ai_subcmds)
      end
      return {}
    end,
    desc = "AI (ACP) meta-command (:AI [status|clear|cancel|restart|model|chat|context|review|diff])",
  })

  -- Keymaps (<leader>a* namespace — verified conflict-free)
  local map = vim.keymap.set
  map("n", "<leader>aa", function() M.analyze(0, { force = true, manual = true }) end, { desc = "AI: analyze buffer" })
  map("v", "<leader>aa", function()
    local l1, l2 = get_visual_range()
    M.analyze(0, { force = true, manual = true, start_line = l1, end_line = l2 })
  end, { desc = "AI: analyze selection" })
  map("n", "<leader>aA", function() M.review() end, { desc = "AI: deep review (read-only tools)" })
  map("n", "<leader>aD", function() M.review_diff() end, { desc = "AI: review git diff" })
  map("n", "<leader>af", M.fix_at_cursor, { desc = "AI: preview & apply fix" })
  map("n", "<leader>al", M.list_suggestions, { desc = "AI: list suggestions" })
  map("n", "<leader>ar", function() M.refactor({ visual = false }) end, { desc = "AI: refactor semantic block" })
  map("v", "<leader>ar", function() M.refactor({ visual = true }) end, { desc = "AI: refactor selection" })
  map("n", "<leader>ac", function() M.ask({ visual = false }) end, { desc = "AI: open persistent chat" })
  map("v", "<leader>ac", function() M.ask({ visual = true }) end, { desc = "AI: chat about selection" })
  map("n", "<leader>at", M.toggle_auto, { desc = "AI: toggle auto-analysis" })
  map("n", "<leader>am", function() M.select_model() end, { desc = "AI: switch model" })
  map("n", "<leader>ax", function() M.clear(0, false) end, { desc = "AI: clear diagnostics" })
  map("n", "<leader>as", M.show_status, { desc = "AI: ACP status" })
end

-- Expose internals for headless testing.
M._diag_ns = diag_ns
M._ask_win = function() return ai_chat.get_transcript_win() end
M._ask_buf = function() return ai_chat.get_transcript_buf() end
M._spinner_running = function() return M.is_analyse_busy() or spinner_timer ~= nil end
M._suggestions_popup = function() return active_popup end
M._get_suggestions = function(bufnr) return get_state(bufnr).suggestions end
M._review_findings = function() return review_findings.items end
M._chat = ai_chat
M._context = ai_context
M._store = ai_store
M._restore_buf = restore_buf_from_store
M._get_buf_state = function(bufnr) return get_state(bufnr) end
M._reset_runtime_for_test = function(bufnr, root)
  if bufnr then
    local b = resolve_bufnr(bufnr)
    local s = buf_state[b]
    if s then s.timer = stop_timer(s.timer) end
    buf_state[b] = nil
    if vim.api.nvim_buf_is_valid(b) then
      vim.diagnostic.reset(diag_ns, b)
    end
  else
    for b, s in pairs(buf_state) do
      s.timer = stop_timer(s.timer)
      if vim.api.nvim_buf_is_valid(b) then
        vim.diagnostic.reset(diag_ns, b)
      end
    end
    buf_state = {}
  end
  review_findings = { root = nil, mode = nil, items = {} }
  review_loaded_roots = {}
  if root then
    ai_store.load_workspace(root, { reload = true })
  end
end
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
