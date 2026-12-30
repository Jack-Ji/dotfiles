-- Pure-Lua NDJSON JSON-RPC 2.0 client for Agent Client Protocol (default backend: agy).
-- Zero external dependencies; lazy-starts on first request and works across Linux/macOS/Windows.
local platform = require("inkstone.core.platform")
local M = {}

local job_id = nil
local state = "stopped" -- stopped | starting | ready | error
local agent_info = nil
local agent_capabilities = nil
local last_error = nil
local stdout_buf = ""
local stderr_tail = {}
local next_id = 0
local pending = {} -- id -> { cb = fn, timer = uv_timer|nil, method = str }
local ready_queue = {} -- list of cb(err)
local active_turns = {} -- session_id -> { token = int, on_chunk = fn, text = {}, cancelled = bool }
local next_turn_token = 0
local cancelling_sessions = {} -- session_id -> bool
local pending_prompts = {} -- session_id -> { { text = str, opts = tbl }, ... }
local session_read_policy = {} -- session_id -> boolean (allow read/search tools only)
local session_cwds = {} -- session_id -> normalized session root dir
local exit_watchers = {}
local busy_watchers = {}
local last_busy = false
local stopping_intentionally = false
local available_models = {}
local models_source = nil -- "available_models" | "config_options" | nil
local current_model_id = nil
local session_models = {} -- session_id -> model_id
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

function M.is_busy()
  return state == "starting" or next(active_turns) ~= nil or next(pending) ~= nil or next(pending_prompts) ~= nil
end

local function notify_busy()
  local b = M.is_busy()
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
  local cfg = vim.g.inkstone_acp_cmd
  if type(cfg) == "table" and #cfg > 0 then
    return cfg
  end
  if type(cfg) == "string" and cfg ~= "" then
    return { cfg, "acp", "--stdio" }
  end
  return { "agy", "acp", "--stdio" }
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
  local sent = vim.fn.chansend(job_id, encoded .. "\n")
  if sent == 0 then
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
  return table.concat(get_cmd(), "\0")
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
      vim.fn.mkdir(dir, "p", 0x1ed)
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

local function update_models_from_session(res, sid)
  if type(res) ~= "table" then
    return
  end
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
  if turn.metrics then
    merge_usage(turn.metrics, upd)
    if ctx_used ~= nil then turn.metrics.ctx_used = ctx_used end
    if ctx_size ~= nil then turn.metrics.ctx_size = ctx_size end
    if not turn.first and (kind == "agent_message_chunk" or kind == "agent_thought_chunk" or kind == "tool_call") then
      turn.first = vim.uv.hrtime()
    end
  end
  local chunk = extract_text_from_content(upd.content)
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
  return tonumber(vim.g.inkstone_acp_request_timeout_ms) or 30000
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
  local parent = vim.fn.fnamemodify(abs, ":h")
  local base = vim.fn.fnamemodify(abs, ":t")
  local real_parent = (parent and parent ~= "") and vim.uv.fs_realpath(parent) or nil
  if real_parent and real_parent ~= "" and base ~= "" then
    return platform.normalize(platform.join(real_parent, base))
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

