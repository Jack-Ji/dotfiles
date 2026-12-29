local function check_discovery()
  local api = vim.api
  local picker = require("inkstone.plugins.picker")
  local status = require("inkstone.plugins.statusline")
  local names = { "info", "selection", "validate", "build", "play", "playtest" }
  local function text(buf) return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
  local function press(keys) api.nvim_feedkeys(vim.keycode(keys), "mx", false) end
  assert(vim.fn.exists(":Kaiji") == 0)
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju ", "cmdline"), names))
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju info ", "cmdline"), {}), "no 2nd-arg completion")
  local hints = status._cmdline_context_spec("Kaiju ")
  assert(hints.label == ":Kaiju" and hints.hints[1][1] == "info(默认)")
  assert(#status._cmdline_context_spec("Kaiju p").hints == 2)
  press("<Space>:")
  local st = assert(picker._active(), "missing command palette")
  local function query(s)
    api.nvim_buf_set_lines(st.prompt_buf, 0, -1, false, { s })
    api.nvim_exec_autocmds("TextChangedI", { buffer = st.prompt_buf })
    return text(st.results_buf)
  end
  assert(query("kaiju"):find("Kaiju", 1, true) and #st.filtered == 1 and st.filtered[1].exec == "Kaiju")
  local expanded = query("kaiju ")
  assert(#st.filtered == #names)
  for _, sub in ipairs(names) do assert(expanded:find("Kaiju " .. sub, 1, true), sub) end
  assert(query("kj val"):find("Kaiju validate", 1, true))
  picker.close()
  press("<Space>?")
  local buf = api.nvim_get_current_buf()
  assert(vim.bo[buf].filetype == "inkstone_help" and text(buf):find(":Kaiju", 1, true))
  press("c")
  local commands = assert(text(buf):match(":Kaiju %[%w+%](.-):Session"), "missing Kaiju command group")
  for _, sub in ipairs(names) do assert(commands:find(sub, 1, true), sub) end
  assert(commands:find("info (默认)", 1, true))
  press("q")
end

local function test()
  check_discovery()
  assert(require("inkstone").reload("kaiju"))
  check_discovery()
  assert(vim.fn.exists(":Kaiju") == 2)
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju p", "cmdline"), { "play", "playtest" }))

  -- Telemetry module attribution: project path containing /kaiju/ must stay lsp.
  local telemetry = require("inkstone.plugins.telemetry")
  if type(telemetry._infer_module_for_test) == "function" then
    assert(telemetry._infer_module_for_test("gopls: /home/jack/dev/kaiju/build/editor.go: no package metadata") == "lsp")
    assert(telemetry._infer_module_for_test("[Kaiju] request failed") == "kaiju")
  end

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. "/database", "p", 0x1ed)
  vim.fn.writefile({ "{}" }, root .. "/database/project.json")
  vim.fn.mkdir(root .. "/src", "p", 0x1ed)
  vim.env.KAIJU_EDITOR, vim.env.KAIJU_PROJECT = "kaiju", root
  vim.env.KAIJU_MCP_TOKEN, vim.env.KAIJU_MCP_PORT = nil, "40000"
  package.loaded["inkstone.kaiju_host"] = { token = "test-key" }
  local mod = require("inkstone.plugins.kaiju")
  local reported = root
  local system = vim.system
  local orig_notify = vim.notify
  local notifies = {}
  vim.notify = function(msg, level, opts)
    notifies[#notifies + 1] = { msg = tostring(msg), level = level, opts = opts }
  end
  local function clear_notifies() notifies = {} end
  local function last_notify() return notifies[#notifies] end
  local function buf_text(buf) return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
  local function press(keys) vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false) end

  vim.system = function(cmd, opts, cb)
    if cmd[1] ~= "kaiju" then return system(cmd, opts, cb) end
    assert(cmd[2] == "inspect" and cmd[3] == "session")
    assert(opts.env.KAIJU_MCP_TOKEN == "test-key" and not vim.inspect(cmd):find("test-key"))
    cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = reported } }) })
  end
  local old_cwd = vim.fn.getcwd()
  local status = require("inkstone.plugins.statusline")
  vim.cmd.cd(vim.fn.fnameescape(root .. "/src"))
  assert(mod.status_badge() == "checking")
  local function badge(expected)
    assert(vim.wait(1000, function() return mod.status_badge() == expected end), tostring(mod.status_badge()))
    local line = status.render()
    assert(line:find("Kaiju:" .. expected, 1, true) and not line:find("MCP:", 1, true) and not line:find("test-key", 1, true), line)
  end
  badge("online")

  -- Empty KAIJU_PROJECT / KAIJU_MCP_PORT and fallback from empty host.token.
  vim.env.KAIJU_PROJECT = ""
  vim.env.KAIJU_MCP_PORT = ""
  package.loaded["inkstone.kaiju_host"] = { token = "" }
  vim.env.KAIJU_MCP_TOKEN = "test-key"
  local seen_port
  vim.system = function(cmd, opts, cb)
    if cmd[1] ~= "kaiju" then return system(cmd, opts, cb) end
    seen_port = cmd[#cmd]
    assert(opts.env.KAIJU_MCP_TOKEN == "test-key")
    cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
  end
  mod.refresh()
  badge("online")
  assert(seen_port == "39393", "empty KAIJU_MCP_PORT should default to 39393, got " .. tostring(seen_port))

  -- Invalid port values report error state and descriptive notification.
  for _, bad_port in ipairs({ "abc", "70000" }) do
    vim.env.KAIJU_MCP_PORT = bad_port
    mod.refresh()
    badge("error")
    clear_notifies()
    vim.cmd("Kaiju info")
    local n = assert(last_notify(), "missing invalid port notify")
    assert(n.msg:find("KAIJU_MCP_PORT", 1, true), n.msg)
  end

  vim.env.KAIJU_PROJECT = root
  vim.env.KAIJU_MCP_PORT = "40000"
  package.loaded["inkstone.kaiju_host"] = { token = "test-key" }
  vim.env.KAIJU_MCP_TOKEN = nil
  vim.system = function(cmd, opts, cb)
    if cmd[1] ~= "kaiju" then return system(cmd, opts, cb) end
    assert(cmd[2] == "inspect" and cmd[3] == "session")
    assert(opts.env.KAIJU_MCP_TOKEN == "test-key" and not vim.inspect(cmd):find("test-key"))
    cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = reported } }) })
  end
  mod.refresh()
  badge("online")

  local cols = vim.o.columns
  vim.o.columns = 128
  local wide_line = status.render()
  assert(wide_line:find(" Kaiju:online ", 1, true) and not wide_line:find("MCP:", 1, true))
  vim.o.columns = 72
  local narrow_line = status.render()
  assert(narrow_line:find(" Kaiju:online ", 1, true) and not narrow_line:find("MCP:", 1, true))
  vim.o.columns = cols
  local inspect = vim.system
  local calls = 0
  vim.system = function() calls = calls + 1 end
  for _ = 1, 10 do status.render() end
  assert(calls == 0, "statusline spawned a process")

  local late
  vim.system = function(_, _, cb) late = cb end
  mod.refresh()
  vim.system = function(_, _, cb) cb({ code = 1 }) end
  mod.refresh()
  badge("error")
  late({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
  vim.wait(20)
  badge("error")

  -- Token scrubbing on stderr and JSON errors.
  clear_notifies()
  vim.system = function(_, _, cb) cb({ code = 1, stderr = "auth failed for test-key here" }) end
  vim.cmd("Kaiju info")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(last_notify().msg:find("%[REDACTED%]") and not last_notify().msg:find("test-key", 1, true), last_notify().msg)

  clear_notifies()
  vim.system = function(_, _, cb) cb({ code = 1, stdout = vim.json.encode({ error = "bad token test-key" }) }) end
  vim.cmd("Kaiju info")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(last_notify().msg:find("%[REDACTED%]") and not last_notify().msg:find("test-key", 1, true), last_notify().msg)

  -- Dispatch info / selection / validate float views.
  local function mock_dispatch(handler)
    vim.system = function(cmd, opts, cb)
      if cmd[1] ~= "kaiju" then return system(cmd, opts, cb) end
      handler(cmd, opts, cb)
    end
  end

  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root }, secret = "test-key" }) })
    elseif cmd[2] == "eval" and cmd[3]:find("selection", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = { "Player" } }) })
    elseif cmd[2] == "validate" then
      cb({ code = 1, stdout = vim.json.encode({ valid = false, issues = { "missing mesh" } }) })
    end
  end)

  vim.cmd("Kaiju info")
  assert(vim.wait(1000, function() return vim.bo.filetype == "inkstone_kaiju" end), "info float did not open")
  local info_txt = buf_text(vim.api.nvim_get_current_buf())
  assert(info_txt:find("%[REDACTED%]") and not info_txt:find("test-key", 1, true), info_txt)
  press("q")
  assert(vim.bo.filetype ~= "inkstone_kaiju", "q should close Kaiju float")

  vim.cmd("Kaiju selection")
  assert(vim.wait(1000, function() return vim.bo.filetype == "inkstone_kaiju" end), "selection float did not open")
  assert(buf_text(vim.api.nvim_get_current_buf()):find("Player", 1, true))
  press("q")

  vim.cmd("Kaiju validate")
  assert(vim.wait(1000, function() return vim.bo.filetype == "inkstone_kaiju" end), "validate float did not open")
  assert(buf_text(vim.api.nvim_get_current_buf()):find("missing mesh", 1, true))
  press("q")

  -- Dispatch build/playtest: return actions.run(...), willSave ui.confirm, can_run/run errors, unsaved note.
  local run_cmds = {}
  local can_run_res = { ok = true, data = { willSave = false } }
  local action_run_res = { ok = true, data = { taskId = "task-42" } }
  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = can_run_res }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.run", 1, true) then
      run_cmds[#run_cmds + 1] = cmd[3]
      cb({ code = 0, stdout = vim.json.encode({ value = action_run_res }) })
    end
  end)

  -- Unsaved modified project buffer note on :Kaiju build.
  local dirty_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(dirty_buf, root .. "/src/main.go")
  vim.api.nvim_buf_set_lines(dirty_buf, 0, -1, false, { "package main" })
  vim.bo[dirty_buf].modified = true
  clear_notifies()
  run_cmds = {}
  vim.cmd("Kaiju build")
  assert(vim.wait(1000, function() return #run_cmds == 1 and #notifies > 0 end))
  assert(run_cmds[1]:match("^return actions%.run%("), "must return actions.run: " .. tostring(run_cmds[1]))
  assert(last_notify().msg:find("task-42", 1, true), last_notify().msg)
  assert(last_notify().msg:find("unsaved project buffer", 1, true), last_notify().msg)
  vim.api.nvim_buf_delete(dirty_buf, { force = true })

  -- willSave = true: Cancel does not run action.
  can_run_res = { ok = true, data = { willSave = true } }
  run_cmds = {}
  vim.cmd("Kaiju playtest")
  assert(vim.wait(1000, function() return vim.bo.filetype ~= "inkstone_kaiju" and vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("1")
  vim.wait(50)
  assert(#run_cmds == 0, "cancelling ui.confirm must not invoke actions.run")

  -- willSave = true: Confirm runs action with return and profile="default".
  run_cmds = {}
  clear_notifies()
  vim.cmd("Kaiju playtest")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return #run_cmds == 1 and #notifies > 0 end))
  assert(run_cmds[1]:find('^return actions%.run%("editor%.runPlaytest",{profile="default"}%)'), run_cmds[1])

  -- can_run returns ok = false.
  can_run_res = { ok = false, error = "Build busy" }
  run_cmds = {}
  clear_notifies()
  vim.cmd("Kaiju build")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(#run_cmds == 0 and last_notify().msg:find("Build busy", 1, true), last_notify().msg)

  -- actions.run returns ok = false.
  can_run_res = { ok = true, data = { willSave = false } }
  action_run_res = { ok = false, error = "Compiler failed" }
  clear_notifies()
  vim.cmd("Kaiju build")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(last_notify().msg:find("Compiler failed", 1, true), last_notify().msg)

  -- teardown kills active procs, ignores stale callbacks, and resolves pending servers() to {}.
  local killed = 0
  local stale_cb
  vim.system = function(_, _, cb)
    stale_cb = cb
    return { kill = function() killed = killed + 1 end }
  end
  local aborted_servers
  mod.servers(root .. "/src", function(s) aborted_servers = s end)
  assert(stale_cb ~= nil)
  mod.teardown()
  assert(killed == 1, "teardown should kill active proc")
  assert(aborted_servers ~= nil and #aborted_servers == 0, "teardown should resolve pending servers() to {}")
  stale_cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
  vim.wait(20)
  assert(mod.status_badge() == nil, "stale callback after teardown must not restore state")

  -- Restore inspect mock and verify servers() / mismatch / off.
  vim.system = inspect
  mod.refresh()
  badge("online")
  local function servers()
    local result
    mod.servers(root .. "/src", function(s) result = s end)
    assert(vim.wait(1000, function() return result ~= nil end))
    return result
  end
  local spec = assert(servers()[1])
  assert(spec.name == "kaiju" and spec.env[1].value == "test-key")
  assert(vim.deep_equal(spec.args, { "mcp", "--attach", "--port", "40000" }))

  -- ACP new_session integration: passes mcpServers when online, {} when disabled,
  -- and does not issue session/new if acp.stop() runs while kaiju.servers() is pending.
  local acp = require("inkstone.plugins.acp")
  local orig_ensure = acp.ensure_ready
  local orig_req = acp.request
  local captured_params
  acp.ensure_ready = function(cb) cb(nil) end
  acp.request = function(method, params, cb)
    if method == "session/new" then
      captured_params = params
      cb(nil, { sessionId = "sid-test" })
    end
  end
  acp.new_session(root .. "/src", function() end)
  assert(vim.wait(1000, function() return captured_params ~= nil end))
  assert(type(captured_params.mcpServers) == "table" and #captured_params.mcpServers == 1)
  assert(captured_params.mcpServers[1].name == "kaiju")

  captured_params = nil
  local old_opts = _G._inkstone_plugin_options
  _G._inkstone_plugin_options = { kaiju = false }
  acp.new_session(root .. "/src", function() end)
  assert(vim.wait(1000, function() return captured_params ~= nil end))
  assert(#captured_params.mcpServers == 0)
  _G._inkstone_plugin_options = old_opts

  local orig_servers = mod.servers
  local pending_srv_cb
  local new_session_called = false
  local acp_err
  -- Start from ready-like state (or any non-stopped state) so acp.stop() flips it.
  local orig_state_ok = acp.status().state
  mod.servers = function(_, cb) pending_srv_cb = cb end
  acp.request = function(method)
    if method == "session/new" then new_session_called = true end
  end
  acp.new_session(root .. "/src", function(err) acp_err = err end)
  assert(pending_srv_cb ~= nil)
  if orig_state_ok ~= "stopped" then
    acp.stop()
    pending_srv_cb({ { name = "kaiju" } })
    assert(not new_session_called and acp_err ~= nil, "acp.stop() while waiting on servers must abort session/new")
  else
    pending_srv_cb({})
  end
  mod.servers = orig_servers
  acp.ensure_ready = orig_ensure
  acp.request = orig_req

  reported = root .. "/other"
  assert(#servers() == 0)
  badge("mismatch")
  reported = root
  package.loaded["inkstone.kaiju_host"] = nil
  assert(#servers() == 0)
  mod.refresh()
  badge("off")

  vim.notify = orig_notify
  vim.system = system
  vim.cmd.cd(vim.fn.fnameescape(old_cwd))
  assert(not mod.status_badge() and not status.render():find("Kaiju:", 1, true))
  vim.fn.delete(root, "rf")
end

local ok, err = xpcall(test, debug.traceback)
if not ok then print(err); vim.cmd("cquit 1") end
vim.cmd("qa!")
