local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local helpers = dofile(tests_dir .. "/test_helpers.lua")

local function check_discovery()
  local api = vim.api
  local picker = require("inkstone.plugins.picker")
  local status = require("inkstone.plugins.statusline")
  local names = { "info", "selection", "validate", "build", "play", "playtest", "rebuild", "reboot", "sync" }
  local function text(buf) return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
  local function press(keys) api.nvim_feedkeys(vim.keycode(keys), "mx", false) end
  assert(vim.fn.exists(":Kaiji") == 0)
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju ", "cmdline"), names))
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju r", "cmdline"), { "rebuild", "reboot" }), "rebuild/reboot prefix completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju rebo", "cmdline"), { "reboot" }), "reboot prefix completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju info ", "cmdline"), {}), "no 2nd-arg completion for info")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju rebuild ", "cmdline"), {}), "no 2nd-arg completion for rebuild")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju reboot ", "cmdline"), {}), "no 2nd-arg completion for reboot")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju playtest ", "cmdline"), {}), "no 2nd-arg fixed completion for playtest")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju build ", "cmdline"), { "debug", "release" }), "build mode completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju play r", "cmdline"), { "release" }), "play mode prefix completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju build release ", "cmdline"), {}), "no 3rd-arg completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju sync ", "cmdline"), { "status" }), "sync status completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju sync s", "cmdline"), { "status" }), "sync status prefix completion")
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju sync status ", "cmdline"), {}), "no 3rd-arg completion for sync status")
  local hints = status._cmdline_context_spec("Kaiju ")
  assert(hints.label == ":Kaiju" and hints.hints[1][1] == "info(默认)")
  assert(#status._cmdline_context_spec("Kaiju p").hints == 2)
  local build_hints = status._cmdline_context_spec("Kaiju build ")
  assert(build_hints.label == ":Kaiju build" and build_hints.hints[1][1] == "debug(默认)" and build_hints.hints[2][1] == "release")
  local play_r = status._cmdline_context_spec("Kaiju play r")
  assert(play_r.label == ":Kaiju play" and #play_r.hints == 1 and play_r.hints[1][1] == "release")
  local sync_hints = status._cmdline_context_spec("Kaiju sync ")
  assert(sync_hints.label == ":Kaiju sync" and sync_hints.hints[1][1] == "(默认)" and sync_hints.hints[2][1] == "status")
  press("<Space>:")
  local st = assert(picker._active(), "missing command palette")
  local function query(s)
    api.nvim_buf_set_lines(st.prompt_buf, 0, -1, false, { s })
    api.nvim_exec_autocmds("TextChangedI", { buffer = st.prompt_buf })
    return text(st.results_buf)
  end
  assert(query("kaiju"):find("Kaiju", 1, true) and #st.filtered == 1 and st.filtered[1].exec == "Kaiju")
  local expanded = query("kaiju ")
  assert(#st.filtered == #names + 5, "expected 8 subcommands + 4 build/play modes + sync status, got " .. tostring(#st.filtered))
  for _, sub in ipairs(names) do assert(expanded:find("Kaiju " .. sub, 1, true), sub) end
  assert(query("kj val"):find("Kaiju validate", 1, true))
  local build_modes = query("kaiju build ")
  assert(#st.filtered == 2 and build_modes:find("Kaiju build debug", 1, true) and build_modes:find("Kaiju build release", 1, true))
  assert(query("kj b r"):find("Kaiju build release", 1, true))
  local play_modes = query("kaiju play ")
  assert(#st.filtered == 2 and play_modes:find("Kaiju play debug", 1, true) and play_modes:find("Kaiju play release", 1, true))
  local sync_modes = query("kaiju sync ")
  assert(#st.filtered == 1 and sync_modes:find("Kaiju sync status", 1, true))
  picker.close()
  press("<Space>?")
  local buf = api.nvim_get_current_buf()
  assert(vim.bo[buf].filetype == "inkstone_help" and not text(buf):find(":Kaiju", 1, true), "Keymaps tab must not contain :Kaiju (#171)")
  press("c")
  local commands = assert(text(buf):match(":Kaiju %[%w+%](.-):Session"), "missing Kaiju command group")
  for _, sub in ipairs(names) do assert(commands:find(sub, 1, true), sub) end
  assert(commands:find("info (默认)", 1, true))
  press("q")
end

local function check_rebuild_tool()
  local join = vim.fs.joinpath
  local script = join(vim.fs.dirname(vim.fs.dirname(tests_dir)), ".agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.lua")
  local root = helpers.tempdir()
  local src, plugins = join(root, "src"), join(root, "local plugins")
  local function put(path, text)
    vim.fs.mkdir(vim.fs.dirname(path), { parents = true, mode = 0x1ed })
    assert(vim.fn.writefile({ text }, path, "b") == 0)
  end
  put(join(src, "go.mod"), "module example.org/editor")
  put(join(src, "generators/embed_src/main.go"), "package main")
  put(join(src, ".cache/stale"), "old")
  put(join(src, "src.zip"), "old")
  for _, name in ipairs({ "enabled", "disabled" }) do
    put(join(plugins, name, "plugin.json"), vim.json.encode({ Enabled = name == "enabled", PackageName = name }))
    put(join(plugins, name, "go.mod"), "module example.org/" .. name)
  end
  local dry = vim.system({ vim.v.progpath, "-l", script, "--dry-run", "-plugins-dir", plugins, root },
    { text = true, env = { PATH = "" } }):wait()
  assert(dry.code == 0, dry.stderr)
  assert(dry.stdout:find("EnabledLocalGoPlugins=[example.org/enabled]", 1, true), dry.stdout)
  assert(dry.stdout:find(vim.json.encode(join(plugins, "enabled")), 1, true), dry.stdout)

  local build = assert(loadfile(script))
  local args = { "-dir=" .. root, "-plugins-dir", plugins, "-tags=editor" }
  local output = join(root, require("inkstone.core.platform").is_win and "kaijuengine.com.exe" or "kaijuengine.com")
  local file = "editor/editor_plugin_data.go"
  local cmd = 'gobuild.Command("run", "./generators/embed_src", tags, "build", "-ldflags="+flags, ".")'
  local patched = cmd:gsub('"build",', '"build", "-buildvcs=false",')
  local system, exepath = vim.system, vim.fn.exepath
  local fail, stage
  vim.fn.exepath = function(name) return name == "go" and "go" or exepath(name) end
  vim.system = function(argv, opts)
    stage = opts.cwd
    assert(opts.env.GOWORK == "off" and not vim.uv.fs_stat(join(stage, ".cache")) and not vim.uv.fs_stat(join(stage, "src.zip")))
    assert(vim.fn.readfile(join(stage, file))[1] == patched)
    assert(table.concat(vim.fn.readfile(join(stage, "editor_plugin_registry.go"))):find('_ "example.org/enabled"', 1, true))
    if argv[2] == "run" then
      assert(argv[4] == "-tags=editor" and argv[5] == "build" and argv[6] == "-buildvcs=false")
      put(argv[8], fail and "partial" or "rebuilt")
    else
      assert(argv[2] == "mod" and argv[3] == "tidy")
    end
    return { wait = function() return { code = fail and argv[2] == "run" and 1 or 0, signal = 0 } end }
  end
  local ok, err = pcall(function()
    for _, input in ipairs({ cmd, patched }) do
      put(join(src, file), input)
      build(args)
      assert(not vim.uv.fs_stat(stage) and vim.fn.readfile(join(src, file))[1] == input)
      assert(vim.fn.readfile(output)[1] == "rebuilt")
    end
    fail = true
    assert(not pcall(build, args) and not vim.uv.fs_stat(stage))
    fail = false
    for _, input in ipairs({ "unknown", cmd .. cmd }) do
      put(join(src, file), input)
      assert(not pcall(build, args))
    end
    assert(vim.fn.readfile(output)[1] == "rebuilt")
  end)
  vim.system, vim.fn.exepath = system, exepath
  vim.fs.rm(root, { recursive = true })
  assert(ok, err)
end

local function test()
  check_rebuild_tool()
  check_discovery()
  assert(require("inkstone").reload())
  check_discovery()
  assert(vim.fn.exists(":Kaiju") == 2)
  assert(vim.deep_equal(vim.fn.getcompletion("Kaiju p", "cmdline"), { "play", "playtest" }))

  -- Telemetry module attribution: project path containing /kaiju/ must stay lsp.
  local telemetry = require("inkstone.plugins.telemetry")
  if type(telemetry._infer_module_for_test) == "function" then
    assert(telemetry._infer_module_for_test("gopls: /home/jack/dev/kaiju/build/editor.go: no package metadata") == "lsp")
    assert(telemetry._infer_module_for_test("[Kaiju] request failed") == "kaiju")
  end

  local root = helpers.tempdir()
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
  local ai_mod = require("inkstone.plugins.ai")
  local orig_ai_badge = ai_mod.status_badge
  ai_mod.status_badge = function() return { text = "AI:ready", hl = "InkstoneStatusMuted" } end
  vim.o.columns = 128
  local wide_line = status.render()
  assert(wide_line:find(" Kaiju:online ", 1, true) and not wide_line:find("MCP:", 1, true))
  local wide_sep = wide_line:find("%=", 1, true)
  local wide_kaiju = wide_line:find(" Kaiju:online ", 1, true)
  local wide_ai = wide_line:find(" AI:ready ", 1, true)
  assert(wide_sep and wide_kaiju and wide_ai and wide_sep < wide_kaiju and wide_kaiju < wide_ai,
    "expected Kaiju badge left of AI status in wide statusline (#202): " .. wide_line)
  vim.o.columns = 72
  local narrow_line = status.render()
  assert(narrow_line:find(" Kaiju:online ", 1, true) and not narrow_line:find("MCP:", 1, true))
  local sep_pos = narrow_line:find("%=", 1, true)
  local badge_pos = narrow_line:find(" Kaiju:online ", 1, true)
  local narrow_ai = narrow_line:find(" AI:ready ", 1, true)
  assert(sep_pos and badge_pos and narrow_ai and badge_pos > sep_pos and badge_pos < narrow_ai,
    "expected Kaiju badge on right side left of AI status in narrow statusline (#202): " .. narrow_line)
  ai_mod.status_badge = orig_ai_badge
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
      return handler(cmd, opts, cb)
    end
  end

  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root }, secret = "test-key" }) })
    elseif cmd[2] == "eval" and cmd[3] == "return kaiju.editor.state()" then
      cb({ code = 0, stdout = vim.json.encode({ value = { renderer = "vulkan", rendererPreference = "d3d12" } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("selection", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = { "Player" } }) })
    elseif cmd[2] == "validate" then
      cb({ code = 1, stdout = vim.json.encode({ valid = false, issues = { "missing mesh" } }) })
    end
  end)

  vim.cmd("Kaiju info")
  assert(vim.wait(1000, function() return vim.bo.filetype == "inkstone_kaiju" end), "info float did not open")
  local info_txt = buf_text(vim.api.nvim_get_current_buf())
  assert(info_txt:find('renderer = "vulkan"', 1, true) and info_txt:find('rendererPreference = "d3d12"', 1, true), info_txt)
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

  -- :Kaiju playtest [1..600] forwards timeoutSeconds, reads real Kaiju action envelope,
  -- and rejects invalid values locally (#172 #F3).
  can_run_res = { ok = true, data = { willSave = false } }
  action_run_res = { ok = true, data = { jobId = "playtest-99" } }
  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = can_run_res, output = "" }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.run", 1, true) then
      run_cmds[#run_cmds + 1] = cmd[3]
      cb({ code = 0, stdout = vim.json.encode({ value = true, output = "", action = action_run_res }) })
    end
  end)
  run_cmds = {}
  clear_notifies()
  vim.cmd("Kaiju playtest 180")
  assert(vim.wait(1000, function() return #run_cmds == 1 and #notifies > 0 end))
  assert(run_cmds[1] == 'return actions.run("editor.runPlaytest",{profile="default",timeoutSeconds=180})', tostring(run_cmds[1]))
  assert(last_notify().msg:find("playtest-99", 1, true), last_notify().msg)
  -- Real Kaiju action envelope returning ok = false reports action.error.
  action_run_res = { ok = false, error = "Playtest denied" }
  clear_notifies()
  vim.cmd("Kaiju playtest 180")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(last_notify().msg:find("Playtest denied", 1, true), last_notify().msg)
  for _, bad_t in ipairs({ "0", "601", "abc", "10 extra" }) do
    run_cmds = {}
    clear_notifies()
    vim.cmd("Kaiju playtest " .. bad_t)
    vim.wait(30)
    assert(#run_cmds == 0 and last_notify().msg:find("1..600", 1, true) ~= nil, "invalid playtest timeout should fail locally: " .. bad_t)
  end

  -- :Kaiju rebuild: always confirms via ui.confirm, animates statusline spinner across
  -- building -> restarting -> recovering -> succeeded, guards duplicates, handles failure/teardown,
  -- and hints when embedded focus blocks (#172).
  local hl_rebuild = vim.api.nvim_get_hl(0, { name = "InkstoneKaijuRebuildBusy" })
  assert(hl_rebuild.fg and hl_rebuild.bg and hl_rebuild.bold, "missing InkstoneKaijuRebuildBusy highlight (#172)")

  local status_cmds = {}
  local status_timeouts = {}
  local status_queue = {}
  local hold_status_cb = nil
  local status_handler = nil
  mock_dispatch(function(cmd, opts, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = can_run_res, output = "" }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.run", 1, true) then
      run_cmds[#run_cmds + 1] = cmd[3]
      cb({ code = 0, stdout = vim.json.encode({ value = true, output = "", action = action_run_res }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.status", 1, true) then
      status_cmds[#status_cmds + 1] = cmd[3]
      status_timeouts[#status_timeouts + 1] = opts and opts.timeout or nil
      if status_handler then
        return status_handler(cmd, opts, cb)
      end
      local next_res = table.remove(status_queue, 1)
      if next_res == "hold" then
        hold_status_cb = cb
        return { kill = function() end }
      elseif next_res then
        cb(next_res)
      else
        cb({ code = 0, stdout = vim.json.encode({ value = { id = "plugin-ABC2", state = "succeeded" } }) })
      end
    end
  end)

  mod._rebuild_poll_ms = 20
  can_run_res = { ok = true, data = { willSave = false, pluginCount = 2 } }
  action_run_res = { ok = true, data = { jobId = "plugin-ABC2", willSave = false } }
  if require("inkstone.core.platform").is_linux then
    local readlink, embedded, editor = vim.uv.fs_readlink, vim.g.inkstone_kaiju_embedded, vim.env.KAIJU_EDITOR
    vim.g.inkstone_kaiju_embedded = true
    vim.env.KAIJU_EDITOR = vim.v.progpath
    vim.uv.fs_readlink = function(path)
      if path == "/proc/" .. vim.uv.os_getppid() .. "/exe" then
        return vim.uv.fs_realpath(vim.v.progpath) .. " (deleted)"
      end
      return readlink(path)
    end
    clear_notifies()
    vim.cmd("Kaiju rebuild")
    vim.uv.fs_readlink, vim.g.inkstone_kaiju_embedded, vim.env.KAIJU_EDITOR = readlink, embedded, editor
    assert(#notifies > 0 and last_notify().msg:find("重启 Kaiju", 1, true)
      and last_notify().msg:find(":InkstoneReload", 1, true) and not mod.is_rebuilding()
      and vim.api.nvim_win_get_config(0).relative == "", "replaced host must restart before rebuild")
  end
  run_cmds = {}
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end), "rebuild must open ui.confirm")
  assert(mod.is_rebuilding() == false, "rebuild spinner must not start before ui.confirm")
  press("1")
  vim.wait(50)
  assert(#run_cmds == 0 and mod.is_rebuilding() == false and not status._spinner_running(),
    "cancelling rebuild ui.confirm must not invoke actions.run or start spinner")

  -- Confirmed rebuild: building -> restarting -> transient timeout retry -> recovering -> succeeded.
  run_cmds = {}
  status_cmds = {}
  status_timeouts = {}
  status_queue = {
    { code = 0, stdout = vim.json.encode({ value = { id = "plugin-ABC2", state = "building" } }) },
    "hold",
  }
  hold_status_cb = nil
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return #run_cmds == 1 and hold_status_cb ~= nil end),
    "expected rebuild to start and reach second status poll")
  assert(run_cmds[1] == 'return actions.run("editor.rebuildPlugins",{})', tostring(run_cmds[1]))
  assert(status_cmds[1] == 'return actions.status("plugin-ABC2")', tostring(status_cmds[1]))
  assert(status_timeouts[1] and status_timeouts[1] >= 90000,
    "rebuild status poll timeout must cover Kaiju 90s restart retry: " .. tostring(status_timeouts[1]))
  assert(mod.is_rebuilding() == true and mod.rebuild_stage() == "building", "expected active building state (#172)")
  assert(status._spinner_running() == true, "expected statusline spinner running during rebuild (#172)")
  local rebuild_stl = status.render()
  assert(rebuild_stl:find("InkstoneKaijuRebuildBusy", 1, true) and rebuild_stl:find("KaijuRebuild", 1, true),
    "expected KaijuRebuild spinner pill in normal statusline (#172): " .. rebuild_stl)
  vim.b[0].inkstone_status_hints = { label = "Panel", hints = { { "q", "关闭" } } }
  local rebuild_ctx_stl = status.render()
  vim.b[0].inkstone_status_hints = nil
  assert(rebuild_ctx_stl:find("InkstoneKaijuRebuildBusy", 1, true) and rebuild_ctx_stl:find("KaijuRebuild", 1, true),
    "expected KaijuRebuild spinner pill in contextual statusline (#172): " .. rebuild_ctx_stl)
  assert(notifies[1] and notifies[1].msg:find("plugin-ABC2", 1, true), vim.inspect(notifies))

  -- Duplicate :Kaiju rebuild while rebuilding must notify and not call actions.run again.
  local before_dup = #notifies
  vim.cmd("Kaiju rebuild")
  vim.wait(30)
  assert(#run_cmds == 1 and #notifies > before_dup and last_notify().msg:find("正在重编译插件", 1, true),
    "duplicate rebuild must be rejected while in flight")

  -- Transition to restarting, then transient timeout (retried without re-running rebuild), then recovering, then succeeded.
  local cb_restart = hold_status_cb
  hold_status_cb = nil
  status_queue = {
    { code = 124 },
    "hold",
  }
  cb_restart({ code = 0, stdout = vim.json.encode({ value = { id = "plugin-ABC2", state = "restarting" } }) })
  assert(vim.wait(1000, function() return mod.rebuild_stage() == "restarting" and hold_status_cb ~= nil end),
    "expected restarting stage and retry after transient timeout")
  assert(#run_cmds == 1, "transient status timeout must never replay actions.run")
  local restart_stl = status.render()
  assert(restart_stl:find("KaijuRebuild:restart", 1, true), "expected restarting label: " .. restart_stl)

  local cb_recover = hold_status_cb
  hold_status_cb = nil
  status_queue = { "hold" }
  cb_recover({ code = 0, stdout = vim.json.encode({ value = { id = "plugin-ABC2", state = "recovering" } }) })
  assert(vim.wait(1000, function() return mod.rebuild_stage() == "recovering" and hold_status_cb ~= nil end),
    "expected recovering stage")
  local recover_stl = status.render()
  assert(recover_stl:find("KaijuRebuild:recover", 1, true), "expected recovering label: " .. recover_stl)

  local cb_done = hold_status_cb
  hold_status_cb = nil
  clear_notifies()
  cb_done({ code = 0, stdout = vim.json.encode({ value = { id = "plugin-ABC2", state = "succeeded" } }) })
  assert(vim.wait(1000, function() return mod.is_rebuilding() == false and #notifies > 0 end),
    "expected rebuild to finish cleanly on succeeded")
  assert(mod.rebuild_stage() == nil and not status._spinner_running(), "spinner must stop on succeeded (#172)")
  assert(not status.render():find("KaijuRebuild", 1, true), "KaijuRebuild pill must clear on succeeded")
  assert(last_notify().msg:find("rebuild succeeded", 1, true) and last_notify().msg:find("plugin-ABC2", 1, true), last_notify().msg)

  -- Rebuild terminal failure clears spinner, reports recovery, and scrubs token.
  action_run_res = { ok = true, data = { jobId = "plugin-FAIL", willSave = false } }
  status_queue = {
    { code = 0, stdout = vim.json.encode({ value = { id = "plugin-FAIL", state = "failed", error = "compile error test-key", recovery = "succeeded" } }) },
  }
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return mod.is_rebuilding() == false and #notifies >= 2 end),
    "expected failed rebuild notification")
  assert(not status._spinner_running() and not status.render():find("KaijuRebuild", 1, true),
    "spinner must stop on failed rebuild")
  assert(last_notify().msg:find("rebuild failed", 1, true)
    and last_notify().msg:find("recovery: succeeded", 1, true)
    and last_notify().msg:find("%[REDACTED%]")
    and not last_notify().msg:find("test-key", 1, true), last_notify().msg)

  assert(not last_notify().msg:find(":InkstoneReload", 1, true), "ordinary compile failure")
  status_queue = {
    { code = 0, stdout = vim.json.encode({ value = { state = "failed", id = "plugin-FAIL",
      error = "compile plugins: error obtaining VCS status: exit status 128\nembed_src: exit status 1" } }) },
  }
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return #notifies >= 2 and not mod.is_rebuilding() end))
  assert(last_notify().msg:find("error obtaining VCS status", 1, true)
    and last_notify().msg:find("重启 Kaiju", 1, true) and last_notify().msg:find(":InkstoneReload", 1, true),
    "VCS failure needs restart guidance even without host detection")

  -- Rebuild actions.run returning ok = false clears spinner immediately.
  action_run_res = { ok = false, error = "Writer lease busy" }
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(mod.is_rebuilding() == false and not status._spinner_running() and last_notify().msg:find("Writer lease busy", 1, true))

  -- Teardown during active rebuild stops spinner, clears state, and ignores late callbacks.
  action_run_res = { ok = true, data = { jobId = "plugin-TEAR", willSave = false } }
  status_queue = { "hold" }
  hold_status_cb = nil
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return hold_status_cb ~= nil and mod.is_rebuilding() end))
  local late_rebuild_cb = hold_status_cb
  mod.teardown()
  assert(mod.is_rebuilding() == false and mod.rebuild_stage() == nil and not status._spinner_running(),
    "teardown must clear rebuild state and stop spinner")
  late_rebuild_cb({ code = 0, stdout = vim.json.encode({ value = { id = "plugin-TEAR", state = "building" } }) })
  vim.wait(30)
  assert(mod.is_rebuilding() == false and not status._spinner_running(),
    "late rebuild status callback after teardown must be ignored")
  mod._rebuild_poll_ms = nil

  -- Restore simple mock_dispatch for remaining tests.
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

  -- Embedded focus yield RPC (#172 #F1) & fallback hint when old plugin rejects rebuild due to focused input.
  local orig_emb_hint = vim.g.inkstone_kaiju_embedded
  local orig_host_tbl = package.loaded["inkstone.kaiju_host"]
  local orig_rpcreq = vim.rpcrequest
  local rpc_calls = {}
  vim.rpcrequest = function(ch, method, arg)
    rpc_calls[#rpc_calls + 1] = { ch = ch, method = method, arg = arg }
    return true
  end

  -- Non-embedded mode must never call vim.rpcrequest.
  vim.g.inkstone_kaiju_embedded = false
  package.loaded["inkstone.kaiju_host"] = { token = "test-key", channel = 77 }
  can_run_res = { ok = false, error = "blocked" }
  rpc_calls = {}
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(#rpc_calls == 0, "non-embedded rebuild must not invoke vim.rpcrequest")

  -- Embedded mode with host channel yields before can_run and releases on callback (failure).
  vim.g.inkstone_kaiju_embedded = true
  can_run_res = { ok = false, error = "finish the focused input before rebuilding plugins" }
  rpc_calls = {}
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return #notifies > 0 end))
  assert(#rpc_calls == 2, "expected yield(true) then yield(false), got " .. tostring(#rpc_calls))
  assert(rpc_calls[1].ch == 77 and rpc_calls[1].method == "inkstone_yield_input" and rpc_calls[1].arg == true)
  assert(rpc_calls[2].ch == 77 and rpc_calls[2].method == "inkstone_yield_input" and rpc_calls[2].arg == false)
  assert(last_notify().msg:find("Stage/Settings", 1, true) ~= nil, last_notify().msg)

  -- Embedded mode releases yield before ui.confirm, yields again around actions.run (#172 #F2),
  -- and does not yield during status polling.
  can_run_res = { ok = true, data = { willSave = false, pluginCount = 1 } }
  action_run_res = { ok = true, data = { jobId = "plugin-YLD2", willSave = false } }
  local hold_yld_status = nil
  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = can_run_res, output = "" }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.run", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = true, output = "", action = action_run_res }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.status", 1, true) then
      hold_yld_status = cb
      return { kill = function() end }
    end
  end)
  mod._rebuild_poll_ms = 20
  rpc_calls = {}
  clear_notifies()
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  assert(#rpc_calls == 2 and rpc_calls[1].arg == true and rpc_calls[2].arg == false,
    "expected yield released before ui.confirm opens")
  press("2")
  assert(vim.wait(1000, function() return hold_yld_status ~= nil and mod.rebuild_stage() == "building" end),
    "expected rebuild to reach building poll after actions.run")
  assert(#rpc_calls == 4
    and rpc_calls[1].arg == true and rpc_calls[2].arg == false
    and rpc_calls[3].arg == true and rpc_calls[4].arg == false,
    "expected yield(true/false) around both can_run and actions.run (#172 #F2), got " .. vim.inspect(rpc_calls))
  mod.teardown()
  mod._rebuild_poll_ms = nil

  -- Embedded mode releases yield on teardown() abort while actions.run is in flight (#172 #F2).
  local hold_action_run = nil
  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
      cb({ code = 0, stdout = vim.json.encode({ value = can_run_res }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.run", 1, true) then
      hold_action_run = cb
      return { kill = function() end }
    end
  end)
  rpc_calls = {}
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return vim.api.nvim_win_get_config(0).relative ~= "" end))
  press("2")
  assert(vim.wait(1000, function() return hold_action_run ~= nil end))
  assert(#rpc_calls == 3 and rpc_calls[3].arg == true, "expected yield active while actions.run is in flight")
  mod.teardown()
  assert(#rpc_calls == 4 and rpc_calls[4].arg == false and mod.is_rebuilding() == false,
    "expected yield released and rebuild state cleared on teardown abort during actions.run")

  -- Embedded mode releases yield on teardown() abort while can_run is in flight.
  local hold_can_run = nil
  mock_dispatch(function(cmd, _, cb)
    if cmd[2] == "inspect" then
      cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
    elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
      hold_can_run = cb
      return { kill = function() end }
    end
  end)
  rpc_calls = {}
  vim.cmd("Kaiju rebuild")
  assert(vim.wait(1000, function() return hold_can_run ~= nil end))
  assert(#rpc_calls == 1 and rpc_calls[1].arg == true, "expected yield active while can_run is in flight")
  mod.teardown()
  assert(#rpc_calls == 2 and rpc_calls[2].arg == false, "expected yield released on teardown abort")

  -- Restore dispatch mock, rpcrequest, and host table.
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
  vim.rpcrequest = orig_rpcreq
  package.loaded["inkstone.kaiju_host"] = orig_host_tbl
  vim.g.inkstone_kaiju_embedded = orig_emb_hint
  action_run_res = { ok = true, data = { taskId = "task-42" } }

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
    local sroot = helpers.tempdir()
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

    if helpers.is_win then
      local path, link, app = vim.env.PATH, vim.env.NVM_SYMLINK, vim.env.APPDATA
      local mock = helpers.tempdir()
      local npm = vim.fs.joinpath(mock, "npm")
      helpers.make_mock_cli(npm, "codex-acp", 'print("ok")')
      helpers.make_mock_cli(npm, "dsh", 'print("ok")')
      vim.env.PATH, vim.env.NVM_SYMLINK, vim.env.APPDATA = mock, nil, mock
      mod.enable_embedded()
      assert(vim.fn.executable("codex-acp") == 1 and vim.fn.executable("dsh") == 1)
      vim.env.PATH, vim.env.NVM_SYMLINK, vim.env.APPDATA = path, link, app
    else
      local path, root, bin = vim.env.PATH, vim.env.NVM_DIR, vim.env.NVM_BIN
      local mock = helpers.tempdir()
      local target = vim.fs.joinpath(mock, "versions", "node", "v22.10.0", "bin")
      helpers.ensure_dir(vim.fs.joinpath(mock, "alias"))
      vim.fn.writefile({ "22" }, vim.fs.joinpath(mock, "alias", "default"))
      for _, version in ipairs({ "v22.9.0", "v23.0.0" }) do
        helpers.ensure_dir(vim.fs.joinpath(mock, "versions", "node", version, "bin"))
      end
      for _, cli in ipairs({ "codex", "codex-acp", "dsh", "dsh-tui" }) do
        helpers.make_mock_cli(target, cli, 'print("ok")')
      end
      vim.env.NVM_DIR, vim.env.NVM_BIN, vim.env.PATH = mock, nil, mock
      local backend = require("inkstone.plugins.ai_backend")
      assert(not select(2, backend.choose("acp", nil, "codex")))
      mod.enable_embedded()
      local extended = vim.env.PATH
      assert(vim.startswith(extended, mock .. ":"))
      for _, provider in ipairs({ "codex", "dsh" }) do
        for _, kind in ipairs({ "acp", "dev" }) do
          local cmd, available = backend.choose(kind, nil, provider)
          assert(available and vim.fn.exepath(cmd[1]) == vim.fs.joinpath(target, cmd[1]))
        end
      end
      mod.enable_embedded()
      assert(vim.env.PATH == extended)
      helpers.ensure_dir(vim.fs.joinpath(mock, "alias", "lts"))
      vim.fn.writefile({ "lts/*" }, vim.fs.joinpath(mock, "alias", "default"))
      vim.fn.writefile({ "lts/test" }, vim.fs.joinpath(mock, "alias", "lts", "*"))
      vim.fn.writefile({ "v22.10.0" }, vim.fs.joinpath(mock, "alias", "lts", "test"))
      vim.env.PATH = mock
      mod.enable_embedded()
      assert(vim.env.PATH == extended, "nvm LTS alias resolves to installed Node bin")
      vim.env.PATH, vim.env.NVM_DIR, vim.env.NVM_BIN = path, root, bin
    end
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

    local base = helpers.tempdir()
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

    -- 7. #195: invalid :Kaiju sync argument fails locally; idle :Kaiju sync status shows history & r refreshes.
    notes = {}
    vim.cmd("Kaiju sync bogus")
    assert(#notes > 0 and notes[#notes].msg:find("Usage: :Kaiju sync %[status%]", 1, false) ~= nil, vim.inspect(notes))
    vim.cmd("Kaiju sync status")
    assert(vim.bo.filetype == "inkstone_kaiju_sync", "expected inkstone_kaiju_sync float for :Kaiju sync status")
    local idle_txt = buf_text(vim.api.nvim_get_current_buf())
    assert(idle_txt:find("fetched_dirty", 1, true) and idle_txt:find(h_plug:sub(1, 7), 1, true), idle_txt)
    local idle_stl = status.render()
    assert(idle_stl:find("立即同步", 1, true) and idle_stl:find("关闭", 1, true), idle_stl)
    press("q")
    assert(vim.bo.filetype ~= "inkstone_kaiju_sync", "q should close idle sync panel")

    -- 8. #195: no strict timeout on fetch/merge, never calls git pull, live streaming progress,
    --    q keeps background sync running, reopen avoids duplicate, and c cancels cleanly without fetch_error.
    local orig_sys_sync = vim.system
    local platform = require("inkstone.core.platform")
    local resolve = platform.resolve_cmd
    -- Exercise Windows executable resolution on Unix runners too.
    platform.resolve_cmd = function(cmd) return resolve(cmd, cmd[1] == "git") end
    local git_calls = {}
    local held_fetch = nil
    local held_merge = nil
    local fetch_kills = 0
    local merge_kills = 0
    local h_old = h_plug
    local h_new = h_dirty
    vim.system = function(cmd, opts, cb)
      -- Windows resolves Git to an absolute path before calling vim.system.
      local exe = vim.fs.basename(cmd[1]):lower()
      if exe ~= "git" and exe ~= "git.exe" then
        return orig_sys_sync(cmd, opts, cb)
      end
      local subcmd = table.concat(cmd, " ", 2)
      git_calls[#git_calls + 1] = { cmd = subcmd, opts = opts }
      assert(cmd[2] ~= "pull", "sync must use fetch + merge --ff-only instead of git pull (#195)")
      if cmd[2] == "rev-parse" and cmd[3] == "HEAD" then
        cb({ code = 0, stdout = h_old .. "\n", stderr = "" })
      elseif cmd[2] == "rev-parse" and cmd[3] == "--abbrev-ref" then
        cb({ code = 0, stdout = "origin/master\n", stderr = "" })
      elseif cmd[2] == "fetch" then
        assert(opts.timeout == nil, "git fetch must not enforce a strict timeout (#195): " .. tostring(opts.timeout))
        assert(opts.env and opts.env.GIT_TERMINAL_PROMPT == "0", "git fetch must set GIT_TERMINAL_PROMPT=0 (#195)")
        held_fetch = { opts = opts, cb = cb, closed = false }
        return {
          kill = function() fetch_kills = fetch_kills + 1 end,
          is_closing = function() return held_fetch.closed end,
        }
      elseif cmd[2] == "rev-parse" and cmd[3] == "origin/master" then
        cb({ code = 0, stdout = h_new .. "\n", stderr = "" })
      elseif cmd[2] == "rev-list" then
        cb({ code = 0, stdout = "0\t2\n", stderr = "" })
      elseif cmd[2] == "status" then
        cb({ code = 0, stdout = "", stderr = "" })
      elseif cmd[2] == "merge" then
        assert(opts.timeout == nil, "git merge --ff-only must not enforce a strict timeout (#195): " .. tostring(opts.timeout))
        assert(opts.env and opts.env.GIT_TERMINAL_PROMPT == "0", "git merge must set GIT_TERMINAL_PROMPT=0 (#195)")
        held_merge = { opts = opts, cb = cb, closed = false }
        return {
          kill = function() merge_kills = merge_kills + 1 end,
          is_closing = function() return held_merge.closed end,
        }
      elseif cmd[2] == "diff" then
        cb({ code = 0, stdout = "src/physics/bar.go\n", stderr = "" })
      elseif cmd[2] == "log" then
        cb({ code = 0, stdout = h_new:sub(1, 7) .. " big update\n", stderr = "" })
      else
        cb({ code = 0, stdout = "", stderr = "" })
      end
      return { kill = function() end, is_closing = function() return true end }
    end

    -- 8a. Live fetch progress, q keeps running, reopen focuses same run, merge --ff-only completes.
    git_calls = {}
    held_fetch = nil
    held_merge = nil
    vim.cmd("Kaiju sync")
    press("<CR>")
    assert(not mod.is_syncing() and not held_fetch, "default cancel skips manual sync")
    vim.cmd("Kaiju sync")
    press("2")
    assert(vim.wait(1000, function() return held_fetch ~= nil and vim.bo.filetype == "inkstone_kaiju_sync" end),
      "expected :Kaiju sync to start fetch and open inkstone_kaiju_sync detail panel (#195)")
    local busy_hints = status.render()
    assert(busy_hints:find("取消拉取", 1, true) and busy_hints:find("后台运行", 1, true), busy_hints)
    held_fetch.opts.stderr(nil, "Receiving objects: 42%\r")
    assert(vim.wait(1000, function()
      return buf_text(vim.api.nvim_get_current_buf()):find("Receiving objects: 42%%", 1, false) ~= nil
    end), "expected live \\r progress line rendered in detail panel (#195)")
    held_fetch.opts.stderr(nil, "Receiving objects: 100%, done.\n")
    assert(vim.wait(1000, function()
      return buf_text(vim.api.nvim_get_current_buf()):find("Receiving objects: 100%, done.", 1, true) ~= nil
    end), "expected finalized \\n log line appended to detail panel (#195)")
    -- Close detail panel with q -> sync must continue in background.
    press("q")
    assert(vim.bo.filetype ~= "inkstone_kaiju_sync" and mod.is_syncing() == true and fetch_kills == 0,
      "closing sync panel with q must keep fetch running in background (#195)")
    -- Reopening with :Kaiju sync must not start a duplicate fetch.
    local fetch_count_before = 0
    for _, gc in ipairs(git_calls) do
      if gc.cmd:match("^fetch") then fetch_count_before = fetch_count_before + 1 end
    end
    vim.cmd("Kaiju sync")
    assert(vim.bo.filetype == "inkstone_kaiju_sync", "reopening :Kaiju sync should focus panel (#195)")
    local fetch_count_after = 0
    for _, gc in ipairs(git_calls) do
      if gc.cmd:match("^fetch") then fetch_count_after = fetch_count_after + 1 end
    end
    assert(fetch_count_after == fetch_count_before, "reopening :Kaiju sync while busy must not duplicate fetch (#195)")
    -- Finish fetch -> proceeds to merge --ff-only (no timeout).
    held_fetch.closed = true
    held_fetch.cb({ code = 0, stdout = "", stderr = "" })
    assert(vim.wait(1000, function() return held_merge ~= nil end), "expected merge --ff-only after fetch (#195)")
    held_merge.closed = true
    held_merge.cb({ code = 0, stdout = "Fast-forward\n", stderr = "" })
    assert(vim.wait(1000, function() return not mod.is_syncing() end), "expected sync completion after merge (#195)")
    assert(buf_text(vim.api.nvim_get_current_buf()):find("pulled", 1, true), "panel should show pulled status (#195)")
    press("q")

    -- 8b. Press c in detail panel opens danger ui.confirm; cancel keeps running; confirm cancels without fetch_error.
    held_fetch = nil
    fetch_kills = 0
    local pre_cancel_state = vim.json.decode(table.concat(vim.fn.readfile(sync_state), "\n"))
    vim.cmd("Kaiju sync")
    press("2")
    assert(vim.wait(1000, function() return held_fetch ~= nil and vim.bo.filetype == "inkstone_kaiju_sync" end))
    local cancelled_fetch = held_fetch
    local ui_mod = require("inkstone.plugins.ui")
    press("c")
    local cf = assert(ui_mod._active_confirm(), "pressing c in sync panel must open ui.confirm")
    assert(vim.wo[cf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
      "cancel sync confirm must use danger border")
    press("<CR>")
    assert(mod.is_syncing() == true and fetch_kills == 0,
      "default confirm choice must keep sync running")
    press("c")
    assert(ui_mod._active_confirm() ~= nil)
    press("2")
    assert(vim.wait(1000, function() return not mod.is_syncing() and fetch_kills >= 1 end),
      "confirming cancel must stop active fetch subprocess (#195)")
    local cancel_txt = buf_text(vim.api.nvim_get_current_buf())
    assert(cancel_txt:find("cancelled", 1, true) and cancel_txt:find("已由用户手动取消", 1, true), cancel_txt)
    local cancel_stl = status.render()
    assert(cancel_stl:find("立即同步", 1, true) and not cancel_stl:find("KaijuSync", 1, true), cancel_stl)
    local post_cancel_state = vim.json.decode(table.concat(vim.fn.readfile(sync_state), "\n"))
    assert(post_cancel_state.last_status == "cancelled" and post_cancel_state.last_status ~= "fetch_error",
      "cancel must not persist fetch_error (#195): " .. vim.inspect(post_cancel_state))
    assert(post_cancel_state.last_check_ts == pre_cancel_state.last_check_ts,
      "cancel must preserve last_check_ts (#195)")
    -- Late callback from cancelled fetch must be ignored.
    cancelled_fetch.closed = true
    cancelled_fetch.cb({ code = 128, stdout = "", stderr = "late fatal error" })
    vim.wait(30)
    assert(buf_text(vim.api.nvim_get_current_buf()):find("late fatal error", 1, true) == nil,
      "late fetch callback after cancel must be ignored (#195)")

    -- 8b-2. Idempotency: if sync finishes while cancel confirmation dialog is open, pressing 2 must not overwrite state.
    held_fetch = nil
    held_merge = nil
    press("r")
    press("2")
    assert(vim.wait(1000, function() return held_fetch ~= nil end))
    press("c")
    assert(ui_mod._active_confirm() ~= nil)
    held_fetch.closed = true
    held_fetch.cb({ code = 0, stdout = "", stderr = "" })
    assert(vim.wait(1000, function() return held_merge ~= nil end))
    held_merge.closed = true
    held_merge.cb({ code = 0, stdout = "Fast-forward\n", stderr = "" })
    assert(vim.wait(1000, function() return not mod.is_syncing() end))
    press("2")
    assert(buf_text(vim.api.nvim_get_current_buf()):find("pulled", 1, true),
      "late cancel confirm after sync completed must stay pulled")

    -- 8c. Real git error (non-zero exit) surfaces actual git stderr instead of timeout.
    notes = {}
    held_fetch = nil
    press("r")
    press("2")
    assert(vim.wait(1000, function() return held_fetch ~= nil end), "r in idle sync panel should start new sync (#195)")
    held_fetch.opts.stderr(nil, "fatal: unable to access upstream\n")
    held_fetch.closed = true
    held_fetch.cb({ code = 128, stdout = "", stderr = "" })
    assert(vim.wait(1000, function() return not mod.is_syncing() end))
    local err_txt = buf_text(vim.api.nvim_get_current_buf())
    assert(err_txt:find("fetch_error", 1, true) and err_txt:find("fatal: unable to access upstream", 1, true), err_txt)
    assert(not err_txt:find("timed out", 1, true), "real git error must not report timed out (#195)")
    press("q")
    assert(merge_kills == 0)
    vim.system = orig_sys_sync
    platform.resolve_cmd = resolve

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

  -- :Kaiju reboot (embedded-only host RPC restart with danger confirmation, independent of MCP).
  do
    local orig_emb = vim.g.inkstone_kaiju_embedded
    local orig_host = package.loaded["inkstone.kaiju_host"]
    local orig_tok = vim.env.KAIJU_MCP_TOKEN
    local orig_rpc = vim.rpcrequest
    local orig_sys = vim.system
    local orig_ntf = vim.notify
    local ui_mod = require("inkstone.plugins.ui")
    vim.notify = function(msg, level, opts)
      notifies[#notifies + 1] = { msg = tostring(msg), level = level, opts = opts }
    end
    local rpc_calls = {}
    local rpc_impl = function() return { ok = true } end
    vim.rpcrequest = function(ch, method, ...)
      rpc_calls[#rpc_calls + 1] = { ch = ch, method = method, args = { ... } }
      return rpc_impl(ch, method, ...)
    end
    vim.system = function(cmd, opts, cb)
      if cmd[1] == "kaiju" then return end
      return orig_sys(cmd, opts, cb)
    end
    vim.env.KAIJU_MCP_TOKEN = nil

    -- Non-embedded mode rejected without confirm or RPC.
    vim.g.inkstone_kaiju_embedded = false
    package.loaded["inkstone.kaiju_host"] = { channel = 9, token = "" }
    clear_notifies()
    vim.cmd("Kaiju reboot")
    assert(#rpc_calls == 0 and ui_mod._active_confirm() == nil, "non-embedded reboot must not confirm or send RPC")
    assert(last_notify() and last_notify().msg:find("嵌入模式", 1, true), tostring(last_notify() and last_notify().msg))

    -- Extra args rejected locally.
    vim.g.inkstone_kaiju_embedded = true
    clear_notifies()
    vim.cmd("Kaiju reboot extra")
    assert(#rpc_calls == 0 and ui_mod._active_confirm() == nil)
    assert(last_notify() and last_notify().msg:find("Usage: :Kaiju reboot", 1, true))

    -- Missing channel rejected cleanly.
    package.loaded["inkstone.kaiju_host"] = { token = "" }
    clear_notifies()
    vim.cmd("Kaiju reboot")
    assert(#rpc_calls == 0 and ui_mod._active_confirm() == nil)
    assert(last_notify() and last_notify().msg:find("RPC", 1, true))

    -- Embedded mode without MCP token opens danger confirm; default cancel does not call RPC.
    package.loaded["inkstone.kaiju_host"] = { channel = 77, token = "" }
    clear_notifies()
    vim.cmd("Kaiju reboot")
    local cf = assert(ui_mod._active_confirm(), "reboot must open ui.confirm")
    assert(vim.wo[cf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil, "reboot confirm must use danger border")
    press("<CR>")
    assert(#rpc_calls == 0, "default cancel must not invoke inkstone_reboot RPC")

    -- Confirm invokes inkstone_reboot and notifies restarting.
    clear_notifies()
    vim.cmd("Kaiju reboot")
    assert(ui_mod._active_confirm() ~= nil)
    press("2")
    assert(#rpc_calls == 1 and rpc_calls[1].ch == 77 and rpc_calls[1].method == "inkstone_reboot", vim.inspect(rpc_calls))
    assert(last_notify() and last_notify().msg:find("正在重启", 1, true), tostring(last_notify() and last_notify().msg))

    -- Business error returned by plugin surfaces error message.
    rpc_calls = {}
    rpc_impl = function() return { ok = false, error = "busy" } end
    clear_notifies()
    vim.cmd("Kaiju reboot")
    press("2")
    assert(#rpc_calls == 1 and last_notify() and last_notify().msg:find("busy", 1, true), tostring(last_notify() and last_notify().msg))

    -- RPC failure (e.g. outdated host binary missing handler) guides user to sync & rebuild.
    rpc_calls = {}
    rpc_impl = function() error("unknown method inkstone_reboot") end
    clear_notifies()
    vim.cmd("Kaiju reboot")
    press("2")
    assert(#rpc_calls == 1 and last_notify() and last_notify().msg:find("./nvim/install.sh --kaiju", 1, true),
      tostring(last_notify() and last_notify().msg))

    -- Rejected while rebuild is in flight.
    rpc_calls = {}
    rpc_impl = function() return true end
    mod._rebuild_poll_ms = 20
    local orig_tok_hold = vim.env.KAIJU_MCP_TOKEN
    local prev_cwd = vim.fn.getcwd()
    vim.cmd.cd(vim.fn.fnameescape(root .. "/src"))
    package.loaded["inkstone.kaiju_host"] = { channel = 77, token = "test-key" }
    local hold_cb
    vim.system = function(cmd, _, cb)
      if cmd[1] ~= "kaiju" then return orig_sys(cmd, _, cb) end
      if cmd[2] == "inspect" then
        cb({ code = 0, stdout = vim.json.encode({ mode = "editor", project = { root = root } }) })
      elseif cmd[2] == "eval" and cmd[3]:find("actions.can_run", 1, true) then
        cb({ code = 0, stdout = vim.json.encode({ value = { ok = true, data = {} } }) })
      elseif cmd[2] == "eval" and cmd[3]:find("actions.run", 1, true) then
        cb({ code = 0, stdout = vim.json.encode({ value = { ok = true, data = { jobId = "plugin-REBOOT" } } }) })
      elseif cmd[2] == "eval" and cmd[3]:find("actions.status", 1, true) then
        hold_cb = cb
      end
    end
    vim.cmd("Kaiju rebuild")
    assert(vim.wait(1000, function() return ui_mod._active_confirm() ~= nil end), tostring(last_notify() and last_notify().msg))
    press("2")
    assert(vim.wait(1000, function() return mod.is_rebuilding() and hold_cb ~= nil end))
    rpc_calls = {}
    clear_notifies()
    vim.cmd("Kaiju reboot")
    assert(#rpc_calls == 0 and ui_mod._active_confirm() == nil and last_notify() and last_notify().msg:find("重编译", 1, true))
    mod.teardown()
    mod._rebuild_poll_ms = nil
    vim.cmd.cd(vim.fn.fnameescape(prev_cwd))
    vim.env.KAIJU_MCP_TOKEN = orig_tok_hold

    vim.rpcrequest = orig_rpc
    vim.system = orig_sys
    vim.notify = orig_ntf
    vim.g.inkstone_kaiju_embedded = orig_emb
    package.loaded["inkstone.kaiju_host"] = orig_host
    vim.env.KAIJU_MCP_TOKEN = orig_tok
  end

  vim.fn.delete(root, "rf")
end

local ok, err = xpcall(test, debug.traceback)
if not ok then print(err); vim.cmd("cquit 1") end
vim.cmd("qa!")
