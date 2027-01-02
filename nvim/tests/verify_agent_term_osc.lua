local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local helpers = dofile(tests_dir .. "/test_helpers.lua")
local tmp_echo_dir = helpers.tempdir()
local echo_cmd = helpers.echo_cmd(tmp_echo_dir, "dev_osc_echo.lua")
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end
local function safe_chansend(mod, data)
  local jid = mod._state().job_id
  if jid and jid > 0 then
    -- Send the Enter key to the interactive mock, including on ConPTY.
    data = data:gsub("\r?\n", "\r")
    return (pcall(vim.fn.chansend, jid, data))
  end
  return false
end

local platform = require("inkstone.core.platform")
local agent_term = require("inkstone.plugins.agent_term")
local agent_term_after = agent_term
local statusline = require("inkstone.plugins.statusline")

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

vim.o.columns = 160
-- #148 #F1/#F2: cold-start agy uses -c -i <prompt> and hot-reload recovers nil ready_for_input.
do
  local cmd_with_prompt = agent_term_after._build_launch_cmd({ initial_prompt = "分析处理所有feedback" }, { "agy" })
  local prompt_base, prompt_sjson = strip_agy_settings(cmd_with_prompt)
  local ok_ps, prompt_cfg = pcall(vim.json.decode, prompt_sjson or "")
  check(vim.deep_equal(prompt_base, platform.resolve_cmd({ "agy", "-c", "-i", "分析处理所有feedback" }))
    and ok_ps and type(prompt_cfg) == "table" and type(prompt_cfg.title) == "table" and prompt_cfg.title.type == "command",
    "cold agy launch with initial_prompt includes -c -i <prompt> and --settings (#148 #F2)")

  local dir = helpers.tempdir()
  local mock_agy = helpers.make_mock_cli(dir, "agy", helpers.pty_io_preamble() .. [=[
pty_write("ARGV:" .. table.concat(_G.arg, " ") .. "\n")
while true do
  local line = pty_readline()
  if not line then break end
  pty_write("SUBMITTED:" .. vim.trim((line:gsub("\r$", ""))) .. "\n")
end
]=])
  local old_cmd = vim.g.inkstone_dev_cmd
  local old_delay = vim.g.inkstone_dev_submit_delay_ms
  vim.g.inkstone_dev_cmd = mock_agy
  vim.g.inkstone_dev_submit_delay_ms = 40
  agent_term_after.stop({ force = true })
  local wins_before = #vim.api.nvim_list_wins()
  local ok_fb = agent_term_after.send_feedback_all({
    { kind = "insight", item = { id = 128, kind = "improvement", priority = "P1", module = "kaiju", title = "line1\nline2" } },
    { kind = "note", item = { id = 148, text = "bg submit check" } },
  })
  local got_cold = vim.wait(3000, function()
    local b = agent_term_after._state().buf
    if not b or not vim.api.nvim_buf_is_valid(b) then return false end
    local txt = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
    return txt:find("ARGV:", 1, true) ~= nil and txt:find("-i", 1, true) ~= nil
      and txt:find("#128", 1, true) ~= nil and txt:find("#148", 1, true) ~= nil
  end, 20)
  check(ok_fb == true and got_cold and #vim.api.nvim_list_wins() == wins_before,
    "send_feedback_all cold-starts background agy via -c -i (#148 #F2)")

  -- Simulate pre-upgrade hot-reload state where ready_for_input & tui_mode were nil.
  _G._inkstone_agent_term_state.ready_for_input = nil
  _G._inkstone_agent_term_state.tui_mode = nil
  _G._inkstone_agent_term_state.ready_timer = nil
  agent_term_after.setup()
  local ok_warm = agent_term_after.send_feedback_all({
    { kind = "note", item = { id = 151, text = "warm reload submit" } },
  })
  local got_warm = vim.wait(3000, function()
    local b = agent_term_after._state().buf
    if not b or not vim.api.nvim_buf_is_valid(b) then return false end
    local txt = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
    return txt:find("SUBMITTED:", 1, true) ~= nil and txt:find("#151", 1, true) ~= nil
  end, 20)
  check(ok_warm == true and got_warm,
    "hot-reload recovers nil ready_for_input and delivers warm prompt (#148 #F2)")

  agent_term_after.stop({ force = true })
  vim.g.inkstone_dev_cmd = old_cmd
  vim.g.inkstone_dev_submit_delay_ms = old_delay
  vim.fn.delete(dir, "rf")
end

