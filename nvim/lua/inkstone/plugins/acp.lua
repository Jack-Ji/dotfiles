-- Pure-Lua NDJSON JSON-RPC 2.0 client for Agent Client Protocol (default backend: agy).
-- Zero external dependencies; lazy-starts on first request and works across Linux/macOS/Windows.
local platform = require("inkstone.core.platform")
local backend = require("inkstone.plugins.ai_backend")
local ai_quota = require("inkstone.plugins.ai_quota")
local M = {}
local active_cmd, automatic, retire_id

M.supports_agent_policy = true

local job_id = nil
local state = "stopped" -- stopped | starting | ready | error
local agent_info = nil
local agent_capabilities = nil
local last_error = nil
local checking
local stderr_tail = {}
local next_id = 0
local pending = {} -- id -> { cb = fn, timer = uv_timer|nil, method = str }
local ready_queue = {} -- list of cb(err)
local active_turns = {} -- session_id -> { token = int, on_chunk = fn, text = {}, cancelled = bool }
local next_turn_token = 0
local cancelling_sessions = {} -- session_id -> bool
local pending_prompts = {} -- session_id -> { { text = str, opts = tbl }, ... }
local session_policies = {} -- session_id -> { allow_read_tools = bool, mode = "ask"|"agent"|"auto", on_permission = fn|nil }
local perm_queue = {} -- FIFO queue of pending interactive permission requests
local active_perm = nil -- { sid = str, close = fn|nil, decide = fn }
local session_cwds = {} -- session_id -> normalized session root dir
local exit_watchers = {}
local busy_watchers = {}
local last_busy = false
local stopping_intentionally = false
local available_models = {}
local models_source = nil -- "available_models" | "config_options" | nil
local current_model_id = nil
local effort_options = {} -- advertised, session-specific ACP thought levels
local session_models = {} -- session_id -> model_id
local owned_session_ids = {} -- lower(session_id) -> true (survives stop/reconnect to exclude ACP sessions from Dev DSh scan)
local session_ctx_usage = {} -- session_id -> { used = int|nil, size = int|nil }
local session_commands = {} -- session_id -> { [cmd_name_lower] = cmd_obj }
local model_cache_mem = nil -- map: cmd_key -> { models = table[], updated_at = number }
local session_usage = {
  turns = 0,
  input_tokens = 0,
  output_tokens = 0,
  thinking_tokens = 0,
  cache_read_tokens = 0,
  total_tokens = 0,
}

local function reset_usage()
  session_usage = {
    turns = 0,
    input_tokens = 0,
    output_tokens = 0,
    thinking_tokens = 0,
    cache_read_tokens = 0,
    total_tokens = 0,
  }
end

-- Merge snapshots, never sum repeated stream updates. Context-window used/size
-- are gauges, not token counts for this request.
local usage_keys = {
  input_tokens = { "input_tokens", "inputTokens" },
  output_tokens = { "output_tokens", "outputTokens" },
  thinking_tokens = { "thinking_tokens", "thinkingTokens", "thoughtTokens", "reasoningOutputTokens" },
  cache_read_tokens = { "cache_read_tokens", "cacheReadTokens", "cachedReadTokens", "cachedInputTokens", "cached_input_tokens", "cache_read_input_tokens" },
  total_tokens = { "total_tokens", "totalTokens" },
}

local function merge_usage(out, msg)
  if type(msg) ~= "table" then return end
  local function merge(src)
    if type(src) ~= "table" then return end
    for key, names in pairs(usage_keys) do
      for _, name in ipairs(names) do
        local n = tonumber(src[name])
        if n and n >= 0 and n % 1 == 0 then out[key] = n; break end
      end
    end
  end
  local meta = type(msg._meta) == "table" and msg._meta or {}
  if type(meta.antigravity) == "table" then merge(meta.antigravity.turnUsage) end
  merge(meta.turnUsage)
  merge(meta.usage)
  if msg.sessionUpdate == "usage_update" or msg.type == "usage_update" then merge(msg) end
  merge(msg.usage)
end

local function record_context_usage(sid, msg)
  if type(sid) ~= "string" or sid == "" or type(msg) ~= "table" then
    return nil, nil
  end
  local used = tonumber(msg.used)
  local size = tonumber(msg.size)
  if type(msg.usage) == "table" then
    if used == nil then used = tonumber(msg.usage.used) end
    if size == nil then size = tonumber(msg.usage.size) end
  end
  local valid_used = (used and used >= 0 and used % 1 == 0) and used or nil
  local valid_size = (size and size > 0 and size % 1 == 0) and size or nil
  if valid_used ~= nil or valid_size ~= nil then
    local entry = session_ctx_usage[sid] or {}
    if valid_used ~= nil then entry.used = valid_used end
    if valid_size ~= nil then entry.size = valid_size end
    session_ctx_usage[sid] = entry
  end
  return valid_used, valid_size
end

local function has_requests()
  return state == "starting" or next(active_turns) ~= nil or next(pending) ~= nil or next(pending_prompts) ~= nil
end

local function has_foreground_requests()
  if state == "starting" then return true end
  for _, turn in pairs(active_turns) do
    if not turn.background then return true end
  end
  for _, q in pairs(pending_prompts) do
    for _, item in ipairs(q) do
      if not (item.opts and item.opts.background) then return true end
    end
  end
  for _, entry in pairs(pending) do
    if not entry.background then return true end
  end
  return false
end

local function busy_detail()
  if checking and checking.target then
    return "正在切换至 " .. checking.target
  end
  if state == "starting" then
    return "正在初始化连接"
  end
  for _, turn in pairs(active_turns) do
    if not turn.background then
      return turn.label or "进行中的会话请求"
    end
  end
  for _, q in pairs(pending_prompts) do
    for _, item in ipairs(q) do
      if not (item.opts and item.opts.background) then
        return (item.opts and item.opts.label) or "排队中的会话请求"
      end
    end
  end
  for _, entry in pairs(pending) do
    if not entry.background then
      return entry.label or "未完成的 ACP 请求"
    end
  end
  return "未完成的 ACP 请求"
end

function M.can_switch()
  return checking == nil and not has_foreground_requests()
end

function M.is_busy()
  return checking ~= nil or has_requests()
end

local function notify_busy()
  local b = M.is_busy()
  if not b and retire_id and retire_id == job_id then
    local id = retire_id
    retire_id = nil
    M.stop()
    for _, fn in ipairs(exit_watchers) do pcall(fn, id, 0) end
  end
  if b == last_busy then
    return
  end
  last_busy = b
  for _, fn in ipairs(busy_watchers) do
    pcall(fn, b)
  end
end