local function handle_permission_request(params)
  -- Strictly decline mutating/unknown tool requests so the agent never writes disk
  -- or runs commands behind Neovim's undo history. Only explicitly allowed read/search
  -- tool calls on sessions opting into read-only exploration may pass.
  local sid = type(params) == "table" and (params.sessionId or params.session_id) or nil
  local allow_read = false
  if sid and session_read_policy[sid] == true and type(params.toolCall) == "table" then
    local tc_kind = tostring(params.toolCall.kind or ""):lower()
    if tc_kind == "read" or tc_kind == "search" then
      local locations = params.toolCall.locations
      allow_read = type(locations) == "table" and vim.islist(locations) and #locations > 0
      if allow_read then
        for _, loc in ipairs(locations) do
          if type(loc) ~= "table" or not session_path(sid, loc.path) then allow_read = false; break end
        end
      end
    end
  end

  local options = type(params) == "table" and params.options or nil
  if type(options) == "table" then
    if allow_read then
      for _, opt in ipairs(options) do
        if type(opt) == "table" then
          local kind = tostring(opt.kind or ""):lower()
          local oid = opt.optionId or opt.option_id or opt.id
          if oid and kind == "allow_once" then
            return {
              outcome = {
                outcome = "selected",
                optionId = oid,
              },
            }
          end
        end
      end
    end
    for _, opt in ipairs(options) do
      if type(opt) == "table" then
        local kind = tostring(opt.kind or ""):lower()
        local oid = opt.optionId or opt.option_id or opt.id
        if oid and (kind:find("reject", 1, true) or kind:find("deny", 1, true)) then
          return {
            outcome = {
              outcome = "selected",
              optionId = oid,
            },
          }
        end
      end
    end
  end
  return {
    outcome = {
      outcome = "cancelled",
    },
  }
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
    reply_result(msg.id, handle_permission_request(msg.params))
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

