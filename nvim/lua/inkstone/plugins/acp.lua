-- Pure-Lua NDJSON JSON-RPC 2.0 client for Agent Client Protocol (default backend: agy acp --stdio).
-- Zero external dependencies; lazy-starts on first request and works across Linux/macOS/Windows.
local platform = require("inkstone.core.platform")
local M = {}

local job_id = nil
local state = "stopped" -- stopped | starting | ready | error
local agent_info = nil
local last_error = nil
local stdout_buf = ""
local stderr_tail = {}
local next_id = 0
local pending = {} -- id -> cb(err, result)
local ready_queue = {} -- list of cb(err)
local active_turns = {} -- session_id -> { on_chunk = fn, text = {}, done = bool }
local exit_watchers = {}
local busy_watchers = {}
local last_busy = false
local available_models = {}
local current_model_id = nil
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

local function accumulate_usage(res)
  session_usage.turns = session_usage.turns + 1
  if type(res) ~= "table" then
    return
  end
  local u = (type(res._meta) == "table" and type(res._meta.antigravity) == "table" and res._meta.antigravity.turnUsage)
    or res.usage
  if type(u) ~= "table" then
    return
  end
  for _, key in ipairs({ "input_tokens", "output_tokens", "thinking_tokens", "cache_read_tokens", "total_tokens" }) do
    local v = tonumber(u[key])
    if v and v > 0 then
      session_usage[key] = session_usage[key] + v
    end
  end
end

function M.is_busy()
  return state == "starting" or next(active_turns) ~= nil or next(pending) ~= nil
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

local function update_models_from_session(res)
  if type(res) ~= "table" then
    return
  end
  if type(res.models) == "table" and type(res.models.availableModels) == "table" then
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
    available_models = list
    local cur = res.models.currentModelId or res.models.current_model_id
    if type(cur) == "string" and cur ~= "" then
      current_model_id = cur
    end
    return
  end
  if type(res.configOptions) == "table" then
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
        available_models = list
        if type(opt.currentValue) == "string" and opt.currentValue ~= "" then
          current_model_id = opt.currentValue
        end
        return
      end
    end
  end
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
      current_model_id = mid
    end
    return
  end
  if kind == "config_option_update" then
    update_models_from_session(upd)
    return
  end

  local turn = sid and active_turns[sid] or nil
  if not turn then
    return
  end

  local chunk = extract_text_from_content(upd.content)
  if kind == "agent_message_chunk" and chunk and chunk ~= "" then
    turn.text[#turn.text + 1] = chunk
  end
  if turn.on_chunk then
    pcall(turn.on_chunk, chunk or "", kind, upd)
  end
end

local function read_file_for_agent(params)
  local path = params and params.path
  if type(path) ~= "string" or path == "" then
    return nil, "missing path"
  end
  local target_key = platform.path_key(path)
  local lines = nil
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      local name = vim.api.nvim_buf_get_name(bufnr)
      if name ~= "" and platform.path_key(name) == target_key then
        lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        break
      end
    end
  end
  if not lines then
    if vim.fn.filereadable(path) == 0 then
      return nil, "file not readable: " .. path
    end
    local ok, read = pcall(vim.fn.readfile, path)
    if not ok then
      return nil, tostring(read)
    end
    lines = read
  end

  local start_line = tonumber(params.line) or 1
  if start_line < 1 then
    start_line = 1
  end
  local limit = tonumber(params.limit)
  local end_line = limit and math.min(#lines, start_line + limit - 1) or #lines
  local slice = {}
  for i = start_line, end_line do
    slice[#slice + 1] = lines[i]
  end
  return { content = table.concat(slice, "\n") }, nil
end

local function handle_permission_request(params)
  -- Always decline mutating tool requests during read-only analysis/in-buffer refactor
  -- so the agent never writes disk behind Neovim's undo history.
  local options = type(params) == "table" and params.options or nil
  if type(options) == "table" then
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
    local cb = pending[msg.id]
    pending[msg.id] = nil
    if cb then
      cb(msg.error, msg.result)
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
  pending = {}
  for _, cb in pairs(p) do
    pcall(cb, err, nil)
  end
  local q = ready_queue
  ready_queue = {}
  for _, cb in ipairs(q) do
    pcall(cb, err)
  end
  active_turns = {}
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
    on_exit = function(_, code)
      local prev_id = job_id
      job_id = nil
      available_models = {}
      current_model_id = nil
      reset_usage()
      if state ~= "stopped" then
        state = "stopped"
      end
      if code ~= 0 and code ~= 143 and code ~= 130 then
        last_error = "ACP server exited with code " .. tostring(code)
      end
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
  if cb then
    pending[id] = cb
  end
  local ok, err = send_raw({
    jsonrpc = "2.0",
    id = id,
    method = method,
    params = params or vim.empty_dict(),
  })
  if not ok then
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
      state = "error"
      last_error = ierr.message or vim.inspect(ierr)
      flush_ready(ierr)
      return
    end
    state = "ready"
    agent_info = type(res) == "table" and res.agentInfo or nil
    notify_busy()
    flush_ready(nil)
  end)
end

function M.new_session(cwd, cb)
  cwd = cwd or vim.fn.getcwd()
  M.ensure_ready(function(err)
    if err then
      cb(err, nil)
      return
    end
    M.request("session/new", {
      cwd = cwd,
      mcpServers = {},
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
      update_models_from_session(res)
      cb(nil, sid, res)
    end)
  end)
end

function M.set_model(session_id, model_id, cb)
  if not session_id or not model_id or model_id == "" then
    if cb then
      cb({ code = -32602, message = "Missing session_id or model_id" }, nil)
    end
    return
  end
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
          current_model_id = model_id
        end
        if cb then
          cb(cerr, not cerr and model_id or nil)
        end
      end)
      return
    end
    if not err then
      current_model_id = model_id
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

function M.prompt(session_id, text, opts)
  opts = opts or {}
  local turn = {
    on_chunk = opts.on_chunk,
    text = {},
  }
  active_turns[session_id] = turn
  notify_busy()
  return M.request("session/prompt", {
    sessionId = session_id,
    prompt = {
      { type = "text", text = text },
    },
  }, function(err, res)
    active_turns[session_id] = nil
    if not err then
      accumulate_usage(res)
    end
    notify_busy()
    local full_text = table.concat(turn.text, "")
    if opts.on_done then
      opts.on_done(err, full_text, res)
    end
  end)
end

function M.cancel(session_id)
  if not session_id then
    return
  end
  M.notify("session/cancel", { sessionId = session_id })
end

function M.on_exit(fn)
  exit_watchers[#exit_watchers + 1] = fn
end

function M.stop(opts)
  local id = job_id
  job_id = nil
  state = "stopped"
  available_models = {}
  current_model_id = nil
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

return M