function M.on_busy_change(fn)
  busy_watchers[#busy_watchers + 1] = fn
  return function()
    for i, cb in ipairs(busy_watchers) do
      if cb == fn then table.remove(busy_watchers, i); break end
    end
  end
end

local function get_cmd()
  if active_cmd and not vim.g.inkstone_acp_cmd then return vim.list_slice(active_cmd) end
  return (backend.choose("acp"))
end

function M.current_bin()
  return active_cmd and active_cmd[1] or get_cmd()[1]
end

local function push_stderr(line)
  if not line or line == "" then
    return
  end
  stderr_tail[#stderr_tail + 1] = line
  if #stderr_tail > 50 then
    table.remove(stderr_tail, 1)
  end
end

local function send_raw(msg)
  if not job_id or job_id <= 0 then
    return false, "ACP process is not running"
  end
  local ok, encoded = pcall(vim.json.encode, msg)
  if not ok then
    return false, "JSON encode failed: " .. tostring(encoded)
  end
  local sent_ok, sent = pcall(vim.fn.chansend, job_id, encoded .. "\n")
  if not sent_ok or sent == 0 then
    return false, "chansend failed (channel closed)"
  end
  return true, nil
end

local function reply_result(id, result)
  send_raw({
    jsonrpc = "2.0",
    id = id,
    result = result,
  })
end

local function reply_error(id, code, message)
  send_raw({
    jsonrpc = "2.0",
    id = id,
    error = { code = code, message = message },
  })
end

local function extract_text_from_content(content)
  if type(content) == "string" then
    return content
  end
  if type(content) == "table" then
    if type(content.text) == "string" then
      return content.text
    end
    local parts = {}
    for _, item in ipairs(content) do
      if type(item) == "table" and type(item.text) == "string" then
        parts[#parts + 1] = item.text
      elseif type(item) == "string" then
        parts[#parts + 1] = item
      end
    end
    if #parts > 0 then
      return table.concat(parts, "")
    end
  end
  return nil
end

local function cmd_cache_key()
  return table.concat(active_cmd or get_cmd(), "\0")
end

local function model_cache_path()
  local dir = vim.fn.stdpath("cache")
  return platform.join(dir, "inkstone_ai_models.json"), dir
end

local function load_model_cache_map()
  if model_cache_mem ~= nil then
    return model_cache_mem
  end
  model_cache_mem = {}
  local path = model_cache_path()
  if vim.fn.filereadable(path) == 1 then
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok and type(lines) == "table" and #lines > 0 then
      local dok, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
      if dok and type(decoded) == "table" then
        model_cache_mem = decoded
      end
    end
  end
  return model_cache_mem
end

local function save_model_cache(list)
  if type(list) ~= "table" or #list == 0 then
    return
  end
  local map = load_model_cache_map()
  map[cmd_cache_key()] = {
    models = vim.deepcopy(list),
    updated_at = os.time(),
  }
  local path, dir = model_cache_path()
  pcall(function()
    if vim.fn.isdirectory(dir) == 0 then
      vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
    end
    local encoded = vim.json.encode(map)
    assert(require("inkstone.core.file").replace(path, encoded .. "\n"))
  end)
end

function M.cached_models()
  local map = load_model_cache_map()
  local entry = map[cmd_cache_key()]
  if type(entry) == "table" and type(entry.models) == "table" and #entry.models > 0 then
    return vim.deepcopy(entry.models)
  end
  return {}
end

function M.clear_model_cache()
  local map = load_model_cache_map()
  map[cmd_cache_key()] = nil
  local path = model_cache_path()
  pcall(function()
    if vim.fn.filereadable(path) == 1 then
      assert(require("inkstone.core.file").replace(path, vim.json.encode(map) .. "\n"))
    end
  end)
end

local function remember_effort(sid, options)
  if not sid or type(options) ~= "table" then return end
  effort_options[sid] = nil
  for _, opt in ipairs(options) do
    if type(opt) == "table" and (opt.category == "thought_level" or opt.id == "reasoning_effort")
      and type(opt.id) == "string" and type(opt.currentValue) == "string" and type(opt.options) == "table" then
      local values = {}
      for _, choice in ipairs(opt.options) do
        if type(choice) == "table" and type(choice.value) == "string" then values[choice.value] = true end
      end
      if values.low and values[opt.currentValue] then
        effort_options[sid] = { id = opt.id, original = opt.currentValue }
        return
      end
    end
  end
end

local function update_models_from_session(res, sid)
  if type(res) ~= "table" then
    return
  end
  remember_effort(sid, res.configOptions)
  if type(res.models) == "table" and type(res.models.availableModels) == "table" and #res.models.availableModels > 0 then
    local list = {}
    for _, m in ipairs(res.models.availableModels) do
      if type(m) == "table" then
        local id = m.modelId or m.id
        if type(id) == "string" and id ~= "" then
          list[#list + 1] = {
            id = id,
            name = tostring(m.name or id),
            description = type(m.description) == "string" and m.description or nil,
          }
        end
      end
    end
    if #list > 0 then
      available_models = list
      models_source = "available_models"
      save_model_cache(list)
    end
    local cur = res.models.currentModelId or res.models.current_model_id
    if type(cur) == "string" and cur ~= "" then
      current_model_id = cur
      if sid then
        session_models[sid] = cur
      end
    end
    return
  end
  if type(res.configOptions) == "table" then
    -- Never let configOptions (which on agy carries only base model families like 8
    -- instead of the full 23 availableModels variants) clobber the full model list.
    if models_source == "available_models" and #available_models > 0 then
      return
    end
    for _, opt in ipairs(res.configOptions) do
      if type(opt) == "table" and (opt.category == "model" or opt.id == "model") and type(opt.options) == "table" then
        local list = {}
        for _, o in ipairs(opt.options) do
          if type(o) == "table" then
            local id = o.value or o.id
            if type(id) == "string" and id ~= "" then
              list[#list + 1] = {
                id = id,
                name = tostring(o.name or id),
                description = type(o.description) == "string" and o.description or nil,
              }
            end
          end
        end
        if #list > 0 then
          available_models = list
          models_source = "config_options"
          save_model_cache(list)
        end
        if type(opt.currentValue) == "string" and opt.currentValue ~= "" then
          current_model_id = opt.currentValue
          if sid then
            session_models[sid] = opt.currentValue
          end
        end
        return
      end
    end
  end
end

local function pause_req_timer(id)
  local entry = id and pending[id] or nil
  if not entry or not entry.timer then
    return
  end
  pcall(function()
    if not entry.timer:is_closing() then
      entry.timer:stop()
    end
  end)
end

local function touch_req_timer(id)
  local entry = id and pending[id] or nil
  if not entry or not entry.timer or not entry.on_timeout or not entry.timeout_ms or entry.timeout_ms <= 0 then
    return
  end
  pcall(function()
    if not entry.timer:is_closing() then
      entry.timer:stop()
      entry.timer:start(entry.timeout_ms, 0, entry.on_timeout)
    end
  end)
end

local function handle_update(params)
  if type(params) ~= "table" then
    return
  end
  local sid = params.sessionId or params.session_id
  -- Support both standard ACP shapes:
  -- 1) { sessionId, update = { sessionUpdate = "agent_message_chunk", content = ... } }
  -- 2) { sessionId, sessionUpdate = { type = "agent_message_chunk", content = ... } }
  local upd = nil
  local kind = nil
  if type(params.update) == "table" then
    upd = params.update
    kind = upd.sessionUpdate or upd.type
  elseif type(params.sessionUpdate) == "table" then
    upd = params.sessionUpdate
    kind = upd.type or upd.sessionUpdate
  end
  if not upd or not kind then
    return
  end

  if kind == "current_model_update" then
    local mid = upd.currentModelId or upd.modelId or upd.current_model_id
    if type(mid) == "string" and mid ~= "" then
      if sid then
        session_models[sid] = mid
      end
      current_model_id = mid
    end
    return
  end
  if kind == "config_option_update" then
    update_models_from_session(upd, sid)
    return
  end
  if kind == "available_commands_update" then
    local cmds = upd.availableCommands or upd.available_commands
    if sid and type(cmds) == "table" then
      local map = {}
      for _, c in ipairs(cmds) do
        if type(c) == "table" and type(c.name) == "string" and c.name ~= "" then
          map[c.name:gsub("^/", ""):lower()] = c
        end
      end
      session_commands[sid] = map
    end
    return
  end
  local ctx_used, ctx_size = nil, nil
  if kind == "usage_update" then
    ctx_used, ctx_size = record_context_usage(sid, upd)
  end

  local turn = sid and active_turns[sid] or nil
  if not turn then
    return
  end

  if turn.req_id and (kind == "agent_message_chunk" or kind == "agent_thought_chunk" or kind == "tool_call" or kind == "tool_call_update" or kind == "usage_update") then
    touch_req_timer(turn.req_id)
  end
  local chunk = extract_text_from_content(upd.content)
  if turn.metrics then
    merge_usage(turn.metrics, upd)
    if ctx_used ~= nil then turn.metrics.ctx_used = ctx_used end
    if ctx_size ~= nil then turn.metrics.ctx_size = ctx_size end
    local has_text = (kind == "agent_message_chunk" or kind == "agent_thought_chunk") and chunk and chunk:find("%S")
    if turn.sent_at and not turn.first and (has_text or kind == "tool_call") then
      turn.first = vim.uv.hrtime()
      turn.metrics.first_response_kind = kind
    end
  end
  if kind == "agent_message_chunk" and chunk and chunk ~= "" then
    turn.text[#turn.text + 1] = chunk
  end
  if turn.on_chunk then
    pcall(turn.on_chunk, chunk or "", kind, upd)
  end
end

local function stop_req_timer(t)
  if t then
    pcall(function()
      if not t:is_closing() then
        t:stop()
        t:close()
      end
    end)
  end
end

local function default_timeout_ms(method)
  if method == "session/prompt" then
    return tonumber(vim.g.inkstone_acp_prompt_timeout_ms) or 180000
  end
  -- The two dsh catalog routes can each wait 20s on the first session.
  local dsh = method == "session/new" and active_cmd and backend.acp_name(active_cmd[1]) == "dsh"
  return tonumber(vim.g.inkstone_acp_request_timeout_ms) or (dsh and 45000 or 30000)
end

local function resolve_canonical_path(p)
  if type(p) ~= "string" or p == "" or p:find("\0", 1, true) then
    return nil
  end
  local abs = vim.fn.fnamemodify(p, ":p")
  local real = vim.uv.fs_realpath(abs)
  if real and real ~= "" then
    return platform.normalize(real)
  end
  -- Walk up to the nearest existing ancestor so creating files inside new
  -- subdirectories (e.g. bsp/sub/file.odin) still resolves safely inside root.
  local tail = {}
  local cur = abs:gsub("[/\\]+$", "")
  for _ = 1, 64 do
    local base = vim.fn.fnamemodify(cur, ":t")
    local parent = vim.fn.fnamemodify(cur, ":h")
    if base == "" or base == ".." or not parent or parent == cur then
      return nil
    end
    if base ~= "." then
      table.insert(tail, 1, base)
    end
    local real_parent = vim.uv.fs_realpath(parent)
    if real_parent and real_parent ~= "" then
      local out = platform.normalize(real_parent)
      for _, seg in ipairs(tail) do
        out = platform.join(out, seg)
      end
      return platform.normalize(out)
    end
    cur = parent
  end
  return nil
end

local function is_path_within_root(target_path, root_dir)
  local rt = resolve_canonical_path(target_path)
  local rr = resolve_canonical_path(root_dir)
  if not rt or not rr then
    return false
  end
  if platform.path_key(rt) == platform.path_key(rr) then
    return true
  end
  return platform.relative_to(rt, rr) ~= nil
end

local function session_path(sid, path)
  local root = session_cwds[sid]
  if not root or type(path) ~= "string" or path == "" or path:find("\0", 1, true) then return end
  if not path:match("^/") and not (platform.is_win and (path:match("^%a:") or path:sub(1, 1) == "\\")) then path = platform.join(root, path) end
  if is_path_within_root(path, root) then return resolve_canonical_path(path) end
end

local function read_file_for_agent(params)
  params = params or {}
  local sid = params.sessionId or params.session_id
  if not session_cwds[sid] then return nil, "unknown session for fs/read_text_file" end
  local path = session_path(sid, params.path)
  if not path then return nil, "path outside session root" end
  local first = math.max(1, math.floor(tonumber(params.line) or 1))
  local count = math.max(0, math.min(2000, math.floor(tonumber(params.limit) or 2000)))
  local max_bytes = 2 * 1024 * 1024
  local key = platform.path_key(path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and platform.path_key(vim.api.nvim_buf_get_name(b)) == key then
      local n = vim.api.nvim_buf_line_count(b)
      if first > n then return { content = "" } end
      local last = math.min(first + count - 1, n)
      if vim.api.nvim_buf_get_offset(b, last) - vim.api.nvim_buf_get_offset(b, first - 1) > max_bytes then
        return nil, "requested text too large"
      end
      return { content = table.concat(vim.api.nvim_buf_get_lines(b, first - 1, last, false), "\n") }
    end
  end
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" or stat.size > max_bytes then return nil, "unreadable or oversized file" end
  local ok, lines = pcall(vim.fn.readfile, path, "", math.min(first + count - 1, max_bytes))
  if not ok then return nil, tostring(lines) end
  return { content = first <= #lines and table.concat(lines, "\n", first) or "" }
end

local function record_rejected_tool(sid, tc)
  local turn = sid and active_turns[sid] or nil
  if not turn then return end
  local kind_lbl = (tc and type(tc.kind) == "string" and tc.kind ~= "") and tc.kind or "tool"
  local title_lbl = (tc and type(tc.title) == "string" and tc.title ~= "") and tc.title or nil
  local label = title_lbl and (kind_lbl .. ": " .. title_lbl) or kind_lbl
  if #label > 48 then
    label = label:sub(1, 45) .. "..."
  end
  turn.rejected_tools = turn.rejected_tools or {}
  if #turn.rejected_tools < 8 then
    turn.rejected_tools[#turn.rejected_tools + 1] = label
  end
end

local function pick_option_result(options, decision)
  if type(options) == "table" then
    if decision == "allow_always" then
      for _, opt in ipairs(options) do
        if type(opt) == "table" then
          local kind = tostring(opt.kind or ""):lower()
          local oid = opt.optionId or opt.option_id or opt.id
          if oid and kind == "allow_always" then
            return { outcome = { outcome = "selected", optionId = oid } }
          end
        end
      end
      decision = "allow_once"
    end
    if decision == "allow_once" then
      for _, opt in ipairs(options) do
        if type(opt) == "table" then
          local kind = tostring(opt.kind or ""):lower()
          local oid = opt.optionId or opt.option_id or opt.id
          if oid and kind == "allow_once" then
            return { outcome = { outcome = "selected", optionId = oid } }
          end
        end
      end
      for _, opt in ipairs(options) do
        if type(opt) == "table" then
          local kind = tostring(opt.kind or ""):lower()
          local oid = opt.optionId or opt.option_id or opt.id
          if oid and kind:find("allow", 1, true) then
            return { outcome = { outcome = "selected", optionId = oid } }
          end
        end
      end
    end
    if decision == "reject" then
      for _, opt in ipairs(options) do
        if type(opt) == "table" then
          local kind = tostring(opt.kind or ""):lower()
          local oid = opt.optionId or opt.option_id or opt.id
          if oid and (kind:find("reject", 1, true) or kind:find("deny", 1, true)) then
            return { outcome = { outcome = "selected", optionId = oid } }
          end
        end
      end
    end
  end
  return { outcome = { outcome = "cancelled" } }
end

local TOOL_PATH_FIELDS = {
  "Path", "path", "file_path", "filePath", "target_path", "TargetFile", "DirectoryPath", "cwd", "Cwd",
}

local function collect_tool_paths(tc, sid)
  local paths = {}
  local seen = {}
  local outside_workspace = false
  local locations = tc and tc.locations or nil
  local has_locations = type(locations) == "table" and vim.islist(locations) and #locations > 0
  local function record(p, is_loc)
    if type(p) ~= "string" or p == "" then
      if is_loc then outside_workspace = true end
      return
    end
    if not seen[p] then
      seen[p] = true
      paths[#paths + 1] = p
    end
    if not session_path(sid, p) then
      outside_workspace = true
    end
  end
  if has_locations then
    for _, loc in ipairs(locations) do
      record(type(loc) == "table" and loc.path or nil, true)
    end
  end
  if type(tc) == "table" then
    for _, tbl in ipairs({ tc.rawInput, tc.args }) do
      if type(tbl) == "table" then
        for _, field in ipairs(TOOL_PATH_FIELDS) do
          local v = tbl[field]
          if type(v) == "string" and v ~= "" then
            record(v, false)
          end
        end
      end
    end
  end
  return paths, has_locations, outside_workspace
end

local function extract_tool_command(tc)
  if type(tc) ~= "table" then
    return nil
  end
  for _, tbl in ipairs({ tc.rawInput, tc.args }) do
    if type(tbl) == "table" then
      for _, field in ipairs({ "CommandLine", "command", "cmd" }) do
        local v = tbl[field]
        if type(v) == "string" and vim.trim(v) ~= "" then
          return v
        end
      end
    end
  end
  local kind = tostring(tc.kind or ""):lower()
  if kind == "execute" and type(tc.title) == "string" and vim.trim(tc.title) ~= "" then
    return tc.title
  end
  return nil
end

local function classify_tool_risk(tc, _sid, outside_workspace)
  if outside_workspace then
    return true, "目标路径位于当前工程根目录之外"
  end
  if type(tc) == "table" then
    local raw = tc.rawInput
    local args = tc.args
    if (type(raw) == "table" and raw.BypassSandbox == true)
      or (type(args) == "table" and args.BypassSandbox == true) then
      return true, "请求绕过沙箱执行 (BypassSandbox)"
    end
    if tostring(tc.kind or ""):lower() == "delete" then
      return true, "删除文件操作"
    end
  end
  local cmd = extract_tool_command(tc)
  if type(cmd) ~= "string" or cmd == "" then
    return false, nil
  end
  local cmd_lower = cmd:lower()
  local padded = " " .. cmd_lower .. " "
  local padded_raw = " " .. cmd .. " "

  -- Privilege escalation
  for _, pat in ipairs({
    "[%s;&|(]sudo%s",
    "[%s;&|(]doas%s",
    "[%s;&|(]pkexec%s",
    "[%s;&|(]su%s",
  }) do
    if padded:match(pat) then
      return true, "提权命令 (sudo/su/doas)"
    end
  end

  -- Remote pipe-to-shell
  if cmd_lower:find("curl", 1, true) or cmd_lower:find("wget", 1, true) then
    for _, pat in ipairs({
      "|%s*[%w/%._-]*sh[%s;&|)]",
      "|%s*bash[%s;&|)]",
      "|%s*zsh[%s;&|)]",
      "|%s*fish[%s;&|)]",
      "|%s*python[23]?[%s;&|)]",
      "|%s*perl[%s;&|)]",
      "|%s*ruby[%s;&|)]",
      "|%s*node[%s;&|)]",
      "|%s*iex[%s;&|)]",
      "|%s*invoke%-expression[%s;&|)]",
    }) do
      if padded:match(pat) then
        return true, "远程脚本管道执行"
      end
    end
  end

  -- Recursive / forced deletion
  for _, pat in ipairs({
    "[%s;&|(]rm%s+[^;&|]*%-[%a]*[rf]",
    "[%s;&|(]rm%s+[^;&|]*%-%-recursive",
    "[%s;&|(]rm%s+[^;&|]*%-%-force",
    "[%s;&|(]find%s+[^;&|]*%-delete[%s;&|)]",
    "[%s;&|(]shred[%s;&|)]",
    "remove%-item%s+[^;&|]*%-recurse",
    "remove%-item%s+[^;&|]*%-force",
    "[%s;&|(]rd%s+[^;&|]*/[sq]",
    "[%s;&|(]rmdir%s+[^;&|]*/[sq]",
    "[%s;&|(]del%s+[^;&|]*/[sq]",
  }) do
    if padded:match(pat) then
      return true, "强制或递归删除命令"
    end
  end

  -- Destructive / remote-pushing Git
  if padded:match("[%s;&|(]git%s+[^;&|]*push[%s;&|)]") then
    return true, "Git 远程推送 (git push)"
  end
  if padded:match("[%s;&|(]git%s+[^;&|]*reset%s+[^;&|]*%-%-hard") then
    return true, "破坏性 Git 重置 (git reset --hard)"
  end
  if padded:match("[%s;&|(]git%s+[^;&|]*clean%s+[^;&|]*%-[%a]*[fd]") then
    return true, "破坏性 Git 清理 (git clean)"
  end
  if padded:match("[%s;&|(]git%s+[^;&|]*checkout%s+%-%-%s*%.")
    or padded:match("[%s;&|(]git%s+[^;&|]*checkout%s+%.[%s;&|)]")
    or padded:match("[%s;&|(]git%s+[^;&|]*restore%s+[^;&|]*%.[%s;&|)]") then
    return true, "丢弃工作区改动 (git checkout/restore)"
  end
  if padded_raw:match("[%s;&|(]git%s+[^;&|]*branch%s+[^;&|]*%-D[%s;&|)]") then
    return true, "强制删除分支 (git branch -D)"
  end

  -- External package publishing
  for _, tool in ipairs({ "npm", "pnpm", "yarn", "cargo", "gem", "poetry" }) do
    if padded:match("[%s;&|(]" .. tool .. "%s+publish[%s;&|)]") then
      return true, "外部发布命令 (publish/upload)"
    end
  end
  if padded:match("[%s;&|(]twine%s+upload[%s;&|)]") then
    return true, "外部发布命令 (publish/upload)"
  end

  -- System / disk / recursive permission changes
  for _, tool in ipairs({
    "mkfs[%w%.%-]*", "fdisk", "parted", "shutdown", "reboot", "poweroff", "halt", "systemctl", "launchctl",
  }) do
    if padded:match("[%s;&|(]" .. tool .. "[%s;&|)]") then
      return true, "系统级或权限变更命令"
    end
  end
  if padded:match("[%s;&|(]dd%s+[^;&|]*if=")
    or padded:match("[%s;&|(]chmod%s+[^;&|]*%-r[%s;&|)]")
    or padded:match("[%s;&|(]chmod%s+[^;&|]*777[%s;&|)]")
    or padded:match("[%s;&|(]chown%s+[^;&|]*%-r[%s;&|)]") then
    return true, "系统级或权限变更命令"
  end

  -- Sensitive system / credential paths
  for _, needle in ipairs({
    "~/.ssh", "~/.aws", "~/.gnupg", "~/.kube", "~/.netrc", "id_rsa", "id_ed25519", "c:\\windows\\",
  }) do
    if cmd_lower:find(needle, 1, true) then
      return true, "命令涉及敏感系统或凭证路径"
    end
  end
  for _, pat in ipairs({
    "[%s\"'=:]/etc/",
    "[%s\"'=:]/root/",
    "[%s\"'=:]/system/",
  }) do
    if padded:match(pat) then
      return true, "命令涉及敏感系统或凭证路径"
    end
  end

  return false, nil
end

local function pump_perm_queue()
  if active_perm or #perm_queue == 0 then
    return
  end
  local item = table.remove(perm_queue, 1)
  local turn = item.sid and active_turns[item.sid] or nil
  local policy = item.sid and session_policies[item.sid] or nil
  if not job_id or job_id ~= item.job_id or not turn or turn.cancelled then
    if job_id and job_id == item.job_id then
      reply_result(item.msg_id, { outcome = { outcome = "cancelled" } })
    end
    pump_perm_queue()
    return
  end
  if policy and policy.mode == "auto" and not item.outside_workspace and not item.risky then
    if turn.metrics then
      turn.metrics.auto_approved = (turn.metrics.auto_approved or 0) + 1
    end
    reply_result(item.msg_id, pick_option_result(item.options, "allow_once"))
    if turn.req_id then touch_req_timer(turn.req_id) end
    pump_perm_queue()
    return
  end
  local replied = false
  local entry = { sid = item.sid, close = nil }
  local function decide(decision)
    if replied then return end
    replied = true
    if active_perm == entry then
      active_perm = nil
    end
    local cur_policy = item.sid and session_policies[item.sid] or nil
    local reply_decision = decision
    if (decision == "switch_auto" or decision == "allow_always") and not item.outside_workspace and not item.risky and cur_policy then
      cur_policy.mode = "auto"
      reply_decision = "allow_once"
    elseif decision == "reject" or decision == nil then
      reply_decision = "reject"
      record_rejected_tool(item.sid, item.tc)
    end
    if job_id and job_id == item.job_id then
      reply_result(item.msg_id, pick_option_result(item.options, reply_decision))
    end
    local cur_turn = item.sid and active_turns[item.sid] or nil
    if cur_turn and cur_turn.req_id then
      touch_req_timer(cur_turn.req_id)
    end
    pump_perm_queue()
  end
  entry.decide = decide
  active_perm = entry
  if not policy or type(policy.on_permission) ~= "function" then
    decide("reject")
    return
  end
  vim.schedule(function()
    if replied or active_perm ~= entry then
      return
    end
    local ok, close_fn = pcall(policy.on_permission, item.req, decide)
    if ok and type(close_fn) == "function" then
      entry.close = close_fn
    elseif not ok then
      decide("reject")
    end
  end)
end

local function cancel_session_permissions(sid)
  local kept = {}
  for _, item in ipairs(perm_queue) do
    if sid == nil or item.sid == sid then
      if job_id and job_id == item.job_id then
        reply_result(item.msg_id, { outcome = { outcome = "cancelled" } })
      end
    else
      kept[#kept + 1] = item
    end
  end
  perm_queue = kept
  if active_perm and (sid == nil or active_perm.sid == sid) then
    local ap = active_perm
    active_perm = nil
    if ap.close then pcall(ap.close) end
    if ap.decide then pcall(ap.decide, "cancelled") end
  end
end

local function dispatch_permission_request(msg_id, params)
  local sid = type(params) == "table" and (params.sessionId or params.session_id) or nil
  local policy = sid and session_policies[sid] or nil
  local tc = type(params) == "table" and type(params.toolCall) == "table" and params.toolCall or nil
  local tc_kind = tc and tostring(tc.kind or ""):lower() or ""
  local tc_title = tc and type(tc.title) == "string" and tc.title or ""
  local loc_paths, has_locations, outside_workspace = collect_tool_paths(tc, sid)
  local is_risky, risk_reason = classify_tool_risk(tc, sid, outside_workspace)
  local options = type(params) == "table" and params.options or nil
  local is_agent_like = policy and (policy.mode == "agent" or policy.mode == "auto")
  local turn = sid and active_turns[sid] or nil

  -- Fast allow: read/search inside workspace in Ask mode (when opted in)
  if policy and policy.allow_read_tools and (tc_kind == "read" or tc_kind == "search")
    and has_locations and not outside_workspace then
    reply_result(msg_id, pick_option_result(options, "allow_once"))
    return
  end
  -- Fast allow: read/search inside workspace in Agent/Auto mode
  if is_agent_like and (tc_kind == "read" or tc_kind == "search") and not outside_workspace then
    reply_result(msg_id, pick_option_result(options, "allow_once"))
    return
  end
  -- Fast allow: routine in-workspace operations in Auto mode (always send allow_once so Inkstone keeps inspecting)
  if policy and policy.mode == "auto" and not outside_workspace and not is_risky then
    if turn and turn.metrics then
      turn.metrics.auto_approved = (turn.metrics.auto_approved or 0) + 1
    end
    reply_result(msg_id, pick_option_result(options, "allow_once"))
    if turn and turn.req_id then
      touch_req_timer(turn.req_id)
    end
    return
  end
  -- Non-agent or headless: synchronously reject mutating/unknown tools
  if not is_agent_like or type(policy.on_permission) ~= "function" then
    record_rejected_tool(sid, tc)
    reply_result(msg_id, pick_option_result(options, "reject"))
    return
  end
  -- Interactive Agent / Auto risk approval via FIFO queue; pause prompt inactivity timer while awaiting user
  if turn and turn.req_id then
    pause_req_timer(turn.req_id)
  end
  perm_queue[#perm_queue + 1] = {
    msg_id = msg_id,
    job_id = job_id,
    sid = sid,
    tc = tc,
    options = options,
    outside_workspace = outside_workspace,
    risky = is_risky,
    req = {
      session_id = sid,
      mode = policy.mode,
      kind = tc_kind ~= "" and tc_kind or "tool",
      title = tc_title,
      paths = loc_paths,
      cwd = sid and session_cwds[sid] or nil,
      outside_workspace = outside_workspace,
      risky = is_risky,
      risk_reason = risk_reason,
    },
  }
  pump_perm_queue()
end

local function handle_incoming_request(msg)
  local method = msg.method
  if method == "fs/read_text_file" then
    local res, err = read_file_for_agent(msg.params)
    if err then
      reply_error(msg.id, -32602, err)
    else
      reply_result(msg.id, res)
    end
    return
  end
  if method == "session/request_permission" then
    dispatch_permission_request(msg.id, msg.params)
    return
  end
  reply_error(msg.id, -32601, "Method not supported by inkstone-nvim: " .. tostring(method))
end

local function handle_message(msg)
  if type(msg) ~= "table" then
    return
  end
  -- Incoming request from agent
  if msg.id ~= nil and msg.method ~= nil then
    handle_incoming_request(msg)
    return
  end
  -- Response to our outgoing request
  if msg.id ~= nil and (msg.result ~= nil or msg.error ~= nil) then
    local entry = pending[msg.id]
    pending[msg.id] = nil
    if entry then
      stop_req_timer(entry.timer)
      if entry.cb then
        local ok, why = pcall(entry.cb, msg.error, msg.result)
        if not ok then vim.notify(tostring(why), vim.log.levels.ERROR) end
      end
    end
    notify_busy()
    return
  end
  -- Notification from agent
  if msg.method == "session/update" then
    handle_update(msg.params)
  end
end

local function fail_all_pending(err_msg)
  local err = { code = -32000, message = err_msg }
  local p = pending
  local q = ready_queue
  local pq = pending_prompts
  pending = {}
  ready_queue = {}
  pending_prompts = {}
  cancelling_sessions = {}
  active_turns = {}
  for _, entry in pairs(p) do
    stop_req_timer(entry.timer)
    if entry.cb then
      pcall(entry.cb, err, nil)
    end
  end
  for _, cb in ipairs(q) do
    pcall(cb, err)
  end
  for _, list in pairs(pq) do
    for _, item in ipairs(list) do
      if item.opts and item.opts.on_done then
        pcall(item.opts.on_done, err, "", nil)
      end
    end
  end
  notify_busy()
end

local function flush_ready(err)
  local q = ready_queue
  ready_queue = {}
  for _, cb in ipairs(q) do
    pcall(cb, err)
  end
end

local function spawn(raw_cmd, probe)
  local stdout_buf = ""
  if probe then
    probe.bin = vim.fn.fnamemodify(raw_cmd[1], ":t")
    probe.started = vim.uv.hrtime()
  end
  local env
  if platform.is_linux and backend.acp_name(raw_cmd[1]) == "dsh" then
    -- dsh's Linux flock binding calls process.report.getReport() to identify libc.
    -- Network diagnostics can block the first session on reverse DNS.
    local options = vim.env.NODE_OPTIONS or ""
    if not (" " .. options .. " "):find("%s%-%-report%-exclude%-network%s") then
      env = { NODE_OPTIONS = (options == "" and "" or options .. " ") .. "--report-exclude-network" }
    end
  end
  return pcall(vim.fn.jobstart, platform.resolve_cmd(raw_cmd), {
    env = env,
    rpc = false,
    -- SIGTSTP isolation is Unix-only. Keep Windows stdio jobs attached like probes.
    detach = not platform.is_win and not (probe and probe.temporary),
    on_stdout = function(id, data)
      if (id ~= job_id and not probe) or not data then
        return
      end
      stdout_buf = stdout_buf .. table.concat(data, "\n")
      while true do
        local nl = stdout_buf:find("\n", 1, true)
        if not nl then
          break
        end
        local line = stdout_buf:sub(1, nl - 1):gsub("\r$", "")
        stdout_buf = stdout_buf:sub(nl + 1)
        if line ~= "" then
          local ok, msg = pcall(vim.json.decode, line)
          if probe and id ~= job_id then
            if ok and type(msg) == "table" and not msg.method and msg.id == probe.id then
              if probe.receive then probe.receive(msg) end
            end
          elseif ok then
            handle_message(msg)
          else
            push_stderr("JSON decode error: " .. line:sub(1, 200))
          end
        end
      end
    end,
    on_stderr = function(id, data)
      if not data or (id ~= job_id and not (probe and probe.receive)) then return end
      for _, line in ipairs(data) do
        local clean = line:gsub("\r$", "")
        if id ~= job_id then
          -- Candidate stderr can contain credentials. Only surface known categories.
          local msg = clean:lower()
          if msg:find("model listing") and msg:find("failed") then
            if msg:find("timed out") or msg:find("timeout") then
              -- Either provider can time out before initialize returns. Never echo the URL or error.
              if msg:find("[llm-deepseek-account]", 1, true) then probe.account_timeout = true end
              if msg:find("[llm-deepseek-api-key]", 1, true) then probe.key_timeout = true end
              local route = probe.account_timeout and (probe.key_timeout and "账号/API Key " or "账号 ")
                or probe.key_timeout and "API Key " or ""
              probe.hint = route .. "模型列表超时已回退"
            else
              probe.hint = "模型列表查询失败"
            end
          elseif msg:find("econnrefused") then
            probe.hint = "连接被拒绝"
          elseif msg:find("enotfound") or msg:find("eai_again") then
            probe.hint = "域名解析失败"
          elseif msg:find("etimedout") then
            probe.hint = "网络请求超时"
          end
        elseif clean ~= "" then
          push_stderr(clean)
        end
      end
    end,
    on_exit = function(ev_id, code)
      if ev_id ~= job_id then
        if probe then
          probe.exited = code
          if probe.receive then probe.receive() end
        end
        return
      end
      local prev_id = job_id
      if state == "starting" then
        -- Let initialize own the retry and the shared queue of callers.
        for id, entry in pairs(pending) do
          if entry.method == "initialize" then
            handle_message({ id = id, error = { code = -32000, message = "ACP exited during initialize: " .. code } })
            return
          end
        end
      end
      if code ~= 0 and not stopping_intentionally then backend.reject("acp", automatic) end
      job_id, active_cmd, automatic, retire_id = nil, nil, nil, nil
      available_models = {}
      models_source = nil
      current_model_id = nil
      agent_capabilities = nil
      effort_options = {}
      session_models = {}
      session_commands = {}
      session_policies = {}
      cancel_session_permissions(nil)
      session_cwds = {}
      reset_usage()
      if state ~= "stopped" then
        state = "stopped"
      end
      if code ~= 0 and code ~= 143 and code ~= 130 then
        last_error = "ACP server exited with code " .. tostring(code)
      end
      if code ~= 0 and not stopping_intentionally then
        local tail = stderr_tail[#stderr_tail] or ""
        pcall(function()
          require("inkstone.plugins.telemetry").record_error(
            "acp",
            "ACP exited unexpectedly (code=" .. tostring(code) .. "): " .. tostring(tail)
          )
        end)
      end
      stopping_intentionally = false
      fail_all_pending("ACP server exited (code=" .. tostring(code) .. ")")
      for _, fn in ipairs(exit_watchers) do
        pcall(fn, prev_id, code)
      end
    end,
  })

end

local function start_process()
  local raw_cmd = active_cmd
  if vim.fn.executable(raw_cmd[1]) == 0 then
    state = "error"
    last_error = "Executable not found: " .. tostring(raw_cmd[1])
    return false, last_error
  end
  stopping_intentionally = false
  stderr_tail = {}
  last_error = nil
  agent_info = nil
  state = "starting"
  notify_busy()

  local started, id = spawn(raw_cmd)
  if not started or id <= 0 then
    state = "error"
    last_error = "Failed to start ACP server (jobstart returned " .. tostring(id) .. ")"
    notify_busy()
    return false, last_error
  end
  job_id = id
  return true, nil
end

-- Use the live process after failover, or the selected candidate before launch.
local function available_cmd()
  if job_id and active_cmd and not vim.g.inkstone_acp_cmd then return active_cmd end
  local cmd, available = backend.choose("acp")
  return available and cmd or nil
end

function M.is_available()
  return available_cmd() ~= nil
end

function M.available_backend()
  local cmd = available_cmd()
  return cmd and backend.acp_name(cmd[1])
end

function M.request(method, params, cb, opts)
  if not job_id or job_id <= 0 then
    if cb then
      cb({ code = -32000, message = "ACP process not running" }, nil)
    end
    return nil
  end
  next_id = next_id + 1
  local id = next_id
  local session_id = (type(params) == "table") and (params.sessionId or params.session_id) or nil
  local timer = nil
  local on_timeout = nil
  local timeout_ms = cb and default_timeout_ms(method) or nil
  if cb then
    if timeout_ms and timeout_ms > 0 then
      timer = vim.uv.new_timer()
      if timer then
        on_timeout = vim.schedule_wrap(function()
          local entry = pending[id]
          if not entry then
            stop_req_timer(timer)
            return
          end
          pending[id] = nil
          stop_req_timer(entry.timer)
          if entry.method == "session/prompt" and entry.session_id then
            M.notify("session/cancel", { sessionId = entry.session_id })
          end
          pcall(entry.cb, { code = -32001, message = "ACP request timed out: " .. tostring(entry.method) }, nil)
          notify_busy()
        end)
        timer:start(timeout_ms, 0, on_timeout)
      end
    end
    pending[id] = {
      cb = cb,
      timer = timer,
      on_timeout = on_timeout,
      timeout_ms = timeout_ms,
      method = method,
      session_id = session_id,
      background = opts and opts.background == true or false,
      label = opts and opts.label or nil,
    }
  end
  local ok, err = send_raw({
    jsonrpc = "2.0",
    id = id,
    method = method,
    params = params or vim.empty_dict(),
  })
  if not ok then
    stop_req_timer(timer)
    pending[id] = nil
    notify_busy()
    if cb then
      cb({ code = -32000, message = err }, nil)
    end
    return nil
  end
  if method == "session/prompt" and pending[id] then
    pending[id].sent_at = vim.uv.hrtime()
  end
  notify_busy()
  return id
end

function M.notify(method, params)
  return send_raw({
    jsonrpc = "2.0",
    method = method,
    params = params or vim.empty_dict(),
  })
end

local function initialize_params()
  return {
    protocolVersion = 1,
    clientCapabilities = {
      fs = {
        readTextFile = true,
        writeTextFile = false,
      },
    },
    clientInfo = {
      name = "inkstone-nvim",
      version = "0.1.0",
    },
  }
end

local function connect(tried)
  local cmd, _, name = backend.choose("acp", tried)
  active_cmd, automatic = cmd, name
  local function failed(err)
    active_cmd, automatic = nil, nil
    backend.reject("acp", name)
    if name then tried[name] = true end
    local _, _, next_name = backend.choose("acp", tried)
    if name and next_name and #ready_queue > 0 then
      vim.notify("[ACP] " .. name .. " 不可用，切换到 " .. next_name, vim.log.levels.WARN)
      return connect(tried)
    end
    state = "error"
    last_error = err.message or vim.inspect(err)
    notify_busy()
    flush_ready(err)
  end
  local ok, err = start_process()
  if not ok then return failed({ code = -32000, message = err }) end
  local connecting = job_id
  M.request("initialize", initialize_params(), function(ierr, res)
    if connecting ~= job_id then return end
    if name and not ierr and (type(res) ~= "table" or res.protocolVersion ~= 1) then
      ierr = { code = -32603, message = "Unsupported ACP initialize response" }
    end
    if ierr then
      local bad_id = job_id
      job_id = nil
      if bad_id and bad_id > 0 then
        stopping_intentionally = true
        pcall(vim.fn.chanclose, bad_id, "stdin")
        pcall(vim.fn.jobstop, bad_id)
      end
      return failed(ierr)
    end
    state = "ready"
    agent_info = type(res) == "table" and res.agentInfo or nil
    agent_capabilities = type(res) == "table" and (res.agentCapabilities or res.agent_capabilities) or nil
    notify_busy()
    flush_ready(nil)
  end)
end

function M.ensure_ready(cb)
  if state == "ready" and job_id then return cb(nil) end
  ready_queue[#ready_queue + 1] = cb
  if state ~= "starting" then connect({}) end
end

function M.capabilities()
  local ac = type(agent_capabilities) == "table" and agent_capabilities or {}
  local sc = ac.sessionCapabilities or ac.session_capabilities
  sc = type(sc) == "table" and sc or {}
  return {
    load = ac.loadSession == true or ac.load_session == true or type(sc.load) == "table",
    resume = type(sc.resume) == "table",
    list = type(sc.list) == "table",
    fork = type(sc.fork) == "table",
    close = type(sc.close) == "table",
  }
end

local function prepare_session(cwd, cb, opts)
  M.ensure_ready(function(err)
    if err then return cb(err) end
    if (opts and (opts.skip_mcp or opts.isolated)) or vim.v.exiting ~= vim.NIL or (_G._inkstone_plugin_options or {}).kaiju == false then
      return cb(nil, {})
    end
    local ok_mod, kaiju = pcall(require, "inkstone.plugins.kaiju")
    if not ok_mod or type(kaiju) ~= "table" or type(kaiju.servers) ~= "function" then
      return cb(nil, {})
    end
    local my_job = job_id
    local my_state = state
    local settled = false
    local function finish(servers)
      if settled then return end
      settled = true
      if state ~= my_state or job_id ~= my_job then
        cb({ code = -32000, message = "ACP server stopped before session start" })
        return
      end
      cb(nil, type(servers) == "table" and servers or {})
    end
    local ok_call = pcall(kaiju.servers, cwd, finish)
    if not ok_call and not settled then
      finish({})
    end
  end)
end

function M.resume_session(session_id, cwd, cb)
  if not session_id or session_id == "" then
    cb({ code = -32602, message = "Missing session_id" }, nil)
    return
  end
  cwd = cwd or vim.fn.getcwd()
  prepare_session(cwd, function(err, servers)
    if err then
      cb(err, nil)
      return
    end
    M.request("session/resume", {
      sessionId = session_id,
      cwd = cwd,
      mcpServers = servers,
    }, function(rerr, res)
      if rerr then
        cb(rerr, nil)
        return
      end
      update_models_from_session(res, session_id)
      owned_session_ids[session_id:lower()] = true
      session_cwds[session_id] = platform.normalize(cwd)
      cb(nil, session_id, res)
    end)
  end)
end

function M.load_session(session_id, cwd, opts)
  opts = opts or {}
  local on_done = opts.on_done or function() end
  if not session_id or session_id == "" then
    on_done({ code = -32602, message = "Missing session_id" }, nil)
    return
  end
  cwd = cwd or vim.fn.getcwd()
  prepare_session(cwd, function(err, servers)
    if err then
      on_done(err, nil)
      return
    end
    next_turn_token = next_turn_token + 1
    local load_turn = {
      token = next_turn_token,
      on_chunk = opts.on_chunk,
      text = {},
    }
    active_turns[session_id] = load_turn
    notify_busy()
    M.request("session/load", {
      sessionId = session_id,
      cwd = cwd,
      mcpServers = servers,
    }, function(lerr, res)
      if active_turns[session_id] == load_turn then
        active_turns[session_id] = nil
      end
      notify_busy()
      if lerr then
        on_done(lerr, nil)
        return
      end
      update_models_from_session(res, session_id)
      owned_session_ids[session_id:lower()] = true
      session_cwds[session_id] = platform.normalize(cwd)
      on_done(nil, res)
    end)
  end)
end

function M.list_sessions(cwd, cb)
  M.ensure_ready(function(err)
    if err then
      cb(err, nil)
      return
    end
    local params = (type(cwd) == "string" and cwd ~= "") and { cwd = cwd } or vim.empty_dict()
    M.request("session/list", params, function(lerr, res)
      if lerr then
        cb(lerr, nil)
        return
      end
      local raw = (type(res) == "table" and type(res.sessions) == "table") and res.sessions or {}
      local out = {}
      for _, s in ipairs(raw) do
        if type(s) == "table" then
          local sid = s.sessionId or s.session_id or s.id
          if type(sid) == "string" and sid ~= "" then
            out[#out + 1] = {
              id = sid,
              cwd = type(s.cwd) == "string" and s.cwd or nil,
              title = type(s.title) == "string" and s.title or sid,
              updated_at = type(s.updatedAt or s.updated_at) == "string" and (s.updatedAt or s.updated_at) or nil,
            }
          end
        end
      end
      cb(nil, out)
    end)
  end)
end

function M.fork_session(session_id, cwd, cb)
  if not session_id or session_id == "" then
    cb({ code = -32602, message = "Missing session_id" }, nil)
    return
  end
  cwd = cwd or vim.fn.getcwd()
  prepare_session(cwd, function(err, servers)
    if err then
      cb(err, nil)
      return
    end
    M.request("session/fork", {
      sessionId = session_id,
      cwd = cwd,
      mcpServers = servers,
    }, function(ferr, res)
      if ferr then
        cb(ferr, nil)
        return
      end
      local sid = type(res) == "table" and (res.sessionId or res.session_id) or nil
      if not sid then
        cb({ code = -32603, message = "session/fork returned no sessionId" }, nil)
        return
      end
      update_models_from_session(res, sid)
      owned_session_ids[sid:lower()] = true
      session_cwds[sid] = platform.normalize(cwd)
      if current_model_id and not session_models[sid] then
        session_models[sid] = current_model_id
      end
      cb(nil, sid, res)
    end)
  end)
end

function M.close_session(session_id, cb)
  if not session_id or session_id == "" then
    if cb then cb(nil) end
    return
  end
  effort_options[session_id] = nil
  session_models[session_id] = nil
  session_ctx_usage[session_id] = nil
  session_commands[session_id] = nil
  session_policies[session_id] = nil
  cancel_session_permissions(session_id)
  session_cwds[session_id] = nil
  if state ~= "ready" or not job_id or job_id <= 0 then
    if cb then cb(nil) end
    return
  end
  M.request("session/close", { sessionId = session_id }, function(err)
    if cb then cb(err) end
  end)
end

local function new_session(cwd, cb, opts, tried)
  prepare_session(cwd, function(err, servers)
    if err then
      cb(err, nil)
      return
    end
    M.request("session/new", {
      cwd = cwd,
      mcpServers = servers,
    }, function(serr, res)
      if serr then
        -- No prompt or session exists yet. A login failure here is safe to retry.
        local ai = package.loaded["inkstone.plugins.ai"]
        if not (opts and opts.isolated) and automatic and not next(session_cwds) and not M.is_busy()
          and ai and ai.is_service_failure(serr) then
          tried[automatic] = true
          backend.reject("acp", automatic, true)
          local _, _, next_name = backend.choose("acp")
          if next_name and not tried[next_name] then
            vim.notify("[ACP] " .. automatic .. " 无法创建会话，切换到 " .. next_name, vim.log.levels.WARN)
            M.stop()
            return new_session(cwd, cb, opts, tried)
          end
        end
        cb(serr, nil)
        return
      end
      local sid = type(res) == "table" and (res.sessionId or res.session_id) or nil
      if type(sid) ~= "string" or sid == "" then
        cb({ code = -32603, message = "session/new returned no sessionId" }, nil)
        return
      end
      owned_session_ids[sid:lower()] = true
      -- A text-only request must not expose workspace reads or change the selected model.
      if opts and opts.isolated then return cb(nil, sid, res) end
      update_models_from_session(res, sid)
      session_cwds[sid] = platform.normalize(cwd)
      if current_model_id and not session_models[sid] then
        session_models[sid] = current_model_id
      end
      cb(nil, sid, res)
    end, { background = opts and opts.background == true, label = opts and opts.label or nil })
  end, opts)
end

function M.new_session(cwd, cb, opts)
  new_session(cwd or vim.fn.getcwd(), cb, opts, {})
end

function M.set_session_policy(session_id, opts)
  if not session_id then
    return
  end
  if type(opts) ~= "table" then
    session_policies[session_id] = nil
    return
  end
  local mode = opts.mode == "auto" and "auto" or (opts.mode == "agent" and "agent" or "ask")
  session_policies[session_id] = {
    allow_read_tools = opts.allow_read_tools == true or mode == "agent" or mode == "auto",
    mode = mode,
    on_permission = type(opts.on_permission) == "function" and opts.on_permission or nil,
  }
end

function M.session_model(sid)
  return sid and session_models[sid] or nil
end

function M.session_context_usage(sid)
  local entry = sid and session_ctx_usage[sid] or nil
  return entry and vim.deepcopy(entry) or nil
end

function M.session_has_command(sid, name)
  if type(sid) ~= "string" or sid == "" or type(name) ~= "string" or name == "" then
    return false
  end
  local cmds = session_commands[sid]
  return type(cmds) == "table" and cmds[name:gsub("^/", ""):lower()] ~= nil
end

function M.set_model(session_id, model_id, cb, opts)
  if not session_id or not model_id or model_id == "" then
    if cb then
      cb({ code = -32602, message = "Missing session_id or model_id" }, nil)
    end
    return
  end
  local session_only = opts and opts.session_only == true
  M.request("session/set_model", {
    sessionId = session_id,
    modelId = model_id,
  }, function(err)
    if err and err.code == -32601 then
      M.request("session/set_config_option", {
        sessionId = session_id,
        configId = "model",
        value = model_id,
      }, function(cerr, result)
        if not cerr then
          remember_effort(session_id, type(result) == "table" and result.configOptions or {})
          session_models[session_id] = model_id
          if not session_only then
            current_model_id = model_id
          end
        end
        if cb then
          cb(cerr, not cerr and model_id or nil)
        end
      end)
      return
    end
    if not err then
      effort_options[session_id] = nil
      session_models[session_id] = model_id
      if not session_only then
        current_model_id = model_id
      end
    end
    if cb then
      cb(err, not err and model_id or nil)
    end
  end)
end

function M.models()
  return {
    current = current_model_id,
    available = vim.deepcopy(available_models),
  }
end

local function dispatch_prompt(session_id, text, opts, queued_at)
  local dispatched = vim.uv.hrtime()
  local started = dispatched
  local metrics = { queue_ms = (dispatched - queued_at) / 1e6 }
  metrics.backend = active_cmd and vim.fn.fnamemodify(active_cmd[1], ":t")
  if opts.on_dispatch then pcall(opts.on_dispatch) end
  next_turn_token = next_turn_token + 1
  local turn = {
    token = next_turn_token,
    on_chunk = opts.on_chunk,
    text = {},
    metrics = metrics,
    cancelled = false,
    background = opts.background == true,
    label = opts.label,
  }
  active_turns[session_id] = turn
  cancelling_sessions[session_id] = nil
  notify_busy()
  local rpc_opts = { background = turn.background, label = turn.label }
  local effort = effort_options[session_id]
  local function finish(err, res, finished)
    if active_turns[session_id] == turn then
      active_turns[session_id] = nil
    end
    if active_turns[session_id] == nil then
      cancelling_sessions[session_id] = nil
    end
    metrics.request_ms = (finished - started) / 1e6
    if turn.first then
      metrics.first_response_ms = (turn.first - started) / 1e6
      metrics.backend_wait_ms = (turn.first - turn.sent_at) / 1e6
      metrics.generation_ms = (finished - turn.first) / 1e6
    end
    merge_usage(metrics, res)
    if not err and turn.sent then
      session_usage.turns = session_usage.turns + 1
      for key in pairs(usage_keys) do session_usage[key] = session_usage[key] + (metrics[key] or 0) end
    end
    if turn.cancelled then
      err = nil
      res = type(res) == "table" and res or {}
      res.stopReason = res.stopReason or "cancelled"
    end
    if turn.rejected_tools and #turn.rejected_tools > 0 then
      metrics.rejected_tools = turn.rejected_tools
    end
    local full_text = table.concat(turn.text, "")
    if opts.on_done then
      local ok, why = pcall(opts.on_done, err, full_text, res, metrics)
      if not ok then vim.notify(tostring(why), vim.log.levels.ERROR) end
    end
    local q = pending_prompts[session_id]
    while not active_turns[session_id] and not cancelling_sessions[session_id] and q and #q > 0 do
      local nxt = table.remove(q, 1)
      if #q == 0 then
        pending_prompts[session_id] = nil
      end
      if not nxt.opts.skip_queued or not nxt.opts.skip_queued() then
        dispatch_prompt(session_id, nxt.text, nxt.opts, nxt.queued_at)
        return
      end
      if nxt.opts.on_done then
        pcall(nxt.opts.on_done, nil, "", { stopReason = "cancelled" })
      end
    end
    notify_busy()
  end

  -- Keep this turn active through restoration so queued manual work cannot inherit low effort.
  local function set_effort(value, cb)
    return M.request("session/set_config_option", {
      sessionId = session_id, configId = effort.id, value = value,
    }, cb, rpc_opts)
  end
  local function send_prompt(restore)
    local function complete(err, res)
      local finished = vim.uv.hrtime()
      if restore and active_turns[session_id] == turn then
        return set_effort(effort.original, function(reset_err)
          if reset_err then
            effort.invalid = true
            metrics.effort_reset_failed = true
          end
          if active_turns[session_id] == turn then effort_options[session_id] = effort end
          finish(err, res, finished)
        end)
      end
      finish(err, res, finished)
    end
    if turn.cancelled then return complete(nil, {}) end
    started = vim.uv.hrtime()
    metrics.dispatch_prepare_ms = (started - dispatched) / 1e6
    turn.sent = true
    local req_id = M.request("session/prompt", {
      sessionId = session_id, prompt = { { type = "text", text = text } },
    }, complete, rpc_opts)
    turn.req_id = req_id
    if pending[req_id] then
      turn.sent_at = pending[req_id].sent_at
      metrics.send_ms = (turn.sent_at - started) / 1e6
      metrics.timeout_ms = math.max(0, pending[req_id].timeout_ms)
    end
    return req_id
  end
  if effort and effort.invalid then
    metrics.effort_reset_failed = true
    return finish({ message = "无法恢复推理强度，请重新分析" }, nil, started)
  end
  if opts.low_effort and turn.background and effort then
    metrics.reasoning_effort = effort.original
    if effort.original == "medium" or effort.original == "high" or effort.original == "xhigh"
      or effort.original == "max" or effort.original == "" or effort.original == "default" then
      return set_effort("low", function(err)
        if active_turns[session_id] ~= turn or (err and err.code == -32800) then
          turn.cancelled = true
          metrics.effort_reset_failed = true
          effort.invalid = true
          return finish(err, nil, vim.uv.hrtime())
        end
        metrics.reasoning_effort = err and "fallback" or "low"
        send_prompt(not err or err.code == -32001)
      end)
    end
  end
  return send_prompt(false)
end

function M.prompt(session_id, text, opts)
  local queued_at = vim.uv.hrtime()
  opts = opts or {}
  if active_turns[session_id] or cancelling_sessions[session_id] then
    local q = pending_prompts[session_id] or {}
    if opts.replace_queued == true then
      for _, old in ipairs(q) do
        if old.opts and old.opts.on_done then
          pcall(old.opts.on_done, nil, "", { stopReason = "cancelled" })
        end
      end
      q = {}
    end
    q[#q + 1] = { text = text, opts = opts, queued_at = queued_at }
    pending_prompts[session_id] = q
    notify_busy()
    return nil
  end
  return dispatch_prompt(session_id, text, opts, queued_at)
end

function M.cancel(session_id, opts)
  if not session_id then
    return
  end
  opts = opts or {}
  local cur = active_turns[session_id]
  if cur then
    cur.cancelled = true
    cancelling_sessions[session_id] = true
  end
  if opts.clear_queue and pending_prompts[session_id] then
    local q = pending_prompts[session_id]
    pending_prompts[session_id] = nil
    for _, item in ipairs(q) do
      if item.opts and item.opts.on_done then
        pcall(item.opts.on_done, nil, "", { stopReason = "cancelled" })
      end
    end
  end
  cancel_session_permissions(session_id)
  M.notify("session/cancel", { sessionId = session_id })
  notify_busy()
end

function M.on_exit(fn)
  exit_watchers[#exit_watchers + 1] = fn
  return function()
    for i, cb in ipairs(exit_watchers) do
      if cb == fn then table.remove(exit_watchers, i); break end
    end
  end
end

local function stop_process(opts)
  stopping_intentionally = true
  active_cmd, automatic, retire_id = nil, nil, nil
  local id = job_id
  job_id = nil
  state = "stopped"
  available_models = {}
  models_source = nil
  current_model_id = nil
  agent_capabilities = nil
  effort_options = {}
  session_models = {}
  session_ctx_usage = {}
  session_commands = {}
  session_policies = {}
  cancel_session_permissions(nil)
  session_cwds = {}
  reset_usage()
  if id and id > 0 then
    pcall(vim.fn.chanclose, id, "stdin")
    if opts and opts.force then
      local ok, pid = pcall(vim.fn.jobpid, id)
      if ok and pid and pid > 0 then
        pcall(vim.uv.kill, pid, "sigkill")
      end
    end
    pcall(vim.fn.jobstop, id)
  end
  fail_all_pending("ACP server stopped")
end

function M.stop(opts)
  M.cancel_switch()
  stop_process(opts)
end

-- Both the menu and the background switch use the same isolated handshake.
local function check_timeout_ms(target)
  local limit = (target == "dsh" or target == "auto") and 45000 or 30000
  local ms = tonumber(vim.g.inkstone_acp_request_timeout_ms)
  return ms and ms > 0 and math.min(limit, ms) or limit
end

local function quota_check_timeout_ms()
  local deadline = check_timeout_ms()
  local per_attempt = math.floor(math.max(1000, deadline - 1000) / 2)
  return math.max(100, math.min(ai_quota.timeout_ms(), per_attempt, deadline))
end

local function timeout_detail(probe)
  local now = vim.uv.hrtime()
  local init, session = probe.initialize, probe.session
  local stages = { string.format("启动 %.0f ms", ((init or now) - probe.started) / 1e6) }
  if init then stages[#stages + 1] = string.format("initialize %.0f ms", ((session or now) - init) / 1e6) end
  if session then stages[#stages + 1] = string.format("session/new %.0f ms", (now - session) / 1e6) end
  if probe.hint then stages[#stages + 1] = probe.hint end
  local stage = session and "session/new" or init and "initialize" or "启动"
  return string.format("%s 等待 %s（%s）", probe.bin, stage, table.concat(stages, "，"))
end

local function cancel_background_requests()
  local bg_pending = {}
  for id, entry in pairs(pending) do
    if entry.background and entry.method ~= "session/prompt" then
      bg_pending[#bg_pending + 1] = { id = id, entry = entry }
    end
  end
  for _, item in ipairs(bg_pending) do
    pending[item.id] = nil
    stop_req_timer(item.entry.timer)
    if item.entry.cb then
      pcall(item.entry.cb, { code = -32800, message = "cancelled" }, nil)
    end
  end
  for sid, q in pairs(pending_prompts) do
    local kept, dropped = {}, {}
    for _, item in ipairs(q) do
      if item.opts and item.opts.background then
        dropped[#dropped + 1] = item
      else
        kept[#kept + 1] = item
      end
    end
    pending_prompts[sid] = #kept > 0 and kept or nil
    for _, item in ipairs(dropped) do
      if item.opts and item.opts.on_done then
        pcall(item.opts.on_done, nil, "", { stopReason = "cancelled" })
      end
    end
  end
  local bg_sids = {}
  for sid, turn in pairs(active_turns) do
    if turn.background then
      bg_sids[#bg_sids + 1] = sid
    end
  end
  for _, sid in ipairs(bg_sids) do
    local cur = active_turns[sid]
    if cur then
      cur.cancelled = true
      cancelling_sessions[sid] = true
    end
    cancel_session_permissions(sid)
    M.notify("session/cancel", { sessionId = sid })
  end
  if #bg_pending > 0 or #bg_sids > 0 then
    notify_busy()
  end
end

local function begin_check(id, probe, done)
  local cwd = vim.fn.getcwd()
  local info
  local function finish(result, err, ms, session_res, cold_ms)
    probe.receive = nil
    done(result, err, ms, session_res, cold_ms)
  end
  local function send_raw_probe(method, params, track)
    next_id = next_id + 1
    if track ~= false then
      probe.id = next_id
    end
    local packet = vim.json.encode({ jsonrpc = "2.0", id = next_id, method = method, params = params })
    local ok, bytes = pcall(vim.fn.chansend, id, packet .. "\n")
    return ok and bytes > 0
  end
  probe.receive = function(reply)
    if probe.first_info then
      if reply and type(reply.error) ~= "table" and type(reply.result) == "table" then
        local sid2 = reply.result.sessionId or reply.result.session_id
        if type(sid2) == "string" and sid2 ~= "" then
          owned_session_ids[sid2:lower()] = true
          local warm_ms = (vim.uv.hrtime() - probe.warm_session) / 1e6
          send_raw_probe("session/close", { sessionId = sid2 }, false)
          finish(probe.first_info, nil, warm_ms, reply.result, probe.first_ms)
          return
        end
      end
      finish(probe.first_info, nil, probe.first_ms, probe.first_res, nil)
      return
    end
    if not reply then return finish(nil, "ACP 进程已退出 (" .. probe.exited .. ")") end
    local ms = probe.session and (vim.uv.hrtime() - probe.session) / 1e6
    if type(reply.error) == "table" then return finish(nil, reply.error.message or "ACP 请求失败", ms) end
    local result = reply.result
    if not info then
      if type(result) ~= "table" or result.protocolVersion ~= 1 then return finish(nil, "ACP 初始化失败") end
      info = result
      probe.session = vim.uv.hrtime()
      if not send_raw_probe("session/new", { cwd = cwd, mcpServers = {} }, true) then finish(nil, "无法写入 ACP") end
      return
    end
    local sid = type(result) == "table" and (result.sessionId or result.session_id)
    if type(sid) ~= "string" or sid == "" then return finish(nil, "无法建立 ACP 会话", ms) end
    owned_session_ids[sid:lower()] = true
    -- dsh may fetch /models during initialize as well as during the first session/new.
    probe.ready_ms = (vim.uv.hrtime() - probe.started) / 1e6
    local caps = info.agentCapabilities or info.agent_capabilities
    local sessions = type(caps) == "table" and caps.sessionCapabilities
    local has_close = type(sessions) == "table" and sessions.close ~= nil
    if has_close then
      send_raw_probe("session/close", { sessionId = sid }, false)
    end
    if probe.measure_warm and has_close then
      probe.first_info = info
      probe.first_ms = ms
      probe.first_res = result
      probe.warm_session = vim.uv.hrtime()
      if send_raw_probe("session/new", { cwd = cwd, mcpServers = {} }, true) then
        return
      end
      probe.first_info = nil
    end
    finish(info, nil, ms, result, nil)
  end
  probe.initialize = vim.uv.hrtime()
  if not send_raw_probe("initialize", initialize_params(), true) then finish(nil, "无法写入 ACP") end
end

local function extract_session_model(res)
  if type(res) ~= "table" then
    return vim.g.inkstone_ai_model
  end
  local preferred = type(vim.g.inkstone_ai_model) == "string" and vim.trim(vim.g.inkstone_ai_model) or ""
  if type(res.models) == "table" then
    if preferred ~= "" and type(res.models.availableModels) == "table" then
      local low = preferred:lower()
      for _, m in ipairs(res.models.availableModels) do
        local id = type(m) == "table" and (m.modelId or m.id) or nil
        if type(id) == "string" and id:lower() == low then
          return id
        end
      end
    end
    local cur = res.models.currentModelId or res.models.current_model_id
    if type(cur) == "string" and cur ~= "" then
      return cur
    end
  end
  if type(res.configOptions) == "table" then
    for _, opt in ipairs(res.configOptions) do
      if type(opt) == "table" and (opt.category == "model" or opt.id == "model") then
        if preferred ~= "" and type(opt.options) == "table" then
          local low = preferred:lower()
          for _, o in ipairs(opt.options) do
            local id = type(o) == "table" and (o.value or o.id) or nil
            if type(id) == "string" and id:lower() == low then
              return id
            end
          end
        end
        if type(opt.currentValue) == "string" and opt.currentValue ~= "" then
          return opt.currentValue
        end
      end
    end
  end
  return preferred ~= "" and preferred or nil
end

-- Menu probes never acquire the active connection or change failover policy.
function M.probe_service(target, cb)
  local cmd, available = backend.choose("acp", nil, target)
  if not available then return cb("未安装") end
  local probe = { temporary = true, measure_warm = true }
  local started, id = spawn(cmd, probe)
  if not started or id <= 0 then return cb("不可用") end
  local timer
  local function cancel()
    if not timer then return end
    if not timer:is_closing() then timer:close() end
    timer, probe.receive = nil, nil
    pcall(vim.fn.chanclose, id, "stdin")
    pcall(vim.fn.jobstop, id)
  end
  local function report(info, _, ms, session_res, cold_ms)
    cancel()
    local label
    local cold_only = target == "dsh" and not cold_ms
    if target == "dsh" then cold_ms = probe.ready_ms end
    if info and cold_ms and (target == "dsh" or cold_ms >= 1000 or probe.hint) then
      label = cold_ms >= 1000 and string.format("冷启动 %.1fs", cold_ms / 1000)
        or cold_ms < 1 and "冷启动 <1 ms" or string.format("冷启动 %.0f ms", cold_ms)
      if cold_only then label = "延时为冷启动会话，" .. label end
    end
    local detail = label and probe.hint and (label .. " (" .. probe.hint .. ")") or label or probe.hint
    cb(info and "可用" or "不可用", ms, detail, extract_session_model(session_res))
  end
  timer = vim.defer_fn(function()
    if not timer then return end
    if probe.first_info then
      return report(probe.first_info, nil, probe.first_ms, probe.first_res)
    end
    cancel()
    cb("超时", nil, timeout_detail(probe))
  end, check_timeout_ms(target))
  begin_check(id, probe, report)
  return cancel
end

function M.switch_target()
  return checking and checking.target
end

local function cancel_quota_job(op)
  if op.quota_job then
    pcall(op.quota_job.kill, op.quota_job, "sigkill")
    op.quota_job = nil
  end
end

local function discard_candidate(op)
  cancel_quota_job(op)
  if op.probe then op.probe.receive = nil end
  if op.id then
    pcall(vim.fn.chanclose, op.id, "stdin")
    pcall(vim.fn.jobstop, op.id)
    op.id = nil
  end
end

local function end_switch(op)
  checking = nil
  if not op.timer:is_closing() then op.timer:close() end
  discard_candidate(op)
  notify_busy()
end

-- A confirmation may outlive a switch, a prompt, or even the ACP process.
function M.task_guard()
  local job, switch, token, busy = job_id, checking, next_turn_token, M.is_busy()
  return function()
    return job == job_id and switch == checking and token == next_turn_token and busy == M.is_busy()
  end
end

function M.cancel_switch()
  if not checking then return false end
  end_switch(checking)
  return true
end

-- One deadline covers all candidates. Only a validated process replaces the live job.
function M.switch(target, cb, before_commit)
  -- Compare the selected policy: auto and a pinned provider may run the same binary.
  if not checking and target == backend.mode() then return cb(target, nil, true) end
  if not M.can_switch() then
    return cb(nil, "ACP 正忙（" .. busy_detail() .. "），请稍后重试或执行 :AI cancel")
  end
  cancel_background_requests()
  local old, tried = job_id, {}
  local op = { target = target }
  local function fail(reason)
    if checking ~= op then return end
    end_switch(op)
    cb(nil, reason)
  end
  checking = op
  op.timer = vim.defer_fn(function()
    if checking == op then fail("检查超时：" .. timeout_detail(op.probe)) end
  end, check_timeout_ms(target))
  notify_busy()

  local function attempt(previous_error)
    if checking ~= op then return end
    local cmd, available, name = backend.choose("acp", tried, target)
    if previous_error and not name then return fail(previous_error) end
    if not cmd then return fail("未知服务") end
    if not available then return fail("找不到 " .. cmd[1]) end
    local probe = {}
    local acp_done, quota_done = false, false
    local acp_info, acp_err, acp_session_res = nil, nil, nil
    local quota_groups = nil

    local function finalize()
      if checking ~= op or op.probe ~= probe then return end
      if not acp_done or not quota_done then return end
      if old ~= job_id or has_foreground_requests() then
        return fail("原服务状态已改变（" .. busy_detail() .. "），请稍后重试")
      end
      if not acp_info then
        if not name then return fail(acp_err) end
        discard_candidate(op)
        tried[name] = true
        return attempt(acp_err)
      end
      if quota_groups then
        local model_id = extract_session_model(acp_session_res)
        local pct, reset_at = ai_quota.active_quota_info(quota_groups, model_id)
        if pct == 0 then
          local label = backend.acp_name(cmd[1])
          local cd = reset_at and ((reset_at <= os.time()) and "reset" or ai_quota.format_countdown(reset_at)) or nil
          local reason = cd and string.format("%s 剩余额度 0%%（预计 %s 后恢复）", label, cd)
            or string.format("%s 剩余额度 0%%", label)
          if not name then
            return fail(reason)
          end
          discard_candidate(op)
          tried[name] = true
          return attempt(reason)
        end
      end

      if before_commit then
        local ok, why = pcall(before_commit, target)
        if not ok or why then return fail(why) end
      end
      cancel_background_requests()
      stop_process()
      if old then
        for _, fn in ipairs(exit_watchers) do pcall(fn, old, 0) end
      end
      for failed in pairs(tried) do backend.reject("acp", failed, true) end
      backend.set_mode(target)
      job_id, active_cmd, automatic = op.id, cmd, name
      op.id = nil
      state, stopping_intentionally, stderr_tail, last_error = "ready", false, {}, nil
      agent_info, agent_capabilities = acp_info.agentInfo, acp_info.agentCapabilities or acp_info.agent_capabilities
      update_models_from_session(acp_session_res)
      local meta = quota_groups and { quota_groups = quota_groups, quota_backend = cmd[1] } or nil
      end_switch(op)
      cb(cmd[1], nil, false, meta)
    end

    local function complete(info, err, _, session_res)
      if checking ~= op or op.probe ~= probe then return end
      acp_done = true
      acp_info, acp_err, acp_session_res = info, err, session_res
      if not info then
        cancel_quota_job(op)
        quota_done = true
      end
      finalize()
    end

    op.probe = probe
    local qsource = ai_quota.resolve(cmd[1])
    if qsource then
      local qtimeout = quota_check_timeout_ms()
      local ok_q, qjob = pcall(qsource.start, qtimeout, function(res, groups, qerr)
        if checking ~= op or op.probe ~= probe then return end
        op.quota_job = nil
        if not qerr and res and res.code == 0 and type(groups) == "table" and #groups > 0 then
          quota_groups = groups
        end
        quota_done = true
        finalize()
      end)
      if ok_q and qjob then
        op.quota_job = qjob
      else
        quota_done = true
      end
    else
      quota_done = true
    end

    local started, id = spawn(cmd, probe)
    if not started or id <= 0 then return complete(nil, "无法启动 " .. cmd[1]) end
    op.id = id
    begin_check(id, probe, complete)
  end
  attempt()
end

-- Retire only after outstanding turns have finished. Never replay a submitted prompt.
function M.failover(quota_bin)
  if vim.g.inkstone_acp_cmd then return false end
  local name = automatic
  if quota_bin then
    if get_cmd()[1] ~= quota_bin then return false end
    if not job_id then name = select(3, backend.choose("acp")) end
  end
  if not name then return false end
  backend.reject("acp", name, true)
  local _, _, next_name = backend.choose("acp")
  if not next_name and name == "agy" then return false end
  vim.notify("[ACP] " .. name .. " 不可用，后续请求使用 " .. (next_name or "agy"), vim.log.levels.WARN)
  if job_id and state == "ready" then
    retire_id = job_id
    vim.schedule(notify_busy)
  end
  return true
end

function M.teardown()
  M.stop({ force = true })
end

function M.restart(cb)
  M.stop()
  vim.defer_fn(function()
    M.ensure_ready(cb or function() end)
  end, 100)
end

function M.known_session_ids()
  return vim.deepcopy(owned_session_ids)
end

function M.status()
  return {
    mode = backend.mode(),
    state = state,
    available = M.is_available(),
    cmd = get_cmd(),
    active_bin = active_cmd and active_cmd[1] or nil,
    job_id = job_id,
    agent_info = agent_info,
    last_error = last_error,
    current_model = current_model_id,
    available_models = vim.deepcopy(available_models),
    usage = vim.deepcopy(session_usage),
    stderr_tail = vim.deepcopy(stderr_tail),
  }
end

local group = vim.api.nvim_create_augroup("InkstoneAcp", { clear = true })
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    M.stop({ force = true })
  end,
})

M._read_file_for_agent = read_file_for_agent
M._classify_tool_risk = classify_tool_risk
M._set_session_cwd_for_test = function(sid, cwd)
  if sid then
    session_cwds[sid] = cwd and platform.normalize(cwd) or nil
  end
end
M._set_session_commands_for_test = function(sid, names)
  if not sid then return end
  if not names then session_commands[sid] = nil; return end
  local map = {}
  for _, n in ipairs(names) do
    if type(n) == "string" and n ~= "" then
      map[n:gsub("^/", ""):lower()] = { name = n }
    end
  end
  session_commands[sid] = map
end

return M
