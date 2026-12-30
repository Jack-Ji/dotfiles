local function check_discovery()
  local api = vim.api
  local picker = require("inkstone.plugins.picker")
  local status = require("inkstone.plugins.statusline")
  local names = { "info", "selection", "validate", "build", "play", "playtest", "sync" }
  local function text(buf) return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
  local function press(keys) api.nvim_feedkeys(vim.keycode(keys), "mx", false) end
  assert(vim.fn.exists(":Kaiji") == 0)
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju ", "cmdline"), names))
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju info ", "cmdline"), {}), "no 2nd-arg completion for info")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju build ", "cmdline"), { "debug", "release" }), "build mode completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju play r", "cmdline"), { "release" }), "play mode prefix completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju build release ", "cmdline"), {}), "no 3rd-arg completion")
  local hints = status._cmdline_context_spec("Kaiju ")
  assert(hints.label == ":Kaiju" and hints.hints[1][1] == "info(默认)")
  assert(#status._cmdline_context_spec("Kaiju p").hints == 2)
  local build_hints = status._cmdline_context_spec("Kaiju build ")
  assert(build_hints.label == ":Kaiju build" and build_hints.hints[1][1] == "debug(默认)" and build_hints.hints[2][1] == "release")
  local play_r = status._cmdline_context_spec("Kaiju play r")
  assert(play_r.label == ":Kaiju play" and #play_r.hints == 1 and play_r.hints[1][1] == "release")
  press("<Space>:")
  local st = assert(picker._active(), "missing command palette")
  local function query(s)
    api.nvim_buf_set_lines(st.prompt_buf, 0, -1, false, { s })
    api.nvim_exec_autocmds("TextChangedI", { buffer = st.prompt_buf })
    return text(st.results_buf)
  end
  assert(query("kaiju"):find("Kaiju", 1, true) and #st.filtered == 1 and st.filtered[1].exec == "Kaiju")
  local expanded = query("kaiju ")
  assert(#st.filtered == #names + 4, "expected 7 subcommands + 4 build/play modes, got " .. tostring(#st.filtered))
  for _, sub in ipairs(names) do assert(expanded:find("Kaiju " .. sub, 1, true), sub) end
  assert(query("kj val"):find("Kaiju validate", 1, true))
  local build_modes = query("kaiju build ")
  assert(#st.filtered == 2 and build_modes:find("Kaiju build debug", 1, true) and build_modes:find("Kaiju build release", 1, true))
  assert(query("kj b r"):find("Kaiju build release", 1, true))
  local play_modes = query("kaiju play ")
  assert(#st.filtered == 2 and play_modes:find("Kaiju play debug", 1, true) and play_modes:find("Kaiju play release", 1, true))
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
  local sep_pos = narrow_line:find("%=", 1, true)
  local badge_pos = narrow_line:find(" Kaiju:online ", 1, true)
  assert(sep_pos and badge_pos and badge_pos > sep_pos, "expected Kaiju badge on right side in normal statusline")
  vim.b[0].inkstone_status_hints = { label = "Panel", hints = { { "r", "刷新" }, { "q", "关闭" } } }
  local ctx_line = status.render()
  vim.b[0].inkstone_status_hints = nil
  assert(ctx_line:find("刷新", 1, true) and ctx_line:find("关闭", 1, true), ctx_line)
  assert(not ctx_line:find("Kaiju:", 1, true), "contextual shortcut statusline must not show Kaiju badge: " .. ctx_line)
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
  assert(run_cmds[1] == 'return actions.run("editor.build",{mode="debug"})', "default build must use debug mode: " .. tostring(run_cmds[1]))
  assert(last_notify().msg:find("task-42", 1, true), last_notify().msg)
  assert(last_notify().msg:find("unsaved project buffer", 1, true), last_notify().msg)
  vim.api.nvim_buf_delete(dirty_buf, { force = true })

  -- :Kaiju build release / :Kaiju play release / invalid mode rejection.
  clear_notifies()
  run_cmds = {}
  vim.cmd("Kaiju build release")
  assert(vim.wait(1000, function() return #run_cmds == 1 and #notifies > 0 end))
  assert(run_cmds[1] == 'return actions.run("editor.build",{mode="release"})', "build release mismatch: " .. tostring(run_cmds[1]))
  assert(last_notify().msg:find("build %(release%)", 1, false), last_notify().msg)

  clear_notifies()
  run_cmds = {}
  vim.cmd("Kaiju play release")
  assert(vim.wait(1000, function() return #run_cmds == 1 and #notifies > 0 end))
  assert(run_cmds[1] == 'return actions.run("editor.buildAndRun",{mode="release"})', "play release mismatch: " .. tostring(run_cmds[1]))
  assert(last_notify().msg:find("play %(release%)", 1, false), last_notify().msg)

  clear_notifies()
  run_cmds = {}
  vim.cmd("Kaiju build bogus")
  vim.wait(50)
  assert(#run_cmds == 0 and last_notify().msg:find("debug|release", 1, true) ~= nil, "invalid build mode must fail locally")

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
  acp.new_session(root .. "/src", function() end, { skip_mcp = true })
  assert(vim.wait(1000, function() return captured_params ~= nil end))
  assert(#captured_params.mcpServers == 0, "skip_mcp must bypass Kaiju MCP attachment")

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

  -- Embedded Kaiju mode: last-window guard and session save/restore.
  do
    local sess = require("inkstone.plugins.session")
    local orig_embedded = vim.g.inkstone_kaiju_embedded
    local orig_auto_sync = vim.g.inkstone_kaiju_auto_sync
    vim.g.inkstone_kaiju_auto_sync = false
    local sroot = vim.fn.tempname()
    vim.fn.mkdir(sroot, "p", 0x1ed)
    local f1 = sroot .. "/one.go"
    local f2 = sroot .. "/two.go"
    vim.fn.writefile({ "package main", "// one" }, f1)
    vim.fn.writefile({ "package main", "// two" }, f2)

    local k, b = mod._parse_quit_cmdline("q")
    assert(k == "q" and b == false)
    k, b = mod._parse_quit_cmdline("silent! wq!")
    assert(k == "wq" and b == true)
    k, b = mod._parse_quit_cmdline("x")
    assert(k == "x" and b == false)
    k, b = mod._parse_quit_cmdline("qa!")
    assert(k == "qa" and b == true)
    k, b = mod._parse_quit_cmdline("cq")
    assert(k == "qa" and b == true)
    assert(mod._parse_quit_cmdline("w") == nil)
    assert(mod._parse_quit_cmdline("q foo") == nil)
    assert(mod._parse_quit_cmdline("s/q/x/") == nil)

    mod.enable_embedded()
    vim.cmd("only!")
    vim.cmd("edit " .. vim.fn.fnameescape(f1))
    -- Single buffer :q keeps window open and replaces with empty unnamed buffer.
    assert(mod._exec_quit("q", false) == true)
    assert(#vim.api.nvim_list_wins() == 1 and vim.api.nvim_buf_get_name(0) == "")
    -- Two buffers: :q deletes current buffer, switches to remaining buffer, keeps window.
    vim.cmd("edit " .. vim.fn.fnameescape(f1))
    local b1 = vim.api.nvim_get_current_buf()
    vim.cmd("edit " .. vim.fn.fnameescape(f2))
    local b2 = vim.api.nvim_get_current_buf()
    assert(mod._exec_quit("q", false) == true)
    assert(#vim.api.nvim_list_wins() == 1 and vim.api.nvim_get_current_buf() == b1)
    assert(not vim.api.nvim_buf_is_valid(b2))
    -- Modified buffer: :q refuses, :q! discards and keeps window open.
    vim.api.nvim_buf_set_lines(b1, 0, 1, false, { "package changed" })
    assert(mod._exec_quit("q", false) == false)
    assert(vim.api.nvim_get_current_buf() == b1 and vim.bo[b1].modified)
    assert(mod._exec_quit("q", true) == true)
    assert(#vim.api.nvim_list_wins() == 1 and vim.api.nvim_buf_get_name(0) == "")
    -- :wq saves file, closes buffer, keeps window open.
    vim.cmd("edit " .. vim.fn.fnameescape(f1))
    vim.api.nvim_buf_set_lines(0, 1, 2, false, { "// saved_by_wq" })
    assert(mod._exec_quit("wq", false) == true)
    assert(#vim.api.nvim_list_wins() == 1 and vim.api.nvim_buf_get_name(0) == "")
    assert(table.concat(vim.fn.readfile(f1), "\n"):find("// saved_by_wq", 1, true) ~= nil)
    -- Two code splits: :q closes split normally.
    vim.cmd("edit " .. vim.fn.fnameescape(f1))
    vim.cmd("vsplit " .. vim.fn.fnameescape(f2))
    assert(#vim.api.nvim_list_wins() == 2)
    assert(mod._exec_quit("q", false) == true)
    assert(#vim.api.nvim_list_wins() == 1)
    -- One code window + explorer sidebar: :q closes code buffer, keeps both windows.
    vim.cmd("leftabove vnew")
    vim.bo.filetype = "inkstone_explorer"
    vim.bo.buftype = "nofile"
    vim.cmd("wincmd l")
    vim.cmd("edit " .. vim.fn.fnameescape(f1))
    local code_win = vim.api.nvim_get_current_win()
    assert(mod._exec_quit("q", false) == true)
    assert(#vim.api.nvim_list_wins() == 2 and vim.api.nvim_win_is_valid(code_win))
    assert(vim.fs.normalize(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(code_win))) == vim.fs.normalize(f2))
    assert(mod._exec_quit("q", false) == true)
    assert(#vim.api.nvim_list_wins() == 2 and vim.api.nvim_win_is_valid(code_win))
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(code_win)) == "")
    vim.cmd("only!")
    -- Session save & restore across shutdown, and stale session cleanup when empty.
    vim.cmd("edit " .. vim.fn.fnameescape(f1))
    vim.cmd("vsplit " .. vim.fn.fnameescape(f2))
    mod.prepare_host_shutdown(sroot)
    vim.cmd("only!")
    vim.cmd("enew!")
    assert(mod.restore_embedded_session(sroot) == true)
    assert(#vim.api.nvim_list_wins() == 2)
    local open_names = {}
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      open_names[vim.fs.normalize(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)))] = true
    end
    assert(open_names[vim.fs.normalize(f1)] and open_names[vim.fs.normalize(f2)], "expected both files restored")
    -- :qa closes all buffers and keeps 1 empty window.
    assert(mod._exec_quit("qa", false) == true)
    assert(#vim.api.nvim_list_wins() == 1 and vim.api.nvim_buf_get_name(0) == "")
    -- Saving with no named files removes the stale Kaiju session.
    mod.prepare_host_shutdown(sroot)
    assert(mod.restore_embedded_session(sroot) == false)

    -- Clean up mappings/state created for embedded test.
    pcall(vim.keymap.del, "c", "<CR>")
    pcall(vim.keymap.del, "n", "ZZ")
    pcall(vim.keymap.del, "n", "ZQ")
    for _, lhs in ipairs({ "<C-w>q", "<C-w><C-q>", "<C-w>c", "<C-w><C-c>" }) do
      pcall(vim.keymap.del, "n", lhs)
    end
    vim.g.inkstone_kaiju_embedded = orig_embedded
    vim.g.inkstone_kaiju_auto_sync = orig_auto_sync
    sess.delete(sess.kaiju_session_name(sroot))
    vim.fn.delete(sroot, "rf")
  end

  -- Isolated Kaiju upstream sync & MCP/plugin API drift detection.
  do
    local orig_src = vim.g.inkstone_kaiju_source_dir
    local orig_fb = vim.g.inkstone_feedback_path
    local orig_auto = vim.g.inkstone_kaiju_auto_sync
    local orig_notify = vim.notify
    local notes = {}
    vim.notify = function(msg, level)
      notes[#notes + 1] = { msg = tostring(msg), level = level }
    end
    vim.g.inkstone_kaiju_auto_sync = false

    local base = vim.fn.tempname()
    local bare = base .. "/origin.git"
    local work = base .. "/work"
    local local_repo = base .. "/kaiju"
    local fb_file = base .. "/FEEDBACK.md"
    local sync_state = vim.fn.stdpath("state") .. "/inkstone_kaiju_sync.json"
    pcall(vim.fn.delete, sync_state)
    vim.fn.mkdir(base, "p", 0x1ed)
    vim.g.inkstone_feedback_path = fb_file
    vim.g.inkstone_kaiju_source_dir = local_repo

    local function git_run(cwd, args)
      local res = vim.system(vim.list_extend({ "git" }, args), { cwd = cwd, text = true }):wait()
      assert(res.code == 0, "git failed: " .. table.concat(args, " ") .. "\n" .. (res.stderr or "") .. (res.stdout or ""))
      return vim.trim(res.stdout or "")
    end

    local function commit_and_push(rel, content, msg)
      local full = work .. "/" .. rel
      vim.fn.mkdir(vim.fn.fnamemodify(full, ":h"), "p", 0x1ed)
      vim.fn.writefile(vim.split(content, "\n", { plain = true }), full)
      git_run(work, { "add", rel })
      git_run(work, { "commit", "-m", msg })
      git_run(work, { "push", "-q", "origin", "master" })
      return git_run(work, { "rev-parse", "HEAD" })
    end

    local function sync_wait(force)
      local result
      local started = mod.sync_upstream({
        force = force,
        cb = function(res) result = res end,
      })
      if started == true and result == nil then
        assert(mod.is_syncing() == true, "expected is_syncing() == true while sync_upstream is in flight (#147)")
        local busy_stl = status.render()
        assert(busy_stl:find("KaijuSync", 1, true) and busy_stl:find("InkstoneKaijuSyncBusy", 1, true),
          "expected KaijuSync spinner pill while syncing (#147): " .. busy_stl)
        assert(status._spinner_running() == true, "expected statusline spinner running during KaijuSync (#147)")
      end
      assert(started ~= nil or result ~= nil)
      assert(vim.wait(10000, function() return result ~= nil end), "sync_upstream timed out")
      assert(mod.is_syncing() == false, "expected is_syncing() == false after sync_upstream finished (#147)")
      assert(not status.render():find("KaijuSync", 1, true), "expected KaijuSync pill cleared after sync (#147)")
      return result
    end

    local function read_fb()
      if vim.fn.filereadable(fb_file) ~= 1 then return "" end
      return table.concat(vim.fn.readfile(fb_file), "\n")
    end

    -- Classification unit checks (test files ignored).
    local cls = mod._classify_changed_files({
      "src/editor/editor_mcp.go",
      "src/editor/editor_mcp_help_test.go",
      "src/platform/windowing/navigation.go",
      "src/physics/world.go",
    })
    assert(#cls.mcp == 1 and cls.mcp[1] == "src/editor/editor_mcp.go")
    assert(#cls.plugin == 1 and cls.plugin[1] == "src/platform/windowing/navigation.go")

    git_run(base, { "init", "--bare", "-b", "master", bare })
    git_run(base, { "clone", "-q", bare, work })
    git_run(work, { "config", "user.name", "Test User" })
    git_run(work, { "config", "user.email", "test@example.com" })
    commit_and_push("src/editor/editor_mcp.go", "package editor\n// v1\n", "init mcp")
    git_run(base, { "clone", "-q", bare, local_repo })
    git_run(local_repo, { "config", "user.name", "Test User" })
    git_run(local_repo, { "config", "user.email", "test@example.com" })

    -- 1. Up-to-date check.
    local r1 = sync_wait(true)
    assert(r1.status == "up_to_date", tostring(r1.status))
    assert(read_fb() == "", "no insight expected when up-to-date")

    -- 2. Throttled within 24h on non-forced check.
    local r2 = sync_wait(false)
    assert(r2.status == "throttled", tostring(r2.status))

    -- 3. Unrelated commit auto-pulls even with untracked binary present; no FEEDBACK entry.
    vim.fn.writefile({ "binary" }, local_repo .. "/kaijuengine.com")
    local h_unrel = commit_and_push("src/physics/foo.go", "package physics\n", "unrelated physics")
    local r3 = sync_wait(true)
    assert(r3.status == "pulled" and r3.relevant == false, vim.inspect(r3))
    assert(git_run(local_repo, { "rev-parse", "HEAD" }) == h_unrel)
    assert(read_fb() == "", "no insight expected for unrelated commit")

    -- 4. MCP commit auto-pulls and creates open P2 insight.
    local h_mcp = commit_and_push("src/editor/editor_mcp.go", "package editor\n// v2 mcp\n", "feat: new mcp tool")
    local r4 = sync_wait(true)
    assert(r4.status == "pulled" and r4.relevant == true, vim.inspect(r4))
    assert(git_run(local_repo, { "rev-parse", "HEAD" }) == h_mcp)
    local fb4 = read_fb()
    assert(fb4:find("Kaiju 上游接口/MCP 更新待适配", 1, true), fb4)
    assert(fb4:find("[P2]", 1, true), fb4)

    -- 5. Plugin API commit updates the SAME open insight in place and upgrades to P1.
    local h_plug = commit_and_push("src/editor/editor_workspace/editor_workspace.go", "package editor_workspace\n", "feat: workspace api")
    local r5 = sync_wait(true)
    assert(r5.status == "pulled" and r5.relevant == true, vim.inspect(r5))
    assert(git_run(local_repo, { "rev-parse", "HEAD" }) == h_plug)
    local fb5 = read_fb()
    local open_sec5 = fb5:match("## 体验改进建议\n(.-)\n## [^#]") or fb5
    local _, count5 = open_sec5:gsub("Kaiju 上游接口/MCP 更新待适配", "")
    assert(count5 == 1, "expected single updated open insight, got " .. count5 .. "\n" .. open_sec5)
    assert(open_sec5:find("[P1]", 1, true), open_sec5)
    assert(open_sec5:find(h_unrel:sub(1, 7) .. ".." .. h_plug:sub(1, 7), 1, true), open_sec5)

    -- 6. Dirty tracked file prevents auto-pull (fetched_dirty) yet still records upstream diff.
    vim.fn.writefile({ "package editor", "// local dirty" }, local_repo .. "/src/editor/editor_mcp.go")
    local h_dirty = commit_and_push("src/editor/editor_mcp.go", "package editor\n// v3 mcp\n", "feat: mcp v3")
    local r6 = sync_wait(true)
    assert(r6.status == "fetched_dirty" and r6.relevant == true, vim.inspect(r6))
    assert(git_run(local_repo, { "rev-parse", "HEAD" }) == h_plug, "HEAD must stay at h_plug when tracked file is dirty")
    local fb6 = read_fb()
    assert(fb6:find(h_unrel:sub(1, 7) .. ".." .. h_dirty:sub(1, 7), 1, true), fb6)

    vim.notify = orig_notify
    vim.g.inkstone_kaiju_source_dir = orig_src
    vim.g.inkstone_feedback_path = orig_fb
    vim.g.inkstone_kaiju_auto_sync = orig_auto
    pcall(vim.fn.delete, sync_state)
    vim.fn.delete(base, "rf")
  end

  -- #150: nested nvim inside a terminal (NVIM set) must not inherit legacy KAIJU_EMBEDDED=1.
  do
    local orig_emb = vim.g.inkstone_kaiju_embedded
    local orig_env = vim.env.KAIJU_EMBEDDED
    local orig_nvim = vim.env.NVIM
    local orig_auto = vim.g.inkstone_kaiju_auto_sync
    vim.g.inkstone_kaiju_auto_sync = false
    vim.g.inkstone_kaiju_embedded = false
    vim.env.KAIJU_EMBEDDED = "1"
    vim.env.NVIM = "/tmp/parent.sock"
    mod.setup()
    assert(not mod.is_embedded() and vim.env.KAIJU_EMBEDDED == nil, "nested nvim with NVIM set must not enable embedded mode (#150)")
    vim.env.KAIJU_EMBEDDED = "1"
    vim.env.NVIM = nil
    mod.setup()
    assert(mod.is_embedded() and vim.env.KAIJU_EMBEDDED == nil, "legacy root embedded nvim enables embedded mode and clears env (#150)")
    pcall(vim.keymap.del, "c", "<CR>")
    pcall(vim.keymap.del, "n", "ZZ")
    pcall(vim.keymap.del, "n", "ZQ")
    for _, lhs in ipairs({ "<C-w>q", "<C-w><C-q>", "<C-w>c", "<C-w><C-c>" }) do
      pcall(vim.keymap.del, "n", lhs)
    end
    vim.g.inkstone_kaiju_embedded = orig_emb
    vim.env.KAIJU_EMBEDDED = orig_env
    vim.env.NVIM = orig_nvim
    vim.g.inkstone_kaiju_auto_sync = orig_auto
  end

  vim.fn.delete(root, "rf")
end

local ok, err = xpcall(test, debug.traceback)
if not ok then print(err); vim.cmd("cquit 1") end
vim.cmd("qa!")