-- Persistent agy session ID tracking across restarts via OSC 0/2 title probe & stale-UUID fallback.
do
  local u1 = "11111111-2222-4333-8444-555555555551"
  local u2 = "11111111-2222-4333-8444-555555555552"
  local u3 = "11111111-2222-4333-8444-555555555553"
  local ustale = "deadbeef-2222-4333-8444-999999999999"

  check(agent_term_after._parse_osc_title_conv("\27]2;inkstone-dev:" .. u1 .. "\7") == u1,
    "parse_osc_title_conv parses OSC 2 BEL")
  check(agent_term_after._parse_osc_title_conv("\27]0;inkstone-dev:" .. u2:upper() .. "\27\\") == u2,
    "parse_osc_title_conv parses OSC 0 ST and lowercases UUID")
  check(agent_term_after._parse_osc_title_conv("\27]2;inkstone-dev:not-a-uuid\7") == nil,
    "parse_osc_title_conv rejects invalid UUID")
  check(agent_term_after._parse_osc_title_conv("\27]2;other-terminal-title\7") == nil,
    "parse_osc_title_conv ignores unrelated title")

  local dir = helpers.tempdir()
  local test_cwd = dir .. "/ws"
  vim.fn.mkdir(test_cwd, "p", 0x1ed)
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
for idx = 1, #args do
  if args[idx] == "-r" and args[idx + 1] == "deadbeef-2222-4333-8444-999999999999" then
    io.stderr:write("conversation not found\n")
    io.stderr:flush()
    os.exit(1)
  end
end
pty_write("AGY_PERSIST_ARGS:" .. (#args > 0 and table.concat(args, " ") or "new") .. "\n")
while true do
  local line = pty_readline()
  if not line then break end
  local cmd = vim.trim((line:gsub("\r$", "")))
  if cmd:sub(1, 6) == "TITLE:" then
    local val = cmd:sub(7)
    pty_write("\27]2;inkstone-dev:" .. val .. "\7")
    pty_write("TITLE_SENT:" .. val .. "\n")
  end
end
]=])

  local old_cmd = vim.g.inkstone_dev_cmd
  local old_cwd = vim.g.inkstone_dev_cwd
  vim.g.inkstone_dev_cmd = mock_agy
  vim.g.inkstone_dev_cwd = test_cwd
  agent_term_after._clear_saved_conv(test_cwd)
  agent_term_after.stop({ force = true })

  local function saw(text)
    return vim.wait(3000, function()
      local b = agent_term_after._state().buf
      return b and vim.api.nvim_buf_is_valid(b)
        and table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n"):find(text, 1, true) ~= nil
    end, 15)
  end

  -- 1. Cold start with no saved conv -> -c, then emit u1 -> updates state, statusline, and disk store.
  agent_term_after.open({ enter = false })
  check(saw("AGY_PERSIST_ARGS:-c"), "persist test initial cold start uses -c")
  safe_chansend(agent_term_after, "TITLE:" .. u1 .. "\n")
  check(saw("TITLE_SENT:" .. u1), "mock received title command and emitted OSC 2")
  check(vim.wait(2000, function()
    return agent_term_after._state().conv_id == u1
      and agent_term_after._load_saved_conv(test_cwd) == u1
  end, 15), "OSC 2 title updates conv_id and persists to state store")
  check(agent_term_after.statusline_hints("n").label == "AI dev(" .. u1:sub(1, 8) .. ")",
    "statusline_hints shows captured conv_id prefix")

  -- 2. Simulated restart resumes exact saved u1 via -r.
  agent_term_after.stop({ force = true })
  agent_term_after.open({ enter = false })
  check(saw("AGY_PERSIST_ARGS:-r " .. u1) and agent_term_after._state().conv_id == u1,
    "cold restart resumes exact saved agy UUID via -r")

  -- 3. In-session switch to u2 updates persisted UUID and next restart uses u2.
  safe_chansend(agent_term_after, "TITLE:" .. u2 .. "\n")
  check(vim.wait(2000, function()
    return agent_term_after._state().conv_id == u2
      and agent_term_after._load_saved_conv(test_cwd) == u2
  end, 15), "in-session OSC 2 switch updates persisted UUID to u2")
  agent_term_after.stop({ force = true })

  -- 4. Cold send_feedback_all resumes u2 AND passes -i <prompt>.
  local ok_fb_r = agent_term_after.send_feedback_all({
    { kind = "note", item = { id = 199, text = "resume exact dev conv" } },
  })
  check(ok_fb_r and saw("AGY_PERSIST_ARGS:-r " .. u2 .. " -i ") and saw("#199"),
    "cold send_feedback_all resumes saved UUID via -r with -i prompt")

  -- 5. :AI dev new clears saved UUID and launches fresh without -r/-c; emitting u3 persists u3.
  vim.cmd("AI dev new")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(saw("AGY_PERSIST_ARGS:new") and agent_term_after._load_saved_conv(test_cwd) == nil,
    ":AI dev new clears saved UUID and launches fresh")
  safe_chansend(agent_term_after, "TITLE:" .. u3 .. "\n")
  check(vim.wait(2000, function()
    return agent_term_after._load_saved_conv(test_cwd) == u3
  end, 15), "new session persists emitted u3")

  -- 6. Stale saved UUID immediate non-zero exit clears entry and falls back once to -c.
  agent_term_after.stop({ force = true })
  agent_term_after._save_conv(test_cwd, ustale)
  agent_term_after.open({ enter = false })
  check(vim.wait(3000, function()
    local b = agent_term_after._state().buf
    if not b or not vim.api.nvim_buf_is_valid(b) then return false end
    local txt = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
    return txt:find("AGY_PERSIST_ARGS:-c", 1, true) ~= nil
  end, 20) and agent_term_after._load_saved_conv(test_cwd) == nil
    and agent_term_after._state().job_id ~= nil,
    "stale saved UUID clears entry and falls back once to -c on immediate non-zero exit")

  agent_term_after.stop({ force = true })
  agent_term_after._clear_saved_conv(test_cwd)
  vim.g.inkstone_dev_cmd = old_cmd
  vim.g.inkstone_dev_cwd = old_cwd
  vim.fn.delete(dir, "rf")
