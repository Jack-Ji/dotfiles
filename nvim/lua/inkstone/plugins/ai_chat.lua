-- Persistent multi-session AI chat panel (P2.1):
-- 2-pane floating UI (scrollable Markdown transcript + Bash/Readline input),
-- multi-session create/switch/delete manager, Normal-mode entry, cancel-safe model switch,
-- scheduled Insert-mode @file picker (<C-x>), bottom footer for non-file special context,
-- jumpable file:line references, and read-only tool exploration via ACP.
local platform = require("inkstone.core.platform")
local acp = require("inkstone.plugins.acp")
local ai_context = require("inkstone.plugins.ai_context")
local M = {}

local MAX_PERSISTED_SESSIONS = 30
local MAX_PERSISTED_HISTORY = 100
local DEFAULT_SESSION_TOKEN_LIMIT = 200000
local DEFAULT_AUTO_COMPACT_PCT = 90

local function normalize_chat_mode(m)
  if m == "auto" then return "auto" end
  if m == "agent" then return "agent" end
  return "ask"
end

local function is_writable_mode(mode)
  return mode == "agent" or mode == "auto"
end

local function mode_display_label(mode)
  if mode == "auto" then return "Auto" end
  if mode == "agent" then return "Agent" end
  return "Ask"
end

local function default_chat_mode()
  return normalize_chat_mode(vim.g.inkstone_ai_chat_default_mode)
end

local function refresh_workspace_buffers(root)
  if type(root) ~= "string" or root == "" then return end
  local norm_root = platform.normalize(root)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" and not vim.bo[b].modified then
      local bname = vim.api.nvim_buf_get_name(b)
      if bname ~= "" and platform.relative_to(platform.normalize(bname), norm_root) ~= nil then
        pcall(vim.api.nvim_buf_call, b, function()
          pcall(vim.cmd, "silent! checktime")
        end)
      end
    end
  end
end