local function start_process()
  local raw_cmd = get_cmd()
  if vim.fn.executable(raw_cmd[1]) == 0 then
    state = "error"
    last_error = "Executable not found: " .. tostring(raw_cmd[1])
    return false, last_error
  end
  local cmd = platform.resolve_cmd(raw_cmd)
  stopping_intentionally = false
  stdout_buf = ""
  stderr_tail = {}
  last_error = nil
  agent_info = nil
  state = "starting"
  notify_busy()

  local id = vim.fn.jobstart(cmd, {
    rpc = false,
    detach = true,
    on_stdout = function(_, data)
      if not data then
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
          if ok then
            handle_message(msg)
          else
            push_stderr("JSON decode error: " .. line:sub(1, 200))
          end
        end
      end
    end,
    on_stderr = function(_, data)
      if not data then
        return
      end
      for _, line in ipairs(data) do
        local clean = line:gsub("\r$", "")
        if clean ~= "" then
          push_stderr(clean)
        end
      end
    end,
    on_exit = function(ev_id, code)
      if ev_id ~= job_id then
        return
      end
      local prev_id = job_id
      job_id = nil
      available_models = {}
      models_source = nil
      current_model_id = nil
      agent_capabilities = nil
      session_models = {}
      session_commands = {}
      session_read_policy = {}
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

  if id <= 0 then
    state = "error"
    last_error = "Failed to start ACP server (jobstart returned " .. tostring(id) .. ")"
    notify_busy()
    return false, last_error
  end
  job_id = id
  return true, nil
end

function M.is_available()
  local cmd = get_cmd()
  return vim.fn.executable(cmd[1]) == 1
end

function M.request(method, params, cb)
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

function M.ensure_ready(cb)
  if state == "ready" and job_id and job_id > 0 then
    cb(nil)
    return
  end
  ready_queue[#ready_queue + 1] = cb
  if state == "starting" and job_id and job_id > 0 then
    return
  end
  local ok, err = start_process()
  if not ok then
    flush_ready({ code = -32000, message = err })
    return
  end
  M.request("initialize", {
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
  }, function(ierr, res)
    if ierr then
      local bad_id = job_id
      job_id = nil
      if bad_id and bad_id > 0 then
        stopping_intentionally = true
        pcall(vim.fn.chanclose, bad_id, "stdin")
        pcall(vim.fn.jobstop, bad_id)
      end
      state = "error"
      last_error = ierr.message or vim.inspect(ierr)
      notify_busy()
      flush_ready(ierr)
      return
    end
    state = "ready"
    agent_info = type(res) == "table" and res.agentInfo or nil
    agent_capabilities = type(res) == "table" and (res.agentCapabilities or res.agent_capabilities) or nil
    notify_busy()
    flush_ready(nil)
  end)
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
    if (opts and opts.skip_mcp == true) or vim.v.exiting ~= vim.NIL or (_G._inkstone_plugin_options or {}).kaiju == false then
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
  session_models[session_id] = nil
  session_ctx_usage[session_id] = nil
  session_commands[session_id] = nil
  session_read_policy[session_id] = nil
  session_cwds[session_id] = nil
  if state ~= "ready" or not job_id or job_id <= 0 then
    if cb then cb(nil) end
    return
  end
  M.request("session/close", { sessionId = session_id }, function(err)
    if cb then cb(err) end
  end)
end

function M.new_session(cwd, cb, opts)
  cwd = cwd or vim.fn.getcwd()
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
        cb(serr, nil)
        return
      end
      local sid = type(res) == "table" and (res.sessionId or res.session_id) or nil
      if not sid then
        cb({ code = -32603, message = "session/new returned no sessionId" }, nil)
        return
      end
      update_models_from_session(res, sid)
      session_cwds[sid] = platform.normalize(cwd)
      if current_model_id and not session_models[sid] then
        session_models[sid] = current_model_id
      end
      cb(nil, sid, res)
    end)
  end, opts)
end

function M.set_session_policy(session_id, opts)
  if not session_id then
    return
  end
  if opts and opts.allow_read_tools == true then
    session_read_policy[session_id] = true
  else
    session_read_policy[session_id] = nil
  end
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
      }, function(cerr)
        if not cerr then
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
  local started = vim.uv.hrtime()
  local metrics = { queue_ms = (started - queued_at) / 1e6 }
  if opts.on_dispatch then pcall(opts.on_dispatch) end
  next_turn_token = next_turn_token + 1
  local turn = {
    token = next_turn_token,
    on_chunk = opts.on_chunk,
    text = {},
    metrics = metrics,
    cancelled = false,
  }
  active_turns[session_id] = turn
  cancelling_sessions[session_id] = nil
  notify_busy()
  local req_id = M.request("session/prompt", {
    sessionId = session_id,
    prompt = {
      { type = "text", text = text },
    },
  }, function(err, res)
    if active_turns[session_id] == turn then
      active_turns[session_id] = nil
    end
    if active_turns[session_id] == nil then
      cancelling_sessions[session_id] = nil
    end
    local finished = vim.uv.hrtime()
    metrics.request_ms = (finished - started) / 1e6
    if turn.first then
      metrics.first_response_ms = (turn.first - started) / 1e6
      metrics.generation_ms = (finished - turn.first) / 1e6
    end
    merge_usage(metrics, res)
    if not err then
      session_usage.turns = session_usage.turns + 1
      for key in pairs(usage_keys) do session_usage[key] = session_usage[key] + (metrics[key] or 0) end
    end
    if turn.cancelled and not err and type(res) ~= "table" then
      res = { stopReason = "cancelled" }
    end
    local full_text = table.concat(turn.text, "")
    if opts.on_done then
      local ok, why = pcall(opts.on_done, err, full_text, res, metrics)
      if not ok then vim.notify(tostring(why), vim.log.levels.ERROR) end
    end
    local q = pending_prompts[session_id]
    if not active_turns[session_id] and not cancelling_sessions[session_id] and q and #q > 0 then
      local nxt = table.remove(q, 1)
      if #q == 0 then
        pending_prompts[session_id] = nil
      end
      dispatch_prompt(session_id, nxt.text, nxt.opts, nxt.queued_at)
      return
    end
    notify_busy()
  end)
  turn.req_id = req_id
  return req_id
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

function M.stop(opts)
  stopping_intentionally = true
  local id = job_id
  job_id = nil
  state = "stopped"
  available_models = {}
  models_source = nil
  current_model_id = nil
  agent_capabilities = nil
  session_models = {}
  session_ctx_usage = {}
  session_commands = {}
  session_read_policy = {}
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

function M.restart(cb)
  M.stop()
  vim.defer_fn(function()
    M.ensure_ready(cb or function() end)
  end, 100)
end

function M.status()
  return {
    state = state,
    available = M.is_available(),
    cmd = get_cmd(),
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