end

-- #152: stale large anchor_offset, shrinking output, and WinResized keep input bar anchored at bottom.
do
  local old_cmd = vim.g.inkstone_dev_cmd
  vim.g.inkstone_dev_cmd = echo_cmd
  agent_term_after.stop({ force = true })
  local b, w = agent_term_after.open({ enter = false })
  local lines = {}
  for i = 1, 60 do lines[i] = "LINE_" .. i end
  safe_chansend(agent_term_after, table.concat(lines, "\n") .. "\n")
  check(vim.wait(1500, function()
    return table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n"):find("ACK:LINE_60", 1, true) ~= nil
  end, 20), "mock processed all lines before testing the scroll anchor")
  -- Inject a huge stale anchor_offset and reopen via hide/open -> must clamp to max_top.
  _G._inkstone_agent_term_state.anchor_offset = 500
  agent_term_after.hide()
  _, w = agent_term_after.open({ enter = false })
  local tot = vim.api.nvim_buf_line_count(b)
  local wh = vim.api.nvim_win_get_height(w)
  local expected_top = math.max(1, tot - wh + 1)
  local actual_top = vim.fn.line("w0", w)
  check(actual_top == expected_top and _G._inkstone_agent_term_state.follow == true,
    string.format("stale anchor_offset clamped to max_top on reopen (top=%d want=%d) (#152)", actual_top, expected_top))

  -- Simulate WinResized while following -> re-anchors topline to max_top without blank tail.
  vim.api.nvim_win_call(w, function()
    vim.fn.winrestview({ topline = math.max(1, expected_top - 5) })
  end)
  vim.api.nvim_exec_autocmds("WinResized", {})
  vim.wait(120, function() return vim.fn.line("w0", w) == expected_top end, 15)
  check(vim.fn.line("w0", w) == expected_top,
    string.format("WinResized re-anchors Dev viewport to bottom (top=%d want=%d) (#152)", vim.fn.line("w0", w), expected_top))

  -- Simulate /btw dismissal leaving 15 blank trailing rows below the prompt line (#152 #F1).
  vim.g.inkstone_dev_cmd = helpers.write_lua_cmd(tmp_echo_dir, "btw_mock.lua", helpers.pty_io_preamble() .. [=[
for i = 1, 40 do
  pty_write("BTW_" .. i .. "\n")
end
pty_write("INPUT_BAR> " .. string.rep("\n", 15) .. "\27[15A")
vim.uv.sleep(5000)
]=])
  agent_term_after.stop({ force = true })
  local b_btw, w_btw = agent_term_after.open({ enter = false })
  vim.wait(1500, function()
    return table.concat(vim.api.nvim_buf_get_lines(b_btw, 0, -1, false), "\n"):find("INPUT_BAR>", 1, true) ~= nil
  end, 20)
  vim.wait(150, function() return false end)
  local btw_lines = vim.api.nvim_buf_get_lines(b_btw, 0, -1, false)
  local btw_last_ne = 1
  for i = #btw_lines, 1, -1 do
    if vim.trim(btw_lines[i]) ~= "" then btw_last_ne = i; break end
  end
  local btw_bot = vim.fn.line("w$", w_btw)
  check(btw_bot == btw_last_ne,
    string.format("/btw trailing blank rows trimmed from Dev viewport bottom (bot=%d last_ne=%d total=%d) (#152 #F1)",
      btw_bot, btw_last_ne, #btw_lines))

  -- #152 #F2: After /btw dismissal, Normal-mode gg -> G must snap back to btw_last_ne without blank tail.
  vim.api.nvim_set_current_win(w_btw)
  vim.api.nvim_feedkeys("gg", "mx", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b_btw })
  check(agent_term_after._state().follow == false, "gg in Dev pauses follow (#152 #F2)")
  vim.api.nvim_feedkeys("G", "mx", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b_btw })
  local bot_after_G = vim.fn.line("w$", w_btw)
  local cur_after_G = vim.api.nvim_win_get_cursor(w_btw)[1]
  check(agent_term_after._state().follow == true and bot_after_G == btw_last_ne and cur_after_G == btw_last_ne,
    string.format("gg -> G after /btw snaps to last_ne with zero blank tail (follow=%s bot=%d cur=%d want=%d) (#152 #F2)",
      tostring(agent_term_after._state().follow), bot_after_G, cur_after_G, btw_last_ne))

  -- #152 #F3: Entering Terminal mode after gg -> G compacts trailing blank rows via height bounce.
  vim.api.nvim_exec_autocmds("TermEnter", { buffer = b_btw })
  vim.wait(100, function() return false end)
  local btw_after_t = vim.api.nvim_buf_get_lines(b_btw, 0, -1, false)
  local btw_bot_t = vim.fn.line("w$", w_btw)
  check(btw_bot_t <= btw_last_ne + 1,
    string.format("TermEnter after gg -> G keeps input bar anchored without blank tail (bot=%d ne=%d tot=%d) (#152 #F3)",
      btw_bot_t, btw_last_ne, #btw_after_t))

  agent_term_after.stop({ force = true })
  vim.g.inkstone_dev_cmd = old_cmd
end

-- #170: agy OSC 7501 keeps Dev busy animation alive while waiting on background tasks.
do
  check(agent_term._parse_osc_7501("\27]7501;state=working:app=antigravity") == "working",
    "parse_osc_7501 parses working state (#170)")
  check(agent_term._parse_osc_7501("\27]7501;state=idle:app=antigravity\7") == "idle",
    "parse_osc_7501 strips BEL and parses idle state (#170)")
  check(agent_term._parse_osc_7501("\27]7501;app=antigravity;state=done\27\\") == "done",
    "parse_osc_7501 parses semicolon state and ST terminator (#170)")
  check(agent_term._parse_osc_7501("\27]7501;state=blocked") == "blocked"
    and agent_term._parse_osc_7501("\27]7501;state=error") == "error"
    and agent_term._parse_osc_7501("\27]7501;state=unknown") == nil
    and agent_term._parse_osc_7501("\27]11;?") == nil,
    "parse_osc_7501 handles blocked/error and rejects unrelated OSC sequences (#170)")

  local dir = helpers.tempdir()
  local mock_agy = helpers.make_mock_cli(dir, "agy", helpers.pty_io_preamble() .. [=[
pty_write("OSC7501_ENV=" .. tostring(vim.env.AGY_CLI_OSC7501) .. "\n")
while true do
  local line = pty_readline()
  if not line then break end
  local cmd = vim.trim((line:gsub("\r$", "")))
  if cmd == "START_WORK" then
    pty_write("\27]7501;state=working:app=antigravity\7WORK_SENT\n")
  elseif cmd == "IDLE" then
    pty_write("\27]7501;state=idle:app=antigravity\7")
  elseif cmd == "REDRAW" then
    pty_write("IDLE_REDRAW_LINE\n")
  elseif cmd == "DONE" then
    pty_write("BG_TASK_FINISHED\n\27]7501;state=done:app=antigravity\7")
  end
end
]=])

  local old_cmd = vim.g.inkstone_dev_cmd
  local old_idle = vim.g.inkstone_dev_notify_idle_ms
  local old_osc = vim.env.AGY_CLI_OSC7501
  vim.env.AGY_CLI_OSC7501 = nil
  vim.g.inkstone_dev_cmd = mock_agy
  vim.g.inkstone_dev_notify_idle_ms = 100
  agent_term.stop({ force = true })
  local sl_osc = require("inkstone.plugins.statusline")

  local b_osc = agent_term.open({ enter = false })
  local saw_env = vim.wait(2000, function()
    return b_osc and vim.api.nvim_buf_is_valid(b_osc)
      and table.concat(vim.api.nvim_buf_get_lines(b_osc, 0, -1, false), "\n"):find("OSC7501_ENV=on", 1, true) ~= nil
  end, 20)
  check(saw_env, "agy drawer injects AGY_CLI_OSC7501=on (#170)")

  -- Cold-start working -> idle must NOT trigger unread_reply when hidden.
  agent_term.hide()
  safe_chansend(agent_term, "START_WORK\n")
  check(vim.wait(1500, function()
    return table.concat(vim.api.nvim_buf_get_lines(b_osc, 0, -1, false), "\n"):find("WORK_SENT", 1, true)
  end, 15), "mock received work command and emitted OSC 7501")
  check(vim.wait(1500, function() return agent_term._state().osc_status == "working" end, 15),
    "OSC 7501 working captured via TermRequest (#170)")
  safe_chansend(agent_term, "IDLE\n")
  check(vim.wait(1500, function() return agent_term._state().osc_status == "idle" end, 15),
    "OSC 7501 idle captured via TermRequest (#170)")
  vim.wait(160, function() return false end)
  check(not agent_term.is_busy() and not agent_term.has_unread_reply(),
    "cold-start working->idle does not trigger false unread reply (#170)")

  -- Idle redraw must NOT falsely activate Dev spinner once OSC 7501 is active.
  safe_chansend(agent_term, "REDRAW\n")
  vim.wait(120, function() return false end)
  check(not agent_term.is_busy(), "idle redraw does not falsely start Dev spinner under OSC 7501 (#170)")

  -- Waiting silently on background task (working with no output > idle_ms) keeps spinner alive.
  safe_chansend(agent_term, "START_WORK\n")
  check(vim.wait(1500, function() return agent_term._state().osc_status == "working" end, 15),
    "OSC 7501 entered working for background task (#170)")
  vim.wait(320, function() return false end)
  local working_stl = sl_osc.render()
  check(agent_term.is_busy()
    and not agent_term.has_unread_reply()
    and sl_osc._spinner_running()
    and working_stl:find("InkstoneDevBusy", 1, true) ~= nil,
    "Dev spinner stays alive silently beyond notify_idle_ms while OSC 7501 state=working (#170)")

  -- Hot reload keeps OSC 7501 working state intact.
  require("inkstone").reload()
  local at_reloaded = require("inkstone.plugins.agent_term")
  check(at_reloaded.is_busy() and at_reloaded._state().osc_status == "working",
    "hot reload preserves OSC 7501 working state (#170)")

  -- state=done stops spinner and notifies unread reply when hidden.
  safe_chansend(at_reloaded, "DONE\n")
  check(vim.wait(1500, function()
    return at_reloaded._state().osc_status == "done" and not at_reloaded.is_busy()
  end, 15), "OSC 7501 done stops Dev spinner (#170)")
  check(at_reloaded.has_unread_reply(), "OSC 7501 done notifies unread reply while hidden (#170)")

  at_reloaded.stop({ force = true })
  vim.g.inkstone_dev_cmd = old_cmd
  vim.g.inkstone_dev_notify_idle_ms = old_idle
  vim.env.AGY_CLI_OSC7501 = old_osc
  vim.fn.delete(dir, "rf")
end

-- #174: send_feedback_all must not emit premature '! Dev新回复' before a turn actually completes.
do
  local dir = helpers.tempdir()
  local mock_agy = helpers.make_mock_cli(dir, "agy", helpers.pty_io_preamble() .. [=[
local has_i = false
for _, a in ipairs(_G.arg) do
  if a == "-i" then has_i = true end
end
if has_i then
  pty_write("BOOT_BANNER\nINIT_ARGS:" .. table.concat(_G.arg, " ") .. "\n")
else
  pty_write("\27]7501;state=idle:app=antigravity\7")
end
while true do
  local line = pty_readline()
  if not line then break end
  local cmd = vim.trim((line:gsub("\r$", "")))
  if cmd == "BOOT_IDLE" then
    pty_write("\27]7501;state=idle:app=antigravity\7")
  elseif cmd == "START_WORK" then
    pty_write("\27]7501;state=working:app=antigravity\7")
  elseif cmd == "DONE" then
    pty_write("REAL_REPLY\n\27]7501;state=done:app=antigravity\7")
  elseif cmd ~= "" then
    pty_write("ECHO_PROMPT:" .. cmd .. "\n")
  end
end
]=])

  local mock_codex = helpers.make_mock_cli(dir, "codex", helpers.pty_io_preamble() .. [=[
local uv = vim.uv
local inp = uv.new_tty(0, true)
if inp then pcall(function() inp:set_mode(1) end) end
pty_write("CODEX_READY\r\n")
if inp then
  local buf = ""
  inp:read_start(function(err, chunk)
    if err or not chunk then os.exit(0) end
    for i = 1, #chunk do
      local ch = chunk:sub(i, i)
      if ch == "\n" or ch == "\r" then
        local line = vim.trim(buf)
        buf = ""
        if line == "REPLY_NOW" then
          pty_write("\r\nCODEX_REAL_REPLY\r\n")
        end
      else
        buf = buf .. ch
        pty_write(ch)
      end
    end
  end)
  uv.run()
else
  while true do
    local line = pty_readline()
    if not line then break end
    line = vim.trim((line:gsub("\r$", "")))
    if line == "REPLY_NOW" then
      pty_write("CODEX_REAL_REPLY\n")
    end
  end
end
]=])

  local old_cmd = vim.g.inkstone_dev_cmd
  local old_idle = vim.g.inkstone_dev_notify_idle_ms
  local old_submit = vim.g.inkstone_dev_submit_delay_ms
  local old_timeout = vim.g.inkstone_dev_turn_start_timeout_ms
  local old_ready_fb = vim.g.inkstone_dev_ready_fallback_ms
  local old_osc = vim.env.AGY_CLI_OSC7501
  vim.env.AGY_CLI_OSC7501 = nil
  vim.g.inkstone_dev_cmd = mock_agy
  vim.g.inkstone_dev_notify_idle_ms = 100
  vim.g.inkstone_dev_submit_delay_ms = 40
  vim.g.inkstone_dev_turn_start_timeout_ms = 2000
  vim.g.inkstone_dev_ready_fallback_ms = 200
  agent_term_after.stop({ force = true })
  local sl_174 = require("inkstone.plugins.statusline")

  -- 1. Warm OSC-7501 agy: stale unread_reply cleared, delayed working does not fire notify.
  agent_term_after.open({ enter = false })
  check(vim.wait(1500, function() return agent_term_after._state().osc_status == "idle" end, 15),
    "warm mock agy emitted initial OSC 7501 idle (#174)")
  agent_term_after.hide()
  _G._inkstone_agent_term_state.unread_reply = true
  local ok_warm_174 = agent_term_after.send_feedback_all({
    { kind = "note", item = { id = 174, text = "warm delay check" } },
  })
  local warm_stl_now = sl_174.render()
  check(ok_warm_174
    and not agent_term_after.has_unread_reply()
    and agent_term_after.is_busy()
    and agent_term_after._state().awaiting_osc_turn
    and warm_stl_now:find("InkstoneDevBusy", 1, true) ~= nil
    and warm_stl_now:find("Dev新回复", 1, true) == nil,
    "warm send_feedback_all clears stale unread and enters awaiting_osc_turn (#174)")
  vim.wait(260, function() return false end)
  local warm_stl_late = sl_174.render()
  check(agent_term_after.is_busy()
    and not agent_term_after.has_unread_reply()
    and warm_stl_late:find("InkstoneDevBusy", 1, true) ~= nil
    and warm_stl_late:find("Dev新回复", 1, true) == nil,
    "warm OSC-7501 agy stays busy without premature '! Dev新回复' while waiting for working (#174)")
  safe_chansend(agent_term_after, "START_WORK\n")
  check(vim.wait(1500, function()
    return agent_term_after._state().osc_status == "working" and not agent_term_after._state().awaiting_osc_turn
  end, 15), "warm OSC-7501 working clears awaiting_osc_turn (#174)")
  vim.wait(180, function() return false end)
  check(agent_term_after.is_busy() and not agent_term_after.has_unread_reply(),
    "warm OSC-7501 remains busy without unread notify during working (#174)")
  safe_chansend(agent_term_after, "DONE\n")
  check(vim.wait(1500, function()
    return agent_term_after._state().osc_status == "done" and not agent_term_after.is_busy()
  end, 15) and agent_term_after.has_unread_reply(),
    "warm OSC-7501 done stops busy and notifies unread reply (#174)")

  -- 2. Cold-start agy -c -i via send_feedback_all: banner + stray idle do not notify; timeout only clears busy.
  agent_term_after.stop({ force = true })
  local ok_cold_174 = agent_term_after.send_feedback_all({
    { kind = "note", item = { id = 174, text = "cold boot check" } },
  })
  check(ok_cold_174 and agent_term_after.is_busy() and not agent_term_after.has_unread_reply(),
    "cold send_feedback_all starts busy with no unread notify (#174)")
  check(vim.wait(1500, function()
    local b = agent_term_after._state().buf
    return b and vim.api.nvim_buf_is_valid(b)
      and table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n"):find("BOOT_BANNER", 1, true) ~= nil
  end, 20), "cold mock agy printed boot banner (#174)")
  vim.wait(180, function() return false end)
  check(agent_term_after.is_busy() and not agent_term_after.has_unread_reply(),
    "cold agy boot banner pause > notify_idle_ms does not trigger '! Dev新回复' (#174)")
  safe_chansend(agent_term_after, "BOOT_IDLE\n")
  check(vim.wait(1500, function() return agent_term_after._state().osc_status == "idle" end, 15),
    "cold agy emitted stray boot OSC 7501 idle (#174)")
  check(agent_term_after.is_busy() and agent_term_after._state().awaiting_osc_turn and not agent_term_after.has_unread_reply(),
    "stray boot idle keeps awaiting_osc_turn and does not notify unread reply (#174)")

  -- Safety timeout stops spinner without firing false unread notification.
  vim.g.inkstone_dev_turn_start_timeout_ms = 120
  agent_term_after.stop({ force = true })
  agent_term_after.send_feedback_all({
    { kind = "note", item = { id = 174, text = "timeout check" } },
  })
  local timed_out = vim.wait(1000, function()
    return not agent_term_after.is_busy() and not agent_term_after._state().awaiting_osc_turn
  end, 20)
  check(timed_out and not agent_term_after.has_unread_reply(),
    "turn_start_timeout stops busy spinner without emitting false unread reply (#174)")

  -- 3. Non-OSC TUI (mock codex): echoed prompt before \r must not notify; actual reply after \r does.
  vim.g.inkstone_dev_cmd = mock_codex
  vim.g.inkstone_dev_submit_delay_ms = 40
  vim.g.inkstone_dev_notify_idle_ms = 100
  vim.g.inkstone_dev_turn_start_timeout_ms = 2000
  agent_term_after.stop({ force = true })
  local b_codex = agent_term_after.open({ mode = "new", enter = false })
  vim.wait(1000, function()
    return b_codex and vim.api.nvim_buf_is_valid(b_codex)
      and table.concat(vim.api.nvim_buf_get_lines(b_codex, 0, -1, false), "\n"):find("CODEX_READY", 1, true) ~= nil
      and _G._inkstone_agent_term_state.ready_for_input == true
  end, 20)
  agent_term_after.hide()
  local ok_codex = agent_term_after.send_text("CHECK_PROMPT", { background = true, enter = false })
  check(ok_codex and vim.wait(1000, function()
    return b_codex and vim.api.nvim_buf_is_valid(b_codex)
      and table.concat(vim.api.nvim_buf_get_lines(b_codex, 0, -1, false), "\n"):find("CHECK_PROMPT", 1, true) ~= nil
  end, 15), "non-OSC mock codex echoed prompt (#174)")
  vim.wait(280, function() return false end)
  check(not agent_term_after.has_unread_reply(),
    "non-OSC TUI echoed prompt alone does not trigger '! Dev新回复' (#174)")
  safe_chansend(agent_term_after, "REPLY_NOW\n")
  check(vim.wait(1200, function()
    return agent_term_after.has_unread_reply() and not agent_term_after.is_busy()
  end, 20), "non-OSC TUI actual reply after submit triggers unread notify (#174)")

  agent_term_after.stop({ force = true })
  vim.g.inkstone_dev_cmd = old_cmd
  vim.g.inkstone_dev_notify_idle_ms = old_idle
  vim.g.inkstone_dev_submit_delay_ms = old_submit
  vim.g.inkstone_dev_turn_start_timeout_ms = old_timeout
  vim.g.inkstone_dev_ready_fallback_ms = old_ready_fb
  vim.env.AGY_CLI_OSC7501 = old_osc
  vim.fn.delete(dir, "rf")
end

-- #175: real-PTY t-mode streaming after shrinking a tall block (<C-o> details) keeps input bar pinned to bottom row.
-- Cross-platform: uses Neovim's built-in jobstart(..., { term = true }) + pure Lua TUI mock (zero Python).
do
  local dir = helpers.tempdir()
  local inner_lua = vim.fs.joinpath(dir, "inner.lua")
  local tui_lua = vim.fs.joinpath(dir, "tui_mock.lua")
  local result_json = vim.fs.joinpath(dir, "result.json")
  local init_lua = vim.fs.joinpath(vim.fn.stdpath("config"), "init.lua")

  vim.fn.writefile(vim.split([=[
local uv = vim.uv
local inp = uv.new_tty(0, true)
if inp then pcall(function() inp:set_mode(1) end) end
for i = 0, 49 do io.write("HIST_" .. i .. "\r\n") end
local frames = { { "DETAIL", 20 }, { "SHORT", 8 }, { "STREAM1", 9 }, { "STREAM2", 10 } }
local frame = 1
local function draw()
  if frame > 1 then io.write("\r\27[" .. frames[frame-1][2] .. "A\27[J") end
  local prefix, count = unpack(frames[frame])
  for i = 0, count-1 do io.write(prefix .. "_" .. i .. "\r\n") end
  io.write("INPUT_BAR> ")
  io.flush()
end
draw()
assert(inp):read_start(function(err, ch)
  if err or not ch then os.exit(0) end
  if frame < #frames then
    if ch == ">" then
      frame = frame + 1
      draw()
    end
  else
    io.write(ch)
    io.flush()
  end
end)
uv.run()
]=], "\n"), tui_lua)

  local dev_cmd_lua = vim.inspect({ vim.v.progpath, "--headless", "--clean", "-u", "NONE", "-l", tui_lua })
  vim.fn.writefile(vim.split(string.format([=[
local at = require("inkstone.plugins.agent_term")
vim.g.inkstone_dev_cmd = %s

local b, w = at.open({ enter = true })
local out = {}
local function last_ne(buf)
  local tot = vim.api.nvim_buf_line_count(buf)
  local start = math.max(0, tot - 160)
  local lines = vim.api.nvim_buf_get_lines(buf, start, tot, false)
  for i = #lines, 1, -1 do
    if vim.trim(lines[i]) ~= "" then
      local ne = start + i
      return (tot - ne >= 2) and ne or tot
    end
  end
  return tot
end
local function bottom_row(win)
  local pos = vim.api.nvim_win_get_position(win)
  local wh = vim.api.nvim_win_get_height(win)
  local r = pos[1] + wh
  local c0 = pos[2] + 1
  local ww = vim.api.nvim_win_get_width(win)
  local chars = {}
  for c = c0, c0 + math.min(ww, 40) - 1 do
    chars[#chars + 1] = vim.fn.screenstring(r, c)
  end
  return vim.trim(table.concat(chars))
end
local function record(tag)
  local ne = last_ne(b)
  out[tag] = {
    mode = vim.fn.mode(1),
    ne = ne,
    wbot = vim.fn.line("w$", w),
    w0 = vim.fn.line("w0", w),
    bot = bottom_row(w),
    follow = at._state().follow,
  }
end

local function finish()
  vim.fn.writefile({ vim.json.encode(out) }, %q)
  at.stop({ force = true })
  vim.cmd("qa!")
end
-- Each frame stays visible until sampled. Never mistake the previous prompt for a new frame.
local stages = {
  { "T1_tall", "DETAIL_19" }, { "T2_shrink", "SHORT_7" },
  { "T3_stream1", "STREAM1_8" }, { "T4_stream2", "STREAM2_9" },
  { "T5_typed", "INPUT_BAR> hello" },
}
local function sample(i, deadline)
  local tag, marker = unpack(stages[i])
  local tail = vim.api.nvim_buf_get_lines(b, -41, -1, false)
  local seen = table.concat(tail, "\n"):find(marker, 1, true) ~= nil
  record(tag)
  local s = out[tag]
  if not seen or s.mode ~= "t" or s.wbot ~= s.ne or s.bot ~= (i == 5 and marker or "INPUT_BAR>") then
    if vim.uv.now() >= deadline then
      out.timeout = tag .. " waiting for " .. marker .. " (seen=" .. tostring(seen) .. ")"
      return finish()
    end
    return vim.defer_fn(function() sample(i, deadline) end, 20)
  end
  if i < 4 then
    vim.fn.chansend(at._state().job_id, ">")
  elseif i == 4 then
    vim.api.nvim_feedkeys("hello", "t", false)
  else
    vim.api.nvim_feedkeys(vim.keycode("<C-\\><C-n>"), "nx", false)
    return vim.defer_fn(function()
      vim.api.nvim_feedkeys("gg", "nx", false)
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b })
      record("T6_normal_gg")
      finish()
    end, 80)
  end
  vim.defer_fn(function() sample(i+1, vim.uv.now() + 1200) end, 20)
end
vim.defer_fn(function() sample(1, vim.uv.now() + 2000) end, 20)
]=], dev_cmd_lua, result_json), "\n"), inner_lua)

  vim.o.columns = 120
  vim.o.lines = 30
  local host_buf = vim.api.nvim_create_buf(false, true)
  local host_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(host_win, host_buf)
  local jid = vim.fn.jobstart({
    vim.v.progpath, "--cmd", "lua vim.g.inkstone_ai_auto = false; vim.g.inkstone_acp_cmd = { 'inkstone-test-disabled-acp' }",
    "-u", init_lua, "-S", inner_lua,
  }, { term = true })
  vim.wait(9000, function() return vim.fn.filereadable(result_json) == 1 end, 30)
  pcall(vim.fn.jobstop, jid)
  pcall(vim.fn.jobwait, { jid }, 500)
  local back_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(host_win, back_buf)
  pcall(vim.api.nvim_buf_delete, host_buf, { force = true })

  local ok_r, lines = pcall(vim.fn.readfile, result_json)
  local ok_j, data = false, nil
  if ok_r and type(lines) == "table" then
    ok_j, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  end
  check(ok_j and type(data) == "table", "real-PTY #175 harness produced result JSON")
  if ok_j and type(data) == "table" then
    check(not data.timeout, data.timeout or "real-PTY observed each distinct frame")
    for _, tag in ipairs({ "T1_tall", "T2_shrink", "T3_stream1", "T4_stream2" }) do
      local s = data[tag] or {}
      check(s.mode == "t" and s.wbot == s.ne and s.bot == "INPUT_BAR>",
        string.format("real-PTY %s keeps input bar pinned to bottom row (mode=%s w$=%s ne=%s bot=%q) (#175)",
          tag, tostring(s.mode), tostring(s.wbot), tostring(s.ne), tostring(s.bot)))
    end
    local s5 = data.T5_typed or {}
    check(s5.mode == "t" and s5.bot == "INPUT_BAR> hello",
      string.format("real-PTY T5_typed stays in t-mode without hit-enter (mode=%s bot=%q) (#175)",
        tostring(s5.mode), tostring(s5.bot)))
    local s6 = data.T6_normal_gg or {}
    check(s6.follow == false and s6.w0 == 1,
      string.format("real-PTY T6_normal_gg preserves manual scrollback (follow=%s w0=%s) (#175)",
        tostring(s6.follow), tostring(s6.w0)))
  end
  vim.fn.delete(dir, "rf")
end

-- Clean shutdown so no child process holds stdio open; force stop must return quickly (#51)
local t_stop0 = vim.uv.hrtime()
agent_term_after.stop({ force = true })
local stop_ms = (vim.uv.hrtime() - t_stop0) / 1e6
check(agent_term_after._state().job_id == nil and agent_term_after._state().win == nil and stop_ms < 150,
  string.format("stop({ force = true }) terminated drawer quickly (%.1fms)", stop_ms))

pcall(vim.fn.delete, tmp_echo_dir, "rf")
io.stdout:write("AGENT TERM OSC E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