local function apply_session_policy(sess, sid)
  if not sess or not sid or sid == "" then return end
  if is_writable_mode(sess.mode) then
    acp.set_session_policy(sid, {
      allow_read_tools = true,
      mode = sess.mode,
      on_permission = function(req, decide)
        local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
        if not ui_ok or type(ui.choose) ~= "function" then
          decide("reject")
          return nil
        end
        local title_text = tostring(req.title or ""):gsub("\r\n", " "):gsub("[\r\n]", " ")
        title_text = vim.trim(title_text)
        if vim.fn.strchars(title_text) > 180 then
          title_text = vim.fn.strcharpart(title_text, 0, 177) .. "..."
        end
        local details = {
          string.format("工具: %s%s", tostring(req.kind or "tool"), (title_text ~= "") and (" (" .. title_text .. ")") or ""),
        }
        if type(req.paths) == "table" and #req.paths > 0 then
          local shown = {}
          for i = 1, math.min(3, #req.paths) do
            shown[i] = req.paths[i]
          end
          if #req.paths > 3 then
            shown[#shown + 1] = string.format("...(+%d)", #req.paths - 3)
          end
          details[#details + 1] = "路径: " .. table.concat(shown, ", ")
        end
        if req.outside_workspace then
          details[#details + 1] = "[!] 风险拦截: 该操作目标位于当前工程根目录之外，仅允许单次审批或拒绝"
        elseif req.risky then
          details[#details + 1] = string.format("[!] 风险拦截: %s，仅允许单次审批或拒绝", tostring(req.risk_reason or "高危操作"))
        elseif req.cwd and req.cwd ~= "" then
          details[#details + 1] = "工程: " .. req.cwd
        end
        local choices = {
          { id = "reject", label = "拒绝" },
          { id = "allow_once", label = "允许一次" },
        }
        if req.mode == "agent" and not req.outside_workspace and not req.risky then
          choices[#choices + 1] = { id = "switch_auto", label = "切换为 Auto 模式 (自动放行工程内常规操作)" }
        end
        local popup_title = req.mode == "auto" and "AI Chat Auto 风险审批" or "AI Chat Agent 权限审批"
        return ui.choose(popup_title, choices, {
          details = details,
          zindex = 160,
          cancel_id = "reject",
        }, function(picked)
          if picked == "switch_auto" and not req.outside_workspace and not req.risky then
            sess.mode = "auto"
            sess.updated_at = os.time()
            decide("switch_auto")
            vim.schedule(function()
              M.set_mode("auto", sess)
            end)
          else
            decide(picked or "reject")
          end
        end)
      end,
    })
  else
    acp.set_session_policy(sid, { allow_read_tools = true, mode = "ask" })
  end
end

local function auto_compact_threshold_pct()
  if vim.g.inkstone_ai_auto_compact_pct == false then
    return nil
  end
  local raw = vim.g.inkstone_ai_auto_compact_pct
  if raw == nil then
    return DEFAULT_AUTO_COMPACT_PCT
  end
  local n = tonumber(raw)
  if not n or n <= 0 then
    return nil
  end
  return math.max(50, math.min(100, math.floor(n)))
end

local function count_user_turns(history, max_idx)
  if type(history) ~= "table" then
    return 0
  end
  local limit = max_idx and math.min(#history, max_idx) or #history
  local n = 0
  for i = 1, limit do
    local t = history[i]
    if t and t.role == "user" then
      n = n + 1
    end
  end
  return n
end

local function is_context_limit_error(err)
  local msg = tostring(type(err) == "table" and (err.message or err.error or "") or err):lower()
  if msg == "" or msg:find("quota", 1, true) or msg:find("rate limit", 1, true) or msg:find("429", 1, true) then
    return false
  end
  local patterns = {
    "context.*length",
    "context.*limit",
    "context.*window",
    "context.*exceed",
    "context.*full",
    "context.*overflow",
    "maximum.*context",
    "max.*tokens",
    "token.*limit",
    "too many tokens",
    "prompt.*too long",
    "input.*too long",
    "request.*too large",
    "exceeds.*maximum",
  }
  for _, pat in ipairs(patterns) do
    if msg:find(pat) then
      return true
    end
  end
  return false
end

local function report_service_health(err, ok_opts)
  local ai_mod = package.loaded["inkstone.plugins.ai"]
  if type(ai_mod) ~= "table" then
    return
  end
  if err then
    if type(ai_mod.report_service_error) == "function" then
      pcall(ai_mod.report_service_error, err)
    end
  elseif type(ai_mod.report_service_ok) == "function" then
    pcall(ai_mod.report_service_ok, ok_opts)
  end
end

-- Keep live chat sessions, drafts, open windows, and unread state across :InkstoneReload.
_G._inkstone_ai_chat_state = _G._inkstone_ai_chat_state or {
  sessions = {},
  active_idx = 1,
  next_session_id = 1,
  loaded_cwd = nil,
  loaded_cwd_key = nil,
  session_writers = {},
  transcript_buf = nil,
  transcript_win = nil,
  input_buf = nil,
  input_win = nil,
  origin_win = nil,
  chat_modal_id = nil,
  unread_reply = false,
  unread_session_id = nil,
  streaming = false,
}
local state = _G._inkstone_ai_chat_state
state.sessions = state.sessions or {}
state.active_idx = tonumber(state.active_idx) or 1
state.next_session_id = tonumber(state.next_session_id) or 1
state.unread_reply = state.unread_reply == true
state.streaming = state.streaming == true

local host = nil
local sessions = state.sessions
local active_idx = state.active_idx
local next_session_id = state.next_session_id
local loaded_cwd = state.loaded_cwd
local loaded_cwd_key = state.loaded_cwd_key
local transcript_buf = state.transcript_buf
local transcript_win = state.transcript_win
local input_buf = state.input_buf
local input_win = state.input_win
local origin_win = state.origin_win
local last_width = 80
local streaming = state.streaming
local active_sid = nil
local turn_seq = 0
local cancel_seq = 0
local in_flight_turns = 0
local chat_modal_id = state.chat_modal_id
local chat_ns = vim.api.nvim_create_namespace("InkstoneAiChatBubbles")
local is_closing = false
local sessions_ui = nil
local files_ui = nil

local function sync_runtime_state()
  state.sessions = sessions
  state.active_idx = active_idx
  state.next_session_id = next_session_id
  state.loaded_cwd = loaded_cwd
  state.loaded_cwd_key = loaded_cwd_key
  state.transcript_buf = transcript_buf
  state.transcript_win = transcript_win
  state.input_buf = input_buf
  state.input_win = input_win
  state.origin_win = origin_win
  state.chat_modal_id = chat_modal_id
end

local function notify_statusline()
  local stl = package.loaded["inkstone.plugins.statusline"]
  if type(stl) == "table" and type(stl.notify_activity_change) == "function" then
    pcall(stl.notify_activity_change)
  end
end

local function telemetry_call(fn_name, ...)
  local ok, tel = pcall(require, "inkstone.plugins.telemetry")
  if ok and tel and type(tel[fn_name]) == "function" then
    pcall(tel[fn_name], ...)
  end
end

local function wrap_display_line(line, max_w)
  max_w = math.max(8, max_w or 40)
  if line == "" then
    return { "" }
  end
  if vim.fn.strdisplaywidth(line) <= max_w then
    return { line }
  end
  local out = {}
  local total = vim.fn.strchars(line)
  local idx = 0
  while idx < total do
    local rem = vim.fn.strcharpart(line, idx, total - idx)
    if vim.fn.strdisplaywidth(rem) <= max_w then
      out[#out + 1] = rem
      break
    end
    local lo, hi = 1, total - idx
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      local piece = vim.fn.strcharpart(line, idx, mid)
      if vim.fn.strdisplaywidth(piece) <= max_w then
        lo = mid
      else
        hi = mid - 1
      end
    end
    local cut = lo
    -- Only pull back to a space when avoiding splitting an ASCII word mid-token (#169).
    -- In mixed CJK+code text, pulling back to spaces leaves premature empty right margins.
    local chunk = vim.fn.strcharpart(line, idx, cut)
    local prev_ch = vim.fn.strcharpart(line, idx + cut - 1, 1)
    local next_ch = vim.fn.strcharpart(line, idx + cut, 1)
    local splits_ascii_word = prev_ch:match("^[%w_%-=%.:/]$") ~= nil and next_ch:match("^[%w_%-=%.:/]$") ~= nil
    if splits_ascii_word then
      local last_space = chunk:match(".*()%s")
      if last_space then
        local trimmed = chunk:sub(1, last_space - 1)
        if trimmed ~= "" and vim.fn.strdisplaywidth(trimmed) >= math.floor(max_w * 0.65) then
          local sp_chars = vim.fn.strchars(chunk:sub(1, last_space))
          if sp_chars > 0 then
            out[#out + 1] = trimmed
            idx = idx + sp_chars
          else
            out[#out + 1] = chunk
            idx = idx + cut
          end
        else
          out[#out + 1] = chunk
          idx = idx + cut
        end
      else
        out[#out + 1] = chunk
        idx = idx + cut
      end
    else
      out[#out + 1] = chunk
      idx = idx + cut
    end
  end
  return #out > 0 and out or { "" }
end

local function fit_width(str, max_w)
  if max_w <= 1 then
    return ""
  end
  if vim.fn.strdisplaywidth(str) <= max_w then
    return str
  end
  local total = vim.fn.strchars(str)
  local target = math.max(0, max_w - 3)
  local lo, hi = 0, total
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if vim.fn.strdisplaywidth(vim.fn.strcharpart(str, 0, mid)) <= target then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return vim.fn.strcharpart(str, 0, lo) .. string.rep(".", math.min(3, max_w))
end

local function padded(text, width)
  local s = fit_width(text:gsub("\t", " "), width)
  return s .. string.rep(" ", math.max(0, width - vim.fn.strdisplaywidth(s)))
end

local function fit_chars(str, max_chars)
  str = tostring(str or ""):gsub("[\r\n\t]+", " ")
  if vim.fn.strchars(str) <= max_chars then
    return str
  end
  if max_chars <= 3 then
    return vim.fn.strcharpart(str, 0, math.max(0, max_chars))
  end
  return vim.fn.strcharpart(str, 0, max_chars - 3) .. "..."
end

local function pad_display(str, target_w, right_align)
  str = tostring(str or "")
  local gap = math.max(0, target_w - vim.fn.strdisplaywidth(str))
  if right_align then
    return string.rep(" ", gap) .. str
  end
  return str .. string.rep(" ", gap)
end

local function make_session(cwd, ctx, model_id)
  local id = next_session_id
  next_session_id = next_session_id + 1
  state.next_session_id = next_session_id
  local default_m = model_id or (host and host.default_model and host.default_model()) or nil
  return {
    id = id,
    title = "Session #" .. id,
    custom_title = false,
    created_at = os.date("%H:%M"),
    updated_at = os.time(),
    cwd = cwd or platform.normalize(vim.fn.getcwd()),
    acp_sid = nil,
    acp_attached = false,
    model_id = default_m,
    model_custom = false,
    mode = default_chat_mode(),
    active_tool = nil,
    rules_injected = false,
    org_hash = nil,
    ctx_used = nil,
    ctx_size = nil,
    compacted_upto = 0,
    compact_summary = nil,
    compact_injected = false,
    compact_count = 0,
    last_compacted_user_turns = 0,
    compacting = false,
    compact_seq = 0,
    _compact_waiters = nil,
    injected_special = {},
    injected_special_set = {},
    injected_files = {},
    injected_files_map = {},
    context_tray = {},
    draft = "",
    history = {},
    active_context = ctx and vim.deepcopy(ctx) or nil,
    streaming = false,
    turn_seq = 0,
    cancel_seq = 0,
    in_flight_turns = 0,
    unread_reply = false,
  }
end

local function session_exists(target_sess)
  for _, s in ipairs(sessions) do
    if s == target_sess then
      return true
    end
  end
  return false
end

local function any_session_streaming()
  for _, s in ipairs(sessions) do
    if s.streaming == true or s.compacting == true or (tonumber(s.in_flight_turns) or 0) > 0 then
      return true
    end
  end
  return false
end

local function any_session_unread()
  for _, s in ipairs(sessions) do
    if s.unread_reply == true then
      return true
    end
  end
  return false
end

local function unread_session_count(exclude_sess)
  local n = 0
  for _, s in ipairs(sessions) do
    if s ~= exclude_sess and s.unread_reply == true then
      n = n + 1
    end
  end
  return n
end

local function sync_global_flags()
  local busy = any_session_streaming()
  local unread = any_session_unread()
  streaming = busy
  state.streaming = busy
  state.unread_reply = unread
  if not unread then
    state.unread_session_id = nil
  end
end

local function store_dir()
  return platform.join(vim.fn.stdpath("state"), "inkstone_ai_chats")
end

local function store_path_for(cwd)
  local norm = platform.normalize(cwd or vim.fn.getcwd())
  local key = vim.fn.sha256(platform.path_key(norm)):sub(1, 16)
  return platform.join(store_dir(), key .. ".json")
end

local function serialize_session(s)
  local hist = {}
  local start_i = math.max(1, #s.history - MAX_PERSISTED_HISTORY + 1)
  for i = start_i, #s.history do
    local t = s.history[i]
    hist[#hist + 1] = {
      role = t.role,
      text = t.text or "",
      tags = t.tags and vim.deepcopy(t.tags) or nil,
      model = t.model,
    }
  end
  local files = {}
  for _, f in ipairs(s.injected_files or {}) do
    files[#files + 1] = {
      path = f.path,
      rel = f.rel,
      range = f.range,
      start_line = f.start_line,
      source = f.source,
      chars = f.chars,
      turns = vim.deepcopy(f.turns or {}),
    }
  end
  return {
    id = s.id,
    title = s.title,
    custom_title = s.custom_title == true,
    created_at = s.created_at,
    updated_at = s.updated_at or os.time(),
    cwd = s.cwd,
    acp_sid = s.acp_sid,
    acp_backend = s.acp_backend,
    model_id = s.model_id,
    model_custom = s.model_custom == true,
    mode = normalize_chat_mode(s.mode),
    rules_injected = s.rules_injected == true,
    ctx_used = tonumber(s.ctx_used),
    ctx_size = tonumber(s.ctx_size),
    compacted_upto = math.max(0, (tonumber(s.compacted_upto) or 0) - (start_i - 1)),
    compact_summary = s.compact_summary,
    compact_injected = s.compact_injected == true,
    compact_count = math.max(0, tonumber(s.compact_count) or 0),
    last_compacted_user_turns = math.max(0, tonumber(s.last_compacted_user_turns) or 0),
    injected_special = vim.deepcopy(s.injected_special or {}),
    injected_files = files,
    context_tray = vim.deepcopy(s.context_tray or {}),
    draft = s.draft or "",
    history = hist,
  }
end

local function hydrate_session(raw, fallback_cwd)
  local special = type(raw.injected_special) == "table" and vim.deepcopy(raw.injected_special) or {}
  local special_set = {}
  for _, tag in ipairs(special) do
    if type(tag) == "string" and tag ~= "" then
      special_set[tag] = true
    end
  end
  local files = {}
  local files_map = {}
  if type(raw.injected_files) == "table" then
    for _, f in ipairs(raw.injected_files) do
      if type(f) == "table" and type(f.path) == "string" and f.path ~= "" then
        local tset = {}
        local tlist = {}
        for _, tn in ipairs(type(f.turns) == "table" and f.turns or {}) do
          local n = tonumber(tn)
          if n and n > 0 and not tset[n] then
            tset[n] = true
            tlist[#tlist + 1] = n
          end
        end
        table.sort(tlist)
        local entry = {
          path = f.path,
          rel = f.rel or f.path,
          range = f.range or "full",
          start_line = tonumber(f.start_line) or 1,
          source = f.source or "@file",
          chars = tonumber(f.chars) or 0,
          turns = tlist,
          turns_set = tset,
        }
        files_map[platform.path_key(entry.path)] = entry
        files[#files + 1] = entry
      end
    end
  end
  local hist = {}
  if type(raw.history) == "table" then
    for _, t in ipairs(raw.history) do
      if type(t) == "table" and (t.role == "user" or t.role == "assistant" or t.role == "system") then
        hist[#hist + 1] = {
          role = t.role,
          text = tostring(t.text or ""),
          tags = type(t.tags) == "table" and vim.deepcopy(t.tags) or nil,
          model = type(t.model) == "string" and t.model or nil,
        }
      end
    end
  end
  local id = tonumber(raw.id) or next_session_id
  if id >= next_session_id then
    next_session_id = id + 1
    state.next_session_id = next_session_id
  end
  local sess = {
    id = id,
    title = type(raw.title) == "string" and raw.title or ("Session #" .. id),
    custom_title = raw.custom_title == true,
    created_at = type(raw.created_at) == "string" and raw.created_at or os.date("%H:%M"),
    updated_at = tonumber(raw.updated_at) or os.time(),
    cwd = type(raw.cwd) == "string" and raw.cwd or fallback_cwd,
    acp_backend = type(raw.acp_backend) == "string" and raw.acp_backend or nil,
    acp_sid = (type(raw.acp_sid) == "string" and raw.acp_sid ~= "") and raw.acp_sid or nil,
    acp_attached = false,
    model_id = (type(raw.model_id) == "string" and raw.model_id ~= "") and raw.model_id or nil,
    model_custom = raw.model_custom == true,
    mode = normalize_chat_mode(raw.mode),
    active_tool = nil,
    rules_injected = raw.rules_injected == true,
    ctx_used = (tonumber(raw.ctx_used) and tonumber(raw.ctx_used) >= 0) and math.floor(tonumber(raw.ctx_used)) or nil,
    ctx_size = (tonumber(raw.ctx_size) and tonumber(raw.ctx_size) >= 4000) and math.floor(tonumber(raw.ctx_size)) or nil,
    compacted_upto = math.max(0, math.min(#hist, tonumber(raw.compacted_upto) or 0)),
    compact_summary = (type(raw.compact_summary) == "string" and raw.compact_summary ~= "") and raw.compact_summary or nil,
    compact_injected = raw.compact_injected == true,
    compact_count = math.max(0, tonumber(raw.compact_count) or 0),
    last_compacted_user_turns = math.max(0, tonumber(raw.last_compacted_user_turns) or 0),
    compacting = false,
    compact_seq = 0,
    _compact_waiters = nil,
    injected_special = special,
    injected_special_set = special_set,
    injected_files = files,
    injected_files_map = files_map,
    context_tray = type(raw.context_tray) == "table" and vim.deepcopy(raw.context_tray) or {},
    draft = type(raw.draft) == "string" and raw.draft or "",
    history = hist,
    active_context = nil,
    streaming = false,
    turn_seq = 0,
    cancel_seq = 0,
    in_flight_turns = 0,
    unread_reply = false,
  }
  local max_turn = count_user_turns(hist)
  local kept_files, kept_map = {}, {}
  for _, entry in ipairs(sess.injected_files) do
    local new_turns, new_set = {}, {}
    for _, tn in ipairs(entry.turns or {}) do
      if (tonumber(tn) or 0) <= max_turn then
        new_set[tn] = true
        new_turns[#new_turns + 1] = tn
      end
    end
    if #new_turns > 0 then
      entry.turns = new_turns
      entry.turns_set = new_set
      kept_files[#kept_files + 1] = entry
      kept_map[platform.path_key(entry.path)] = entry
    end
  end
  sess.injected_files = kept_files
  sess.injected_files_map = kept_map
  return sess
end

state.session_writers = state.session_writers or {}
local session_writers = state.session_writers
local function chat_snapshot(path, cwd)
  return require("inkstone.core.file").snapshot(path, function(data)
    if data.version ~= 1 or type(data.cwd) ~= "string" or platform.path_key(data.cwd) ~= platform.path_key(cwd)
      or not vim.islist(data.sessions) then return false end
    for _, s in ipairs(data.sessions) do
      if type(s) ~= "table" or type(s.id) ~= "number" or not vim.islist(s.history) then return false end
      for _, turn in ipairs(s.history) do
        if type(turn) ~= "table" or type(turn.role) ~= "string" or type(turn.text) ~= "string" then return false end
      end
    end
    return true
  end)
end

local function save_workspace_sessions(cwd)
  local target_cwd = platform.normalize(cwd or loaded_cwd or vim.fn.getcwd())
  if #sessions == 0 then
    return
  end
  -- Keep the active session plus the most recently updated sessions within cap.
  local list_to_save = {}
  local has_content = false
  for _, s in ipairs(sessions) do
    if #s.history > 0 or (s.draft and s.draft ~= "") or s.acp_sid or #(s.context_tray or {}) > 0 then
      has_content = true
    end
    list_to_save[#list_to_save + 1] = serialize_session(s)
  end
  if not has_content and vim.fn.filereadable(store_path_for(target_cwd)) == 0 then
    return
  end
  local active_id = sessions[active_idx] and sessions[active_idx].id or nil
  if #list_to_save > MAX_PERSISTED_SESSIONS then
    table.sort(list_to_save, function(a, b)
      if a.id == active_id then return true end
      if b.id == active_id then return false end
      return (a.updated_at or 0) > (b.updated_at or 0)
    end)
    while #list_to_save > MAX_PERSISTED_SESSIONS do
      table.remove(list_to_save)
    end
  end
  local new_active_idx = 1
  for i, s in ipairs(list_to_save) do
    if s.id == active_id then
      new_active_idx = i
      break
    end
  end
  local dir = store_dir()
  local path = store_path_for(target_cwd)
  local ok, err = pcall(function()
    if vim.fn.isdirectory(dir) == 0 then
      vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
    end
    local payload = {
      cwd = target_cwd,
      version = 1,
      active_idx = new_active_idx,
      next_session_id = next_session_id,
      sessions = list_to_save,
    }
    local writer = assert(session_writers[path], "Missing chat snapshot: " .. path)
    assert(writer(payload))
  end)
  if not ok then vim.notify("AI chat: " .. tostring(err), vim.log.levels.ERROR) end
  return ok
end

local function load_workspace_sessions(cwd, opts)
  opts = opts or {}
  local norm = platform.normalize(cwd or vim.fn.getcwd())
  local key = platform.path_key(norm)
  if not opts.force and loaded_cwd_key == key and #sessions > 0 then
    local path = store_path_for(norm)
    if not session_writers[path] then
      local _, writer = chat_snapshot(path, norm)
      session_writers[path] = writer
    end
    return
  end
  if not opts.skip_save and loaded_cwd and #sessions > 0 and loaded_cwd_key ~= key then
    save_workspace_sessions(loaded_cwd)
  end
  loaded_cwd = norm
  loaded_cwd_key = key
  sessions = {}
  active_idx = 1
  next_session_id = 1
  local path = store_path_for(norm)
  local decoded, writer = chat_snapshot(path, norm)
  session_writers[path] = writer
  if decoded and type(decoded.sessions) == "table" and #decoded.sessions > 0 then
    next_session_id = math.max(1, tonumber(decoded.next_session_id) or 1)
    for _, raw in ipairs(decoded.sessions) do
      if type(raw) == "table" then
        sessions[#sessions + 1] = hydrate_session(raw, norm)
      end
    end
    active_idx = math.max(1, math.min(tonumber(decoded.active_idx) or 1, #sessions))
  end
  if #sessions == 0 then
    sessions[1] = make_session(norm, nil)
    active_idx = 1
  end
  sync_runtime_state()
end

local function build_compact_recap(sess, max_idx)
  if type(sess) ~= "table" then
    return nil
  end
  local history = sess.history or {}
  local end_i = max_idx and math.min(#history, max_idx) or #history
  local parts = {}
  if type(sess.compact_summary) == "string" and vim.trim(sess.compact_summary) ~= "" then
    parts[#parts + 1] = "Previous summary:\n" .. ai_context.clamp_text(vim.trim(sess.compact_summary), 1600)
  end
  local files = sess.injected_files or {}
  if #files > 0 then
    local flist = {}
    for _, f in ipairs(files) do
      flist[#flist + 1] = string.format("%s (%s)", tostring(f.rel or f.path), tostring(f.range or "full"))
    end
    parts[#parts + 1] = "Referenced files: " .. table.concat(flist, ", ")
  end
  local msgs = {}
  for i = end_i, 1, -1 do
    local t = history[i]
    if t and t.role ~= "system" and t.text and t.text ~= "" then
      local who = t.role == "user" and "User" or "Assistant"
      msgs[#msgs + 1] = string.format("%s: %s", who, ai_context.clamp_text(t.text, 600))
      if #msgs >= 6 then
        break
      end
    end
  end
  if #msgs > 0 then
    local ordered = {}
    for i = #msgs, 1, -1 do
      ordered[#ordered + 1] = msgs[i]
    end
    parts[#parts + 1] = "Recent turns:\n" .. table.concat(ordered, "\n\n")
  end
  if #parts == 0 then
    return nil
  end
  return ai_context.clamp_text(table.concat(parts, "\n\n"), 4000)
end

local function pending_compact_preamble(sess)
  if sess and type(sess.compact_summary) == "string" and vim.trim(sess.compact_summary) ~= "" and not sess.compact_injected then
    return "Compacted conversation summary (continue seamlessly from this context):\n" .. vim.trim(sess.compact_summary)
  end
  return nil
end

local function build_local_recap(history, sess)
  local pre = pending_compact_preamble(sess)
  if pre then
    return pre
  end
  if type(history) ~= "table" or #history <= 2 then
    return nil
  end
  -- Exclude the just-appended user turn + empty assistant placeholder.
  local end_i = #history - 2
  local start_i = math.max(1, end_i - 5)
  local parts = {}
  for i = start_i, end_i do
    local t = history[i]
    if t and t.role ~= "system" and t.text and t.text ~= "" then
      local who = t.role == "user" and "User" or "Assistant"
      parts[#parts + 1] = string.format("%s: %s", who, ai_context.clamp_text(t.text, 800))
    end
  end
  if #parts == 0 then
    return nil
  end
  return ai_context.clamp_text("Previous conversation summary (server session was recreated):\n" .. table.concat(parts, "\n\n"), 4000)
end

local function session_model_id(sess)
  if not sess then
    return acp.models().current
  end
  if sess.model_id and sess.model_id ~= "" then
    return sess.model_id
  end
  if sess.acp_sid then
    local sm = acp.session_model(sess.acp_sid)
    if sm and sm ~= "" then
      return sm
    end
  end
  return acp.models().current
end

local function session_model_label(sess)
  local mid = session_model_id(sess)
  return (host and host.short_model_label and host.short_model_label(mid)) or mid or "default"
end

local function ensure_current_session(cwd)
  if #sessions == 0 then
    sessions[1] = make_session(cwd, nil)
    active_idx = 1
  end
  active_idx = math.max(1, math.min(active_idx, #sessions))
  sync_runtime_state()
  return sessions[active_idx]
end

local function record_special_context(sess, list)
  if not sess or type(list) ~= "table" then
    return
  end
  for _, tag in ipairs(list) do
    if type(tag) == "string" and tag ~= "" and not sess.injected_special_set[tag] then
      sess.injected_special_set[tag] = true
      sess.injected_special[#sess.injected_special + 1] = tag
    end
  end
end

local function record_injected_file(sess, info)
  if not sess or type(info) ~= "table" or not info.path or info.path == "" then
    return
  end
  local key = platform.path_key(info.path)
  local entry = sess.injected_files_map[key]
  if not entry then
    entry = {
      path = info.path,
      rel = info.rel or info.path,
      range = info.range or "full",
      start_line = info.start_line or 1,
      source = info.source or "@file",
      chars = info.chars or 0,
      turns = {},
      turns_set = {},
    }
    sess.injected_files_map[key] = entry
    sess.injected_files[#sess.injected_files + 1] = entry
  else
    if info.range and info.range ~= "" then
      entry.range = info.range
    end
    if info.start_line and info.start_line > 0 then
      entry.start_line = info.start_line
    end
    if info.chars and info.chars > entry.chars then
      entry.chars = info.chars
    end
  end
  local t = tonumber(info.turn)
  if t and t > 0 and not entry.turns_set[t] then
    entry.turns_set[t] = true
    entry.turns[#entry.turns + 1] = t
    table.sort(entry.turns)
  end
end

local function prune_injected_files_after_turn(sess, max_valid_turn)
  if not sess or type(sess.injected_files) ~= "table" then
    return false
  end
  local max_t = math.max(0, tonumber(max_valid_turn) or 0)
  local kept, kept_map = {}, {}
  local changed = false
  for _, entry in ipairs(sess.injected_files) do
    local new_turns, new_set = {}, {}
    for _, tn in ipairs(entry.turns or {}) do
      local n = tonumber(tn) or 0
      if n > 0 and n <= max_t then
        new_set[n] = true
        new_turns[#new_turns + 1] = n
      else
        changed = true
      end
    end
    if #new_turns > 0 then
      entry.turns = new_turns
      entry.turns_set = new_set
      kept[#kept + 1] = entry
      kept_map[platform.path_key(entry.path)] = entry
    else
      changed = true
    end
  end
  if changed then
    sess.injected_files = kept
    sess.injected_files_map = kept_map
  end
  return changed
end

local function save_draft()
  if input_buf and vim.api.nvim_buf_is_valid(input_buf) then
    local sess = ensure_current_session()
    local lines = vim.api.nvim_buf_get_lines(input_buf, 0, -1, false)
    sess.draft = table.concat(lines, "\n")
  end
end

local function sync_input_height()
  if not input_buf or not vim.api.nvim_buf_is_valid(input_buf)
    or not input_win or not vim.api.nvim_win_is_valid(input_win) then
    return
  end
  local line_cnt = math.max(1, vim.api.nvim_buf_line_count(input_buf))
  local max_ih = math.max(1, math.min(6, math.floor(vim.o.lines * 0.25)))
  local target_ih = math.max(1, math.min(max_ih, line_cnt))
  local cur_ih = vim.api.nvim_win_get_height(input_win)
  if cur_ih == target_ih then
    return
  end
  local total_w = vim.api.nvim_win_get_width(input_win)
  local in_cfg = vim.api.nvim_win_get_config(input_win)
  local in_pos = vim.api.nvim_win_get_position(input_win)
  local delta = target_ih - cur_ih
  local new_in_row = math.max(4, in_pos[1] - delta)
  pcall(vim.api.nvim_win_set_config, input_win, {
    relative = "editor",
    row = new_in_row,
    col = in_pos[2],
    width = total_w,
    height = target_ih,
  })
  if transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
    local t_pos = vim.api.nvim_win_get_position(transcript_win)
    local t_h = math.max(4, new_in_row - t_pos[1] - 2)
    pcall(vim.api.nvim_win_set_config, transcript_win, {
      relative = "editor",
      row = t_pos[1],
      col = t_pos[2],
      width = total_w,
      height = t_h,
    })
  end
  local _ = in_cfg
end

local function sync_input_draft()
  if input_buf and vim.api.nvim_buf_is_valid(input_buf) then
    local sess = ensure_current_session()
    local text = sess.draft or ""
    local lines = text ~= "" and vim.split(text:gsub("\r\n", "\n"), "\n", { plain = true }) or { "" }
    vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, lines)
    sync_input_height()
    if input_win and vim.api.nvim_win_is_valid(input_win) then
      local last = lines[#lines] or ""
      pcall(vim.api.nvim_win_set_cursor, input_win, { #lines, #last })
    end
  end
end

local function root_for_ctx(sess)
  sess = sess or ensure_current_session()
  if sess.active_context and sess.active_context.root then
    return sess.active_context.root
  end
  if sess.cwd and sess.cwd ~= "" then
    return sess.cwd
  end
  if host and host.find_root then
    return host.find_root(vim.api.nvim_get_current_buf())
  end
  return platform.normalize(vim.fn.getcwd())
end

local function is_open()
  return (transcript_win and vim.api.nvim_win_is_valid(transcript_win))
    or (input_win and vim.api.nvim_win_is_valid(input_win))
end

local function format_tok(n)
  n = tonumber(n) or 0
  if n >= 1000000 then
    return string.format("%.1fM", n / 1000000)
  end
  if n >= 1000 then
    return string.format("%.1fk", n / 1000)
  end
  return tostring(n)
end

local function sync_session_ctx_usage(sess, sid, upd)
  if type(sess) ~= "table" then
    return false
  end
  local used, size = nil, nil
  if type(upd) == "table" then
    used = tonumber(upd.used)
    size = tonumber(upd.size)
    if type(upd.usage) == "table" then
      if used == nil then used = tonumber(upd.usage.used) end
      if size == nil then size = tonumber(upd.usage.size) end
    end
  end
  if (used == nil or size == nil) and sid and acp.session_context_usage then
    local cached = acp.session_context_usage(sid)
    if type(cached) == "table" then
      if used == nil then used = tonumber(cached.used) end
      if size == nil then size = tonumber(cached.size) end
    end
  end
  local changed = false
  if used ~= nil and used >= 0 and used % 1 == 0 then
    local v = math.floor(used)
    if sess.ctx_used ~= v then
      sess.ctx_used = v
      changed = true
    end
  end
  if size ~= nil and size >= 4000 and size % 1 == 0 then
    local v = math.floor(size)
    if sess.ctx_size ~= v then
      sess.ctx_size = v
      changed = true
    end
  end
  return changed
end

--- Estimate total context token usage for a session against the configured limit (`#36`).
---@param sess table|nil
---@return table { tokens, limit, pct, level, hl, estimated }
function M._session_token_stats(sess)
  sess = sess or ensure_current_session()
  local explicit_limit = tonumber(vim.g.inkstone_ai_session_token_limit)
  local reported_size = tonumber(sess.ctx_size)
  local limit
  if explicit_limit then
    limit = math.max(4000, math.floor(explicit_limit))
  elseif reported_size and reported_size >= 4000 then
    limit = math.floor(reported_size)
  else
    limit = DEFAULT_SESSION_TOKEN_LIMIT
  end

  local reported_used = tonumber(sess.ctx_used)
  local tokens, estimated
  if reported_used and reported_used >= 0 and (#(sess.history or {}) > 0 or reported_used > 0) then
    tokens = math.floor(reported_used)
    estimated = false
  else
    local hist = sess.history or {}
    local upto = math.max(0, math.min(#hist, tonumber(sess.compacted_upto) or 0))
    local est = 0
    for i = upto + 1, #hist do
      local t = hist[i]
      if t and t.role ~= "system" then
        est = est + ai_context.estimate_text_tokens(t.text or "")
      end
    end
    if type(sess.compact_summary) == "string" and sess.compact_summary ~= "" then
      est = est + ai_context.estimate_text_tokens(sess.compact_summary)
    end
    local compacted_turns = count_user_turns(hist, upto)
    local file_chars = 0
    for _, f in ipairs(sess.injected_files or {}) do
      local include_file = (upto == 0)
      if not include_file then
        for _, tn in ipairs(f.turns or {}) do
          if (tonumber(tn) or 0) > compacted_turns then
            include_file = true
            break
          end
        end
      end
      if include_file then
        file_chars = file_chars + (tonumber(f.chars) or 0)
      end
    end
    tokens = est + ai_context.estimate_tokens(file_chars)
    estimated = true
  end

  local pct = math.min(999, math.floor(tokens * 100 / limit + 0.5))
  local level, hl
  if pct >= 90 then
    level, hl = "crit", "InkstoneTokenCrit"
  elseif pct >= 70 then
    level, hl = "high", "InkstoneTokenHigh"
  elseif pct >= 40 then
    level, hl = "med", "InkstoneTokenMed"
  else
    level, hl = "low", "InkstoneTokenLow"
  end
  return { tokens = tokens, limit = limit, pct = pct, level = level, hl = hl, estimated = estimated }
end

local function build_header_title()
  local sess = ensure_current_session()
  local short = session_model_label(sess)
  local mode_lbl = mode_display_label(sess.mode)
  local tstats = M._session_token_stats(sess)
  local prefix = tstats.estimated == false and "" or "~"
  local parts = {
    string.format("AI Chat #%d (%d/%d) [%s | %s]", sess.id, active_idx, #sessions, mode_lbl, short),
    string.format("%s%s/%s (%d%%)", prefix, format_tok(tstats.tokens), format_tok(tstats.limit), tstats.pct),
  }
  if sess.active_context and sess.active_context.rel_path then
    parts[#parts + 1] = string.format(
      "%s:%d-%d",
      sess.active_context.rel_path,
      sess.active_context.start_line,
      sess.active_context.end_line
    )
  end
  if sess.compacting then
    parts[#parts + 1] = "compacting..."
  elseif sess.streaming then
    parts[#parts + 1] = "streaming..."
  end
  local other_unread = unread_session_count(sess)
  if other_unread > 0 then
    parts[#parts + 1] = string.format("[%d unread]", other_unread)
  end
  return " " .. table.concat(parts, " · ") .. " "
end

local function build_input_title()
  local sess = ensure_current_session()
  local mlbl = mode_display_label(sess and sess.mode or "ask")
  local mode = vim.fn.mode(1)
  if input_win and vim.api.nvim_win_is_valid(input_win) and vim.api.nvim_get_current_win() == input_win and mode:sub(1, 1) == "i" then
    return string.format(" > %s [INSERT] ", mlbl)
  end
  return string.format(" > %s ", mlbl)
end

local function build_context_footer(sess, max_w)
  sess = sess or ensure_current_session()
  max_w = max_w or last_width or 80
  if sess.compacting then
    return fit_width(" 正在自动压缩会话上下文... ", math.max(16, max_w - 2))
  end
  local tstats = M._session_token_stats(sess)
  if tstats.pct >= 75 then
    local prefix = tstats.estimated == false and "" or "~"
    local th = auto_compact_threshold_pct()
    local hint = th and string.format(" (达 %d%% 将自动压缩)", th) or " -- 建议 N 新建 / S->f 分叉 / F 检查文件"
    return fit_width(
      string.format(" [!] 上下文已用 %d%% (%s%s/%s)%s ",
        tstats.pct, prefix, format_tok(tstats.tokens), format_tok(tstats.limit), hint),
      math.max(16, max_w - 2)
    )
  end

  local pending = {}
  local pending_seen = {}
  for _, it in ipairs(sess.context_tray or {}) do
    if it.kind ~= "file" and not sess.injected_special_set[it.label] and not pending_seen[it.label] then
      pending_seen[it.label] = true
      pending[#pending + 1] = it.label
    end
  end

  local mode_prefix = is_writable_mode(sess.mode) and ("[" .. mode_display_label(sess.mode) .. "] ") or ""
  local text
  if #sess.injected_special > 0 then
    text = " " .. mode_prefix .. "已注入上下文: " .. table.concat(sess.injected_special, " · ")
    if #pending > 0 then
      text = text .. " · 待注入: " .. table.concat(pending, " · ")
    end
    text = text .. " "
  elseif #pending > 0 then
    text = " " .. mode_prefix .. "已注入上下文: (暂无) · 待注入: " .. table.concat(pending, " · ") .. " "
  else
    text = " " .. mode_prefix .. "已注入上下文: (暂无 · 按 C 配置 Context Tray) "
  end
  return fit_width(text, math.max(16, max_w - 2))
end

local function chat_bubble_hl(mode, is_user)
  if is_user then
    return "InkstoneChatUserHeader", "InkstoneChatUserBg"
  end
  if mode == "auto" then
    return "InkstoneChatAutoAssistantHeader", "InkstoneChatAssistantBg"
  elseif mode == "agent" then
    return "InkstoneChatAgentAssistantHeader", "InkstoneChatAssistantBg"
  end
  return "InkstoneChatAssistantHeader", "InkstoneChatAssistantBg"
end

local function apply_chat_mode_chrome(sess)
  local p = "InkstoneChat" .. mode_display_label(sess and sess.mode or "ask")
  local cur_win = vim.api.nvim_get_current_win()
  local transcript_focused = (transcript_win ~= nil and cur_win == transcript_win)
  local input_focused = (input_win ~= nil and cur_win == input_win) or (not transcript_focused)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
    if ui_ok and type(ui.float_winhighlight) == "function" then
      vim.wo[transcript_win].winhighlight = ui.float_winhighlight(1, p .. "Title", { focused = transcript_focused, keep_comment = true })
    else
      local border = transcript_focused and "InkstoneFloatBorderFocus" or "FloatBorder"
      vim.wo[transcript_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:" .. border .. ",FloatTitle:" .. p .. "Title,FloatFooter:FloatFooter"
    end
  end
  if input_win and vim.api.nvim_win_is_valid(input_win) then
    if ui_ok and type(ui.float_winhighlight) == "function" then
      vim.wo[input_win].winhighlight = ui.float_winhighlight(1, p .. "Prompt", { focused = input_focused })
    else
      local border = input_focused and "InkstoneFloatBorderFocus" or "FloatBorder"
      vim.wo[input_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:" .. border .. ",FloatTitle:" .. p .. "Prompt,FloatFooter:FloatFooter"
    end
  end
end

local function update_input_chrome()
  if not input_win or not vim.api.nvim_win_is_valid(input_win) then
    return
  end
  local sess = ensure_current_session()
  local w = vim.api.nvim_win_get_width(input_win)
  last_width = w
  pcall(vim.api.nvim_win_set_config, input_win, {
    title = build_input_title(),
    title_pos = "left",
    footer = { { build_context_footer(sess, w), "FloatFooter" } },
    footer_pos = "left",
  })
end

local function render_transcript(scroll_to_end)
  local sess = ensure_current_session()
  if not transcript_buf or not vim.api.nvim_buf_is_valid(transcript_buf) then
    return
  end
  local history = sess.history
  local lines = {}
  local bubbles = {} -- { row0, col0, col1, hl }
  local win_w = (transcript_win and vim.api.nvim_win_is_valid(transcript_win))
    and vim.api.nvim_win_get_width(transcript_win)
    or last_width
    or 80
  local max_bubble_w = math.max(24, math.min(math.floor(win_w * 0.72), win_w - 6))
  if win_w < 32 then
    max_bubble_w = math.max(16, win_w - 2)
  end
  local max_code_w = math.max(max_bubble_w, win_w - 4)

  if #history == 0 then
    lines = {
      string.format("# AI Chat  —  %s (#%d)", sess.title, sess.id),
      "",
      "支持多会话管理、多轮追问、`@file` / `@diff` / `@buffers` / `@refs` / `@diagnostics` / `@tree` 引用。",
      "",
      "- 默认以 **Normal** 模式打开；按 `i` / `a` / `/` 进入输入（完整 Bash Readline 编辑，`<C-x>` 插入 `@file`）",
      "- `S` 管理全部会话（创建/切换/删除）· `N` 新建会话（保留旧会话及各自草稿）· `F` 查看当前会话已注入文件",
      "- `<Tab>` 切换历史区与输入区 · `<M-h/j/k/l>` 滚动历史 · `<CR>` / `gf` 跳转到 `path:line`",
      "- `C` 勾选注入项（Context Tray）· `M` 切换模型 · `<C-a>` 切换 Ask（只读）/ Agent（审批）/ Auto（自动放行）· `q` 隐藏",
    }
  else
    for i, turn in ipairs(history) do
      if i > 1 then
        lines[#lines + 1] = ""
      end
      if turn.role == "system" then
        local divider = "--- " .. tostring(turn.text or "") .. " ---"
        local pad_l = string.rep(" ", math.max(0, math.floor((win_w - vim.fn.strdisplaywidth(divider)) / 2)))
        local full = pad_l .. divider
        local r0 = #lines
        lines[#lines + 1] = full
        bubbles[#bubbles + 1] = { r0, #pad_l, #full, "Comment" }
      else
      local is_user = turn.role == "user"
      local header
      if is_user then
        header = "▸ You"
        if turn.tags and #turn.tags > 0 then
          header = header .. "  [" .. table.concat(turn.tags, ", ") .. "]"
        end
      else
        local label = turn.model and ("AI (" .. turn.model .. ")") or "AI"
        header = "● " .. label
      end
      local thinking_lbl = (sess.active_tool and sess.active_tool ~= "") and ("Thinking... [" .. sess.active_tool .. "]") or "Thinking..."
      local body = (turn.text and turn.text ~= "") and turn.text or (streaming and i == #history and thinking_lbl or "")
      local raw_lines = vim.split(body:gsub("\r\n", "\n"), "\n", { plain = true })

      local wrapped = {}
      local in_fence = false
      local max_content_dw = vim.fn.strdisplaywidth(header)
      for _, bl in ipairs(raw_lines) do
        local is_fence = bl:match("^%s*```") ~= nil
        local limit = (in_fence or is_fence) and (max_code_w - 2) or (max_bubble_w - 2)
        if is_fence then
          in_fence = not in_fence
        end
        for _, wl in ipairs(wrap_display_line(bl, math.max(12, limit))) do
          wrapped[#wrapped + 1] = wl
          local dw = vim.fn.strdisplaywidth(wl)
          if dw > max_content_dw then
            max_content_dw = dw
          end
        end
      end
      -- Wrap header if tags make it wider than bubble limit.
      local hdr_wrapped = wrap_display_line(header, math.max(12, max_code_w - 2))
      local min_bw = is_user and 16 or 20
      local bw = math.min(math.max(min_bw, win_w - 2), math.max(min_bw, max_content_dw + 2))
      local left_pad = is_user and string.rep(" ", math.max(0, win_w - bw - 1)) or ""
      local hdr_hl, body_hl = chat_bubble_hl(sess.mode, is_user)

      local function emit_row(content, hl_group)
        local dw = vim.fn.strdisplaywidth(content)
        local right_pad = string.rep(" ", math.max(0, (bw - 2) - dw))
        local card = " " .. content .. right_pad .. " "
        local full = left_pad .. card
        local r0 = #lines
        lines[#lines + 1] = full
        bubbles[#bubbles + 1] = { r0, #left_pad, #full, hl_group }
      end

      for _, hl_line in ipairs(hdr_wrapped) do
        emit_row(hl_line, hdr_hl)
      end
      for _, bl in ipairs(wrapped) do
        emit_row(bl, body_hl)
      end
      end
    end
  end

  vim.bo[transcript_buf].modifiable = true
  vim.api.nvim_buf_set_lines(transcript_buf, 0, -1, false, lines)
  vim.bo[transcript_buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(transcript_buf, chat_ns, 0, -1)
  for _, b in ipairs(bubbles) do
    pcall(vim.api.nvim_buf_set_extmark, transcript_buf, chat_ns, b[1], b[2], {
      end_col = b[3],
      hl_group = b[4],
      priority = 50,
    })
  end

  if transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
    pcall(vim.api.nvim_win_set_config, transcript_win, {
      title = build_header_title(),
      title_pos = "center",
    })
    if scroll_to_end and #lines > 0 then
      pcall(vim.api.nvim_win_set_cursor, transcript_win, { #lines, 0 })
    end
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(transcript_win)
    end
  end
  apply_chat_mode_chrome(sess)
  update_input_chrome()
end

function M.refresh_ui()
  if is_open() then
    render_transcript(false)
  end
end

local function restore_chat_focus(opts)
  if not is_open() then
    return false
  end
  opts = opts or {}
  if opts.prefill ~= nil then
    ensure_current_session().draft = opts.prefill
    sync_input_draft()
  end
  render_transcript(opts.scroll_to_end == true)
  if input_win and vim.api.nvim_win_is_valid(input_win) then
    vim.api.nvim_set_current_win(input_win)
    if opts.prefill ~= nil and input_buf and vim.api.nvim_buf_is_valid(input_buf) then
      local lcount = math.max(1, vim.api.nvim_buf_line_count(input_buf))
      local last_l = vim.api.nvim_buf_get_lines(input_buf, lcount - 1, lcount, false)[1] or ""
      pcall(vim.api.nvim_win_set_cursor, input_win, { lcount, #last_l })
    end
  end
  if opts.start_insert then
    if #vim.api.nvim_list_uis() > 0 then
      vim.schedule(function()
        if is_open() and input_win and vim.api.nvim_win_is_valid(input_win) and vim.api.nvim_get_current_win() == input_win then
          pcall(vim.cmd.startinsert, { bang = true })
        end
      end)
    end
  else
    pcall(vim.cmd.stopinsert)
  end
  return true
end

local function close_win_pair(restore_origin, opts)
  opts = opts or {}
  if is_closing then
    return
  end
  save_draft()
  is_closing = true
  pcall(vim.api.nvim_clear_autocmds, { group = "InkstoneAiChatPair" })
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  local tw, iw, ow = transcript_win, input_win, origin_win
  local mid = chat_modal_id
  chat_modal_id = nil
  local cur_win = vim.api.nvim_get_current_win()
  local cur_was_ours = (cur_win == tw or cur_win == iw or not vim.api.nvim_win_is_valid(cur_win))
  transcript_win = nil
  input_win = nil
  sync_runtime_state()
  if ui_ok then
    if ui.pop_modal and mid then ui.pop_modal(mid) end
    if tw then ui.close_scrollbar(tw) end
    if iw then ui.close_scrollbar(iw) end
  end
  if iw and vim.api.nvim_win_is_valid(iw) then
    pcall(vim.api.nvim_win_close, iw, true)
  end
  if tw and vim.api.nvim_win_is_valid(tw) then
    pcall(vim.api.nvim_win_close, tw, true)
  end
  if not opts.skip_stopinsert then
    pcall(vim.cmd.stopinsert)
  end
  if restore_origin and cur_was_ours and ow and vim.api.nvim_win_is_valid(ow) then
    pcall(vim.api.nvim_set_current_win, ow)
  end
  is_closing = false
end

function M.hide()
  close_win_pair(true)
end

local function scroll_transcript(delta)
  if not transcript_win or not vim.api.nvim_win_is_valid(transcript_win) or not transcript_buf then
    return
  end
  vim.api.nvim_win_call(transcript_win, function()
    local view = vim.fn.winsaveview()
    local max_l = math.max(1, vim.api.nvim_buf_line_count(transcript_buf))
    view.topline = math.max(1, math.min(max_l, view.topline + delta))
    view.lnum = math.max(1, math.min(max_l, view.lnum + delta))
    vim.fn.winrestview(view)
  end)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.update_scrollbar(transcript_win)
  end
end

--- Parse a jumpable path:line or L<line> reference from a transcript line.
---@param line_text string
---@param root string|nil
---@param fallback_bufnr integer|nil
---@return table|nil { path = string|nil, bufnr = integer|nil, line = integer }
function M._jump_ref_from_line(line_text, root, fallback_bufnr)
  if type(line_text) ~= "string" or line_text == "" then
    return nil
  end
  root = platform.normalize(root or vim.fn.getcwd())

  -- Windows drive-letter path:line
  local wpath, wlnum = line_text:match("(%a:[^%s`'\"%(%)%[%],;:]+):(%d+)")
  if wpath and wlnum then
    local norm = platform.normalize(wpath)
    if vim.fn.filereadable(norm) == 1 then
      return { path = norm, line = math.max(1, tonumber(wlnum) or 1) }
    end
  end

  -- POSIX absolute or relative path:line
  for cand, lstr in line_text:gmatch("([%w_%-%./]+):(%d+)") do
    if not cand:match("^https?$") then
      local abs
      if cand:sub(1, 1) == "/" then
        abs = platform.normalize(cand)
      else
        abs = platform.normalize(vim.fn.fnamemodify(platform.join(root, cand), ":p"))
      end
      local key = platform.path_key(abs)
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(b) then
          local name = vim.api.nvim_buf_get_name(b)
          if name ~= "" and platform.path_key(name) == key then
            return { bufnr = b, path = abs, line = math.max(1, tonumber(lstr) or 1) }
          end
        end
      end
      if vim.fn.filereadable(abs) == 1 then
        return { path = abs, line = math.max(1, tonumber(lstr) or 1) }
      end
    end
  end

  -- Fallback L<line> inside active context buffer
  local lonly = line_text:match("%f[%w]L(%d+)%f[%W]")
  if lonly and fallback_bufnr and vim.api.nvim_buf_is_valid(fallback_bufnr) then
    return { bufnr = fallback_bufnr, line = math.max(1, tonumber(lonly) or 1) }
  end
  return nil
end

local function jump_from_transcript()
  if not transcript_win or not vim.api.nvim_win_is_valid(transcript_win) then
    return
  end
  local sess = ensure_current_session()
  local line_text = vim.api.nvim_get_current_line()
  local fallback_buf = sess.active_context and sess.active_context.bufnr or nil
  local target = M._jump_ref_from_line(line_text, root_for_ctx(sess), fallback_buf)
  if not target then
    vim.notify("No readable file:line reference on current line.", vim.log.levels.INFO)
    return
  end
  M.hide()
  vim.cmd("normal! m'")
  if target.bufnr and vim.api.nvim_buf_is_valid(target.bufnr) then
    if vim.api.nvim_get_current_buf() ~= target.bufnr then
      vim.api.nvim_set_current_buf(target.bufnr)
    end
  elseif target.path then
    local cur = vim.api.nvim_buf_get_name(0)
    if cur == "" or platform.path_key(cur) ~= platform.path_key(target.path) then
      vim.cmd("edit " .. vim.fn.fnameescape(target.path))
    end
  end
  local max_l = math.max(1, vim.api.nvim_buf_line_count(0))
  pcall(vim.api.nvim_win_set_cursor, 0, { math.min(target.line, max_l), 0 })
  vim.cmd("normal! zz")
end

local function capture_context(bufnr, opts)
  local sess = ensure_current_session()
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return sess.active_context
  end
  local ft = vim.bo[bufnr].filetype
  if ft:match("^inkstone_") then
    return sess.active_context
  end
  local start_line, end_line, kind
  local total = vim.api.nvim_buf_line_count(bufnr)
  if opts and opts.start_line and opts.end_line then
    start_line = math.max(1, math.min(total, opts.start_line))
    end_line = math.max(start_line, math.min(total, opts.end_line))
    kind = "selection"
  else
    local cur_line = 1
    if vim.api.nvim_get_current_buf() == bufnr then
      cur_line = vim.api.nvim_win_get_cursor(0)[1]
    end
    local sem = ai_context.semantic_range(bufnr, cur_line)
    start_line = sem.start_line
    end_line = sem.end_line
    kind = sem.kind .. (sem.name and (":" .. sem.name) or "")
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  local root = (host and host.find_root and host.find_root(bufnr)) or platform.normalize(vim.fn.getcwd())
  local rel = path ~= "" and platform.relative_to(platform.normalize(path), root) or "[unnamed]"
  return {
    bufnr = bufnr,
    root = root,
    path = path ~= "" and platform.normalize(path) or "[unnamed]",
    rel_path = rel,
    ft = ft,
    start_line = start_line,
    end_line = end_line,
    kind = kind,
  }
end

function M.cancel(target_sess)
  local sess = target_sess or ensure_current_session()
  if not sess then
    return
  end
  local had_active = sess.streaming == true or sess.compacting == true or (tonumber(sess.in_flight_turns) or 0) > 0
  local sid = sess.acp_sid
  if had_active and sid and sess.acp_attached then
    acp.cancel(sid, { clear_queue = true })
  elseif had_active then
    telemetry_call("record_ai_call", "cancel", 0, { cancelled = true })
  end
  if sess.compacting then
    sess.compact_seq = (tonumber(sess.compact_seq) or 0) + 1
    sess.compacting = false
    local waiters = sess._compact_waiters or {}
    sess._compact_waiters = nil
    for _, w in ipairs(waiters) do
      pcall(w, false, "cancelled")
    end
  end
  if had_active then
    sess.cancel_seq = math.max(tonumber(sess.cancel_seq) or 0, tonumber(sess.turn_seq) or 0)
    in_flight_turns = math.max(0, in_flight_turns - (sess.in_flight_turns or 0))
    sess.in_flight_turns = 0
    sess.streaming = false
    sync_global_flags()
    if not streaming then
      active_sid = nil
      if host and host.set_activity then
        host.set_activity(nil)
      end
    end
    notify_statusline()
    if ensure_current_session() == sess then
      render_transcript(false)
    end
  end
end

function M.on_acp_exit()
  for _, s in ipairs(sessions) do
    -- Preserve acp_sid for seamless online session/resume on next turn!
    s.acp_attached = false
    s.streaming = false
    s.compacting = false
    s._compact_waiters = nil
    s.in_flight_turns = 0
  end
  active_sid = nil
  in_flight_turns = 0
  sync_global_flags()
  notify_statusline()
end

function M.invalidate_acp_sid(sid)
  if type(sid) ~= "string" or sid == "" then
    return false
  end
  local changed = false
  for _, s in ipairs(sessions) do
    if s.acp_sid == sid then
      s.acp_sid = nil
      s.acp_attached = false
      changed = true
    end
  end
  if changed then
    save_workspace_sessions(loaded_cwd)
  end
  return changed
end

function M.all_sids()
  local out = {}
  local seen = {}
  for _, s in ipairs(sessions) do
    if s.acp_sid and s.acp_attached == true and not seen[s.acp_sid] then
      seen[s.acp_sid] = true
      out[#out + 1] = s.acp_sid
    end
  end
  return out
end

function M.non_custom_sids()
  local out = {}
  local seen = {}
  for _, s in ipairs(sessions) do
    if not s.model_custom and s.acp_sid and s.acp_attached == true and not seen[s.acp_sid] then
      seen[s.acp_sid] = true
      out[#out + 1] = s.acp_sid
    end
  end
  return out
end

function M.sync_default_model(model_id)
  if type(model_id) ~= "string" or model_id == "" then
    return
  end
  for _, s in ipairs(sessions) do
    if not s.model_custom then
      s.model_id = model_id
    end
  end
  M.refresh_ui()
end

function M.set_session_model(model_id, cb)
  if type(model_id) ~= "string" or model_id == "" then
    if cb then cb({ code = -32602, message = "Missing model_id" }) end
    return
  end
  local sess = ensure_current_session()
  sess.model_id = model_id
  sess.model_custom = true
  sess.ctx_size = nil
  M.refresh_ui()
  if not sess.acp_sid or not sess.acp_attached then
    save_workspace_sessions(loaded_cwd or sess.cwd)
    if cb then cb(nil, model_id) end
    return
  end
  acp.set_model(sess.acp_sid, model_id, function(err)
    vim.schedule(function()
      save_workspace_sessions(loaded_cwd or sess.cwd)
      M.refresh_ui()
      if cb then cb(err, not err and model_id or nil) end
    end)
  end, { session_only = true })
end

--- Create a fresh chat session while preserving all existing sessions and history.
---@param opts table|nil { force = boolean, cwd = string|nil, quiet = boolean|nil }
---@return table session
function M.new_session(opts)
  opts = opts or {}
  save_draft()
  local cur = ensure_current_session(opts.cwd)
  if #cur.history == 0 and not opts.force then
    render_transcript(false)
    if not opts.quiet then
      vim.notify(string.format("Current AI Chat session #%d is already empty.", cur.id), vim.log.levels.INFO)
    end
    return cur
  end
  local cwd = opts.cwd or root_for_ctx(cur)
  local nsess = make_session(cwd, cur.active_context)
  sessions[#sessions + 1] = nsess
  active_idx = #sessions
  sync_runtime_state()
  save_workspace_sessions(loaded_cwd or cwd)
  sync_input_draft()
  render_transcript(false)
  if not opts.quiet then
    vim.notify(string.format("AI Chat created Session #%d (%d total; press S to switch).", nsess.id, #sessions), vim.log.levels.INFO)
  end
  return nsess
end

--- Switch active chat session by 1-based index or { id = N } without cancelling background turns (#53).
---@param idx_or_id integer|table
---@return boolean
function M.switch_session(idx_or_id)
  if #sessions == 0 then
    return false
  end
  save_draft()
  local target_idx = nil
  if type(idx_or_id) == "table" and idx_or_id.id then
    for i, s in ipairs(sessions) do
      if s.id == idx_or_id.id then
        target_idx = i
        break
      end
    end
  elseif type(idx_or_id) == "number" then
    if idx_or_id >= 1 and idx_or_id <= #sessions then
      target_idx = idx_or_id
    end
  end
  if not target_idx then
    return false
  end
  active_idx = target_idx
  local target = sessions[active_idx]
  if target and target.unread_reply then
    target.unread_reply = false
  end
  sync_global_flags()
  sync_runtime_state()
  notify_statusline()
  save_workspace_sessions(loaded_cwd)
  sync_input_draft()
  render_transcript(true)
  return true
end

function M.fork_session(idx, cb)
  save_draft()
  idx = idx or active_idx
  local src = sessions[idx]
  if not src then
    if cb then cb({ code = -32602, message = "Invalid session index" }, nil) end
    return nil
  end
  local cwd = root_for_ctx(src)
  local forked = make_session(cwd, src.active_context, src.model_id)
  forked.model_custom = src.model_custom == true
  forked.mode = normalize_chat_mode(src.mode)
  forked.rules_injected = src.rules_injected == true
  forked.ctx_used = tonumber(src.ctx_used)
  forked.ctx_size = tonumber(src.ctx_size)
  forked.compacted_upto = tonumber(src.compacted_upto) or 0
  forked.compact_summary = src.compact_summary
  forked.compact_injected = src.compact_injected == true
  forked.compact_count = tonumber(src.compact_count) or 0
  forked.last_compacted_user_turns = tonumber(src.last_compacted_user_turns) or 0
  forked.title = fit_chars(src.title .. " (fork)", 40)
  forked.history = vim.deepcopy(src.history)
  forked.injected_special = vim.deepcopy(src.injected_special or {})
  for _, tag in ipairs(forked.injected_special) do
    forked.injected_special_set[tag] = true
  end
  forked.injected_files = vim.deepcopy(src.injected_files or {})
  for _, f in ipairs(forked.injected_files) do
    forked.injected_files_map[platform.path_key(f.path)] = f
  end
  forked.context_tray = vim.deepcopy(src.context_tray or {})
  sessions[#sessions + 1] = forked
  active_idx = #sessions
  sync_runtime_state()

  local function finish_fork(err)
    save_workspace_sessions(loaded_cwd or cwd)
    if is_open() then
      sync_input_draft()
      render_transcript(true)
    end
    if err then
      vim.notify("Forked locally (ACP fork unavailable): " .. tostring(err.message or err), vim.log.levels.WARN)
    else
      vim.notify(string.format("Forked Session #%d -> #%d", src.id, forked.id), vim.log.levels.INFO)
    end
    if cb then cb(nil, forked) end
  end

  if src.acp_sid and src.acp_backend == acp.status().active_bin and acp.is_available() and acp.capabilities().fork then
    acp.fork_session(src.acp_sid, cwd, function(err, new_sid)
      vim.schedule(function()
        if not err and new_sid then
          forked.acp_sid = new_sid
          forked.acp_backend = acp.status().active_bin
          forked.acp_attached = true
          apply_session_policy(forked, new_sid)
          finish_fork(nil)
        else
          finish_fork(err)
        end
      end)
    end)
  else
    finish_fork(nil)
  end
  return forked
end

function M.import_remote_session(remote_item, cb)
  if type(remote_item) ~= "table" or not remote_item.id or remote_item.id == "" then
    if cb then cb({ code = -32602, message = "Invalid remote session" }, nil) end
    return
  end
  local bin = acp.status().active_bin
  for i, s in ipairs(sessions) do
    if s.acp_sid == remote_item.id and s.acp_backend == bin then
      M.switch_session(i)
      if cb then cb(nil, s) end
      return
    end
  end
  local cwd = remote_item.cwd or loaded_cwd or root_for_ctx()
  local replay = {}
  local cur_role = nil
  local cur_buf = {}
  local function flush_turn()
    if cur_role and #cur_buf > 0 then
      replay[#replay + 1] = {
        role = cur_role,
        text = table.concat(cur_buf, ""),
      }
    end
    cur_role = nil
    cur_buf = {}
  end

  if host and host.set_activity then host.set_activity("loading") end
  acp.load_session(remote_item.id, cwd, {
    on_chunk = function(chunk, kind)
      if chunk == "" then return end
      if kind == "user_message_chunk" then
        if cur_role ~= "user" then
          flush_turn()
          cur_role = "user"
        end
        cur_buf[#cur_buf + 1] = chunk
      elseif kind == "agent_message_chunk" then
        if cur_role ~= "assistant" then
          flush_turn()
          cur_role = "assistant"
        end
        cur_buf[#cur_buf + 1] = chunk
      end
    end,
    on_done = function(err)
      flush_turn()
      if host and host.set_activity then host.set_activity(nil) end
      vim.schedule(function()
        if err then
          vim.notify("Failed to import remote session: " .. tostring(err.message or err), vim.log.levels.ERROR)
          if cb then cb(err, nil) end
          return
        end
        local nsess = make_session(cwd, nil, acp.session_model(remote_item.id))
        nsess.acp_sid = remote_item.id
        nsess.acp_backend = acp.status().active_bin
        nsess.acp_attached = true
        nsess.rules_injected = true
        nsess.title = fit_chars(tostring(remote_item.title or remote_item.id), 40)
        nsess.history = replay
        sessions[#sessions + 1] = nsess
        active_idx = #sessions
        sync_runtime_state()
        acp.set_session_policy(remote_item.id, { allow_read_tools = true, mode = nsess.mode })
        save_workspace_sessions(loaded_cwd or cwd)
        if is_open() then
          sync_input_draft()
          render_transcript(true)
        end
        vim.notify(string.format("Imported remote session as #%d (%d msg)", nsess.id, #replay), vim.log.levels.INFO)
        if cb then cb(nil, nsess) end
      end)
    end,
  })
end

function M.delete_session(idx)
  save_draft()
  idx = idx or active_idx
  if idx < 1 or idx > #sessions then
    return false
  end
  local removed = sessions[idx]
  if removed.streaming then
    M.cancel(removed)
  end
  if removed.acp_sid and removed.acp_attached and acp.capabilities().close then
    acp.close_session(removed.acp_sid)
  end
  table.remove(sessions, idx)
  if #sessions == 0 then
    sessions[1] = make_session(removed.cwd, removed.active_context)
    active_idx = 1
  else
    if active_idx > idx then
      active_idx = active_idx - 1
    end
    active_idx = math.max(1, math.min(active_idx, #sessions))
  end
  sync_runtime_state()
  save_workspace_sessions(loaded_cwd or removed.cwd)
  if is_open() then
    sync_input_draft()
    render_transcript(true)
  end
  return true
end

local function stop_sessions_blink(ui_state)
  if ui_state and ui_state.blink_timer and not ui_state.blink_timer:is_closing() then
    pcall(function()
      ui_state.blink_timer:stop()
      ui_state.blink_timer:close()
    end)
  end
  if ui_state then
    ui_state.blink_timer = nil
  end
end

local function close_sessions_manager()
  local ui_state = sessions_ui
  if not ui_state then
    return nil
  end
  sessions_ui = nil
  stop_sessions_blink(ui_state)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    if ui.pop_modal and ui_state.modal_id then
      ui.pop_modal(ui_state.modal_id)
    end
    ui.close_scrollbar(ui_state.win)
  end
  if ui_state.win and vim.api.nvim_win_is_valid(ui_state.win) then
    pcall(vim.api.nvim_win_close, ui_state.win, true)
  end
  if ui_state.origin_win and vim.api.nvim_win_is_valid(ui_state.origin_win) then
    pcall(vim.api.nvim_set_current_win, ui_state.origin_win)
  end
  return ui_state.on_close
end

--- Rename a session and protect the custom title from first-turn overwrite (`#35`).
---@param session_id integer
---@param new_title string
---@return boolean
function M.rename_session(session_id, new_title)
  local clean = vim.trim(tostring(new_title or ""):gsub("[\r\n]+", " "))
  if clean == "" then
    return false
  end
  for _, s in ipairs(sessions) do
    if s.id == session_id then
      s.title = fit_chars(clean, 40)
      s.custom_title = true
      s.updated_at = os.time()
      if loaded_cwd then
        save_workspace_sessions(loaded_cwd)
      end
      if is_open() then
        render_transcript(false)
      end
      return true
    end
  end
  return false
end

local sess_ns = vim.api.nvim_create_namespace("InkstoneAiSessions")

local function filter_session_indices(query)
  local q = vim.trim(tostring(query or "")):lower()
  local out = {}
  for i, s in ipairs(sessions) do
    if q == "" then
      out[#out + 1] = i
    else
      local hay = string.format("#%d %s %s", s.id, s.title or "", session_model_label(s)):lower()
      if hay:find(q, 1, true) then
        out[#out + 1] = i
      end
    end
  end
  return out
end

local function render_sessions_manager(st)
  if not st or not st.buf or not vim.api.nvim_buf_is_valid(st.buf) then
    return
  end
  ensure_current_session()
  local indices = filter_session_indices(st.filter)
  st.indices = indices
  if #indices > 0 then
    st.cursor = math.max(1, math.min(st.cursor, #indices))
  else
    st.cursor = 1
  end

  local hdr = string.format("AI Chat Sessions  (%d/%d)", #indices, #sessions)
  if st.filter and st.filter ~= "" then
    hdr = hdr .. string.format("  [搜索: %s · X 清除]", st.filter)
  end
  local legend = "token使用量: [*] <40% 低   [*] 40-69% 中   [*] 70-89% 高   [*] >=90% 接近上限"
  local lines = { hdr, legend, "" }
  local hls = {}
  for _, spec in ipairs({
    { "[*] <40% 低", "InkstoneTokenLow" },
    { "[*] 40-69% 中", "InkstoneTokenMed" },
    { "[*] 70-89% 高", "InkstoneTokenHigh" },
    { "[*] >=90% 接近上限", "InkstoneTokenCritFg" },
  }) do
    local s_p, e_p = legend:find(spec[1], 1, true)
    if s_p then
      hls[#hls + 1] = { 1, s_p - 1, e_p, spec[2] }
    end
  end

  if #indices == 0 then
    lines[#lines + 1] = "  (无匹配会话 — 按 X 清除搜索)"
  else
    local rows = {}
    local has_unread_in_list = false
    local w = { id = 3, title = 10, model = 10, tok = 10, turns = 3, time = 5, tag = 5 }
    for pos, real_idx in ipairs(indices) do
      local s = sessions[real_idx]
      local turns = count_user_turns(s.history)
      local acp_tag = (s.acp_sid and s.acp_attached) and "live" or (s.acp_sid and "saved" or "new")
      local status_badge = ""
      if s.streaming or s.compacting then
        status_badge = "[...]"
      elseif s.unread_reply then
        status_badge = "[NEW]"
        has_unread_in_list = true
      end
      local tstats = M._session_token_stats(s)
      local r = {
        cur = (pos == st.cursor) and "▸" or " ",
        active = (real_idx == active_idx) and "●" or " ",
        id = "#" .. tostring(s.id),
        title = fit_chars(s.title, 30),
        model = "[" .. (is_writable_mode(s.mode) and (mode_display_label(s.mode) .. "|") or "") .. tostring(session_model_label(s)) .. "]",
        tok = string.format("%s%s(%d%%)", tstats.estimated == false and "" or "~", format_tok(tstats.tokens), tstats.pct),
        turns = tostring(turns) .. "t",
        time = s.created_at or "",
        tag = "[" .. acp_tag .. "]",
        badge = status_badge,
        hl = tstats.hl,
      }
      for _, k in ipairs({ "id", "title", "model", "tok", "turns", "time", "tag" }) do
        w[k] = math.max(w[k], vim.fn.strdisplaywidth(r[k]))
      end
      rows[#rows + 1] = r
    end
    for _, r in ipairs(rows) do
      local row_txt = table.concat({
        r.cur .. " " .. r.active .. "  " .. pad_display(r.id, w.id),
        pad_display(r.title, w.title),
        pad_display(r.model, w.model),
        pad_display(r.tok, w.tok),
        pad_display(r.turns, w.turns, true),
        pad_display(r.time, w.time),
        (r.badge ~= "" and pad_display(r.tag, w.tag) or r.tag),
      }, "  ")
      if r.badge ~= "" then
        row_txt = row_txt .. "  " .. r.badge
      end
      local r0 = #lines
      lines[#lines + 1] = row_txt
      hls[#hls + 1] = { r0, 0, #row_txt, r.hl }
      if r.badge == "[NEW]" then
        local bs, be = row_txt:find("[NEW]", 1, true)
        if bs then
          local bhl = (st.blink_on ~= false) and "InkstoneAiNotify" or "InkstoneAiNotifyDim"
          hls[#hls + 1] = { r0, bs - 1, be, bhl }
        end
      elseif r.badge == "[...]" then
        local bs, be = row_txt:find("[...]", 1, true)
        if bs then
          hls[#hls + 1] = { r0, bs - 1, be, "InkstoneChatBusy" }
        end
      end
    end

    if has_unread_in_list then
      local raw_cycles = vim.g.inkstone_notify_blink_cycles
      local cycles = (raw_cycles == nil) and 3 or (tonumber(raw_cycles) or 3)
      local max_toggles = platform.reduced_motion() and 0 or (math.max(0, math.floor(cycles)) * 2)
      if max_toggles > 0 and (st.blink_toggles or 0) < max_toggles then
        if not st.blink_timer or st.blink_timer:is_closing() then
          local blink_ms = math.max(40, tonumber(vim.g.inkstone_notify_blink_ms) or 600)
          st.blink_on = true
          st.blink_timer = vim.uv.new_timer()
          st.blink_timer:start(blink_ms, blink_ms, vim.schedule_wrap(function()
            if sessions_ui ~= st or not st.buf or not vim.api.nvim_buf_is_valid(st.buf) then
              stop_sessions_blink(st)
              return
            end
            st.blink_toggles = (st.blink_toggles or 0) + 1
            if st.blink_toggles >= max_toggles then
              st.blink_on = true
              stop_sessions_blink(st)
            else
              st.blink_on = not st.blink_on
            end
            render_sessions_manager(st)
          end))
        end
      else
        stop_sessions_blink(st)
        st.blink_on = true
      end
    else
      stop_sessions_blink(st)
      st.blink_on = true
      st.blink_toggles = 0
    end
  end
  if st.pending_delete_id then
    lines[#lines + 1] = ""
    local warn_row = #lines
    lines[#lines + 1] = string.format("[!] 再按 d 确认删除会话 #%d，按其他键取消", st.pending_delete_id)
    hls[#hls + 1] = { warn_row, 0, -1, "WarningMsg" }
  end

  local max_line_w = 0
  for i, l in ipairs(lines) do
    if i ~= 3 then
      max_line_w = math.max(max_line_w, vim.fn.strdisplaywidth(l))
    end
  end
  local max_allowed = math.max(40, math.min(132, vim.o.columns - 8))
  local min_allowed = math.min(max_allowed, 68)
  local target_w = math.max(min_allowed, math.min(max_allowed, max_line_w + 2))
  local rule_w = math.max(20, target_w - 2)
  lines[3] = string.rep("─", rule_w)

  vim.bo[st.buf].modifiable = true
  vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(st.buf, sess_ns, 0, -1)
  local ui_hl = require("inkstone.plugins.ui")
  for _, h in ipairs(hls) do
    ui_hl.add_hl(st.buf, sess_ns, h[4], h[1], h[2], h[3])
  end

  if st.win and vim.api.nvim_win_is_valid(st.win) then
    if vim.api.nvim_win_get_width(st.win) ~= target_w then
      local cur_h = vim.api.nvim_win_get_height(st.win)
      pcall(vim.api.nvim_win_set_config, st.win, {
        relative = "editor",
        width = target_w,
        height = cur_h,
        row = math.max(0, math.floor((vim.o.lines - cur_h) / 2) - 1),
        col = math.max(0, math.floor((vim.o.columns - target_w) / 2)),
      })
    end
    pcall(vim.api.nvim_win_set_cursor, st.win, { 3 + st.cursor, 0 })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(st.win)
    end
  end
end

--- Open interactive floating manager to create, switch, or delete chat sessions.
---@param opts table|nil { on_close = function|nil, reopen_chat = boolean|nil }
function M.open_sessions_manager(opts)
  opts = opts or {}
  ensure_current_session()
  close_sessions_manager()

  local origin_win = vim.api.nvim_get_current_win()
  local ui = require("inkstone.plugins.ui")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "inkstone_ai_sessions"
  vim.bo[buf].modifiable = false

  local width = math.min(132, math.max(40, math.min(76, vim.o.columns - 8)))
  local height = math.min(22, math.max(10, #sessions + 7))
  local layer = (type(ui.float_depth) == "function") and math.max(2, ui.float_depth() + 1) or 2
  local zindex = tonumber(opts.zindex) or (50 + layer * 10)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    zindex = zindex,
    title = " AI Chat Sessions ",
    title_pos = "center",
  })
  vim.wo[win].winhighlight = ui.float_winhighlight(layer, nil, { focused = true })
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = true

  local st = {
    buf = buf,
    win = win,
    origin_win = origin_win,
    cursor = active_idx,
    indices = filter_session_indices(""),
    filter = "",
    pending_delete_id = nil,
    blink_on = true,
    blink_toggles = 0,
    blink_timer = nil,
    on_close = opts.on_close,
    reopen_chat = opts.reopen_chat,
  }
  sessions_ui = st
  if type(ui.push_modal) == "function" then
    st.modal_id = ui.push_modal({ wins = { win }, primary_win = win })
  end

  local function clear_confirm()
    if st.pending_delete_id then
      st.pending_delete_id = nil
      render_sessions_manager(st)
      pcall(vim.api.nvim_echo, { { "[AI] 已取消删除确认", "Comment" } }, false, {})
    end
  end

  ui.lock_float_keys(buf, {
    mode = "strict",
    on_fallback = function()
      clear_confirm()
    end,
  })
  if type(ui.attach_panel_scroll) == "function" then
    ui.attach_panel_scroll(buf)
  end

  local function finish(do_reopen)
    local cb = close_sessions_manager()
    if cb then
      pcall(cb)
    elseif is_open() then
      restore_chat_focus({ start_insert = false, scroll_to_end = true })
    elseif do_reopen then
      M.open({ focus = "input", keep_context = true, start_insert = false })
    end
  end

  local function move(delta)
    st.pending_delete_id = nil
    local count = #(st.indices or sessions)
    if count == 0 then return end
    st.cursor = st.cursor + delta
    if st.cursor < 1 then st.cursor = count end
    if st.cursor > count then st.cursor = 1 end
    render_sessions_manager(st)
  end

  local function current_real_idx()
    return (st.indices and st.indices[st.cursor]) or nil
  end

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", function()
    if st.pending_delete_id then clear_confirm(); return end
    finish(st.reopen_chat)
  end, o)
  vim.keymap.set("n", "<Esc>", function()
    if st.pending_delete_id then clear_confirm(); return end
    finish(st.reopen_chat)
  end, o)
  vim.keymap.set("n", "<C-c>", function()
    if st.pending_delete_id then clear_confirm(); return end
    finish(st.reopen_chat)
  end, o)
  vim.keymap.set("n", "j", function() move(1) end, o)
  vim.keymap.set("n", "<Down>", function() move(1) end, o)
  vim.keymap.set("n", "<C-n>", function() move(1) end, o)
  vim.keymap.set("n", "k", function() move(-1) end, o)
  vim.keymap.set("n", "<Up>", function() move(-1) end, o)
  vim.keymap.set("n", "<C-p>", function() move(-1) end, o)
  vim.keymap.set("n", "<CR>", function()
    if st.pending_delete_id then clear_confirm(); return end
    local ridx = current_real_idx()
    if ridx then
      M.switch_session(ridx)
      finish(true)
    end
  end, o)
  vim.keymap.set("n", "r", function()
    if st.pending_delete_id then clear_confirm(); return end
    local ridx = current_real_idx()
    local target = ridx and sessions[ridx]
    if not target then return end
    vim.ui.input({ prompt = string.format("Rename session #%d: ", target.id), default = target.title }, function(new_name)
      if new_name and vim.trim(new_name) ~= "" then
        M.rename_session(target.id, new_name)
      end
      render_sessions_manager(st)
    end)
  end, o)
  vim.keymap.set("n", "/", function()
    if st.pending_delete_id then clear_confirm(); return end
    vim.ui.input({ prompt = "Filter sessions: ", default = st.filter or "" }, function(q)
      if q ~= nil then
        st.filter = vim.trim(q)
        st.cursor = 1
      end
      render_sessions_manager(st)
    end)
  end, o)
  vim.keymap.set("n", "X", function()
    st.pending_delete_id = nil
    st.filter = ""
    st.cursor = 1
    render_sessions_manager(st)
  end, o)
  vim.keymap.set("n", "n", function()
    if st.pending_delete_id then clear_confirm(); return end
    M.new_session({ force = true })
    finish(true)
  end, o)
  vim.keymap.set("n", "N", function()
    if st.pending_delete_id then clear_confirm(); return end
    M.new_session({ force = true })
    finish(true)
  end, o)
  vim.keymap.set("n", "f", function()
    if st.pending_delete_id then clear_confirm(); return end
    local ridx = current_real_idx()
    if ridx then
      M.fork_session(ridx, function()
        finish(true)
      end)
    end
  end, o)
  vim.keymap.set("n", "L", function()
    if st.pending_delete_id then clear_confirm(); return end
    local cwd = loaded_cwd or root_for_ctx()
    close_sessions_manager()
    local picker = require("inkstone.plugins.picker")
    local pstate = picker.open({
      title = "Import Remote ACP Sessions",
      preview = false,
      items = {},
      loading = true,
      on_choice = function(choice)
        M.import_remote_session(choice.remote, function()
          if not restore_chat_focus({ start_insert = false, scroll_to_end = true }) then
            M.open({ focus = "input", keep_context = true, start_insert = false })
          end
        end)
      end,
      on_cancel = function()
        M.open_sessions_manager({ reopen_chat = st.reopen_chat, on_close = st.on_close })
      end,
    })
    acp.list_sessions(cwd, function(err, list)
      vim.schedule(function()
        if err then
          vim.notify("Failed to list remote sessions: " .. tostring(err.message or err), vim.log.levels.ERROR)
          if picker._active() == pstate then picker.close() end
          return
        end
        local items = {}
        for _, r in ipairs(list or {}) do
          items[#items + 1] = {
            remote = r,
            display = string.format("%s  %s  (%s)", padded(r.title, 32), tostring(r.updated_at or ""), r.id:sub(1, 8)),
          }
        end
        if picker._active() == pstate then
          picker.set_items(pstate, items)
        end
      end)
    end)
  end, o)
  vim.b[buf].inkstone_status_hints = {
    label = "AI Sessions",
    normal = {
      { "<CR>", "切换" },
      { "n/N", "新建" },
      { "r", "改名" },
      { "f", "分叉" },
      { "d", "删除" },
      { "/", "筛选" },
      { "q", "关" },
    },
  }
  vim.keymap.set("n", "d", function()
    local ridx = current_real_idx()
    local target = ridx and sessions[ridx]
    if not target then return end
    local ui = require("inkstone.plugins.ui")
    ui.confirm(string.format("删除会话 #%d (%s)？", target.id, target.title), {
      confirm_label = "确认删除",
      cancel_label = "取消",
      confirm_msg = string.format("[AI] 已删除会话 #%d (%s)", target.id, target.title),
      cancel_msg = "[AI] 已取消删除会话",
      danger = true,
    }, function(confirmed)
      if confirmed then
        M.delete_session(ridx)
        render_sessions_manager(st)
      end
    end)
  end, o)
  vim.keymap.set("n", "D", function()
    local ridx = current_real_idx()
    local target = ridx and sessions[ridx]
    if not target then return end
    local ui = require("inkstone.plugins.ui")
    ui.confirm(string.format("删除会话 #%d (%s)？", target.id, target.title), {
      confirm_label = "确认删除",
      cancel_label = "取消",
      confirm_msg = string.format("[AI] 已删除会话 #%d (%s)", target.id, target.title),
      cancel_msg = "[AI] 已取消删除会话",
      danger = true,
    }, function(confirmed)
      if confirmed then
        M.delete_session(ridx)
        render_sessions_manager(st)
      end
    end)
  end, o)

  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if sessions_ui == st then
        vim.schedule(function()
          if sessions_ui == st then
            close_sessions_manager()
          end
        end)
      end
    end,
  })

  render_sessions_manager(st)
  return st
end

local function close_files_viewer()
  local ui_state = files_ui
  if not ui_state then
    return nil
  end
  files_ui = nil
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    if ui.pop_modal and ui_state.modal_id then
      ui.pop_modal(ui_state.modal_id)
    end
    ui.close_scrollbar(ui_state.win)
  end
  if ui_state.win and vim.api.nvim_win_is_valid(ui_state.win) then
    pcall(vim.api.nvim_win_close, ui_state.win, true)
  end
  if ui_state.origin_win and vim.api.nvim_win_is_valid(ui_state.origin_win) then
    pcall(vim.api.nvim_set_current_win, ui_state.origin_win)
  end
  return ui_state.on_close
end

local function render_files_viewer(st)
  if not st or not st.buf or not vim.api.nvim_buf_is_valid(st.buf) then
    return
  end
  local sess = ensure_current_session()
  if prune_injected_files_after_turn(sess, count_user_turns(sess.history)) then
    save_workspace_sessions(loaded_cwd or sess.cwd)
  end
  local items = sess.injected_files or {}
  local total_chars = 0
  for _, it in ipairs(items) do
    total_chars = total_chars + (tonumber(it.chars) or 0)
  end
  local total_tok = ai_context.estimate_tokens(total_chars)
  local ui_f = require("inkstone.plugins.ui")
  local div_w = (st.win and vim.api.nvim_win_is_valid(st.win)) and (vim.api.nvim_win_get_width(st.win) - 2) or 76
  local lines = {
    string.format("AI Chat #%d - 共 %d 个文件 | 合计 ~%s tokens", sess.id, #items, format_tok(total_tok)),
    ui_f.divider(div_w),
  }
  if #items == 0 then
    lines[#lines + 1] = "  （当前会话尚未注入任何文件；在输入框按 <C-x> 可插入 @file）"
    st.cursor = 1
  else
    st.cursor = math.max(1, math.min(st.cursor, #items))
    for i, it in ipairs(items) do
      local cur_mark = (i == st.cursor) and "▸" or " "
      local turn_strs = {}
      for _, tn in ipairs(it.turns or {}) do
        turn_strs[#turn_strs + 1] = "#" .. tostring(tn)
      end
      local turns_label = #turn_strs > 0 and ("turns: " .. table.concat(turn_strs, ",")) or ""
      local src_label = string.format("[%s %s]", it.source or "@file", it.range or "full")
      local tok_label = string.format("~%d tok", ai_context.estimate_tokens(it.chars or 0))
      lines[#lines + 1] = string.format(
        "%s %2d. %s %s %s %s",
        cur_mark, i, padded(it.rel or it.path, 30), padded(src_label, 18), padded(tok_label, 8), turns_label
      )
    end
  end
  vim.bo[st.buf].modifiable = true
  vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false

  local files_ns = vim.api.nvim_create_namespace("InkstoneAiFiles")
  vim.api.nvim_buf_clear_namespace(st.buf, files_ns, 0, -1)
  ui_f.add_hl(st.buf, files_ns, "Title", 0, 0, -1)
  ui_f.add_hl(st.buf, files_ns, "FloatBorder", 1, 0, -1)
  if #items == 0 then
    ui_f.add_hl(st.buf, files_ns, "InkstoneFeedbackMuted", 2, 0, -1)
  else
    for i = 1, #items do
      local r0 = 1 + i
      local line = lines[r0 + 1] or ""
      if i == st.cursor then
        ui_f.add_hl(st.buf, files_ns, "Special", r0, 0, #"▸")
      end
      local ns_s, ns_e = line:find("%d+%.")
      if ns_s then ui_f.add_hl(st.buf, files_ns, "InkstoneFeedbackMuted", r0, ns_s - 1, ns_e) end
      local ss, se = line:find("%[[^%]]+%]")
      if ss then ui_f.add_hl(st.buf, files_ns, "InkstoneOrgDate", r0, ss - 1, se) end
      local ts, te = line:find("~%d+ tok")
      if ts then ui_f.add_hl(st.buf, files_ns, "InkstoneFeedbackDetail", r0, ts - 1, te) end
      local tr_s = line:find("turns:", 1, true)
      if tr_s then ui_f.add_hl(st.buf, files_ns, "InkstoneFeedbackMuted", r0, tr_s - 1, -1) end
    end
  end

  if st.win and vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_set_config, st.win, {
      title = string.format(" AI Chat #%d — 已注入文件 (%d) ", sess.id, #items),
      title_pos = "center",
    })
    local row = (#items > 0) and (2 + st.cursor) or 3
    pcall(vim.api.nvim_win_set_cursor, st.win, { row, 0 })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(st.win)
    end
  end
end

--- Open floating viewer listing all files injected into the active chat session.
---@param opts table|nil { reopen_chat = boolean|nil, on_close = function|nil }
function M.open_files_viewer(opts)
  opts = opts or {}
  local sess = ensure_current_session()
  close_files_viewer()

  local origin_win = vim.api.nvim_get_current_win()
  local ui = require("inkstone.plugins.ui")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "inkstone_ai_files"
  vim.bo[buf].modifiable = false

  local items = sess.injected_files or {}
  local width = math.min(92, math.max(64, vim.o.columns - 8))
  local height = math.min(20, math.max(8, #items + 5))
  local layer = (type(ui.float_depth) == "function") and math.max(2, ui.float_depth() + 1) or 2
  local zindex = tonumber(opts.zindex) or (50 + layer * 10)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    zindex = zindex,
    title = string.format(" AI Chat #%d — 已注入文件 (%d) ", sess.id, #items),
    title_pos = "center",
  })
  vim.wo[win].winhighlight = ui.float_winhighlight(layer, nil, { focused = true })
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = true

  local st = {
    buf = buf,
    win = win,
    origin_win = origin_win,
    cursor = 1,
    reopen_chat = opts.reopen_chat,
    on_close = opts.on_close,
  }
  files_ui = st

  if type(ui.push_modal) == "function" then
    st.modal_id = ui.push_modal({ wins = { win }, primary_win = win })
  end
  ui.lock_float_keys(buf, { mode = "strict" })
  if type(ui.attach_panel_scroll) == "function" then
    ui.attach_panel_scroll(buf)
  end

  local function finish(do_reopen)
    local cb = close_files_viewer()
    if cb then
      pcall(cb)
    elseif is_open() then
      restore_chat_focus({ start_insert = false })
    elseif do_reopen then
      M.open({ focus = "input", keep_context = true, start_insert = false })
    end
  end

  local function move(delta)
    local cur_items = ensure_current_session().injected_files or {}
    if #cur_items == 0 then return end
    st.cursor = st.cursor + delta
    if st.cursor < 1 then st.cursor = #cur_items end
    if st.cursor > #cur_items then st.cursor = 1 end
    render_files_viewer(st)
  end

  local function jump_selected()
    local cur_items = ensure_current_session().injected_files or {}
    local target = cur_items[st.cursor]
    if not target or not target.path or target.path == "" then
      return
    end
    close_files_viewer()
    if is_open() then
      close_win_pair(true)
    end
    vim.cmd("normal! m'")
    local key = platform.path_key(target.path)
    local found_buf = nil
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) then
        local name = vim.api.nvim_buf_get_name(b)
        if name ~= "" and platform.path_key(name) == key then
          found_buf = b
          break
        end
      end
    end
    if found_buf then
      if vim.api.nvim_get_current_buf() ~= found_buf then
        vim.api.nvim_set_current_buf(found_buf)
      end
    elseif vim.fn.filereadable(target.path) == 1 then
      vim.cmd("edit " .. vim.fn.fnameescape(target.path))
    else
      vim.notify("File not readable: " .. tostring(target.path), vim.log.levels.WARN)
      return
    end
    local max_l = math.max(1, vim.api.nvim_buf_line_count(0))
    pcall(vim.api.nvim_win_set_cursor, 0, { math.min(target.start_line or 1, max_l), 0 })
    vim.cmd("normal! zz")
  end

  local function remove_selected()
    local cur_sess = ensure_current_session()
    local cur_items = cur_sess.injected_files or {}
    local target = cur_items[st.cursor]
    if not target then
      return
    end
    local key = target.path and platform.path_key(target.path) or nil
    table.remove(cur_items, st.cursor)
    if key and cur_sess.injected_files_map then
      cur_sess.injected_files_map[key] = nil
    end
    if key and type(cur_sess.context_tray) == "table" then
      local kept_tray = {}
      for _, ti in ipairs(cur_sess.context_tray) do
        local ti_key = (ti.kind == "file" and type(ti.path) == "string") and platform.path_key(ti.path) or nil
        if not (ti_key and ti_key == key) then
          kept_tray[#kept_tray + 1] = ti
        end
      end
      cur_sess.context_tray = kept_tray
    end
    if st.cursor > #cur_items then
      st.cursor = math.max(1, #cur_items)
    end
    cur_sess.updated_at = os.time()
    save_workspace_sessions(loaded_cwd or cur_sess.cwd)
    render_files_viewer(st)
    if is_open() then
      render_transcript(false)
    end
  end

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", function() finish(st.reopen_chat) end, o)
  vim.keymap.set("n", "<Esc>", function() finish(st.reopen_chat) end, o)
  vim.keymap.set("n", "<C-c>", function() finish(st.reopen_chat) end, o)
  vim.keymap.set("n", "j", function() move(1) end, o)
  vim.keymap.set("n", "<Down>", function() move(1) end, o)
  vim.keymap.set("n", "<C-n>", function() move(1) end, o)
  vim.keymap.set("n", "k", function() move(-1) end, o)
  vim.keymap.set("n", "<Up>", function() move(-1) end, o)
  vim.keymap.set("n", "<C-p>", function() move(-1) end, o)
  local function confirm_remove()
    local session = ensure_current_session()
    local target = (session.injected_files or {})[st.cursor]
    if not target then return end
    local label = target.rel or target.path or "(file)"
    require("inkstone.plugins.ui").confirm(string.format("从当前会话移除已附加文件「%s」？", label), {
      confirm_label = "确认移除",
      cancel_label = "取消",
      cancel_msg = "[AI] 已取消移除文件",
      danger = true,
    }, function(confirmed)
      if confirmed and files_ui == st and session == ensure_current_session() and session.injected_files[st.cursor] == target then
        remove_selected()
      end
    end)
  end
  vim.keymap.set("n", "d", confirm_remove, o)
  vim.keymap.set("n", "<Del>", confirm_remove, o)
  vim.keymap.set("n", "<CR>", jump_selected, o)

  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if files_ui == st then
        vim.schedule(function()
          if files_ui == st then
            close_files_viewer()
          end
        end)
      end
    end,
  })

  render_files_viewer(st)
  return st
end

local function should_auto_compact(sess)
  local th = auto_compact_threshold_pct()
  if not th or not sess or sess.compacting then
    return false
  end
  local uturns = count_user_turns(sess.history)
  if uturns < 1 or uturns <= (tonumber(sess.last_compacted_user_turns) or 0) then
    return false
  end
  return M._session_token_stats(sess).pct >= th
end

--- Compact a chat session either via native ACP `/compact` or by rotating to a fresh session with a summary.
---@param target_sess table|nil
---@param opts table|nil
---@param cb function|nil fun(ok: boolean, mode: string)
function M.compact_session(target_sess, opts, cb)
  target_sess = target_sess or ensure_current_session()
  opts = opts or {}
  if not target_sess then
    if cb then pcall(cb, false, "missing") end
    return false
  end
  if target_sess.compacting then
    if cb then
      target_sess._compact_waiters = target_sess._compact_waiters or {}
      target_sess._compact_waiters[#target_sess._compact_waiters + 1] = cb
    end
    return true
  end
  local compact_upto = math.max(0, math.min(#target_sess.history, tonumber(opts.compact_upto) or #target_sess.history))
  local before_stats = opts.before_stats or M._session_token_stats(target_sess)
  local before_used = target_sess.ctx_used
  target_sess.compacting = true
  target_sess.compact_seq = (tonumber(target_sess.compact_seq) or 0) + 1
  local my_cseq = target_sess.compact_seq
  target_sess._compact_waiters = {}
  sync_global_flags()
  notify_statusline()
  if sessions_ui then render_sessions_manager(sessions_ui) end
  if is_open() and ensure_current_session() == target_sess then render_transcript(false) end

  local function is_stale()
    return target_sess.compact_seq ~= my_cseq or not session_exists(target_sess)
  end

  local finished = false
  local function finish_compact(ok, mode, summary_text, used_after_native)
    if finished then
      return
    end
    finished = true
    target_sess.compacting = false
    local waiters = target_sess._compact_waiters or {}
    target_sess._compact_waiters = nil
    if ok and session_exists(target_sess) then
      local user_turns = count_user_turns(target_sess.history, compact_upto)
      target_sess.compacted_upto = math.max(tonumber(target_sess.compacted_upto) or 0, compact_upto)
      target_sess.compact_count = (tonumber(target_sess.compact_count) or 0) + 1
      target_sess.last_compacted_user_turns = math.max(tonumber(target_sess.last_compacted_user_turns) or 0, user_turns)
      target_sess.updated_at = os.time()
      local fallback_recap = build_compact_recap(target_sess, compact_upto)
      local clean_sum = (type(summary_text) == "string" and vim.trim(summary_text) ~= "")
        and ai_context.clamp_text(vim.trim(summary_text), 6000)
        or fallback_recap
      if mode == "native" then
        target_sess.compact_summary = clean_sum
        target_sess.compact_injected = true
        if used_after_native == nil or (before_used ~= nil and used_after_native >= before_used) then
          target_sess.ctx_used = nil
        end
      else
        local old_sid = target_sess.acp_sid
        if old_sid and target_sess.acp_attached and acp.capabilities().close then
          pcall(acp.close_session, old_sid)
        end
        target_sess.acp_sid = nil
        target_sess.acp_attached = false
        target_sess.rules_injected = false
        target_sess.org_hash = nil
        target_sess.ctx_used = nil
        target_sess.compact_summary = clean_sum
        target_sess.compact_injected = false
      end
      local after_stats = M._session_token_stats(target_sess)
      local notice = string.format(
        "已自动压缩上下文 (%s %d%% -> %s %d%%, #%d)",
        format_tok(before_stats.tokens), before_stats.pct,
        format_tok(after_stats.tokens), after_stats.pct,
        target_sess.compact_count
      )
      if not opts.suppress_notice then
        local ins_at = opts.insert_notice_at
          and math.max(1, math.min(#target_sess.history + 1, opts.insert_notice_at))
          or (#target_sess.history + 1)
        table.insert(target_sess.history, ins_at, { role = "system", text = notice })
        if ins_at <= target_sess.compacted_upto + 1 then
          target_sess.compacted_upto = target_sess.compacted_upto + 1
        end
      end
      save_workspace_sessions(loaded_cwd or target_sess.cwd)
      vim.notify(string.format("[AI Chat #%d] %s", target_sess.id, notice), vim.log.levels.INFO)
    end
    sync_global_flags()
    notify_statusline()
    vim.schedule(function()
      if sessions_ui then render_sessions_manager(sessions_ui) end
      if is_open() and ensure_current_session() == target_sess then
        render_transcript(false)
      end
    end)
    if cb then pcall(cb, ok, mode) end
    for _, w in ipairs(waiters) do
      pcall(w, ok, mode)
    end
  end

  local function run_rotate_fallback()
    if is_stale() then
      finish_compact(false, "cancelled")
      return
    end
    if not opts.force_rotate and target_sess.acp_sid and target_sess.acp_attached and acp.is_available() then
      local sum_prompt = "请用简洁的中文（或原对话语言）总结到目前为止的对话上下文（不超过 600 字），保留关键结论、已做决策、涉及的 path:line 文件位置和未完成事项，不要调用任何工具。"
      acp.prompt(target_sess.acp_sid, sum_prompt, {
        on_done = function(serr, full_text, res)
          if is_stale() or (type(res) == "table" and res.stopReason == "cancelled") then
            finish_compact(false, "cancelled")
            return
          end
          if not serr and type(full_text) == "string" and vim.trim(full_text) ~= "" then
            finish_compact(true, "rotate", full_text)
          else
            finish_compact(true, "local", build_compact_recap(target_sess, compact_upto))
          end
        end,
      })
    else
      local recap = build_compact_recap(target_sess, compact_upto)
      vim.schedule(function()
        if is_stale() then
          finish_compact(false, "cancelled")
        else
          finish_compact(true, "local", recap)
        end
      end)
    end
  end

  if not opts.force_rotate
    and target_sess.acp_sid
    and target_sess.acp_attached
    and acp.session_has_command
    and acp.session_has_command(target_sess.acp_sid, "compact") then
    local sid = target_sess.acp_sid
    local acc = ""
    acp.prompt(sid, "/compact", {
      label = "AI Chat",
      on_chunk = function(chunk, kind, upd)
        if is_stale() then return end
        if kind == "usage_update" then
          sync_session_ctx_usage(target_sess, sid, upd)
          return
        end
        if kind == "agent_message_chunk" and chunk ~= "" then
          acc = acc .. chunk
        end
      end,
      on_done = function(perr, full_text, res)
        if is_stale() or (type(res) == "table" and res.stopReason == "cancelled") then
          finish_compact(false, "cancelled")
          return
        end
        if perr then
          run_rotate_fallback()
          return
        end
        sync_session_ctx_usage(target_sess, sid, nil)
        local after_used = target_sess.ctx_used
        local th = auto_compact_threshold_pct() or DEFAULT_AUTO_COMPACT_PCT
        if after_used ~= nil and M._session_token_stats(target_sess).pct >= th then
          run_rotate_fallback()
          return
        end
        finish_compact(true, "native", (acc ~= "" and acc or full_text), after_used)
      end,
    })
  else
    run_rotate_fallback()
  end
  return true
end

function M.send(question, opts)
  opts = opts or {}
  if type(question) ~= "string" or vim.trim(question) == "" then
    return
  end
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  if not is_open() then
    M.open(opts)
  end

  local sess = ensure_current_session()
  local target_sess = sess
  if target_sess.compacting or (not opts._skip_pre_compact and should_auto_compact(target_sess)) then
    local base_cancel = tonumber(target_sess.cancel_seq) or 0
    M.compact_session(target_sess, { auto = true }, function(_, mode)
      if mode == "cancelled" or (tonumber(target_sess.cancel_seq) or 0) > base_cancel or not session_exists(target_sess) then
        if session_exists(target_sess) and (target_sess.draft or "") == "" then
          target_sess.draft = question
          if is_open() and ensure_current_session() == target_sess then
            sync_input_draft()
          end
        end
        return
      end
      local retry_opts = vim.tbl_extend("force", opts, { _skip_pre_compact = true })
      M.send(question, retry_opts)
    end)
    return
  end
  target_sess.turn_seq = (tonumber(target_sess.turn_seq) or 0) + 1
  local my_seq = target_sess.turn_seq
  local req_start_hr = vim.uv.hrtime()
  local telemetry_recorded = false
  local turn_finished = false
  target_sess.in_flight_turns = (tonumber(target_sess.in_flight_turns) or 0) + 1
  target_sess.streaming = true
  target_sess.unread_reply = false
  in_flight_turns = in_flight_turns + 1
  sync_global_flags()
  notify_statusline()

  local function record_chat_telemetry(tel_opts)
    if telemetry_recorded then
      return
    end
    telemetry_recorded = true
    local elapsed_ms = (vim.uv.hrtime() - req_start_hr) / 1e6
    local payload = vim.deepcopy(tel_opts or {})
    local ok_ts, tstats = pcall(M._session_token_stats, target_sess)
    if ok_ts and type(tstats) == "table" then
      payload.chat_ctx_tokens = tstats.tokens
      payload.chat_ctx_limit = tstats.limit
      payload.chat_ctx_pct = tstats.pct
      payload.chat_turns = math.floor(#(target_sess.history or {}) / 2)
    end
    telemetry_call("record_ai_call", "chat", elapsed_ms, payload)
  end

  local function finish_turn()
    if turn_finished then
      return
    end
    turn_finished = true
    if my_seq > (target_sess.cancel_seq or 0) then
      in_flight_turns = math.max(0, in_flight_turns - 1)
      target_sess.in_flight_turns = math.max(0, (tonumber(target_sess.in_flight_turns) or 0) - 1)
    end
    if target_sess.in_flight_turns == 0 then
      target_sess.streaming = false
    end
    sync_global_flags()
    if not streaming then
      active_sid = nil
    end
    notify_statusline()
  end

  local ctx = sess.active_context
  local root = root_for_ctx(sess)
  local parsed = ai_context.parse_mentions(question, root)
  local already_injected = sess.acp_sid ~= nil and sess.rules_injected == true and sess.acp_backend == acp.status().active_bin
  local is_first_turn = #sess.history == 0

  if is_first_turn and not sess.custom_title then
    local clean_title = vim.trim(question:gsub("[\r\n]+", " "))
    sess.title = fit_chars(clean_title, 40)
  end

  -- Only record code/file tags in the conversation turn itself; non-file special
  -- context (Rules/RepoMap/LSP/@diff/@buffers/@tree/...) is shown in the bottom footer.
  local file_tags = {}
  local file_tag_seen = {}
  local function push_file_tag(tag)
    if tag and not file_tag_seen[tag] then
      file_tag_seen[tag] = true
      file_tags[#file_tags + 1] = tag
    end
  end
  if ctx and ctx.rel_path and is_first_turn then
    push_file_tag(string.format("%s:%d-%d", ctx.rel_path, ctx.start_line, ctx.end_line))
  end
  for _, it in ipairs(parsed.items) do
    if it.kind == "file" then
      push_file_tag(it.label)
    end
  end
  for _, it in ipairs(target_sess.context_tray or {}) do
    if it.kind == "file" then
      push_file_tag(it.label)
    end
  end

  sess.history[#sess.history + 1] = {
    role = "user",
    text = question,
    tags = file_tags,
  }
  local model_label = session_model_label(sess)
  sess.history[#sess.history + 1] = {
    role = "assistant",
    text = "",
    model = model_label,
  }
  local reply_idx = #sess.history
  local reply = sess.history[reply_idx]
  local function resolve_reply_idx()
    for i = #target_sess.history, 1, -1 do
      if target_sess.history[i] == reply then
        return i
      end
    end
    return nil
  end
  local function obsolete()
    local cur_ridx = resolve_reply_idx()
    if cur_ridx and my_seq > (target_sess.cancel_seq or 0) then
      reply_idx = cur_ridx
      return false
    end
    if reply.text == "" then reply.text = "(已取消)" end
    finish_turn()
    record_chat_telemetry({ cancelled = true })
    return true
  end
  local turn_num = count_user_turns(sess.history)
  render_transcript(true)

  local cur_org = ai_context.org_context(root, { max_chars = tonumber(vim.g.inkstone_ai_org_max_chars) or 3000 })
  local need_org = cur_org.text ~= nil and ((not already_injected) or (sess.org_hash ~= cur_org.hash))

  ai_context.build_bundle({
    bufnr = ctx and ctx.bufnr or nil,
    root = root,
    start_line = ctx and ctx.start_line or 1,
    end_line = ctx and ctx.end_line or 1,
    mode = "ask",
    extra_mentions = parsed.items,
    include_tray = true,
    tray_items = target_sess.context_tray,
    include_rules = not already_injected,
    include_org = need_org,
    include_repo_map = not already_injected,
    include_lsp = is_first_turn or #parsed.items > 0,
    include_header = is_first_turn,
    diag_ns = host and host.diag_ns or nil,
  }, function(bundle)
    if obsolete() then return end
    if bundle and bundle.org_hash then target_sess.org_hash = bundle.org_hash end
    if bundle and bundle.special_injected then
      record_special_context(target_sess, bundle.special_injected)
    end
    if bundle and bundle.injected_files then
      for _, f in ipairs(bundle.injected_files) do
        record_injected_file(target_sess, {
          path = f.path,
          rel = f.rel,
          range = "full",
          start_line = 1,
          source = "@file",
          turn = turn_num,
          chars = f.chars,
        })
      end
    end
    local parts = is_writable_mode(target_sess.mode)
      and {
        target_sess.mode == "auto"
          and "You are a senior software engineer inside Neovim working in Agent (Auto) mode for the current project."
          or "You are a senior software engineer inside Neovim working in Agent mode for the current project.",
        "You may inspect files, create or edit files inside the project root, and run relevant commands/tests when requested by the user. Keep all modifications inside the project root.",
        "Answer concisely in Chinese and cite `path:line` locations when relevant.",
        "",
        "Question: " .. question,
      }
      or {
        "You are a senior software engineer inside Neovim. Answer concisely in Chinese.",
        "You may use read-only file/search tools to inspect related code when helpful, but do NOT edit files or run mutating commands.",
        "When citing code locations, prefer `path:line` format so the user can jump directly.",
        "",
        "Question: " .. question,
      }
    if bundle and bundle.text ~= "" then
      parts[#parts + 1] = "\n--- Context Bundle ---\n" .. bundle.text
    end
    if ctx and ctx.bufnr and vim.api.nvim_buf_is_valid(ctx.bufnr) and (is_first_turn or opts.force_code_context) then
      local lines = vim.api.nvim_buf_get_lines(ctx.bufnr, ctx.start_line - 1, ctx.end_line, false)
      local numbered = {}
      for i, l in ipairs(lines) do
        numbered[i] = string.format("%4d | %s", ctx.start_line + i - 1, l)
      end
      local code_block = table.concat(numbered, "\n")
      record_injected_file(target_sess, {
        path = ctx.path,
        rel = ctx.rel_path,
        range = string.format("L%d-L%d", ctx.start_line, ctx.end_line),
        start_line = ctx.start_line,
        source = "active",
        turn = turn_num,
        chars = #code_block,
      })
      parts[#parts + 1] = string.format(
        "\nActive Code (%s:%d-%d, scope=%s):\n```%s\n%s\n```",
        ctx.path, ctx.start_line, ctx.end_line, ctx.kind or "window", ctx.ft or "", code_block
      )
    end
    local prompt = table.concat(parts, "\n")

    local function run_on_sid(sid, recap_text, is_retry)
      active_sid = sid
      target_sess.acp_sid = sid
      local bin = acp.status().active_bin
      if target_sess.acp_backend and target_sess.acp_backend ~= bin then
        target_sess.model_id, target_sess.model_custom = nil, false
      end
      target_sess.acp_backend = bin
      target_sess.acp_attached = true
      if not target_sess.model_custom then
        target_sess.model_id = acp.session_model(sid) or target_sess.model_id
      end
      target_sess.rules_injected = true
      target_sess.updated_at = os.time()
      apply_session_policy(target_sess, sid)
      local used_compact_pre = false
      if not recap_text or recap_text == "" then
        local pre = pending_compact_preamble(target_sess)
        if pre then
          recap_text = pre
          used_compact_pre = true
        end
      elseif target_sess.compact_summary and not target_sess.compact_injected
        and recap_text:find("Compacted conversation summary", 1, true) then
        used_compact_pre = true
      end
      local final_prompt = (recap_text and recap_text ~= "") and (recap_text .. "\n\n" .. prompt) or prompt
      if used_compact_pre then
        target_sess.compact_injected = true
      end
      local acc = ""
      acp.prompt(sid, final_prompt, {
        label = "AI Chat",
        on_chunk = function(chunk, kind, upd)
          if obsolete() then return end
          if kind == "usage_update" then
            if sync_session_ctx_usage(target_sess, sid, upd) then
              vim.schedule(function()
                if is_open() and ensure_current_session() == target_sess then
                  render_transcript(false)
                end
              end)
            end
            return
          end
          if kind == "tool_call" and type(upd) == "table" then
            local tkind = type(upd.kind) == "string" and upd.kind or "tool"
            local ttitle = type(upd.title) == "string" and upd.title or ""
            target_sess.active_tool = ttitle ~= "" and (tkind .. ": " .. ttitle) or tkind
            vim.schedule(function()
              if is_open() and ensure_current_session() == target_sess then
                render_transcript(false)
              end
            end)
            return
          end
          if kind == "tool_call_update" and type(upd) == "table" then
            if upd.status == "completed" or upd.status == "failed" then
              target_sess.active_tool = nil
              if is_writable_mode(target_sess.mode) then
                vim.schedule(function()
                  refresh_workspace_buffers(root)
                end)
              end
            end
            return
          end
          if kind ~= "agent_message_chunk" or chunk == "" then
            return
          end
          acc = acc .. chunk
          if target_sess.history[reply_idx] then
            target_sess.history[reply_idx].text = acc
          end
          vim.schedule(function()
            if ensure_current_session() == target_sess then
              render_transcript(true)
            end
          end)
        end,
        on_done = function(perr, full_text, res, metrics)
          if obsolete() then return end
          local is_cancelled = (my_seq <= (tonumber(target_sess.cancel_seq) or 0)) or (type(res) == "table" and res.stopReason == "cancelled")
          if not is_cancelled and perr and not is_retry and is_context_limit_error(perr) then
            reply.text = "上下文超限，正在自动压缩会话并重试..."
            vim.schedule(function()
              if ensure_current_session() == target_sess then
                render_transcript(true)
              end
            end)
            local cur_ridx = resolve_reply_idx() or reply_idx
            local user_idx = math.max(1, cur_ridx - 1)
            M.compact_session(target_sess, {
              auto = true,
              force_rotate = true,
              compact_upto = math.max(0, user_idx - 1),
              insert_notice_at = user_idx,
            }, function(_, cmode)
              if obsolete() then return end
              if cmode == "cancelled" then
                finish_turn()
                record_chat_telemetry({ cancelled = true })
                return
              end
              reply.text = ""
              host.new_chat_session(root, target_sess.model_id, function(serr, new_sid)
                if obsolete() then return end
                if serr then
                  finish_turn()
                  report_service_health(serr)
                  record_chat_telemetry({ err = serr.message or tostring(serr) })
                  if target_sess.history[reply_idx] then
                    target_sess.history[reply_idx].text = "Error: " .. tostring(serr.message or serr)
                  end
                  if ensure_current_session() == target_sess then
                    render_transcript(true)
                  end
                  return
                end
                target_sess.ctx_used = nil
                target_sess.ctx_size = nil
                run_on_sid(new_sid, pending_compact_preamble(target_sess), true)
              end)
            end)
            return
          end
          finish_turn()
          target_sess.active_tool = nil
          target_sess.updated_at = os.time()
          sync_session_ctx_usage(target_sess, sid, nil)
          if is_writable_mode(target_sess.mode) then
            vim.schedule(function()
              refresh_workspace_buffers(root)
            end)
          end
          if is_cancelled then
            record_chat_telemetry({ cancelled = true })
          elseif perr then
            report_service_health(perr)
            record_chat_telemetry({ err = perr.message or tostring(perr) })
          else
            report_service_health(nil)
            record_chat_telemetry({})
          end
          if target_sess.history[reply_idx] then
            if is_cancelled then
              if acc == "" then
                target_sess.history[reply_idx].text = "(已取消)"
              end
            elseif perr then
              target_sess.history[reply_idx].text = (acc ~= "" and (acc .. "\n\n") or "")
                .. "Error: " .. tostring(perr.message or perr)
            else
              local final_text = (acc ~= "" and acc) or (full_text or "")
              if vim.trim(final_text) ~= "" then
                target_sess.history[reply_idx].text = final_text
              elseif type(metrics) == "table" and type(metrics.rejected_tools) == "table" and #metrics.rejected_tools > 0 then
                local seen_t, labels = {}, {}
                for _, tlabel in ipairs(metrics.rejected_tools) do
                  if not seen_t[tlabel] then
                    seen_t[tlabel] = true
                    labels[#labels + 1] = tlabel
                    if #labels >= 3 then break end
                  end
                end
                if is_writable_mode(target_sess.mode) then
                  target_sess.history[reply_idx].text = string.format(
                    "(已拒绝工具操作 [%s]，本次回合已中止；可按 u 撤回或补充说明后继续)",
                    table.concat(labels, ", ")
                  )
                else
                  target_sess.history[reply_idx].text = string.format(
                    "(当前会话处于 Ask 只读模式，不允许修改文件或执行命令，已拒绝上一个请求中的 [%s] 操作；可按 <C-a> 切换至 Agent 模式（再按一次为 Auto 模式）后按 u 撤回重试)",
                    table.concat(labels, ", ")
                  )
                end
              elseif acp.supports_agent_policy ~= true then
                target_sess.history[reply_idx].text = "(当前 ACP 模块版本过旧，尚未支持 Agent 权限策略；请执行 :InkstoneReload 后按 u 撤回重试)"
              else
                target_sess.history[reply_idx].text = string.format(
                  "(未收到模型回复，stopReason=%s；可按 u 撤回重试或按 M 切换模型)",
                  tostring(type(res) == "table" and res.stopReason or "empty")
                )
              end
            end
            target_sess.history[reply_idx].model = session_model_label(target_sess)
          end
          save_workspace_sessions(loaded_cwd or root)
          vim.schedule(function()
            local reply_text = (target_sess.history[reply_idx] and target_sess.history[reply_idx].text) or ""
            local viewing_target = is_open() and (ensure_current_session() == target_sess)
            if (not is_cancelled) and (not perr) and vim.trim(reply_text) ~= "" and (not viewing_target) then
              target_sess.unread_reply = true
              state.unread_session_id = target_sess.id
              sync_global_flags()
              notify_statusline()
            end
            if sessions_ui then
              render_sessions_manager(sessions_ui)
            end
            if ensure_current_session() == target_sess then
              render_transcript(my_seq == target_sess.turn_seq)
            end
            if (not is_cancelled) and (not perr) and should_auto_compact(target_sess) then
              M.compact_session(target_sess, { auto = true })
            end
          end)
        end,
      })
    end

    if target_sess.acp_sid and target_sess.acp_attached then
      run_on_sid(target_sess.acp_sid, nil)
      return
    end
    if target_sess.acp_sid and not target_sess.acp_attached and host.attach_chat_session then
      host.attach_chat_session(root, target_sess.acp_sid, target_sess.model_id, function(aerr, sid, mode)
        if obsolete() then return end
        if aerr then
          finish_turn()
          report_service_health(aerr)
          record_chat_telemetry({ err = aerr.message or tostring(aerr) })
          if target_sess.history[reply_idx] then
            target_sess.history[reply_idx].text = "Error: " .. tostring(aerr.message or aerr)
          end
          if ensure_current_session() == target_sess then
            render_transcript(true)
          end
          return
        end
        local recap = (mode == "fallback") and build_local_recap(target_sess.history, target_sess) or nil
        if mode == "fallback" then
          target_sess.ctx_used = nil
          target_sess.ctx_size = nil
        end
        run_on_sid(sid, recap)
      end, target_sess.acp_backend)
      return
    end
    host.new_chat_session(root, target_sess.model_id, function(serr, sid)
      if obsolete() then return end
      if serr then
        finish_turn()
        report_service_health(serr)
        record_chat_telemetry({ err = serr.message or tostring(serr) })
        if target_sess.history[reply_idx] then
          target_sess.history[reply_idx].text = "Error: " .. tostring(serr.message or serr)
        end
        if ensure_current_session() == target_sess then
          render_transcript(true)
        end
        return
      end
      local recap = pending_compact_preamble(target_sess) or ((#target_sess.history > 2) and build_local_recap(target_sess.history, target_sess) or nil)
      target_sess.ctx_used = nil
      target_sess.ctx_size = nil
      run_on_sid(sid, recap)
    end)
  end)
end

local function attach_file_inline(saved_text)
  local root = root_for_ctx()
  save_draft()
  vim.schedule(function()
    require("inkstone.plugins.picker").files({
      title = "Insert @file (<Tab>: 多选, <CR>: 确认)",
      cwd = root,
      multi = true,
      start_insert = true,
      on_choices = function(choices)
        local next_text = saved_text or ""
        local existing = {}
        for tok in next_text:gmatch("@([%w_%-%./\\:]+)") do
          existing[tok] = true
        end
        for _, choice in ipairs(choices or {}) do
          local rel
          if type(choice) == "string" then
            rel = choice
          else
            rel = (choice.path and platform.relative_to(choice.path, root)) or choice.display or choice.path
          end
          if rel and rel ~= "" and not existing[rel] then
            existing[rel] = true
            local prefix = (next_text ~= "" and not next_text:match("%s$")) and " " or ""
            next_text = next_text .. prefix .. "@" .. rel
          end
        end
        if next_text ~= "" and not next_text:match("%s$") then
          next_text = next_text .. " "
        end
        if not restore_chat_focus({ prefill = next_text, start_insert = true }) then
          M.open({ focus = "input", keep_context = true, start_insert = true, prefill = next_text })
        end
      end,
      on_cancel = function()
        if not restore_chat_focus({ prefill = saved_text or "", start_insert = true }) then
          M.open({ focus = "input", keep_context = true, start_insert = true, prefill = saved_text or "" })
        end
      end,
    })
  end)
end

local function attach_dir_inline(saved_text)
  local root = root_for_ctx()
  save_draft()
  vim.schedule(function()
    local reopened = false
    local function reopen(text)
      if reopened then return end
      reopened = true
      vim.schedule(function()
        if not restore_chat_focus({ prefill = text, start_insert = true }) then
          M.open({ focus = "input", keep_context = true, start_insert = true, prefill = text })
        end
      end)
    end
    require("inkstone.plugins.picker").directories({
      title = "Insert @dir (<CR>: 附加目录, <Tab>: 进入子目录)",
      cwd = root,
      start_insert = true,
      on_choice = function(choice)
        local next_text = saved_text or ""
        local dir_path = nil
        if choice then
          if choice.path and choice.path ~= "" then
            local rel = platform.relative_to(choice.path, root)
            if rel == "" or (platform.path_key(choice.path) == platform.path_key(root)) then
              dir_path = "."
            else
              dir_path = rel or choice.path
            end
          else
            dir_path = choice.display
          end
        end
        if dir_path and dir_path ~= "" then
          local prefix = (next_text ~= "" and not next_text:match("%s$")) and " " or ""
          next_text = next_text .. prefix .. "@dir:" .. dir_path .. " "
        end
        reopen(next_text)
      end,
      on_cancel = function()
        reopen(saved_text or "")
      end,
    })
  end)
end

local function recallable_question(sess)
  if not sess or #sess.history == 0 then
    pcall(vim.api.nvim_echo, { { "[AI] 当前会话没有可撤回的提问", "Comment" } }, false, {})
    return nil
  end
  local last_user_idx = nil
  for i = #sess.history, 1, -1 do
    if sess.history[i].role == "user" then
      last_user_idx = i
      break
    end
  end
  if not last_user_idx then
    return nil
  end
  local reply = sess.history[last_user_idx + 1]
  if reply and reply.role == "assistant" then
    local rtxt = vim.trim(reply.text or "")
    if rtxt ~= "" and rtxt ~= "(已取消)" and not rtxt:match("^Error:")
      and not rtxt:match("^%(AI 尝试执行") and not rtxt:match("^%(已拒绝工具操作") and not rtxt:match("^%(未收到模型回复")
      and not rtxt:match("^%(当前会话处于 Ask") and not rtxt:match("^%(当前 ACP 模块") then
      pcall(vim.api.nvim_echo, { { "[AI] 该请求已收到回复，无法撤回", "WarningMsg" } }, false, {})
      return nil
    end
  end
  return last_user_idx
end

function M.open(opts)
  opts = opts or {}
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local cur_buf = opts.bufnr or vim.api.nvim_get_current_buf()
  if not opts.keep_context and vim.api.nvim_buf_is_valid(cur_buf)
    and vim.bo[cur_buf].buftype == "" and not vim.bo[cur_buf].filetype:match("^inkstone_") then
    local target_root = (host and host.find_root and host.find_root(cur_buf)) or platform.normalize(vim.fn.getcwd())
    load_workspace_sessions(target_root)
  elseif not loaded_cwd then
    load_workspace_sessions(vim.fn.getcwd())
  end
  local sess = ensure_current_session()
  if not is_open() then
    local cur_win = vim.api.nvim_get_current_win()
    if vim.bo[cur_buf].buftype == "" and not vim.bo[cur_buf].filetype:match("^inkstone_") then
      origin_win = cur_win
    end
    if not opts.keep_context then
      sess.active_context = capture_context(cur_buf, opts)
      if sess.active_context and sess.active_context.root then
        sess.cwd = sess.active_context.root
      end
    end
  elseif opts.refresh_context then
    sess.active_context = capture_context(cur_buf, opts)
  end

  close_win_pair(false, { skip_stopinsert = opts.start_insert == true })

  -- Clear unread badge for the active session as soon as the user opens the chat panel (#53 / #102).
  if sess.unread_reply or state.unread_reply then
    sess.unread_reply = false
    sync_global_flags()
    notify_statusline()
  end

  local total_w = math.min(106, math.max(56, vim.o.columns - 8))
  local total_h = math.min(34, math.max(12, math.floor(vim.o.lines * 0.78)))
  local input_h = 1
  local transcript_h = math.max(6, total_h - input_h - 4)
  local start_col = math.max(0, math.floor((vim.o.columns - total_w) / 2))
  local start_row = math.max(0, math.floor((vim.o.lines - (transcript_h + input_h + 4)) / 2))
  last_width = total_w

  transcript_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[transcript_buf].bufhidden = "wipe"
  vim.bo[transcript_buf].filetype = "markdown"
  vim.bo[transcript_buf].modifiable = false
  vim.b[transcript_buf].inkstone_status_hints = {
    label = "AI Chat",
    hints = {
      { "<CR>/gf", "跳源码" },
      { "i", "回输入" },
      { "u", "撤回" },
      { "S", "会话" },
      { "F", "文件" },
      { "C", "上下文" },
      { "M", "模型" },
      { "<C-a>", "模式" },
      { "q", "隐藏" },
    },
  }

  input_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[input_buf].bufhidden = "wipe"
  vim.b[input_buf].inkstone_status_hints = {
    label = "AI Chat",
    normal = {
      { "i", "输入" },
      { "u", "撤回" },
      { "S", "会话" },
      { "N", "新建" },
      { "F", "文件" },
      { "C", "上下文" },
      { "M", "模型" },
      { "<C-a>", "模式" },
      { "<C-x>", "@file" },
      { "<C-d>", "@dir" },
      { "q", "隐藏" },
    },
    insert = {
      { "<CR>", "发送" },
      { "<M-CR>", "换行" },
      { "<C-p>/<C-n>", "历史" },
      { "<C-x>", "@file" },
      { "<M-h/j/k/l>", "滚历史" },
      { "<Esc>", "Normal" },
    },
  }
  if opts.prefill ~= nil then
    sess.draft = opts.prefill
  end
  if sess.draft and sess.draft ~= "" then
    local dlines = vim.split(sess.draft:gsub("\r\n", "\n"), "\n", { plain = true })
    vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, dlines)
    input_h = math.max(1, math.min(6, #dlines))
    transcript_h = math.max(6, total_h - input_h - 4)
  end

  transcript_win = vim.api.nvim_open_win(transcript_buf, false, {
    relative = "editor",
    row = start_row,
    col = start_col,
    width = total_w,
    height = transcript_h,
    style = "minimal",
    border = "rounded",
    zindex = 60,
    title = build_header_title(),
    title_pos = "center",
  })
  local ui = require("inkstone.plugins.ui")
  ui.apply_prose_wrap(transcript_win, nil, { breakindent = true })
  vim.w[transcript_win].inkstone_scroll_hint = "<M-h/j/k/l>"

  local focus_input = opts.focus ~= "transcript"
  input_win = vim.api.nvim_open_win(input_buf, focus_input, {
    relative = "editor",
    row = start_row + transcript_h + 2,
    col = start_col,
    width = total_w,
    height = input_h,
    style = "minimal",
    border = "rounded",
    zindex = 60,
    title = build_input_title(),
    title_pos = "left",
    footer = { { build_context_footer(sess, total_w), "FloatFooter" } },
    footer_pos = "left",
  })
  apply_chat_mode_chrome(sess)

  if not focus_input and vim.api.nvim_win_is_valid(transcript_win) then
    vim.api.nvim_set_current_win(transcript_win)
  end

  local focus_aug = vim.api.nvim_create_augroup("InkstoneAiChatFocusBorder", { clear = true })
  for _, b in ipairs({ transcript_buf, input_buf }) do
    if b and vim.api.nvim_buf_is_valid(b) then
      vim.api.nvim_create_autocmd("WinEnter", {
        group = focus_aug,
        buf = b,
        callback = function()
          apply_chat_mode_chrome(ensure_current_session())
        end,
      })
    end
  end

  if type(ui.push_modal) == "function" then
    chat_modal_id = ui.push_modal({
      wins = { transcript_win, input_win },
      primary_win = focus_input and input_win or transcript_win,
      restore_insert = false,
    })
  end
  sync_runtime_state()
  ui.lock_float_keys(transcript_buf, { mode = "readonly" })
  if type(ui.attach_panel_scroll) == "function" then
    ui.attach_panel_scroll(transcript_buf)
  end
  ui.lock_float_keys(input_buf, {
    mode = "strict",
    allow = type(ui.input_edit_allow) == "function" and ui.input_edit_allow() or nil,
  })
  ui.attach_readline(input_buf, {
    on_change = function()
      sync_input_height()
      save_draft()
    end,
  })

  local hist_idx = nil
  local hist_stash = ""
  local hist_applied_tick = nil

  local function user_input_history(cur_sess)
    local ordered = {}
    for _, s in ipairs(sessions) do
      if s ~= cur_sess then
        ordered[#ordered + 1] = s
      end
    end
    table.sort(ordered, function(a, b)
      return (tonumber(a.updated_at) or 0) < (tonumber(b.updated_at) or 0)
    end)
    if cur_sess then
      ordered[#ordered + 1] = cur_sess
    end
    local out = {}
    local idx_by_text = {}
    for _, s in ipairs(ordered) do
      for _, m in ipairs(s.history or {}) do
        if m.role == "user" and type(m.text) == "string" then
          local txt = vim.trim((m.text:gsub("\r\n", "\n")))
          if txt ~= "" then
            local prev = idx_by_text[txt]
            if prev then
              table.remove(out, prev)
              for k, v in pairs(idx_by_text) do
                if v > prev then idx_by_text[k] = v - 1 end
              end
            end
            out[#out + 1] = txt
            idx_by_text[txt] = #out
          end
        end
      end
    end
    return out
  end

  local function apply_history_text(txt)
    if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then return end
    local lines = (txt and txt ~= "") and vim.split(txt:gsub("\r\n", "\n"), "\n", { plain = true }) or { "" }
    vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, lines)
    hist_applied_tick = vim.b[input_buf].changedtick
    sync_input_height()
    if input_win and vim.api.nvim_win_is_valid(input_win) then
      local last = lines[#lines] or ""
      pcall(vim.api.nvim_win_set_cursor, input_win, { #lines, #last })
    end
    ensure_current_session().draft = txt
  end

  local function step_input_history(delta)
    if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then return end
    local hist = user_input_history(ensure_current_session())
    if delta < 0 then
      if #hist == 0 then return end
      if hist_idx == nil then
        hist_stash = table.concat(vim.api.nvim_buf_get_lines(input_buf, 0, -1, false), "\n")
        hist_idx = #hist
      else
        hist_idx = math.max(1, hist_idx - 1)
      end
      apply_history_text(hist[hist_idx])
    else
      if hist_idx == nil then return end
      if hist_idx < #hist then
        hist_idx = hist_idx + 1
        apply_history_text(hist[hist_idx])
      else
        hist_idx = nil
        apply_history_text(hist_stash)
      end
    end
  end

  local function submit_input()
    if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then
      return
    end
    local lines = vim.api.nvim_buf_get_lines(input_buf, 0, -1, false)
    local text = table.concat(lines, "\n")
    if vim.trim(text) == "" then
      return
    end
    hist_idx = nil
    hist_stash = ""
    hist_applied_tick = nil
    ensure_current_session().draft = ""
    vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, { "" })
    sync_input_height()
    pcall(vim.api.nvim_win_set_cursor, input_win, { 1, 0 })
    M.send(text, { force_code_context = false })
  end

  local function focus_input_insert()
    if input_win and vim.api.nvim_win_is_valid(input_win) then
      vim.api.nvim_set_current_win(input_win)
      local lcount = math.max(1, vim.api.nvim_buf_line_count(input_buf))
      local last_line = vim.api.nvim_buf_get_lines(input_buf, lcount - 1, lcount, false)[1] or ""
      pcall(vim.api.nvim_win_set_cursor, input_win, { lcount, #last_line })
      vim.cmd.startinsert({ bang = true })
    end
  end

  local function toggle_focus()
    if not is_open() then return end
    if vim.api.nvim_get_current_win() == input_win then
      pcall(vim.cmd.stopinsert)
      if transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
        vim.api.nvim_set_current_win(transcript_win)
      end
    else
      if input_win and vim.api.nvim_win_is_valid(input_win) then
        vim.api.nvim_set_current_win(input_win)
      end
    end
  end

  local function open_tray_action()
    local cur_sess = ensure_current_session()
    cur_sess.context_tray = cur_sess.context_tray or {}
    save_draft()
    ai_context.open_tray({
      bufnr = cur_sess.active_context and cur_sess.active_context.bufnr or nil,
      root = root_for_ctx(cur_sess),
      diag_ns = host and host.diag_ns or nil,
      tray = cur_sess.context_tray,
      session_label = "Session #" .. tostring(cur_sess.id),
      on_change = function()
        save_workspace_sessions(loaded_cwd or cur_sess.cwd)
        if is_open() then render_transcript(false) end
      end,
      on_close = function()
        if not restore_chat_focus({ start_insert = false }) then
          M.open({ focus = "input", keep_context = true, start_insert = false })
        end
      end,
    })
  end

  local function open_files_action()
    save_draft()
    M.open_files_viewer({ reopen_chat = true })
  end

  local function switch_model_action()
    local target_sess = ensure_current_session()
    local function reopen_chat()
      if not restore_chat_focus({ start_insert = false }) then
        M.open({ focus = "input", keep_context = true, start_insert = false })
      end
    end
    save_draft()
    if host and host.select_model then
      host.select_model({
        current_model = session_model_id(target_sess),
        title = string.format("AI Model for Session #%d", target_sess.id),
        on_select = function(model)
          target_sess.model_id = model.id
          target_sess.model_custom = true
          target_sess.ctx_size = nil
          if target_sess.acp_sid and target_sess.acp_attached == true then
            acp.set_model(target_sess.acp_sid, model.id, function(err)
              vim.schedule(function()
                local emsg = err and tostring(err.message or err) or ""
                if err and emsg:lower():find("session not found", 1, true) then
                  M.invalidate_acp_sid(target_sess.acp_sid)
                  M.refresh_ui()
                  vim.notify(string.format("Session #%d model set to: %s (%s)", target_sess.id, model.name, model.id), vim.log.levels.INFO)
                elseif err then
                  save_workspace_sessions(loaded_cwd or target_sess.cwd)
                  M.refresh_ui()
                  vim.notify("Failed to switch session model: " .. emsg, vim.log.levels.ERROR)
                else
                  save_workspace_sessions(loaded_cwd or target_sess.cwd)
                  M.refresh_ui()
                  vim.notify(string.format("Session #%d model set to: %s (%s)", target_sess.id, model.name, model.id), vim.log.levels.INFO)
                end
              end)
            end, { session_only = true })
          else
            save_workspace_sessions(loaded_cwd or target_sess.cwd)
            vim.notify(string.format("Session #%d model set to: %s (%s)", target_sess.id, model.name, model.id), vim.log.levels.INFO)
          end
          reopen_chat()
        end,
        on_cancel = reopen_chat,
      })
    else
      reopen_chat()
    end
  end

  local function open_sessions_action()
    save_draft()
    M.open_sessions_manager({ reopen_chat = true })
  end

  local function cancel_or_hide()
    local sess = ensure_current_session()
    if not sess.streaming then return M.hide() end
    local seq = sess.turn_seq
    require("inkstone.plugins.ui").confirm("中止当前 AI 回复生成？", {
      confirm_label = "确认中止",
      cancel_label = "继续生成",
      cancel_msg = "[AI] 继续生成回复",
      danger = true,
    }, function(confirmed)
      if confirmed and sess.streaming and sess.turn_seq == seq then
        M.cancel(sess)
      end
    end)
  end

  local function bind_common_normal(buf)
    local o = { buf = buf, silent = true, nowait = true }
    vim.keymap.set("n", "q", M.hide, o)
    vim.keymap.set("n", "<Esc>", M.hide, o)
    vim.keymap.set("n", "<C-c>", cancel_or_hide, o)
    vim.keymap.set("n", "<Tab>", toggle_focus, o)
    vim.keymap.set("n", "/", focus_input_insert, o)
    vim.keymap.set("n", "N", function() M.new_session() end, o)
    vim.keymap.set("n", "S", open_sessions_action, o)
    vim.keymap.set("n", "F", open_files_action, o)
    vim.keymap.set("n", "M", switch_model_action, o)
    vim.keymap.set("n", "<C-a>", function() M.toggle_mode() end, o)
    vim.keymap.set("n", "C", open_tray_action, o)
    vim.keymap.set("n", "u", function()
      local sess = ensure_current_session()
      local idx = recallable_question(sess)
      if not idx then return end
      local question, seq = sess.history[idx], sess.turn_seq
      require("inkstone.plugins.ui").confirm("撤回上一条提问到输入框？（将清除该轮记录）", {
        confirm_label = "确认撤回",
        cancel_label = "取消",
        cancel_msg = "[AI] 已取消撤回",
        danger = true,
      }, function(confirmed)
        if confirmed and sess == ensure_current_session() and sess.turn_seq == seq and sess.history[idx] == question then
          M.recall_last_message()
        end
      end)
    end, o)
  end

  bind_common_normal(input_buf)
  bind_common_normal(transcript_buf)

  local io_opts = { buf = input_buf, silent = true, nowait = true }
  local function insert_input_newline()
    if not input_buf or not vim.api.nvim_buf_is_valid(input_buf)
      or not input_win or not vim.api.nvim_win_is_valid(input_win) then
      return
    end
    local pos = vim.api.nvim_win_get_cursor(input_win)
    local r, c = pos[1], pos[2]
    local cur = vim.api.nvim_buf_get_lines(input_buf, r - 1, r, false)[1] or ""
    local before = cur:sub(1, c)
    local after = cur:sub(c + 1)
    vim.api.nvim_buf_set_lines(input_buf, r - 1, r, false, { before, after })
    sync_input_height()
    pcall(vim.api.nvim_win_set_cursor, input_win, { r + 1, 0 })
    save_draft()
  end
  local function move_or_step_history(delta)
    if not input_buf or not vim.api.nvim_buf_is_valid(input_buf)
      or not input_win or not vim.api.nvim_win_is_valid(input_win) then
      return
    end
    local lcount = vim.api.nvim_buf_line_count(input_buf)
    if lcount > 1 then
      local cur = vim.api.nvim_win_get_cursor(input_win)
      local target_row = math.max(1, math.min(lcount, cur[1] + delta))
      local target_line = vim.api.nvim_buf_get_lines(input_buf, target_row - 1, target_row, false)[1] or ""
      local is_ins = vim.fn.mode(1):sub(1, 1) == "i"
      local max_col = is_ins and #target_line or math.max(0, #target_line - 1)
      pcall(vim.api.nvim_win_set_cursor, input_win, { target_row, math.min(cur[2], max_col) })
      return
    end
    step_input_history(delta)
  end
  vim.keymap.set("i", "<M-CR>", insert_input_newline, io_opts)
  vim.keymap.set("i", "<A-CR>", insert_input_newline, io_opts)
  vim.keymap.set({ "i", "n" }, "<CR>", submit_input, io_opts)
  vim.keymap.set({ "i", "n" }, "<C-p>", function() move_or_step_history(-1) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<C-n>", function() move_or_step_history(1) end, io_opts)
  vim.keymap.set("i", "<Esc>", "<C-\\><C-n>", io_opts)
  vim.keymap.set("i", "<C-c>", cancel_or_hide, io_opts)
  local function pan_transcript(delta)
    if transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
      local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
      if ui_ok and type(ui.pan_float) == "function" then
        ui.pan_float(transcript_win, delta)
      end
    end
  end
  vim.keymap.set({ "i", "n" }, "<M-h>", function() pan_transcript(-8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<A-h>", function() pan_transcript(-8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<M-l>", function() pan_transcript(8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<A-l>", function() pan_transcript(8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<M-j>", function() scroll_transcript(8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<A-j>", function() scroll_transcript(8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<PageDown>", function() scroll_transcript(8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<M-k>", function() scroll_transcript(-8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<A-k>", function() scroll_transcript(-8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<PageUp>", function() scroll_transcript(-8) end, io_opts)
  vim.keymap.set({ "i", "n" }, "<C-x>", function()
    local line = table.concat(vim.api.nvim_buf_get_lines(input_buf, 0, -1, false), "\n")
    attach_file_inline(line)
  end, io_opts)
  vim.keymap.set("n", "<C-d>", function()
    local line = table.concat(vim.api.nvim_buf_get_lines(input_buf, 0, -1, false), "\n")
    attach_dir_inline(line)
  end, io_opts)
  -- Normal mode: k / <Up> moves up within multiline input, entering transcript bottom only from row 1 (#57 / #168).
  local function focus_transcript_bottom()
    if input_win and vim.api.nvim_win_is_valid(input_win) then
      local cur = vim.api.nvim_win_get_cursor(input_win)
      if cur[1] > 1 then
        local target_row = cur[1] - 1
        local target_line = vim.api.nvim_buf_get_lines(input_buf, target_row - 1, target_row, false)[1] or ""
        local max_col = math.max(0, #target_line - 1)
        pcall(vim.api.nvim_win_set_cursor, input_win, { target_row, math.min(cur[2], max_col) })
        return
      end
    end
    if transcript_win and vim.api.nvim_win_is_valid(transcript_win) and transcript_buf and vim.api.nvim_buf_is_valid(transcript_buf) then
      local last = math.max(1, vim.api.nvim_buf_line_count(transcript_buf))
      vim.api.nvim_set_current_win(transcript_win)
      pcall(vim.api.nvim_win_set_cursor, transcript_win, { last, 0 })
    end
  end
  vim.keymap.set("n", "k", focus_transcript_bottom, io_opts)
  vim.keymap.set("n", "<Up>", focus_transcript_bottom, io_opts)

  local to_opts = { buf = transcript_buf, silent = true, nowait = true }
  vim.keymap.set("n", "i", focus_input_insert, to_opts)
  vim.keymap.set("n", "a", focus_input_insert, to_opts)
  vim.keymap.set("n", "<CR>", jump_from_transcript, to_opts)
  vim.keymap.set("n", "gf", jump_from_transcript, to_opts)
  local function transcript_down()
    if not transcript_win or not vim.api.nvim_win_is_valid(transcript_win) then return end
    local cur = vim.api.nvim_win_get_cursor(transcript_win)[1]
    local last = math.max(1, vim.api.nvim_buf_line_count(transcript_buf))
    if cur >= last and input_win and vim.api.nvim_win_is_valid(input_win) then
      vim.api.nvim_set_current_win(input_win)
    else
      pcall(vim.cmd, "normal! j")
    end
  end
  vim.keymap.set("n", "j", transcript_down, to_opts)
  vim.keymap.set("n", "<Down>", transcript_down, to_opts)

  vim.api.nvim_create_autocmd({ "InsertEnter", "InsertLeave" }, {
    buf = input_buf,
    callback = function()
      vim.schedule(update_input_chrome)
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    buf = input_buf,
    callback = function()
      if hist_applied_tick ~= nil and vim.b[input_buf].changedtick == hist_applied_tick then
        return
      end
      hist_idx = nil
      hist_stash = ""
      hist_applied_tick = nil
      sync_input_height()
      save_draft()
    end,
  })

  local pair_group = vim.api.nvim_create_augroup("InkstoneAiChatPair", { clear = true })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = pair_group,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if not is_closing and (closed == transcript_win or closed == input_win) then
        vim.schedule(function()
          close_win_pair(true)
        end)
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinResized", {
    group = pair_group,
    callback = function()
      if is_open() and transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
        local w = vim.api.nvim_win_get_width(transcript_win)
        if w ~= last_width then
          last_width = w
          render_transcript(false)
        end
      end
    end,
  })

  render_transcript(#sess.history > 0)
  if host and host.warm_up then
    host.warm_up()
  end

  if opts.question and vim.trim(opts.question) ~= "" then
    pcall(vim.cmd.stopinsert)
    M.send(opts.question, { force_code_context = true })
  elseif opts.start_insert == true then
    if #vim.api.nvim_list_uis() > 0 then
      focus_input_insert()
    end
  else
    pcall(vim.cmd.stopinsert)
    update_input_chrome()
  end
end

function M.setup(bridge)
  host = bridge
  if type(acp.status) == "function" and acp.status().state ~= "ready" then
    for _, s in ipairs(sessions) do
      s.acp_attached = false
    end
  end
  -- Re-bind keymaps on already-open chat windows after :InkstoneReload.
  if is_open() then
    vim.schedule(function()
      if is_open() then
        M.open({ keep_context = true, start_insert = false })
      end
    end)
  end
end

function M.task_guard()
  local sess = sessions[active_idx]
  if not sess then return function() return not sessions[active_idx] end end
  local seq, compact, streaming, compacting = sess.turn_seq, sess.compact_seq, sess.streaming, sess.compacting
  return function()
    return sess == sessions[active_idx] and seq == sess.turn_seq and compact == sess.compact_seq
      and streaming == sess.streaming and compacting == sess.compacting
  end
end

function M.is_busy()
  return any_session_streaming() or in_flight_turns > 0 or state.streaming == true
end

function M.has_unread_reply()
  if is_open() then
    return false
  end
  return state.unread_reply == true or any_session_unread()
end

function M.clear_unread_reply()
  local changed = state.unread_reply == true
  for _, s in ipairs(sessions) do
    if s.unread_reply then
      s.unread_reply = false
      changed = true
    end
  end
  state.unread_reply = false
  state.unread_session_id = nil
  if changed then
    notify_statusline()
  end
end

function M.set_mode(mode, target_sess)
  local sess = target_sess or ensure_current_session()
  if not sess then return nil end
  local next_mode = normalize_chat_mode(mode)
  sess.mode = next_mode
  sess.updated_at = os.time()
  if sess.acp_sid and sess.acp_attached then
    apply_session_policy(sess, sess.acp_sid)
  end
  save_workspace_sessions(loaded_cwd or sess.cwd)
  if is_open() and ensure_current_session() == sess then
    render_transcript(false)
  end
  return next_mode
end

function M.toggle_mode(target_sess)
  local sess = target_sess or ensure_current_session()
  if not sess then return nil end
  local cur = normalize_chat_mode(sess.mode)
  local next_mode = (cur == "ask" and "agent") or (cur == "agent" and "auto") or "ask"
  M.set_mode(next_mode, sess)
  local msg
  if next_mode == "agent" then
    msg = string.format("[AI Chat #%d] 已切换为 Agent 审批模式（写文件/执行命令逐次确认）", sess.id)
  elseif next_mode == "auto" then
    msg = string.format("[AI Chat #%d] 已切换为 Auto 自动模式（工程内常规操作自动放行，高危/越界操作仍需确认）", sess.id)
  else
    msg = string.format("[AI Chat #%d] 已切换为 Ask 只读模式（仅允许读取工程文件）", sess.id)
  end
  if is_writable_mode(next_mode) and acp.supports_agent_policy ~= true then
    msg = msg .. "（检测到旧版 ACP 模块，请先执行 :InkstoneReload）"
  end
  pcall(vim.api.nvim_echo, { { msg, is_writable_mode(next_mode) and "WarningMsg" or "DiagnosticInfo" } }, false, {})
  return next_mode
end

--- Recall the last sent user question back into the input box (#126).
---@return string|nil recalled_text
function M.recall_last_message()
  local sess = ensure_current_session()
  local last_user_idx = recallable_question(sess)
  if not last_user_idx then return nil end
  if sess.streaming then
    M.cancel(sess)
  end
  local recalled_turn = count_user_turns(sess.history, last_user_idx)
  local recalled = sess.history[last_user_idx].text or ""
  for i = #sess.history, last_user_idx, -1 do
    table.remove(sess.history, i)
  end
  prune_injected_files_after_turn(sess, recalled_turn - 1)
  if #sess.history == 0 then
    sess.rules_injected = false
    sess.injected_special = {}
    sess.injected_special_set = {}
  end
  -- Detach ACP sid so the next turn rebuilds context from remaining local history without the recalled turn.
  sess.acp_attached = false
  sess.acp_sid = nil
  sess.draft = recalled
  sess.updated_at = os.time()
  save_workspace_sessions(loaded_cwd or sess.cwd)
  if is_open() then
    sync_input_draft()
    render_transcript(true)
    if input_win and vim.api.nvim_win_is_valid(input_win) then
      vim.api.nvim_set_current_win(input_win)
      if #vim.api.nvim_list_uis() > 0 then
        vim.cmd.startinsert({ bang = true })
      end
    end
  end
  pcall(vim.api.nvim_echo, { { "[AI] 已撤回上一条问题到输入框", "DiagnosticInfo" } }, false, {})
  return recalled
end

function M.flush()
  save_draft()
  if loaded_cwd and #sessions > 0 then
    save_workspace_sessions(loaded_cwd)
  end
end

function M.teardown()
  for _, sess in ipairs(sessions) do M.cancel(sess) end
  M.flush()
  if is_open() then M.hide() end
end

function M.reload_workspace(cwd)
  load_workspace_sessions(cwd, { force = true, skip_save = true })
  if is_open() then
    sync_input_draft()
    render_transcript(true)
  end
end

function M.clear_persisted_store(cwd)
  cwd = cwd or loaded_cwd or vim.fn.getcwd()
  local path = store_path_for(cwd)
  if vim.fn.filereadable(path) == 1 then
    local _, writer = chat_snapshot(path, cwd)
    if writer(nil) then session_writers[path] = writer end
  end
end

M.get_transcript_buf = function() return (transcript_buf and vim.api.nvim_buf_is_valid(transcript_buf)) and transcript_buf or nil end
M.get_transcript_win = function() return (transcript_win and vim.api.nvim_win_is_valid(transcript_win)) and transcript_win or nil end
M.get_input_buf = function() return (input_buf and vim.api.nvim_buf_is_valid(input_buf)) and input_buf or nil end
M.get_input_win = function() return (input_win and vim.api.nvim_win_is_valid(input_win)) and input_win or nil end
M.get_footer_text = function() return build_context_footer(ensure_current_session(), last_width) end
M._sessions_ui = function() return sessions_ui end
M._files_ui = function() return files_ui end
M._chat_ns = chat_ns
M._wrap_display_line = wrap_display_line
M._store_path = store_path_for
M._store_dir = store_dir
M.get_state = function()
  local sess = ensure_current_session()
  local summaries = {}
  for i, s in ipairs(sessions) do
    summaries[i] = {
      id = s.id,
      title = s.title,
      history_count = #s.history,
      acp_sid = s.acp_sid,
      acp_attached = s.acp_attached == true,
      model_id = session_model_id(s),
      model_custom = s.model_custom == true,
      streaming = s.streaming == true,
      unread_reply = s.unread_reply == true,
      context_tray = vim.deepcopy(s.context_tray or {}),
      draft = s.draft,
      active = (i == active_idx),
    }
  end
  local files_copy = {}
  for i, f in ipairs(sess.injected_files or {}) do
    files_copy[i] = {
      path = f.path,
      rel = f.rel,
      range = f.range,
      start_line = f.start_line,
      source = f.source,
      chars = f.chars,
      turns = vim.deepcopy(f.turns or {}),
    }
  end
  return {
    open = is_open(),
    streaming = streaming,
    compacting = sess.compacting == true,
    compact_count = tonumber(sess.compact_count) or 0,
    compacted_upto = tonumber(sess.compacted_upto) or 0,
    compact_summary = sess.compact_summary,
    unread_reply = M.has_unread_reply(),
    session_count = #sessions,
    active_idx = active_idx,
    active_session_id = sess.id,
    active_acp_sid = sess.acp_sid,
    active_model = session_model_id(sess),
    mode = normalize_chat_mode(sess.mode),
    draft = sess.draft or "",
    history_count = #sess.history,
    history = vim.deepcopy(sess.history),
    injected_special = vim.deepcopy(sess.injected_special),
    injected_files = files_copy,
    context_tray = vim.deepcopy(sess.context_tray or {}),
    active_context = sess.active_context and vim.deepcopy(sess.active_context) or nil,
    sessions = summaries,
  }
end

return M
