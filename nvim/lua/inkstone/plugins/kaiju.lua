-- Kaiju editor sessions are local to one project. Never persist the API key.
local platform = require("inkstone.core.platform")
local M = {}

local DEFAULT_SUBCOMMANDS = { "info", "selection", "validate", "build", "play", "playtest" }
local PROBE_TIMEOUT_MS = 4000
local ACTION_TIMEOUT_MS = 15000
local REFRESH_INTERVAL_MS = 15000

local actions = {
  build = "editor.build",
  play = "editor.buildAndRun",
  playtest = "editor.runPlaytest",
}

local aux_fts = {
  inkstone_explorer = true,
  inkstone_outline = true,
  inkstone_git = true,
  inkstone_blame = true,
  inkstone_help = true,
  inkstone_kaiju = true,
}

function M.is_embedded()
  return vim.g.inkstone_kaiju_embedded == true or vim.env.KAIJU_EMBEDDED == "1"
end

local quit_cmd_map = {
  q = "q", qu = "q", qui = "q", quit = "q",
  wq = "wq", wqu = "wq", wqui = "wq", wquit = "wq",
  x = "x", xi = "x", xit = "x",
  qa = "qa", qal = "qa", qall = "qa",
  wqa = "wqa", wqal = "wqa", wqall = "wqa",
  cq = "cq", cqu = "cq", cqui = "cq", cquit = "cq",
}

local function parse_quit_cmdline(raw)
  local s = vim.trim(tostring(raw or ""))
  if s == "" then return nil end
  -- Strip optional leading :silent[!] / :confirm / :conf modifiers.
  while true do
    local rest = s:match("^silent!?%s+(.+)$")
      or s:match("^sil!?%s+(.+)$")
      or s:match("^confirm%s+(.+)$")
      or s:match("^conf%s+(.+)$")
    if not rest then break end
    s = rest
  end
  local cmd, bang = s:match("^(%a+)(!?)$")
  if not cmd then return nil end
  local kind = quit_cmd_map[cmd]
  if not kind then return nil end
  if kind == "cq" then
    return "qa", true
  end
  return kind, bang == "!"
end

local function is_aux_win(w)
  if not vim.api.nvim_win_is_valid(w) then return false end
  local b = vim.api.nvim_win_get_buf(w)
  return aux_fts[vim.bo[b].filetype] == true or vim.bo[b].buftype ~= ""
end

