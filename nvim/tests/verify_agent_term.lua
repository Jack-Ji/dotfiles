local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local helpers = dofile(tests_dir .. "/test_helpers.lua")
local tmp_echo_dir = helpers.tempdir()
local echo_cmd = helpers.echo_cmd(tmp_echo_dir, "dev_echo.lua")
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local platform = require("inkstone.core.platform")
local agent_term = require("inkstone.plugins.agent_term")

-- 1. Keymap discipline: <leader>at stays AI auto-analysis; NO global <leader> bindings for :Inkstone*
local at_info = vim.fn.maparg("<Space>at", "n", false, true)
check(type(at_info) == "table" and at_info.desc and at_info.desc:find("auto%-analysis") ~= nil,
  "<leader>at remains mapped to AI: toggle auto-analysis (desc=" .. tostring(at_info and at_info.desc) .. ")")
check(vim.fn.maparg("<Space>ag", "n") == "", "no global <leader>ag binding registered")
check(vim.fn.maparg("<Space>aG", "n") == "", "no global <leader>aG binding registered")

-- 2. Consolidated commands & autoread registered
for _, cmd in ipairs({
  ":AI",
  ":InkstoneReload",
}) do
  check(vim.fn.exists(cmd) == 2, "command registered: " .. cmd)
end
check(vim.o.autoread == true, "autoread option enabled for external edits")

-- 4. Default agy session commands, explicit Codex commands, and custom launchers
vim.g.inkstone_dev_cmd = nil
do
  local path, dir = vim.env.PATH, helpers.tempdir()
  local sep = helpers.is_win and ";" or ":"
  local function marker(name)
    return "vim.fn.writefile({ '" .. name .. "' }, " .. vim.inspect(dir .. "/attempts") .. ", 'a')\n"
  end
  helpers.make_mock_cli(dir, "agy", marker("agy") .. "os.exit(1)")
  helpers.make_mock_cli(dir, "codex", marker("codex") .. "os.exit(1)")
  helpers.make_mock_cli(dir, "dsh", marker("dsh"))
  vim.env.PATH = dir
  local cmd, available = require("inkstone.plugins.ai_backend").choose("dev", nil, "dsh")
  check(not available and vim.deep_equal(cmd, { "dsh-tui" }), "#187: missing Dev launcher despite installed ACP")
  local automatic, ok = require("inkstone.plugins.ai_backend").choose("dev", { agy = true, codex = true }, "auto")
  check(ok and automatic[1] == "agy", "#187: automatic Dev skips missing dsh-tui even when dsh is installed")
  helpers.make_mock_cli(dir, "dsh-tui", marker("dsh-tui") .. helpers.pty_io_preamble() .. [=[
assert(not arg[1])
pty_write("DSH_READY\n")
while pty_readline() do end
]=])
  vim.env.PATH = dir .. sep .. path
  agent_term.open({ mode = "new", enter = false })
  check(vim.wait(5000, function()
    local buf = agent_term._state().buf
    return buf and vim.tbl_contains(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "DSH_READY")
  end, 20) and vim.deep_equal(vim.fn.readfile(dir .. "/attempts"), { "agy", "codex", "dsh-tui" }),
    "automatic drawer retries failed startup in priority order and opens dsh TUI")
  agent_term.stop()
  vim.env.PATH = path
end
vim.g.inkstone_dev_cmd = "agy"
local function strip_agy_settings(args)
  local out = {}
  local settings_json = nil
  local i = 1
  while i <= #args do
    if args[i] == "--settings" then
      settings_json = args[i + 1]
      i = i + 2
    else
      out[#out + 1] = args[i]
      i = i + 1
    end
  end
  return out, settings_json
end
local function check_agy_launch(opts, expected, expect_injected_settings)
  local got = agent_term._build_launch_cmd(opts)
  local base, sjson = strip_agy_settings(got)
  check(vim.deep_equal(base, platform.resolve_cmd(expected)),
    "drawer launches " .. table.concat(expected, " "))
  if expect_injected_settings == false then
    check(sjson == '{"title":{"type":"command","command":"custom"}}'
      or (sjson ~= nil and vim.tbl_contains(got, "--settings")),
      "custom agy --settings preserved without duplicate")
  else
    local ok_j, cfg = pcall(vim.json.decode, sjson or "")
    check(ok_j and type(cfg) == "table" and type(cfg.title) == "table"
      and cfg.title.type == "command" and type(cfg.title.command) == "string" and cfg.title.command ~= "",
      "agy launch injects session-only --settings title command")
  end
end
local function check_launch(opts, expected)
  check(vim.deep_equal(agent_term._build_launch_cmd(opts), platform.resolve_cmd(expected)),
    "drawer launches " .. table.concat(expected, " "))
end
check_agy_launch({}, { "agy", "-c" })
check_agy_launch({ mode = "new" }, { "agy" })
local sid = "5464b017-d077-4402-ba3b-d9b6cb352c02"
check_agy_launch({ mode = "resume", conv_id = sid }, { "agy", "-r", sid })
vim.g.inkstone_dev_cmd = { "agy", "--model", "gemini-pro-orchestrator-neon" }
check_agy_launch({}, { "agy", "--model", "gemini-pro-orchestrator-neon", "-c" })
check_agy_launch({ mode = "new" }, { "agy", "--model", "gemini-pro-orchestrator-neon" })
vim.g.inkstone_dev_cmd = { "agy", "--settings", '{"title":{"type":"command","command":"custom"}}' }
do
  local got = agent_term._build_launch_cmd({})
  local count = 0
  for _, a in ipairs(got) do
    if a == "--settings" then count = count + 1 end
  end
  check(count == 1, "agy launch does not duplicate user-provided --settings")
end
vim.g.inkstone_dev_cmd = { "codex" }
check_launch({}, { "codex", "--no-alt-screen" })
check_launch({ mode = "new" }, { "codex", "--no-alt-screen" })
check_launch({ mode = "resume", conv_id = sid }, { "codex", "--no-alt-screen", "resume", sid })
vim.g.inkstone_dev_cmd = { "codex", "--no-alt-screen" }
check_launch({}, { "codex", "--no-alt-screen" })
vim.g.inkstone_dev_cmd = { "dsh-tui" }
check_launch({ conv_id = sid }, { "dsh-tui", "--resume", sid })
-- #179: DSh project key encoding and cross-restart session discovery/resume
do
  local dsh_home = helpers.tempdir()
  local dsh_cwd = helpers.tempdir()
  local prev_dsh_home = vim.env.DSH_HOME
  vim.env.DSH_HOME = dsh_home
  local pkey = agent_term._dsh_project_key(dsh_cwd)
  check(type(pkey) == "string" and pkey:match("^%-%-.+%-%-$") ~= nil,
    "#179: dsh_project_key wraps slug in --...-- (" .. tostring(pkey) .. ")")
  check(agent_term._dsh_project_key("/home/user/a~b/中文") == "--home-user-a~007Eb-~4E2D~6587--",
    "#179: dsh_project_key escapes tilde and non-ASCII characters identically to dsh")
  -- Preserve separate agy and dsh session IDs for the same cwd
  local agy_id = "11111111-1111-4111-8111-111111111111"
  local pre_id = "22222222-2222-4222-8222-222222222222"
  local acp_id = "33333333-3333-4333-8333-333333333333"
  local tui_id = "44444444-4444-4444-8444-444444444444"
  agent_term._save_conv(dsh_cwd, agy_id)
  local sess_root = platform.join(dsh_home, "sessions", pkey)
  vim.fn.mkdir(platform.join(sess_root, pre_id), "p", 0x1ed)
  local mock_dsh = helpers.make_mock_cli(helpers.tempdir(), "dsh-tui", helpers.pty_io_preamble() .. [=[
local args = {}
for i = 1, #_G.arg do args[#args + 1] = _G.arg[i] end
if vim.env.INKSTONE_MOCK_DSH_START_DELAY == "1" then vim.uv.sleep(250) end
pty_write("DSH_LAUNCH " .. table.concat(args, " ") .. "\n")
if vim.env.INKSTONE_MOCK_DSH_FAIL == "1" then
  os.exit(1)
end
while true do
  local line = pty_readline()
  if not line then break end
  pty_write("DSH_ECHO " .. vim.trim((line:gsub("\27", "<ESC>"))) .. "\n")
end
]=])
  vim.g.inkstone_dev_cmd = { mock_dsh }
  vim.o.columns = 180
  agent_term.open({ cwd = dsh_cwd, enter = false })
  local function saw_dsh(text)
    return vim.wait(3000, function()
      local buf = agent_term._state().buf
      if not buf then return false end
      local joined = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "")
      return joined:find(text, 1, true) ~= nil
    end, 15)
  end
  check(saw_dsh("DSH_LAUNCH") and not saw_dsh("--resume"),
    "#179: cold dsh drawer starts fresh when no saved dsh session exists")
  local drawer = agent_term._state()
  -- ConPTY interprets paging sequences before a line-mode mock can echo them.
  -- Observe successful writes to the live channel, including ordering and ESC.
  local send, pages = vim.fn.chansend, {}
  vim.fn.chansend = function(id, data)
    local n = send(id, data)
    if id == drawer.job_id and n > 0 then pages[#pages + 1] = data end
    return n
  end
  local ok, err = pcall(vim.api.nvim_win_call, drawer.win, function()
    vim.cmd.stopinsert()
    vim.api.nvim_feedkeys(vim.keycode("<C-u><C-d>"), "mx", false)
  end)
  vim.fn.chansend = send
  if not ok then error(err) end
  check(vim.deep_equal(pages, { "\27[5~", "\27[6~" }),
    "#185: single-screen dsh sends PageUp then PageDown to the live PTY: " .. vim.inspect(pages))
  if not platform.is_win then
    send(drawer.job_id, "\r")
    check(saw_dsh("DSH_ECHO <ESC>[5~<ESC>[6~"), "#185: Unix PTY child read both page keys in order")
  end
  -- Simulate an ACP session directory and a TUI session directory appearing after launch
  local acp_mod = require("inkstone.plugins.acp")
  local orig_known = acp_mod.known_session_ids
  acp_mod.known_session_ids = function() return { [acp_id] = true } end
  vim.fn.mkdir(platform.join(sess_root, acp_id), "p", 0x1ed)
  vim.fn.writefile({}, platform.join(sess_root, acp_id, "session.lock"))
  vim.fn.mkdir(platform.join(sess_root, tui_id), "p", 0x1ed)
  vim.fn.writefile({}, platform.join(sess_root, tui_id, "session.lock"))
  agent_term.stop()
  acp_mod.known_session_ids = orig_known
  check(agent_term._load_saved_conv(dsh_cwd, "dsh") == tui_id
    and agent_term._load_saved_conv(dsh_cwd) == agy_id,
    "#179: stop() persists dsh TUI session ID ignoring pre-existing and ACP sessions without clobbering agy ID")
  local orig_notify = vim.notify
  local notices = {}
  vim.notify = function(msg) notices[#notices + 1] = tostring(msg) end
  agent_term.open({ cwd = dsh_cwd, enter = false })
  local ok_resume = saw_dsh("DSH_LAUNCH --resume ") and saw_dsh(tui_id)
  local hint_notice = vim.wait(1500, function()
    local joined = table.concat(notices, "\n")
    return joined:find("Ctrl+E", 1, true) ~= nil and joined:find("120", 1, true) ~= nil
  end, 20)
  vim.notify = orig_notify
  local stl_hints = agent_term.statusline_hints("t")
  local ctrl_e_hint = false
  for _, h in ipairs(stl_hints.hints or {}) do
    if h[1] == "<C-e>" and tostring(h[2]):find("dsh", 1, true) then
      ctrl_e_hint = true
    end
  end
  local dbg_lines = agent_term._state().buf and vim.api.nvim_buf_get_lines(agent_term._state().buf, 0, -1, false) or {}
  check(ok_resume and agent_term._state().conv_id == tui_id,
    "#179: reopening dsh drawer automatically passes --resume <saved_id> (got conv="
      .. tostring(agent_term._state().conv_id) .. " lines=" .. vim.inspect(dbg_lines) .. ")")
  check(hint_notice and ctrl_e_hint,
    "#179 #F1: dsh auto-resume explains 120-row fold with Ctrl+E in notice and statusline hint")
  -- Simulate stale resume failing on startup: auto-clears and falls back without --resume
  agent_term.stop()
  vim.env.INKSTONE_MOCK_DSH_FAIL = "1"
  agent_term.open({ cwd = dsh_cwd, enter = false })
  check(vim.wait(3000, function() return agent_term._load_saved_conv(dsh_cwd, "dsh") == nil end, 20),
    "#179: failed auto-resume clears stale dsh session ID")
  vim.env.INKSTONE_MOCK_DSH_FAIL = nil
  agent_term.stop()
  -- :AI dev new clears saved dsh session ID
  agent_term._save_conv(dsh_cwd, tui_id, "dsh")
  agent_term.open({ cwd = dsh_cwd, mode = "new", enter = false })
  check(agent_term._load_saved_conv(dsh_cwd, "dsh") == nil and saw_dsh("DSH_LAUNCH"),
    "#179: :AI dev new clears saved dsh session ID")
  agent_term.stop()
  agent_term._save_conv(dsh_cwd, tui_id, "dsh")
  vim.env.INKSTONE_MOCK_DSH_START_DELAY = "1"
  local orig_notify2 = vim.notify
  vim.notify = function() end
  agent_term.open({ cwd = dsh_cwd, enter = false })
  local was_starting = agent_term.is_starting()
  local started = vim.wait(3000, function()
    local buf = agent_term._state().buf
    local text = buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "") or ""
    return not agent_term.is_starting() and text:find("DSH_LAUNCH --resume ", 1, true) ~= nil
  end, 20)
  vim.notify = orig_notify2
  vim.env.INKSTONE_MOCK_DSH_START_DELAY = nil
  check(was_starting and started,
    "#179 #F1: dsh startup keeps starting state until first TUI output")
  agent_term.stop()
  agent_term._clear_saved_conv(dsh_cwd)
  agent_term._clear_saved_conv(dsh_cwd, "dsh")
  vim.env.DSH_HOME = prev_dsh_home
end
vim.g.inkstone_dev_cmd = { "sh", "-c", "cat" }
check_launch({}, { "sh", "-c", "cat" })

-- Mock agy launcher verifies cold -c, new without -c, and explicit -r <UUID>.
do
  local dir = helpers.tempdir()
  local mock_agy = helpers.make_mock_cli(dir, "agy", helpers.pty_io_preamble() .. [=[
local args = {}
local i = 1
while i <= #_G.arg do
  if _G.arg[i] == "--settings" then
    i = i + 2
    while i <= #_G.arg and not _G.arg[i]:match("^%-[a-zA-Z%-]") do
      i = i + 1
    end
  else
    args[#args + 1] = _G.arg[i]
    i = i + 1
  end
end
pty_write("AGY_LAUNCH " .. (#args > 0 and table.concat(args, " ") or "new") .. "\n")
while true do
  local line = pty_readline()
  if not line then break end
  line = vim.trim((line:gsub("\r$", "")))
  pty_write("AGY_RECV " .. line .. "\n")
end
]=])
  vim.g.inkstone_dev_cmd = mock_agy
  local function saw_agy(text)
    return vim.wait(3000, function()
      local buf = agent_term._state().buf
      return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find(text, 1, true) ~= nil
    end, 15)
  end
  vim.o.columns = 180
  agent_term.open({ enter = false })
  check(saw_agy("AGY_LAUNCH -c"), "cold agy drawer passes -c")
  vim.cmd("AI dev new")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(saw_agy("AGY_LAUNCH new") and agent_term._state().conv_id == nil, ":AI dev new launches agy without -c")
  vim.cmd("AI dev " .. sid)
  vim.api.nvim_feedkeys("2", "mx", false)
  check(saw_agy("AGY_LAUNCH -r " .. sid) and agent_term._state().conv_id == sid, ":AI dev <UUID> launches agy -r <UUID>")
  local saved_cwd = agent_term._state().cwd
  agent_term.stop()
  if saved_cwd then agent_term._clear_saved_conv(saved_cwd) end
end

-- Both ACP and TUI are "vscode" here, just as in the local Codex thread index.
do
  local dir = helpers.tempdir()
  local old_cwd = vim.g.inkstone_dev_cwd
  vim.g.inkstone_dev_cwd = dir
  local mock = helpers.make_mock_cli(dir, "codex", "local workspace = " .. vim.inspect(dir) .. "\n" .. [=[
local function send(obj)
  io.write(vim.json.encode(obj) .. "\n")
  io.flush()
end
local function recv()
  local l = io.read("*l")
  if not l then return nil end
  return vim.json.decode((l:gsub("\r$", "")))
end
if not (#_G.arg == 1 and _G.arg[1] == "app-server") then
]=] .. helpers.pty_io_preamble() .. [=[
  assert(_G.arg[1] == "--no-alt-screen", "expected --no-alt-screen")
  local rest = {}
  for i = 2, #_G.arg do rest[#rest + 1] = _G.arg[i] end
  pty_write("LAUNCH " .. (#rest > 0 and table.concat(rest, " ") or "new") .. "\n")
  while true do
    local line = pty_readline()
    if not line then break end
    pty_write("RECEIVED " .. vim.trim((line:gsub("\r$", ""))) .. "\n")
  end
  return
end
local init = recv()
send({ id = init.id, result = vim.empty_dict() })
assert(recv().method == "initialized")
local req = recv()
assert(req.method == "thread/list")
local p = req.params
assert(p.currentAccountOnly and not p.archived and p.sortKey == "updated_at" and p.sortDirection == "desc")
local mode = vim.env.INKSTONE_MOCK_LIST
if p.includedThreadIds then
  assert(p.cwd == nil)
  send({ id = req.id, result = { data = { { id = "5464b017-d077-4402-ba3b-d9b6cb352c02" } } } })
elseif mode == "error" then
  send({ id = req.id, error = { message = "lookup failed" } })
elseif mode == "empty" then
  send({ id = req.id, result = { data = {}, nextCursor = vim.NIL } })
else
  -- Windows lists across roots and matches paths locally, without a cwd filter.
  if vim.fn.has("win32") == 1 then
    assert(p.cwd == nil)
    workspace = workspace:upper():gsub("/", "\\")
  else
    assert(p.cwd == workspace)
  end
  local function mk(over)
    local t = { id = "11111111-1111-4111-8111-111111111111", originator = "codex-tui", cwd = workspace, source = "vscode" }
    for k, v in pairs(over or {}) do t[k] = v end
    return t
  end
  send({ id = req.id, result = {
    data = {
      mk({ originator = "inkstone-nvim" }),
      mk({ cwd = "/other" }),
      mk({ parentThreadId = "parent" }),
      mk({ source = "subAgent" }),
      mk({ id = "--all" }),
    },
    nextCursor = "more",
  } })
  local req2 = recv()
  assert(req2.params.cursor == "more")
  send({ id = req2.id, result = {
    data = {
      mk({ id = "5464b017-d077-4402-ba3b-d9b6cb352c02", parentThreadId = vim.NIL }),
      mk({}),
    },
  } })
end
]=])
  vim.g.inkstone_dev_cmd = mock
  local code_win, code_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local function saw(text)
    return vim.wait(3000, function()
      local buf = agent_term._state().buf
      return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find(text, 1, true) ~= nil
    end, 15)
  end
  vim.o.columns = 180
  agent_term.open({ enter = false })
  local enter = platform.is_win and "\r" or "\n"
  agent_term.send_text("PENDING_TOKEN" .. enter .. "SECOND_TOKEN", { enter = false })
  check(saw("LAUNCH resume " .. sid) and agent_term._state().conv_id == sid,
    "cold drawer skips ACP, other roots, children and invalid IDs across pages")
  check(saw("RECEIVED PENDING_TOKEN") and saw("RECEIVED SECOND_TOKEN"),
    "resumed drawer delivers both queued lines")
  local live = agent_term._state().job_id
  for _, arg in ipairs({ "sned", "--all", "new extra", sid .. " extra" }) do
    vim.cmd("AI dev " .. arg)
  end
  check(live and agent_term._state().job_id == live, "invalid resume arguments keep the live drawer (#70)")
  vim.cmd("AI dev 22222222-2222-4222-8222-222222222222")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(vim.wait(3000, function() return not _G._inkstone_agent_term_state.lookup end)
    and agent_term._state().job_id == live, "unavailable UUID keeps the live drawer (#70)")
  vim.env.INKSTONE_MOCK_LIST = "error"
  vim.cmd("AI dev!")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(vim.wait(3000, function() return not _G._inkstone_agent_term_state.lookup end)
    and agent_term._state().job_id == live, "failed lookup leaves the live PTY untouched")
  vim.env.INKSTONE_MOCK_LIST = "empty"
  agent_term.open({ force_restart = true, enter = false })
  check(saw("LAUNCH new") and agent_term._state().conv_id == nil
    and vim.api.nvim_get_current_win() == code_win and vim.api.nvim_get_current_buf() == code_buf
    and vim.bo[code_buf].buftype ~= "terminal", "empty history starts fresh in drawer and preserves code focus (#70)")
  vim.cmd("AI dev " .. sid)
  vim.api.nvim_feedkeys("2", "mx", false)
  check(saw("LAUNCH resume " .. sid) and agent_term._state().conv_id == sid, "validated UUID replaces a live drawer")
  agent_term.stop()
  vim.env.INKSTONE_MOCK_LIST = nil
  vim.cmd("AI dev")
  vim.cmd("AI dev new")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(saw("LAUNCH new") and not _G._inkstone_agent_term_state.lookup, "new supersedes pending resume")
  agent_term.stop()
  vim.g.inkstone_dev_cwd = old_cwd
  if vim.fn.has("unix") == 1 then
    local pidfile = dir .. "/child.pid"
    vim.g.inkstone_dev_cmd = { "sh", "-c", 'sleep 10 & echo $! > "$1"; wait', "sh", pidfile }
    agent_term.open({ enter = false })
    local pid
    vim.wait(1500, function()
      if vim.fn.filereadable(pidfile) == 1 then pid = tonumber(vim.fn.readfile(pidfile)[1]) end
      return pid ~= nil
    end)
    agent_term.stop({ force = true })
    check(pid and vim.wait(1500, function()
      if not vim.uv.kill(pid, 0) then return true end
      local stat = "/proc/" .. pid .. "/stat"
      -- The child can disappear between kill(0) and opening procfs.
      if vim.fn.filereadable(stat) ~= 1 then return false end
      local ok, lines = pcall(vim.fn.readfile, stat)
      return ok and (lines[1] or ""):find(") Z ", 1, true) ~= nil
    end), "forced drawer shutdown stops the Unix PTY child")
  end
end

-- Draw a full-width composer and footer at the actual PTY dimensions.
if vim.fn.has("unix") == 1 then
  local api = vim.api
  local code = api.nvim_get_current_win()
  local old_so, old_siso = vim.wo[code].scrolloff, vim.wo[code].sidescrolloff
  vim.g.inkstone_dev_cmd = helpers.write_lua_cmd(tmp_echo_dir, "cjk_composer.lua", [=[
local uv = vim.uv
-- Keep stdout blocking through the handshake. A libuv TTY can make
-- stdio writes short on macOS when the PTY output queue fills.
local out
-- Keep all 100 rows and the marker below the 1 KiB boundary observed on macOS.
for i = 0, 99 do
  assert(io.write("H" .. i .. "\r\n"))
end
assert(io.flush())
local function draw()
  local w, h = 0, 0
  if out then
    local ww, hh = out:get_winsize()
    w, h = ww or 0, hh or 0
  end
  if w <= 0 or h <= 0 then
    local p = io.popen("stty size 2>/dev/null")
    if p then
      local s = p:read("*a") or ""
      p:close()
      local rh, rw = s:match("(%d+)%s+(%d+)")
      h, w = tonumber(rh) or 24, tonumber(rw) or 80
    else
      h, w = 24, 80
    end
  end
  local comp = string.rep("中", math.floor((w - 1) / 2)) .. string.rep(".", (w - 1) % 2) .. ">"
  io.write(string.format("\27[%d;1H\27[2K%s\27[%d;1H\27[2Kfooter %dx%d\27[%d;%dH", h - 1, comp, h, w, h, h - 1, w))
  io.flush()
end
-- An initial SIGWINCH can overwrite the ready marker with the footer.
-- Read the parent's acknowledgement before enabling resize redraws.
assert(io.write("\r\27[2KCOMPOSER_READY"))
assert(io.flush())
assert(io.read("*l"))
out = uv.new_tty(1, false)
local sig = assert(uv.new_signal())
sig:start("sigwinch", draw)
draw()
uv.run()
]=])
  local b, w = agent_term.open({ enter = true })
  local ready = vim.wait(4000, function()
    local text = table.concat(api.nvim_buf_get_lines(b, 0, -1, false), "")
    return text:find("H99", 1, true) and text:find("COMPOSER_READY", 1, true)
  end, 15)
  check(ready, "composer started and history rendered" ..
    (ready and "" or " tail=" .. vim.inspect(api.nvim_buf_get_lines(b, -6, -1, false))))
  vim.fn.chansend(agent_term._state().job_id, "\r")
  local function aligned()
    local width, height = api.nvim_win_get_width(w), api.nvim_win_get_height(w)
    local ok = vim.wait(1500, function()
      local tail = api.nvim_buf_get_lines(b, -3, -1, false)
      return tail[2] == ("footer %dx%d"):format(width, height) and vim.fn.strdisplaywidth(tail[1]) == width
        and tail[1]:sub(-1) == ">" and vim.fn.line("w$") == api.nvim_buf_line_count(b)
        and vim.fn.winsaveview().leftcol == 0
    end, 20)
    if not ok then
      local tail = api.nvim_buf_get_lines(b, -3, -1, false)
      print(("composer expected %dx%d, got %s, width=%d bottom=%d/%d left=%d"):format(
        width, height, vim.inspect(tail), vim.fn.strdisplaywidth(tail[1] or ""),
        vim.fn.line("w$"), api.nvim_buf_line_count(b), vim.fn.winsaveview().leftcol))
    end
    return ok
  end
  check(aligned(), "full-width CJK composer and footer align to Dev PTY")
  api.nvim_win_set_width(w, api.nvim_win_get_width(w) - 7)
  check(aligned(), "composer and footer align after Dev resize")
  local resized = api.nvim_win_get_width(w)
  agent_term.hide()
  local reopened
  reopened, w = agent_term.open({ enter = true })
  check(reopened == b and api.nvim_win_get_width(w) == resized and aligned(),
    "reopening the Dev PTY preserves the resized composer width")
  check(vim.wo[w].scrolloff == 0 and vim.wo[w].sidescrolloff == 0 and not vim.wo[w].foldenable
    and vim.wo[code].scrolloff == old_so and vim.wo[code].sidescrolloff == old_siso,
    "Dev scroll margins are local to the terminal")
  agent_term.stop()
end

-- 5. Persistent drawer open -> hide -> reopen keeps exact same buf & live job_id
vim.o.columns = 160
vim.g.inkstone_dev_cmd = echo_cmd
local b1, w1 = agent_term.open({ enter = true })
local st1 = agent_term._state()
check(b1 ~= nil and w1 ~= nil and st1.job_id ~= nil and st1.job_id > 0,
  "dev drawer opened with live PTY job (job_id=" .. tostring(st1.job_id) .. ")")

-- 5b. Statusline displays dedicated AI dev badge & mode-aware shortcuts when inside drawer
local key_hl = vim.api.nvim_get_hl(0, { name = "InkstoneStatusKey", link = false })
check(type(key_hl) == "table" and (key_hl.fg ~= nil or key_hl.ctermfg ~= nil),
  "highlight group defined: InkstoneStatusKey")
local statusline = require("inkstone.plugins.statusline")
local sl_dev = statusline.render()
check(sl_dev:find("AI dev", 1, true) ~= nil
  and sl_dev:find("<C-h>", 1, true) ~= nil
  and sl_dev:find("<M-q>", 1, true) ~= nil
  and sl_dev:find("InkstoneStatusKey", 1, true) ~= nil,
  "statusline shows AI dev badge and shortcut hints inside drawer")
local t_hints = agent_term.statusline_hints("t")
local n_hints = agent_term.statusline_hints("n")
local t_joined, n_joined = {}, {}
for _, h in ipairs(t_hints.hints) do t_joined[#t_joined + 1] = h[1] end
for _, h in ipairs(n_hints.hints) do n_joined[#n_joined + 1] = h[1] end
check(table.concat(t_joined, " "):find("<C-\\><C-n>", 1, true) ~= nil
  and table.concat(n_joined, " "):find("q/<M-q>", 1, true) ~= nil,
  "statusline_hints distinguishes terminal mode and normal mode shortcuts")

agent_term.hide()
local st_hidden = agent_term._state()
check(st_hidden.win == nil and st_hidden.buf == b1 and st_hidden.job_id == st1.job_id,
  "hide() closed window while keeping PTY buffer and job alive")
check(statusline.render():find("AI dev", 1, true) == nil,
  "statusline omits AI dev hints outside drawer")

local b2, w2 = agent_term.open({ enter = false })
local st2 = agent_term._state()
check(b2 == b1 and w2 ~= nil and st2.job_id == st1.job_id,
  "reopen reused exact same buffer and live PTY job")

-- 6. send_text, :AI dev send, & send_feedback_item deliver text to live PTY
local sent1 = agent_term.send_text("INKSTONE_PTY_ECHO_TOKEN")
check(sent1, "send_text returned true")
local saw_echo = vim.wait(2000, function()
  if not (b2 and vim.api.nvim_buf_is_valid(b2)) then return false end
  local lines = vim.api.nvim_buf_get_lines(b2, 0, -1, false)
  return table.concat(lines, "\n"):find("ACK:INKSTONE_PTY_ECHO_TOKEN", 1, true) ~= nil
end, 30)
check(saw_echo, "PTY buffer received send_text payload")

vim.cmd("AI dev send SUBCMD_SEND_TOKEN")
vim.api.nvim_feedkeys("2", "mx", false)
local saw_subcmd = vim.wait(2000, function()
  if not (b2 and vim.api.nvim_buf_is_valid(b2)) then return false end
  local lines = vim.api.nvim_buf_get_lines(b2, 0, -1, false)
  return table.concat(lines, "\n"):find("ACK:SUBCMD_SEND_TOKEN", 1, true) ~= nil
end, 30)
check(saw_subcmd, ":AI dev send delivered payload to live PTY")

do
  local original, sent = agent_term.send_text
  agent_term.send_text = function(msg) sent = msg; return true end
  vim.cmd("1,2AI dev send")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
  check(sent == nil, "AI dev send defaults to cancel without exposing the selection")
  vim.cmd("1,2AI dev send")
  vim.api.nvim_feedkeys("2", "mx", false)
  agent_term.send_text = original
  check(sent and sent:find(":L1-L2 ", 1, true), "explicit range overrides stale visual marks")
end
do
  local original = agent_term.send_text
  local messages = {}
  agent_term.send_text = function(msg)
    messages[#messages + 1] = msg
    return true
  end
  local note = { kind = "note", item = { id = 152, text = "viewport", followups = {
    { id = 1, status = "open" }, { id = 3, status = "open" }, { id = 4, status = "done" },
  } } }
  agent_term.send_feedback_item(note)
  agent_term.send_feedback_all({ note, { kind = "insight", item = { id = 157, title = "options" } } })
  agent_term.send_text = original
  check(#messages == 2 and messages[2]:find("#157", 1, true), "single and batch feedback retain targets")
  for _, msg in ipairs(messages) do
    local skill = msg:match("%.agents/skills/inkstone%-dev/SKILL%.md")
    check(skill and msg:find("#152 #F3", 1, true) and not msg:find("#F4", 1, true),
      "feedback dispatch points to the development skill and latest open follow-up")
  end
end

local sent_fb = agent_term.send_feedback_item({
  kind = "note",
  item = { id = 42, text = "FEEDBACK_DISPATCH_CHECK" },
})
check(sent_fb, "send_feedback_item returned true")
local saw_fb = vim.wait(2000, function()
  local lines = vim.api.nvim_buf_get_lines(b2, 0, -1, false)
  return table.concat(lines, "\n"):find("FEEDBACK_DISPATCH_CHECK", 1, true) ~= nil
end, 30)
check(saw_fb, "PTY buffer received feedback item dispatch")

-- 7. Auto-follow latest output when switching out from input bar / bottom view,
--    and preserve scroll position when user scrolled up in Normal mode before leaving.
local code_win = nil
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if w ~= w2 then code_win = w; break end
end
if code_win then
  local function wait_for_echo(token)
    check(vim.wait(2000, function()
      return table.concat(vim.api.nvim_buf_get_lines(b2, 0, -1, false), "\n"):find("ACK:" .. token, 1, true) ~= nil
    end, 30), "mock processed " .. token)
  end
  local batch1 = {}
  for i = 1, 35 do batch1[#batch1 + 1] = "FOLLOW_LINE_" .. i end
  agent_term.send_text(table.concat(batch1, "\n"), { enter = false })
  wait_for_echo("FOLLOW_LINE_35")

  -- Switch from drawer (at bottom) to code window -> follow MUST stay true
  vim.api.nvim_set_current_win(w2)
  local last1 = math.max(1, vim.api.nvim_buf_line_count(b2))
  vim.api.nvim_win_set_cursor(w2, { last1, 0 })
  vim.api.nvim_set_current_win(code_win)
  check(agent_term._state().follow == true, "leaving drawer at bottom keeps follow=true")

  local batch2 = {}
  for i = 36, 55 do batch2[#batch2 + 1] = "FOLLOW_LINE_" .. i end
  agent_term.send_text(table.concat(batch2, "\n"), { enter = false })
  wait_for_echo("FOLLOW_LINE_55")
  vim.wait(100, function() return false end)
  local bot_after = 0
  vim.api.nvim_win_call(w2, function() bot_after = vim.fn.line("w$") end)
  local cur_after = vim.api.nvim_win_get_cursor(w2)[1]
  local total_after = vim.api.nvim_buf_line_count(b2)
  check(bot_after >= total_after - 1 and cur_after >= total_after - 1,
    string.format("drawer auto-scrolled to latest output while unfocused (cur=%d w$=%d total=%d)", cur_after, bot_after, total_after))

  -- Explicitly scroll up in Normal mode before leaving -> follow MUST become false and stay put
  vim.api.nvim_set_current_win(w2)
  vim.api.nvim_win_call(w2, function()
    vim.fn.winrestview({ lnum = 1, col = 0, topline = 1 })
  end)
  vim.api.nvim_set_current_win(code_win)
  check(agent_term._state().follow == false, "leaving drawer after scrolling up sets follow=false")

  local batch3 = {}
  for i = 56, 65 do batch3[#batch3 + 1] = "FOLLOW_LINE_" .. i end
  agent_term.send_text(table.concat(batch3, "\n"), { enter = false })
  wait_for_echo("FOLLOW_LINE_65")
  vim.wait(100, function() return false end)
  local top_after = 999
  vim.api.nvim_win_call(w2, function() top_after = vim.fn.line("w0") end)
  check(top_after <= 5, "drawer preserved manual scroll-up position while unfocused (w0=" .. tostring(top_after) .. ")")

  -- Switching Insert -> Normal inside the input bar (e.g. 3 rows above bottom):
  -- keep auto-scrolling AND keep cursor anchored at the input-bar offset!
  vim.api.nvim_set_current_win(w2)
  local before_n = math.max(1, vim.api.nvim_buf_line_count(b2))
  local input_offset = 3
  vim.api.nvim_win_call(w2, function()
    local win_h = vim.api.nvim_win_get_height(0)
    vim.fn.winrestview({
      lnum = math.max(1, before_n - input_offset),
      col = 0,
      topline = math.max(1, before_n - win_h + 1),
    })
  end)
  vim.api.nvim_exec_autocmds("TermLeave", { buffer = b2 })
  local batch4 = {}
  for i = 66, 80 do batch4[#batch4 + 1] = "NORM_FOLLOW_" .. i end
  vim.fn.chansend(st1.job_id, table.concat(batch4, "\r") .. "\r")
  wait_for_echo("NORM_FOLLOW_80")
  vim.wait(100, function() return false end)
  local total_n = vim.api.nvim_buf_line_count(b2)
  local cur_n = vim.api.nvim_win_get_cursor(w2)[1]
  local bot_n = 0
  vim.api.nvim_win_call(w2, function() bot_n = vim.fn.line("w$") end)
  check(agent_term._state().follow == true
    and bot_n >= total_n - 1
    and math.abs(cur_n - math.max(1, total_n - input_offset)) <= 1,
    string.format("Normal mode kept scrolling and cursor in input bar (cur=%d want=%d w$=%d total=%d)",
      cur_n, math.max(1, total_n - input_offset), bot_n, total_n))

  -- Ctrl-Y can scroll without moving the cursor. A redraw must not undo it.
  vim.api.nvim_feedkeys(vim.keycode("<C-y>"), "mx", false)
  vim.api.nvim_exec_autocmds("WinScrolled", { pattern = tostring(w2) })
  local top = vim.fn.line("w0")
  vim.fn.chansend(st1.job_id, "VIEWPORT_ONLY\r")
  wait_for_echo("VIEWPORT_ONLY")
  check(top < total_n - vim.api.nvim_win_get_height(w2) + 1 and not agent_term._state().follow
    and vim.fn.line("w0") == top and vim.fn.line(".") == cur_n and vim.fn.line("$") > total_n,
    "Ctrl-Y keeps the history viewport fixed across new output")
  vim.api.nvim_feedkeys("G", "mx", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b2 })
  check(agent_term._state().follow, "native G resumes following Dev output")
  vim.api.nvim_feedkeys(vim.keycode("<C-u>"), "mx", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b2 })
  check(not agent_term._state().follow and vim.fn.line("w0") < top, "Ctrl-U pages back through Dev history")
  vim.api.nvim_feedkeys("G", "mx", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b2 })

  -- Moving cursor upward in Normal mode pauses auto-follow immediately.
  local up_row = math.max(1, cur_n - 2)
  vim.api.nvim_win_set_cursor(w2, { up_row, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b2 })
  check(agent_term._state().follow == false, "moving cursor upward in Normal mode pauses follow")
  local batch5 = {}
  for i = 81, 85 do batch5[#batch5 + 1] = "NORM_STOP_" .. i end
  vim.fn.chansend(st1.job_id, table.concat(batch5, "\r") .. "\r")
  wait_for_echo("NORM_STOP_85")
  vim.wait(100, function() return false end)
  check(vim.api.nvim_win_get_cursor(w2)[1] == up_row,
    "Normal mode kept cursor still after moving upward (cur=" .. tostring(vim.api.nvim_win_get_cursor(w2)[1]) .. " want=" .. tostring(up_row) .. ")")

  -- #89: Normal-mode <C-f> paging inside :AI dev clamps topline so no trailing blank lines appear
  local ui_mod = require("inkstone.plugins.ui")
  local tot_d = vim.api.nvim_buf_line_count(b2)
  local win_hd = vim.api.nvim_win_get_height(w2)
  vim.api.nvim_set_current_win(w2)
  for _ = 1, 10 do
    ui_mod.page_scroll(w2, 1, false, 1)
  end
  local d_top, d_bot = 0, 0
  vim.api.nvim_win_call(w2, function() d_top = vim.fn.line("w0"); d_bot = vim.fn.line("w$") end)
  local max_d_top = math.max(1, tot_d - win_hd + 1)
  check(d_bot == tot_d and d_top <= max_d_top + 1,
    string.format(":AI dev <C-f> clamps topline without blank tail (top=%d max=%d bot=%d tot=%d) (#89)",
      d_top, max_d_top, d_bot, tot_d))

  -- #100: Terminal-mode <C-\><C-n>, <C-\><C-o>, <C-h>, <M-q>, and <C-p>/<C-n> noremap specs + helper behavior
  local cn_esc_t, co_esc_t, ch_t, mq_t, cp_t, cn_t
  vim.api.nvim_buf_call(b2, function()
    cn_esc_t = vim.fn.maparg("<C-\\><C-n>", "t", false, true)
    co_esc_t = vim.fn.maparg("<C-\\><C-o>", "t", false, true)
    ch_t = vim.fn.maparg("<C-h>", "t", false, true)
    mq_t = vim.fn.maparg("<M-q>", "t", false, true)
    cp_t = vim.fn.maparg("<C-p>", "t", false, true)
    cn_t = vim.fn.maparg("<C-n>", "t", false, true)
  end)
  check(cn_esc_t ~= nil and cn_esc_t.rhs == "<C-\\><C-n>" and cn_esc_t.noremap == 1 and cn_esc_t.buffer == 1
    and co_esc_t ~= nil and co_esc_t.rhs == "<C-\\><C-o>" and co_esc_t.noremap == 1 and co_esc_t.buffer == 1,
    ":AI dev preserves <C-\\><C-n> and <C-\\><C-o> as buffer-local noremap t-mode escapes")
  check(cp_t ~= nil and cp_t.rhs == "<Up>" and cp_t.noremap == 1 and cp_t.buffer == 1
    and cn_t ~= nil and cn_t.rhs == "<Down>" and cn_t.noremap == 1 and cn_t.buffer == 1,
    ":AI dev maps <C-p>/<C-n> to native <Up>/<Down> noremap in t-mode (#100)")
  check(ch_t ~= nil and type(ch_t.callback) == "function" and ch_t.noremap == 1 and ch_t.buffer == 1
    and mq_t ~= nil and type(mq_t.callback) == "function" and mq_t.noremap == 1 and mq_t.buffer == 1,
    ":AI dev maps <C-h> and <M-q> as buffer-local pure Lua noremap callbacks (#64)")

  vim.api.nvim_set_current_win(w2)
  agent_term._leave_to_left()
  check(vim.api.nvim_get_current_win() ~= w2 and agent_term._state().follow == true,
    ":AI dev _leave_to_left() focuses left window and keeps follow=true")

  -- Verify resolve_term_win() + hide() recovers even if term_state.win was cleared
  _G._inkstone_agent_term_state.win = nil
  agent_term.hide()
  check(not vim.api.nvim_win_is_valid(w2) and agent_term._state().win == nil,
    ":AI dev hide() closes drawer window via bufwinid fallback when term_state.win is nil")
  _, w2 = agent_term.open({ enter = false })

  local th = agent_term.statusline_hints("t")
  local has_hist_hint = false
  for _, h in ipairs(th.hints or {}) do
    if h[1] == "<C-p>/<C-n>" then has_hist_hint = true end
  end
  check(has_hist_hint, ":AI dev terminal statusline hints advertise <C-p>/<C-n> (#100)")
end

-- 7b. Coalesced <A-Left>/<A-Right> width resize while terminal drawer is visible
do
  local km = require("inkstone.core.keymaps")
  local dw = agent_term._state().win
  local cw = nil
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if w ~= dw and vim.api.nvim_win_get_config(w).relative == "" then cw = w; break end
  end
  for _, target in ipairs({ { dw, "drawer" }, { cw, "code" } }) do
    local tw = target[1]
    if tw and vim.api.nvim_win_is_valid(tw) then
      vim.api.nvim_set_current_win(tw)
      local w0 = vim.api.nvim_win_get_width(tw)
      for _ = 1, 5 do km.resize_width(-2) end
      local rs = km._resize_state()
      check(vim.api.nvim_win_get_width(tw) == w0 and rs.delta == -10
        and rs.guide_win ~= nil and vim.api.nvim_win_is_valid(rs.guide_win),
        "rapid resize on " .. target[2] .. " deferred with guide float (delta=" .. tostring(rs.delta) .. ")")
      vim.wait(400, function() return km._resize_state().guide_win == nil end, 20)
      check(km._resize_state().guide_win == nil and vim.api.nvim_win_get_width(tw) == w0 - 10,
        string.format("resize on %s applied once after idle (w0=%d now=%d)", target[2], w0, vim.api.nvim_win_get_width(tw)))
    end
  end
end

-- 8. :InkstoneReload reloads modules safely (including ai_chat), prunes stale/removed commands,
--    and keeps the live drawer job intact.
local old_ai_chat_mod = require("inkstone.plugins.ai_chat")
old_ai_chat_mod.new_session({ force = true, quiet = true })
local chat_cnt_before_reload = old_ai_chat_mod.get_state().session_count
vim.api.nvim_create_user_command("OrgStaleLegacyCmd", function() end, {})
vim.api.nvim_create_user_command("CustomTrackedOldCmd", function() end, {})
_G._inkstone_module_commands = _G._inkstone_module_commands or {}
_G._inkstone_module_commands.org = _G._inkstone_module_commands.org or {}
_G._inkstone_module_commands.org.CustomTrackedOldCmd = true
check(vim.fn.exists(":OrgStaleLegacyCmd") == 2 and vim.fn.exists(":CustomTrackedOldCmd") == 2,
  "seeded stale and tracked legacy commands before reload")

vim.cmd("InkstoneReload")
local new_ai_chat_mod = require("inkstone.plugins.ai_chat")
check(new_ai_chat_mod ~= old_ai_chat_mod
  and new_ai_chat_mod.get_state().session_count == chat_cnt_before_reload,
  ":InkstoneReload reloaded ai_chat module while preserving live session state (#103)")
check(vim.fn.maparg("<A-Left>", "n", false, true).callback ~= nil,
  ":InkstoneReload reloads core keymaps (<A-Left> uses coalesced Lua resize)")
local agent_term_after = require("inkstone.plugins.agent_term")
local st_after_reload = agent_term_after._state()
check(st_after_reload.buf == b1 and st_after_reload.job_id == st1.job_id and st_after_reload.win ~= nil,
  ":InkstoneReload preserved live agent_term PTY handle and window")
check(vim.fn.exists(":OrgStaleLegacyCmd") == 0 and vim.fn.exists(":CustomTrackedOldCmd") == 0,
  ":InkstoneReload deleted stale and previously tracked commands")
for _, active_cmd in ipairs({
  ":InkstoneFeedback", ":InkstoneNote", ":InkstoneReload",
  ":AI", ":Org", ":Lsp", ":Kaiju", ":Session", ":Git",
}) do
  check(vim.fn.exists(active_cmd) == 2, "active command preserved after reload: " .. active_cmd)
end

-- 8b. #102 & #102 #F1: Statusline running spinner + unread notification when hidden :AI dev produces output
do
  local sl_after = require("inkstone.plugins.statusline")
  local db_hl = vim.api.nvim_get_hl(0, { name = "InkstoneDevBusy", link = false })
  check(type(db_hl) == "table" and (db_hl.fg ~= nil or db_hl.ctermfg ~= nil),
    "highlight group defined: InkstoneDevBusy (#102 #F1)")
  vim.g.inkstone_dev_notify_idle_ms = 140
  check(vim.wait(2000, function() return not agent_term_after.is_busy() end, 20),
    "Dev resize and reload settled before hiding")
  agent_term_after.hide()
  vim.wait(220, function() return false end)
  check(not agent_term_after.has_unread_reply() and not agent_term_after.is_busy(),
    "hidden :AI dev produces no false-positive busy/notification while idle (#102)")
  vim.fn.chansend(st_after_reload.job_id, "HIDDEN_DEV_REPLY_TOKEN\r")
  local saw_dev_busy = vim.wait(800, function()
    return agent_term_after.is_busy()
  end, 15)
  -- Temporarily simulate Chat having an unread reply while Dev is actively running
  local chat_st = _G._inkstone_ai_chat_state
  local prev_chat_unread = chat_st and chat_st.unread_reply
  if chat_st then chat_st.unread_reply = true end
  local busy_stl = sl_after.render()
  local cur_b = vim.api.nvim_get_current_buf()
  local prev_hints = vim.b[cur_b].inkstone_status_hints
  vim.b[cur_b].inkstone_status_hints = { label = "MockPanel", hints = { { "q", "关" } } }
  local busy_ctx_stl = sl_after.render()
  vim.b[cur_b].inkstone_status_hints = prev_hints
  if chat_st then chat_st.unread_reply = prev_chat_unread end
  check(saw_dev_busy
    and sl_after._spinner_running()
    and busy_stl:find("InkstoneDevBusy", 1, true) ~= nil
    and busy_stl:find("Dev", 1, true) ~= nil
    and busy_stl:find("InkstoneAiNotify", 1, true) ~= nil
    and busy_stl:find("Chat新回复", 1, true) ~= nil
    and busy_ctx_stl:find("InkstoneDevBusy", 1, true) ~= nil,
    "hidden :AI dev shows InkstoneDevBusy spinner alongside Chat unread pill in normal & contextual statusline (#102 #F1)")

  local got_dev_notify = vim.wait(1500, function()
    return agent_term_after.has_unread_reply() and not agent_term_after.is_busy()
  end, 25)
  local stl_normal = sl_after.render()
  prev_hints = vim.b[cur_b].inkstone_status_hints
  vim.b[cur_b].inkstone_status_hints = { label = "MockPanel", hints = { { "q", "关" } } }
  local stl_ctx = sl_after.render()
  vim.b[cur_b].inkstone_status_hints = prev_hints
  check(got_dev_notify
    and not sl_after._spinner_running()
    and sl_after._blink_running()
    and stl_normal:find("InkstoneAiNotify", 1, true) ~= nil
    and stl_normal:find("! Dev新回复", 1, true) ~= nil
    and stl_normal:find("★", 1, true) == nil
    and stl_ctx:find("InkstoneAiNotify", 1, true) ~= nil
    and stl_ctx:find("! Dev新回复", 1, true) ~= nil,
    "hidden :AI dev reply stops spinner, blinks, and triggers '! Dev新回复' after idle (#102/#102 #F1/#102 #F2)")

  -- Combined Dev + Chat unread uses clean ASCII '! Dev / Chat新回复' with zero ambiguous glyphs (#102 #F2)
  local prev_cu = chat_st and chat_st.unread_reply
  if chat_st then chat_st.unread_reply = true end
  local combined_stl = sl_after.render()
  if chat_st then chat_st.unread_reply = prev_cu end
  check(combined_stl:find("! Dev / Chat新回复", 1, true) ~= nil
    and combined_stl:find("★", 1, true) == nil
    and combined_stl:find("·", 1, true) == nil,
    "combined Dev+Chat unread renders '! Dev / Chat新回复' without ambiguous glyphs (#102 #F2)")

  agent_term_after.open({ enter = false })
  check(not agent_term_after.has_unread_reply()
    and not sl_after._blink_running()
    and sl_after.render():find("Dev新回复", 1, true) == nil,
    "reopening :AI dev clears unread notification pill and stops blink timer (#102/#102 #F2)")

  -- #120: focused Dev window suppresses '! Dev新回复' even if unread flag was set
  agent_term_after.open({ enter = true })
  _G._inkstone_agent_term_state.unread_reply = true
  check(not agent_term_after.has_unread_reply()
    and sl_after.render():find("Dev新回复", 1, true) == nil,
    "focused :AI dev window suppresses redundant '! Dev新回复' badge (#120)")

  -- #54: <C-o> returning to a terminal buffer must NOT run zz
  local code_tmp = vim.fn.tempname() .. ".lua"
  vim.fn.writefile({ "local x = 1", "local y = 2", "local z = 3" }, code_tmp)
  local dev_buf = agent_term_after._state().buf
  local dev_win = vim.api.nvim_get_current_win()
  vim.cmd("normal! m'")
  vim.cmd("edit " .. vim.fn.fnameescape(code_tmp))
  vim.cmd("normal! G")
  vim.v.errmsg = ""
  local co_key = vim.api.nvim_replace_termcodes("<C-o>", true, false, true)
  vim.api.nvim_feedkeys(co_key, "mx", false)
  vim.wait(40, function() return false end)
  local back_buf = vim.api.nvim_get_current_buf()
  check(back_buf == dev_buf or vim.bo[back_buf].buftype == "terminal" or vim.api.nvim_get_current_win() == dev_win,
    "<C-o> from code buffer back to Dev terminal executes safely without centering (#54)")
  check(vim.v.errmsg == "", "<C-o> emits no E1255/errmsg (got '" .. vim.v.errmsg .. "') (#64)")
  -- #125: <C-i> jumps forward from Dev terminal back to code buffer (ASCII 9 not swallowed)
  vim.v.errmsg = ""
  local ci_key = vim.api.nvim_replace_termcodes("<C-i>", true, false, true)
  vim.api.nvim_feedkeys(ci_key, "mx", false)
  vim.wait(40, function() return false end)
  local fwd_buf = vim.api.nvim_get_current_buf()
  check(vim.bo[fwd_buf].buftype ~= "terminal",
    "<C-i> jumps forward from Dev terminal back to code buffer (#125)")
  check(vim.v.errmsg == "", "<C-i> emits no E1255/errmsg (got '" .. vim.v.errmsg .. "') (#64)")
  local code_buf = vim.fn.bufnr(code_tmp)
  if code_buf > 0 then vim.api.nvim_buf_delete(code_buf, { force = true }) end
  vim.fn.delete(code_tmp)
  vim.g.inkstone_dev_notify_idle_ms = nil
end

-- #180: Sanitize TUI handoff excerpt & open multiline vim.ui.input in Normal mode at line 1
do
  local raw = {
    "\27[36m╭──────────────────────────────────────────╮\27[0m",
    "│  \226\150\132\226\150\136\226\150\128\226\150\136                                  │",
    "│  ⠋ 正在加载模型                          │",
    "│  任务：修复切换        状态：进行中      │",
    "│                                          │",
    "│                                          │",
    "│  进度：已通过单测                        │",
    "╰──────────────────────────────────────────╯",
    "--------------------",
    "   ",
  }
  local cleaned = agent_term_after.sanitize_handoff_lines(raw, 6000)
  check(cleaned == "正在加载模型\n\n任务：修复切换  状态：进行中\n\n进度：已通过单测",
    "#180: sanitize_handoff_lines strips box borders, block logo, Braille spinner, ANSI and excess blanks (got " .. vim.inspect(cleaned) .. ")")
  local pure_chrome = agent_term_after.sanitize_handoff_lines({ "╭────╮", "│ ▄█ │", "╰────╯" }, 6000)
  check(pure_chrome == "", "#180: sanitize_handoff_lines returns empty string for pure chrome screen")
  local many_lines = {}
  for i = 1, 50 do many_lines[i] = string.format("第%02d行：测试整行截断边界", i) end
  local truncated = agent_term_after.sanitize_handoff_lines(many_lines, 40)
  check(truncated:find("^第%d%d行：") ~= nil and vim.fn.strchars(truncated) <= 40,
    "#180: sanitize_handoff_lines truncates tail on whole-line boundaries (got " .. vim.inspect(truncated) .. ")")
  local ui_win_cursor, ui_mode
  local long_lines = {}
  for i = 1, 60 do long_lines[i] = string.format("review line %02d", i) end
  local cancelled = false
  vim.ui.input({
    prompt = "Handoff",
    default = table.concat(long_lines, "\n"),
    multiline = true,
    allow_insert = false,
    start_insert = false,
    width = 120,
    height = 12,
  }, function(v)
    if v == nil then cancelled = true end
  end)
  local cur_w = vim.api.nvim_get_current_win()
  local cur_b = vim.api.nvim_win_get_buf(cur_w)
  ui_win_cursor = vim.api.nvim_win_get_cursor(cur_w)
  ui_mode = vim.fn.mode(1)
  check(ui_win_cursor[1] == 1 and ui_win_cursor[2] == 0 and ui_mode:sub(1, 1) == "n",
    "#180 #F1: allow_insert=false opens multiline prompt in Normal mode at row 1 col 0")
  -- Insert-entry keys must all be blocked
  for _, ikey in ipairs({ "i", "a", "o", "c", "s", "gi" }) do
    vim.api.nvim_feedkeys(ikey, "mx", false)
  end
  check(vim.fn.mode(1):sub(1, 1) == "n" and vim.api.nvim_buf_line_count(cur_b) == 60,
    "#180 #F1: insert-entry keys (i/a/o/c/s/gi) are blocked in review popup")
  -- <C-f> / <C-b> paging must actually scroll
  local top0 = vim.fn.line("w0", cur_w)
  vim.api.nvim_feedkeys(vim.keycode("<C-f>"), "mx", false)
  local top_down = vim.fn.line("w0", cur_w)
  vim.api.nvim_feedkeys(vim.keycode("<C-b>"), "mx", false)
  local top_back = vim.fn.line("w0", cur_w)
  check(top_down > top0 and top_back == top0,
    string.format("#180 #F1: <C-f>/<C-b> pages review popup (top %d->%d->%d)", top0, top_down, top_back))
  -- Normal dd, Visual Vjd, undo u, and Visual <Esc> staying open
  vim.api.nvim_win_set_cursor(cur_w, { 1, 0 })
  vim.api.nvim_feedkeys("dd", "mx", false)
  check(vim.api.nvim_buf_get_lines(cur_b, 0, 1, false)[1] == "review line 02"
    and vim.api.nvim_buf_line_count(cur_b) == 59,
    "#180 #F1: Normal dd deletes sensitive line")
  vim.api.nvim_feedkeys("Vj", "mx", false)
  local vis_mode = vim.fn.mode(1)
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "mx", false)
  check(vis_mode == "V" and vim.api.nvim_win_is_valid(cur_w) and vim.fn.mode(1):sub(1, 1) == "n",
    "#180 #F1: Visual <Esc> exits selection without closing popup")
  vim.api.nvim_win_set_cursor(cur_w, { 1, 0 })
  vim.api.nvim_feedkeys("Vjd", "mx", false)
  check(vim.api.nvim_buf_get_lines(cur_b, 0, 1, false)[1] == "review line 04"
    and vim.api.nvim_buf_line_count(cur_b) == 57,
    "#180 #F1: Visual Vjd deletes selected sensitive lines")
  vim.api.nvim_feedkeys("u", "mx", false)
  check(vim.api.nvim_buf_line_count(cur_b) == 60
    and vim.api.nvim_buf_get_lines(cur_b, 0, 1, false)[1] == "review line 01",
    "#180 #F1: Normal u restores deleted lines (got " .. vim.api.nvim_buf_line_count(cur_b) .. ")")
  vim.api.nvim_feedkeys("q", "mx", false)
  vim.wait(60, function() return cancelled end, 10)
  check(not vim.api.nvim_win_is_valid(cur_w) and cancelled,
    "#180 #F1: Normal q closes and cancels review popup")
end

-- Sidebar width preservation when toggling Outline / Explorer while :AI dev is open
do
  local outline = require("inkstone.plugins.outline")
  local explorer = require("inkstone.plugins.explorer")
  vim.cmd("tabnew")
  vim.o.columns = 160
  local code_win = vim.api.nvim_get_current_win()
  agent_term_after.hide()
  agent_term_after.open({ enter = false })
  local dwin = agent_term_after._state().win
  vim.api.nvim_set_current_win(code_win)
  local w0 = vim.api.nvim_win_get_width(dwin)

  for _ = 1, 3 do
    outline.toggle()
    outline.toggle()
  end
  check(vim.api.nvim_win_get_width(dwin) == w0,
    "3x Outline toggle preserves Dev width exactly (want " .. w0 .. ", got " .. vim.api.nvim_win_get_width(dwin) .. ")")

  for _ = 1, 3 do
    explorer.toggle()
    explorer.toggle()
  end
  check(vim.api.nvim_win_get_width(dwin) == w0,
    "3x Explorer toggle preserves Dev width exactly (want " .. w0 .. ", got " .. vim.api.nvim_win_get_width(dwin) .. ")")

  -- Tight screen / wide Dev: Explorer steals columns from Dev on open, must restore on close
  vim.o.columns = 80
  vim.api.nvim_win_resize(dwin, 48, -1, { anchor = "right" })
  local dw_tight = vim.api.nvim_win_get_width(dwin)
  explorer.toggle()
  explorer.toggle()
  check(vim.api.nvim_win_get_width(dwin) == dw_tight,
    "tight-screen Explorer toggle restores Dev width (want " .. dw_tight .. ", got " .. vim.api.nvim_win_get_width(dwin) .. ")")
  outline.toggle()
  outline.toggle()
  check(vim.api.nvim_win_get_width(dwin) == dw_tight,
    "tight-screen Outline toggle restores Dev width (want " .. dw_tight .. ", got " .. vim.api.nvim_win_get_width(dwin) .. ")")

  -- All 3 sidebars open together
  vim.o.columns = 160
  vim.api.nvim_win_resize(dwin, w0, -1, { anchor = "right" })
  vim.api.nvim_set_current_win(code_win)
  explorer.open(nil, { focus = false })
  local ewin = explorer._state().win
  outline.open({ focus = false })
  outline.close()
  check(vim.api.nvim_win_get_width(ewin) == 32 and vim.api.nvim_win_get_width(dwin) == w0,
    "closing Outline with Explorer+Dev preserves both widths (exp=" .. vim.api.nvim_win_get_width(ewin) .. " dev=" .. vim.api.nvim_win_get_width(dwin) .. ")")
  explorer.close()
  check(vim.api.nvim_win_get_width(dwin) == w0,
    "closing Explorer preserves Dev width (got " .. vim.api.nvim_win_get_width(dwin) .. ")")

  -- WinClosed fallback when closing Outline directly via :close
  outline.open({ focus = true })
  vim.cmd("close")
  local wc_ok = vim.wait(1000, function()
    return vim.api.nvim_win_is_valid(dwin) and vim.api.nvim_win_get_width(dwin) == w0
  end, 20)
  check(wc_ok, "closing Outline via :close restores Dev width via WinClosed fallback")

  -- Manual resize while Explorer is open must be preserved on close
  vim.api.nvim_set_current_win(code_win)
  explorer.open(nil, { focus = false })
  local manual_w = w0 + 6
  vim.api.nvim_win_resize(dwin, manual_w, -1, { anchor = "right" })
  explorer.close()
  check(vim.api.nvim_win_get_width(dwin) == manual_w,
    "closing Explorer preserves manual Dev resize (want " .. manual_w .. ", got " .. vim.api.nvim_win_get_width(dwin) .. ")")

  -- :InkstoneReload while Outline is open preserves handle, avoids duplicate window, and preserves Dev width on close
  vim.api.nvim_win_resize(dwin, w0, -1, { anchor = "right" })
  vim.api.nvim_set_current_win(code_win)
  outline.open({ focus = false })
  local wins_before_reload = #vim.api.nvim_tabpage_list_wins(0)
  require("inkstone").reload()
  local outline_after = require("inkstone.plugins.outline")
  outline_after.toggle()
  check(not outline_after.is_open()
    and #vim.api.nvim_tabpage_list_wins(0) == wins_before_reload - 1
    and vim.api.nvim_win_get_width(dwin) == w0,
    "post-reload Outline toggle closes cleanly without duplicate window or Dev width drift (got " .. vim.api.nvim_win_get_width(dwin) .. ")")

  agent_term_after = require("inkstone.plugins.agent_term")
  agent_term_after.hide()
  vim.cmd("tabclose")
  -- A job id alone does not prove the PTY survived pending resize and tab events.
  local jid = agent_term_after._state().job_id
  check(jid == st_after_reload.job_id and vim.fn.chansend(jid, "AFTER_TAB_CLOSE\r") > 0
    and vim.wait(2000, function()
      local lines = vim.api.nvim_buf_get_lines(st_after_reload.buf, -20, -1, false)
      return vim.tbl_contains(lines, "ACK:AFTER_TAB_CLOSE")
    end, 20), "hidden PTY processed input after resize, reload and tab close")
end

local stopped_buf = st_after_reload.buf
io.stdout:flush()
local t_stop0 = vim.uv.hrtime()
agent_term_after.stop({ force = true })
local stop_ms = (vim.uv.hrtime() - t_stop0) / 1e6
check(agent_term_after._state().job_id == nil and agent_term_after._state().win == nil and stop_ms < 150,
  string.format("stop({ force = true }) terminated drawer quickly (%.1fms)", stop_ms))
io.stdout:flush()
check(vim.fn.jobwait({ st_after_reload.job_id }, 2000)[1] ~= -1, "PTY exited before fixture cleanup")
io.stdout:flush()
check(vim.wait(2000, function()
  return not vim.api.nvim_buf_is_valid(stopped_buf)
end, 20), "stopped PTY buffer released before fixture cleanup")
pcall(vim.fn.delete, tmp_echo_dir, "rf")
io.stdout:write("AGENT TERM E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