local function list_non_float_wins()
  local non_float = {}
  local editor_wins = {}
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        non_float[#non_float + 1] = w
        if not is_aux_win(w) then
          editor_wins[#editor_wins + 1] = w
        end
      end
    end
  end
  return non_float, editor_wins
end

local function find_next_listed_normal_buf(cur_buf)
  local alt = vim.fn.bufnr("#")
  if alt > 0 and alt ~= cur_buf and vim.api.nvim_buf_is_valid(alt) and vim.bo[alt].buflisted and vim.bo[alt].buftype == "" then
    return alt
  end
  local candidate = nil
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= cur_buf and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
      candidate = b
    end
  end
  return candidate
end

local function is_empty_unnamed_buf(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return false end
  if vim.bo[buf].buftype ~= "" or vim.bo[buf].modified or vim.api.nvim_buf_get_name(buf) ~= "" then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  return #lines == 1 and lines[1] == ""
end

local function close_buf_keep_win(win, buf, force)
  if not force and vim.bo[buf].modified and vim.bo[buf].buftype == "" then
    vim.notify("[Kaiju] E37: No write since last change (add ! to override)", vim.log.levels.ERROR)
    return false
  end
  local next_buf = find_next_listed_normal_buf(buf)
  if next_buf then
    vim.api.nvim_win_set_buf(win, next_buf)
    pcall(vim.api.nvim_buf_delete, buf, { force = force })
    return true
  end
  if is_empty_unnamed_buf(buf) then
    pcall(vim.api.nvim_echo, { { "[Kaiju] 嵌入式 Neovim 保留最后一个窗口", "Comment" } }, false, {})
    return true
  end
  local empty = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(win, empty)
  pcall(vim.api.nvim_buf_delete, buf, { force = force })
  return true
end

function M._exec_quit(kind, bang)
  bang = bang == true
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  if kind == "qa" or kind == "wqa" then
    if kind == "wqa" then
      local ok, err = pcall(vim.cmd, bang and "wall!" or "wall")
      if not ok then
        vim.notify("[Kaiju] " .. tostring(err), vim.log.levels.ERROR)
        return false
      end
    elseif not bang then
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified and vim.bo[b].buftype == "" then
          vim.notify("[Kaiju] E37: No write since last change (add ! to override)", vim.log.levels.ERROR)
          return false
        end
      end
    end
    pcall(vim.cmd, "tabonly!")
    pcall(vim.cmd, "only!")
    win = vim.api.nvim_get_current_win()
    local empty = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(win, empty)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if b ~= empty and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
        pcall(vim.api.nvim_buf_delete, b, { force = bang })
      end
    end
    pcall(vim.api.nvim_echo, { { "[Kaiju] 已关闭所有缓冲区并保留窗口", "Comment" } }, false, {})
    return true
  end

  if kind == "wq" or kind == "x" then
    local wcmd = kind == "wq" and (bang and "write!" or "write") or (bang and "update!" or "update")
    local ok, err = pcall(vim.cmd, wcmd)
    if not ok then
      vim.notify("[Kaiju] " .. tostring(err), vim.log.levels.ERROR)
      return false
    end
  end

  if vim.api.nvim_win_get_config(win).relative ~= "" then
    pcall(vim.cmd, bang and "quit!" or "quit")
    return true
  end
  local non_float, editor_wins = list_non_float_wins()
  if #non_float <= 1 or ((not is_aux_win(win)) and #editor_wins <= 1) then
    return close_buf_keep_win(win, buf, bang)
  end
  pcall(vim.cmd, bang and "quit!" or "quit")
  return true
end

function M.enable_embedded()
  vim.g.inkstone_kaiju_embedded = true
  vim.keymap.set("c", "<CR>", function()
    if vim.fn.getcmdtype() ~= ":" then
      return "<CR>"
    end
    local kind, bang = parse_quit_cmdline(vim.fn.getcmdline())
    if not kind then
      return "<CR>"
    end
    return string.format("<C-u>lua require('inkstone.plugins.kaiju')._exec_quit(%q,%s)<CR>", kind, tostring(bang))
  end, { expr = true, desc = "Keep last Neovim window open in Kaiju" })
  vim.keymap.set("n", "ZZ", function() M._exec_quit("x", false) end, { silent = true, desc = "Kaiju: save and close buffer (keep last window)" })
  vim.keymap.set("n", "ZQ", function() M._exec_quit("q", true) end, { silent = true, desc = "Kaiju: discard and close buffer (keep last window)" })
  for _, lhs in ipairs({ "<C-w>q", "<C-w><C-q>", "<C-w>c", "<C-w><C-c>" }) do
    vim.keymap.set("n", lhs, function() M._exec_quit("q", false) end, { silent = true, desc = "Kaiju: close window or buffer (keep last window)" })
  end
end

function M.prepare_host_shutdown(root)
  local target_root = (type(root) == "string" and root ~= "") and root or (active_root or vim.fn.getcwd())
  local ok_sess, sess = pcall(require, "inkstone.plugins.session")
  if ok_sess and type(sess.save_quiet) == "function" and type(sess.kaiju_session_name) == "function" then
    pcall(sess.save_quiet, sess.kaiju_session_name(target_root), {
      close_floats = true,
      close_terminals = true,
      require_named_file = true,
    })
  end
  local chat = package.loaded["inkstone.plugins.ai_chat"]
  if type(chat) == "table" and type(chat.flush) == "function" then
    pcall(chat.flush)
  end
end

function M.restore_embedded_session(root)
  local target_root = (type(root) == "string" and root ~= "") and root or vim.fn.getcwd()
  local ok_sess, sess = pcall(require, "inkstone.plugins.session")
  if ok_sess and type(sess.load_quiet) == "function" and type(sess.kaiju_session_name) == "function" then
    local ok, loaded = pcall(sess.load_quiet, sess.kaiju_session_name(target_root))
    return ok and loaded == true
  end
  return false
end

M._parse_quit_cmdline = parse_quit_cmdline

local function subcommands()
  local ok, stl = pcall(require, "inkstone.plugins.statusline")
  local spec = ok and type(stl.get_command_hints) == "function"
    and (stl.get_command_hints().commands or {}).Kaiju
  if spec and type(spec.subcommands) == "table" and #spec.subcommands > 0 then
    local out = {}
    for _, entry in ipairs(spec.subcommands) do
      if type(entry) == "table" and type(entry[1]) == "string" and entry[1] ~= "" then
        out[#out + 1] = entry[1]
      end
    end
    if #out > 0 then return out end
  end
  return vim.deepcopy(DEFAULT_SUBCOMMANDS)
end

local function same(a, b)
  return type(a) == "string" and a ~= ""
    and type(b) == "string" and b ~= ""
    and platform.path_key(vim.uv.fs_realpath(a) or a) == platform.path_key(vim.uv.fs_realpath(b) or b)
end

local function scrub_secret(str, token)
  local s = tostring(str or "")
  if type(token) ~= "string" or token == "" then return s end
  local out = {}
  local pos = 1
  while true do
    local i, j = s:find(token, pos, true)
    if not i then
      out[#out + 1] = s:sub(pos)
      break
    end
    if i > pos then out[#out + 1] = s:sub(pos, i - 1) end
    out[#out + 1] = "[REDACTED]"
    pos = j + 1
  end
  return table.concat(out)
end

local function first_nonempty_line(str, max_len)
  for line in tostring(str or ""):gmatch("[^\r\n]+") do
    local trimmed = vim.trim(line)
    if trimmed ~= "" then
      if max_len and #trimmed > max_len then
        return trimmed:sub(1, max_len - 3) .. "..."
      end
      return trimmed
    end
  end
  return nil
end

local function config(cwd)
  local target_cwd = (type(cwd) == "string" and cwd ~= "") and cwd or vim.fn.getcwd()
  -- A nested marker makes vim.fs.root return the directory of project.json.
  local database = vim.fs.root(target_cwd, "database/project.json")
  if not database or vim.fn.filereadable(platform.join(database, "project.json")) ~= 1 then
    return nil, nil
  end
  local root = vim.fs.dirname(database)
  local project_env = vim.trim(vim.env.KAIJU_PROJECT or "")
  if project_env ~= "" and not same(project_env, root) then
    return nil, "mismatch"
  end
  local host = package.loaded["inkstone.kaiju_host"]
  host = type(host) == "table" and host or {}
  local exe = vim.trim(vim.env.KAIJU_EDITOR or "")
  local token = (type(host.token) == "string" and host.token ~= "") and host.token or vim.env.KAIJU_MCP_TOKEN
  if exe == "" or type(token) ~= "string" or token == "" then
    return nil, "off"
  end
  local raw_port = vim.trim(vim.env.KAIJU_MCP_PORT or "")
  if raw_port == "" then raw_port = "39393" end
  local port = raw_port:match("^%d+$") and tonumber(raw_port) or nil
  if not port or port % 1 ~= 0 or port < 1 or port > 65535 then
    return nil, "error"
  end
  return { exe = exe, root = root, token = token, args = { "--attach", "--port", tostring(port) } }
end

-- Only refreshers touch the filesystem or spawn the editor. Rendering reads
-- the last verified connection for the current working directory.
local state, active_root, timer, probe_proc, result_win
local generation = 0
local teardown_gen = 0
local active_procs = {}

local function set_state(next_state)
  if state == next_state then return end
  state = next_state
  pcall(vim.cmd, "redrawstatus")
end

local function stop_timer()
  if timer and not timer:is_closing() then
    pcall(function()
      timer:stop()
      timer:close()
    end)
  end
  timer = nil
end

local function close_result_win()
  if result_win and vim.api.nvim_win_is_valid(result_win) then
    pcall(vim.api.nvim_win_close, result_win, true)
  end
  result_win = nil
end

local function kill_proc(obj)
  if obj and type(obj.kill) == "function" then
    pcall(obj.kill, obj, 9)
  end
end

local function run(cfg, args, opts, cb)
  if type(opts) == "function" then
    cb = opts
    opts = {}
  else
    opts = opts or {}
  end
  local is_probe = opts.kind == "probe"
  local timeout = opts.timeout or ((is_probe or opts.kind == "connect") and PROBE_TIMEOUT_MS or ACTION_TIMEOUT_MS)
  local run_gen = teardown_gen
  local cmd = vim.list_extend({ cfg.exe }, args)
  vim.list_extend(cmd, cfg.args)

  if is_probe and probe_proc then
    local prev = probe_proc
    probe_proc = nil
    active_procs[prev] = nil
    kill_proc(prev)
  end

  local rec = { obj = nil, on_abort = opts.on_abort, done = false }
  local function finish(data, err)
    if rec.done then return end
    rec.done = true
    if rec.obj then
      active_procs[rec.obj] = nil
      if probe_proc == rec.obj then probe_proc = nil end
    end
    if run_gen ~= teardown_gen then
      if type(rec.on_abort) == "function" then pcall(rec.on_abort) end
      return
    end
    cb(data, err)
  end

  local ok, obj = pcall(vim.system, platform.resolve_cmd(cmd), {
    cwd = cfg.root,
    text = true,
    timeout = timeout,
    env = { KAIJU_MCP_TOKEN = cfg.token },
  }, vim.schedule_wrap(function(res)
    res = res or {}
    local decoded, data = pcall(vim.json.decode, res.stdout or "")
    if decoded and type(data) == "table" and (res.code == 0 or data.valid == false) then
      finish(data, nil)
      return
    end
    if res.code == 124 or (res.signal and res.signal ~= 0) then
      finish(nil, "Kaiju request timed out.")
      return
    end
    if decoded and type(data) == "table" and type(data.error) == "string" and data.error ~= "" then
      finish(nil, scrub_secret(data.error, cfg.token))
      return
    end
    local detail = first_nonempty_line(res.stderr, 160)
    if detail then
      detail = scrub_secret(detail, cfg.token)
      finish(nil, "Kaiju request failed: " .. detail)
      return
    end
    finish(nil, "Kaiju request failed. Check editor MCP settings and permissions.")
  end))
  if not ok then
    finish(nil, "Cannot start KAIJU_EDITOR")
    return
  end
  if obj and not rec.done then
    rec.obj = obj
    active_procs[obj] = rec
    if is_probe then probe_proc = obj end
  end
end

function M.status_badge()
  return state
end

local function connect(cfg, cb, opts)
  opts = opts or {}
  local is_active = same(cfg.root, active_root)
  local seq
  if is_active then
    generation = generation + 1
    seq = generation
  end
  local run_gen = teardown_gen
  run(cfg, { "inspect", "session" }, opts, function(session, err)
    local status = "online"
    if not session then
      status = "error"
    elseif session.mode ~= "editor" or type(session.project) ~= "table" or not same(cfg.root, session.project.root) then
      status, session, err = "mismatch", nil, "Kaiju editor project mismatch"
    end
    if run_gen == teardown_gen and is_active and seq == generation then
      set_state(status)
    end
    cb(session, err)
  end)
end

function M.teardown()
  generation = generation + 1
  teardown_gen = teardown_gen + 1
  stop_timer()
  close_result_win()
  active_root = nil
  state = nil
  probe_proc = nil
  local procs = active_procs
  active_procs = {}
  for obj, rec in pairs(procs) do
    rec.done = true
    kill_proc(obj)
    if type(rec.on_abort) == "function" then
      pcall(rec.on_abort)
    end
  end
end

local function monitor(cfg, reason)
  local previous = active_root
  stop_timer()
  generation = generation + 1
  if not cfg then
    active_root = nil
    set_state(reason)
    return
  end
  local changed = not same(previous, cfg.root)
  active_root = cfg.root
  if changed or not state then set_state("checking") end
  local scheduled
  scheduled = vim.defer_fn(function()
    if timer == scheduled then M.refresh() end
  end, REFRESH_INTERVAL_MS)
  timer = scheduled
end

function M.refresh()
  local cfg, reason = config(vim.fn.getcwd())
  monitor(cfg, reason)
  if cfg then
    connect(cfg, function() end, { kind = "probe" })
  end
end

function M.servers(cwd, cb)
  local cfg = config(cwd)
  if not cfg then return cb({}) end
  local settled = false
  local function reply(list)
    if settled then return end
    settled = true
    cb(list)
  end
  connect(cfg, function(session)
    if not session then return reply({}) end
    local cmd = platform.resolve_cmd(vim.list_extend({ cfg.exe, "mcp" }, cfg.args))
    local exe = table.remove(cmd, 1)
    reply({ {
      name = "kaiju",
      command = exe,
      args = cmd,
      env = { { name = "KAIJU_MCP_TOKEN", value = cfg.token } },
    } })
  end, {
    kind = "connect",
    on_abort = function() reply({}) end,
  })
end

local function notify_err(err, token)
  local msg = scrub_secret(err or "Unknown error", token)
  vim.notify("[Kaiju] " .. msg, vim.log.levels.WARN)
end

local function config_error_message(reason)
  if reason == "mismatch" then
    return "Kaiju editor project mismatch"
  elseif reason == "error" then
    return "Invalid KAIJU_MCP_PORT (expected integer 1..65535)"
  elseif reason == "off" then
    return "Configure KAIJU_EDITOR and KAIJU_MCP_TOKEN to connect"
  end
  return "Not inside a Kaiju project (missing database/project.json)"
end

local function split_lines(text)
  local lines = vim.split(tostring(text or ""), "\n", { plain = true })
  if #lines == 0 then lines[1] = "" end
  return lines
end

local function count_unsaved_project_buffers(root)
  local n = 0
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= "" and platform.relative_to(name, root) ~= nil then
        n = n + 1
      end
    end
  end
  return n
end

local function extract_task_id(data)
  if type(data) ~= "table" then return nil end
  local val = type(data.value) == "table" and data.value or data
  local inner = type(val.data) == "table" and val.data or val
  local tid = inner.taskId or inner.task_id or val.taskId or val.task_id or data.taskId or data.task_id
  if tid ~= nil and tostring(tid) ~= "" then
    return tostring(tid)
  end
  return nil
end

local dispatch

local function show_float(sub, data, token)
  close_result_win()
  local text = scrub_secret(vim.inspect(data), token)
  local lines = split_lines(text)
  local ui = require("inkstone.plugins.ui")
  local buf, win = ui.float_win(lines, {
    title = "Kaiju: " .. sub,
    filetype = "inkstone_kaiju",
    status_hints = {
      label = "Kaiju",
      normal = {
        { "r", "刷新" },
        { "<C-f>/<C-b>", "翻页" },
        { "q/<Esc>", "关闭" },
      },
    },
  })
  result_win = win
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if result_win == win then result_win = nil end
    end,
  })
  vim.keymap.set("n", "r", function()
    dispatch(sub)
  end, { buffer = buf, silent = true, nowait = true, desc = "Refresh Kaiju " .. sub })
end

local function show_action_result(sub, data, cfg)
  local val = type(data) == "table" and data.value or nil
  if type(val) == "table" and val.ok == false then
    return notify_err(val.error or "Action failed", cfg.token)
  end
  local task_id = extract_task_id(data)
  local msg
  if task_id then
    msg = string.format("[Kaiju] %s started (task: %s)", sub, scrub_secret(task_id, cfg.token))
  else
    local summary = first_nonempty_line(scrub_secret(vim.inspect(data), cfg.token), 120) or "ok"
    msg = string.format("[Kaiju] %s: %s", sub, summary)
  end
  local unsaved = count_unsaved_project_buffers(cfg.root)
  if unsaved > 0 then
    msg = msg .. string.format(" (note: %d unsaved project buffer(s))", unsaved)
  end
  vim.notify(msg, vim.log.levels.INFO)
end

dispatch = function(sub)
  local commands = subcommands()
  if sub == "" then sub = commands[1] end
  if not vim.tbl_contains(commands, sub) then
    return notify_err("Usage: :Kaiju [" .. table.concat(commands, "|") .. "]")
  end
  local cfg, reason = config(vim.fn.getcwd())
  monitor(cfg, reason)
  if not cfg then
    return notify_err(config_error_message(reason))
  end
  pcall(vim.api.nvim_echo, { { "[Kaiju] Running " .. sub .. "...", "Comment" } }, false, {})
  connect(cfg, function(session, err)
    if not session then return notify_err(err, cfg.token) end
    if sub == "info" then return show_float(sub, session, cfg.token) end
    if sub == "selection" then
      return run(cfg, { "eval", "return kaiju.viewport.selection()" }, function(data, problem)
        if problem then return notify_err(problem, cfg.token) end
        show_float(sub, data, cfg.token)
      end)
    end
    if sub == "validate" then
      return run(cfg, { "validate" }, function(data, problem)
        if problem then return notify_err(problem, cfg.token) end
        show_float(sub, data, cfg.token)
      end)
    end
    local request = string.format("%q", actions[sub])
    if sub == "playtest" then request = request .. ',{profile="default"}' end
    run(cfg, { "eval", "return actions.can_run(" .. request .. ")" }, function(plan, problem)
      local result = plan and plan.value
      if not result or not result.ok then
        return notify_err(problem or (result and result.error) or "Action unavailable", cfg.token)
      end
      local function launch()
        run(cfg, { "eval", "return actions.run(" .. request .. ")" }, function(data, run_err)
          if run_err then return notify_err(run_err, cfg.token) end
          show_action_result(sub, data, cfg)
        end)
      end
      if result.data and result.data.willSave then
        local ui = require("inkstone.plugins.ui")
        ui.confirm("Kaiju will save pending editor changes", {
          cancel_label = "Cancel",
          confirm_label = "Save and continue",
          cancel_msg = "[Kaiju] Cancelled",
        }, function(confirmed)
          if not confirmed then return end
          connect(cfg, function(current, why)
            if current then launch() else notify_err(why, cfg.token) end
          end, { kind = "connect" })
        end)
      else
        launch()
      end
    end)
  end, { kind = "connect" })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("InkstoneKaiju", { clear = true })
  vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained", "TabEnter" }, {
    group = group,
    callback = M.refresh,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      local cfg = config(vim.fn.getcwd())
      local cur_root = cfg and cfg.root or nil
      if (cur_root == nil and active_root ~= nil)
        or (cur_root ~= nil and not same(cur_root, active_root))
      then
        M.refresh()
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = M.teardown,
  })
  M.refresh()
  if M.is_embedded() then
    M.enable_embedded()
  end
  vim.api.nvim_create_user_command("Kaiju", function(args)
    dispatch(vim.trim(args.args or ""))
  end, {
    nargs = "?",
    complete = function(lead, cmdline, cursorpos)
      local before = (cmdline or ""):sub(1, cursorpos or #(cmdline or ""))
      local rest = before:gsub("^%s*:?%s*Kaiju%s*", "")
      if rest:find("%s") then return {} end
      return vim.tbl_filter(function(s)
        return s:sub(1, #lead) == lead
      end, subcommands())
    end,
    desc = "Inspect, validate, build or play the current Kaiju project",
  })
end

return M
