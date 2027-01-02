local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local acp = require("inkstone.plugins.acp")
local ai = require("inkstone.plugins.ai")
local quota = require("inkstone.plugins.ai_quota")
local lsp = require("inkstone.plugins.lsp")
local statusline = require("inkstone.plugins.statusline")

-- 0. Verify consolidated :AI command exists
check(vim.fn.exists(":AI") == 2, "consolidated :AI command registered")

-- 1. Pure parser tests
local parsed = ai._parse_findings('```json\n[{"line":3,"end_line":4,"severity":"error","category":"bug","title":"NPE","message":"可能为空","suggestion":"if x ~= nil then"}]\n```', 10)
check(#parsed == 1 and parsed[1].line == 3 and parsed[1].end_line == 4 and parsed[1].severity == vim.diagnostic.severity.ERROR and parsed[1].suggestion == "if x ~= nil then",
  "ai._parse_findings parses fenced JSON")
local clamped = ai._parse_findings('[{"line":99,"severity":"warn","title":"T","message":"M"}]', 5)
check(#clamped == 1 and clamped[1].line == 5 and clamped[1].end_line == 5, "ai._parse_findings clamps line numbers")
check(ai._extract_code_block("```c\nint x = 1;\n```") == "int x = 1;", "ai._extract_code_block extracts code")
local prose_parsed, prose_ok = ai._parse_findings('说明 [参考规范]：\n```json\n{"findings":[{"line":2,"severity":"warn","category":"perf","title":"W","message":"msg"}]}\n```', 10)
check(prose_ok and #prose_parsed == 1 and prose_parsed[1].title == "W", "ai._parse_findings handles prose [brackets] and wrapper object")
local empty_arr, empty_ok = ai._parse_findings("[]", 10)
check(empty_ok and #empty_arr == 0, "ai._parse_findings accepts empty []")
local bad_arr, bad_ok = ai._parse_findings("这不是 JSON 输出", 10)
check(not bad_ok and #bad_arr == 0, "ai._parse_findings reports unparseable text")
local sl_arr, sl_ok = ai._parse_findings("```json [] ```", 10)
check(sl_ok and #sl_arr == 0, "ai._parse_findings parses single-line fenced empty array")
local nl_raw = '[{"line":3,"end_line":4,"severity":"warn","category":"bug","title":"RawNL","message":"line1\nline2","suggestion":"if x then\n  return\nend"}]'
local nl_arr, nl_ok = ai._parse_findings(nl_raw, 10)
check(nl_ok and #nl_arr == 1 and nl_arr[1].suggestion == "if x then\n  return\nend",
  "ai._parse_findings escapes raw control chars inside JSON strings")
local obj_arr, obj_ok = ai._parse_findings('Result: {"line":4,"severity":"warn","category":"bug","title":"Single","message":"ok"}', 10)
check(obj_ok and #obj_arr == 1 and obj_arr[1].title == "Single" and obj_arr[1].line == 4,
  "ai._parse_findings parses single finding JSON object wrapped in prose")
local wrap_arr, wrap_ok = ai._parse_findings('{"issues":[{"line":2,"title":"Wrap","message":"m"}]}', 10)
check(wrap_ok and #wrap_arr == 1 and wrap_arr[1].title == "Wrap" and wrap_arr[1].line == 2,
  "ai._parse_findings parses wrapper object with 'issues' key")

-- 2. End-to-end mock ACP server test + spinner animation test
do
  local helpers = dofile(tests_dir .. "/test_helpers.lua")
  local path, dir = vim.env.PATH, helpers.tempdir()
  local sep = helpers.is_win and ";" or ":"
  local empty = helpers.tempdir()
  local saved_cmd = vim.g.inkstone_acp_cmd
  vim.env.PATH = empty
  vim.g.inkstone_acp_cmd = nil
  check(not acp.is_available() and vim.deep_equal(acp.status().cmd, { "agy", "acp", "--stdio" }),
    "no ACP installed defaults to agy without claiming availability")
  local ready = [=[
local req = vim.json.decode(io.read("*l"))
assert(req.method == "initialize")
io.write(vim.json.encode({ jsonrpc = "2.0", id = req.id, result = { protocolVersion = 1 } }) .. "\n")
io.flush()
]=]
  helpers.make_mock_cli(dir, "agy", 'assert(arg[1] == "acp" and arg[2] == "--stdio"); os.exit(1)')
  helpers.make_mock_cli(dir, "codex-acp", 'assert(#arg == 0)\n' .. ready .. [=[
assert(vim.json.decode(io.read("*l")).method == "session/new")
io.stderr:write("model listing failed: timed out (private-test-data)\n")
io.stderr:flush()
io.read("*a")
]=])
  helpers.make_mock_cli(dir, "dsh", 'assert(arg[1] == "--profile" and arg[2] == "acp")\n' .. ready .. 'io.read("*a")')
  vim.env.PATH = dir .. sep .. path
  check(acp.status().cmd[1] == "agy", "automatic ACP prefers agy")
  local models = acp.models
  acp.models = function() return { current = "gemini-4-neon-high" } end
  local now_s = os.time()
  ai._set_quota_cache_for_test({ state = "ready", groups = {
    { name = "Gemini Models", buckets = { { remaining_pct = 85 } } },
  } })
  local badge = ai.status_badge(0)
  local rendered = vim.api.nvim_eval_statusline(statusline.render(), { maxwidth = 90 })
  check(badge and badge.text == "AI(agy:neon-h:85%)" and rendered.str:find(badge.text, 1, true),
    "statusline shows selected backend, model and remaining quota before connecting")
  ai._set_quota_cache_for_test({ state = "ready", groups = {
    { name = "Gemini Models", buckets = { { remaining_pct = 85, reset_at = now_s + 2 * 3600 + 15 * 60 + 30 } } },
  } })
  badge = ai.status_badge(0)
  check(badge and badge.text == "AI(agy:neon-h:85%:2h15m)" and badge.quota_hl == "InkstoneAiQuota100",
    "statusline shows non-zero quota with reset countdown separated by colon (#177)")
  ai._set_quota_cache_for_test({ state = "ready", groups = {
    { name = "Gemini Models", buckets = { { remaining_pct = 0, reset_at = now_s + 2 * 3600 + 15 * 60 + 30 } } },
  } })
  badge = ai.status_badge(0)
  check(badge and badge.text == "AI(agy:neon-h:0%:2h15m)" and badge.quota_hl == "InkstoneAiQuotaLow",
    "statusline shows exhausted quota countdown with colon format and low highlight (#177)")
  acp.models = models
  ai._set_quota_cache_for_test({})
  local calls, errors = 0, 0
  local function connected(err)
    calls = calls + 1
    if err then errors = errors + 1 end
  end
  acp.ensure_ready(connected)
  local switched, busy
  acp.switch("dsh", function(bin, err) switched, busy = bin, err end)
  check(not switched and busy:find("正忙"), "switch refuses to interrupt pending initialization")
  acp.ensure_ready(connected)
  local connected_both = vim.wait(4000, function() return calls == 2 end)
  local status = acp.status()
  check(connected_both and errors == 0 and status.active_bin == "codex-acp" and status.state == "ready",
    ("failed agy handshake moves both waiters to one Codex ACP (calls=%d errors=%d state=%s bin=%s err=%s stderr=%s)")
      :format(calls, errors, status.state, tostring(status.active_bin), tostring(status.last_error), vim.inspect(status.stderr_tail)))
  check(ai.status_badge(0).text == "AI(codex)", "automatic failover labels Codex without unreported model or quota")
  ai.report_service_error({ code = -32800, message = "cancelled" })
  check(acp.status().state == "ready", "cancellation keeps the connected backend")
  ai.report_service_error({ message = "authentication failed" })
  check(vim.wait(2000, function() return acp.status().cmd[1] == "dsh" end),
    "authentication failure selects dsh after Codex")
  acp.ensure_ready(connected)
  check(vim.wait(3000, function() return calls == 3 end) and errors == 0 and acp.status().state == "ready",
    "DeepSeek Harness initializes its ACP profile")
  ai.report_service_error({ message = "quota exhausted" })
  check(vim.wait(2000, function() return acp.status().cmd[1] == "agy" end),
    "all automatic ACP candidates exhausted returns to agy")
  acp.stop({ force = true })
  local other = helpers.tempdir()
  local login = [=[
local line = io.read("*l")
if not line then return end -- probe cancelled before initialization
local req = vim.json.decode(line)
io.write(vim.json.encode({ jsonrpc = "2.0", id = req.id, result = { protocolVersion = 1 } }) .. "\n")
io.flush()
line = io.read("*l")
if not line then return end
req = vim.json.decode(line)
assert(req.method == "session/new")
if arg[1] == "--profile" then vim.uv.sleep(tonumber(vim.env.INKSTONE_MOCK_DSH_DELAY_MS) or 120) end -- delayed model discovery
local reply = { jsonrpc = "2.0", id = req.id }
if arg[1] == "acp" then
  reply.error = { code = -32000, message = "login required" }
else
  reply.result = { sessionId = "codex-test-session" }
  if arg[1] == "--profile" then
    reply.result.configOptions = {
      { id = "model", category = "model", currentValue = '["deepseek-account","deepseek-flash"]',
        options = { { value = '["deepseek-account","deepseek-flash"]', name = "DeepSeek Flash" } } },
    }
  end
end
io.write(vim.json.encode(reply) .. "\n")
io.flush()
while arg[1] == "--profile" do
  local line = io.read("*l")
  if not line then return end
  local next_req = vim.json.decode(line)
  if next_req.method == "session/prompt" then
    local p = next_req.params
    if p.prompt[1].text == "active chat" then return io.read("*a") end
    assert(p.prompt[1].text:find("DSH_READY") and p.prompt[1].text:find("修复切换"))
    io.write(vim.json.encode({ jsonrpc = "2.0", method = "session/update", params = {
      sessionId = p.sessionId, update = { sessionUpdate = "agent_message_chunk", content = { type = "text", text = "目标：修复切换\n进展：验证中" } },
    } }) .. "\n")
    io.write(vim.json.encode({ jsonrpc = "2.0", id = next_req.id, result = { stopReason = "end_turn" } }) .. "\n")
  else
    assert(next_req.method == "session/new")
    io.write(vim.json.encode({ jsonrpc = "2.0", id = next_req.id, result = { sessionId = "still-live" } }) .. "\n")
  end
  io.flush()
end
io.read("*a")
]=]
  local agy_usage = [=[
if arg[1] == "usage" and arg[2] == "--json" then
  local fail_once = vim.env.INKSTONE_MOCK_AGY_FAIL_ONCE
  if fail_once and fail_once ~= "" and vim.fn.filereadable(fail_once) == 0 then
    vim.fn.writefile({ "1" }, fail_once)
    os.exit(1)
  end
  local delay = tonumber(vim.env.INKSTONE_MOCK_AGY_USAGE_DELAY_MS)
  if delay and delay > 0 then vim.uv.sleep(delay) end
  local pct = tonumber(vim.env.INKSTONE_MOCK_AGY_PCT) or 0.72
  local reset = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + 7260)
  io.write(vim.json.encode({ status = "SUCCESS", command = { data = { groups = {
    { name = "Gemini Models", buckets = { { window = "5h", remaining_fraction = pct, reset_time = reset } } },
  } } } }) .. "\n")
  io.flush()
  return
end
]=]
  local codex_limits = [=[
if arg[1] == "app-server" then
  local function send(obj) io.write(vim.json.encode(obj) .. "\n"); io.flush() end
  local init = vim.json.decode(io.read("*l"))
  send({ id = init.id, result = vim.empty_dict() })
  assert(vim.json.decode(io.read("*l")).method == "initialized")
  local req = vim.json.decode(io.read("*l"))
  assert(req.method == "account/rateLimits/read")
  if vim.env.INKSTONE_MOCK_CODEX_QUOTA == "error" then
    send({ id = req.id, error = { message = "login required" } })
  elseif vim.env.INKSTONE_MOCK_CODEX_QUOTA == "timeout" then
    vim.uv.sleep(3000)
  else
    send({ id = req.id, result = { rateLimits = { limitId = "codex",
      primary = { usedPercent = vim.env.INKSTONE_MOCK_CODEX_QUOTA == "empty" and 100 or 35, windowDurationMins = 300, resetsAt = os.time() + 3720 } } } })
  end
  io.read("*a")
  return
end
]=]
  local function tui(name)
    return helpers.pty_io_preamble() .. ([=[
-- CONOUT$ decodes narrow writes using the console's output code page.
if vim.fn.has("win32") == 1 then
  assert(os.execute("chcp 65001 >nul") == 0, "cannot enable UTF-8 in mock Dev console")
end
pty_write("任务：修复切换\n进度：验证中\n%s_READY\n")
while pty_readline() do end
]=]):format(name)
  end
  helpers.make_mock_cli(other, "dsh", login)
  helpers.make_mock_cli(other, "dsh-tui", tui("DSH"))
  helpers.make_mock_cli(other, "codex", codex_limits .. tui("CODEX"))
  helpers.make_mock_cli(other, "agy", agy_usage .. login)
  helpers.make_mock_cli(other, "codex-acp", login)
  helpers.make_mock_cli(dir, "codex", codex_limits .. tui("CODEX"))
  vim.env.PATH = other .. sep .. path
  local sid
  acp.new_session(other, function(_, id) sid = id end, { skip_mcp = true })
  check(vim.wait(4000, function() return sid == "codex-test-session" end)
    and acp.status().active_bin == "codex-acp", "first session login failure retries before prompt dispatch")
  local backend = require("inkstone.plugins.ai_backend")
  local saved_notify, notice, level = vim.notify
  vim.notify = function(msg, severity) notice, level = msg, severity end
  check(vim.tbl_contains(vim.fn.getcompletion("AI switch c", "cmdline"), "codex"), "AI switch completes service names")
  local function finished()
    return vim.wait(4000, function() return not acp.switch_target() end)
  end
  -- Observe the actual deadlines without spending 30 seconds in the suite.
  local defer, deadlines = vim.defer_fn, {}
  local inherited, jobstart = vim.env.NODE_OPTIONS, vim.fn.jobstart
  local child_options, detached = {}, {}
  vim.env.NODE_OPTIONS = "--no-warnings"
  vim.fn.jobstart = function(cmd, opts)
    detached[#detached + 1] = opts.detach == true
    child_options[#child_options + 1] = opts.env and opts.env.NODE_OPTIONS or vim.env.NODE_OPTIONS
    return jobstart(cmd, opts)
  end
  vim.defer_fn = function(fn, ms)
    if ms >= 10000 then deadlines[#deadlines + 1] = ms end
    return defer(fn, ms)
  end
  vim.cmd("AI switch dsh")
  local cancel_probe = acp.probe_service("dsh", function() end)
  local expected = require("inkstone.core.platform").is_linux and "--no-warnings --report-exclude-network" or "--no-warnings"
  check(vim.env.NODE_OPTIONS == "--no-warnings" and vim.deep_equal(child_options, { expected, expected }),
    "#190 F2: dsh switch and probe skip Linux report networking only in their own environment")
  vim.fn.jobstart, vim.env.NODE_OPTIONS = jobstart, inherited
  vim.defer_fn = defer
  cancel_probe()
  check(vim.deep_equal(detached, { not helpers.is_win, false }),
    "only a persistent Unix ACP job detaches from the terminal")
  check(vim.deep_equal(deadlines, { 45000, 45000 }), "#181: dsh menu and switch allow two 20s catalog waits")
  local argv = backend.choose("acp", nil, "dsh")
  local patch = table.concat(vim.fn.readfile(argv[5]), "\n")
  check(argv[4] == "--patch" and patch:find("id: llm-deepseek\n  config:\n    modelsTimeoutMs: 20000", 1, true)
    and patch:find("id: llm-deepseek-account\n  config:\n    modelsTimeoutMs: 20000", 1, true),
    "#181: built-in ACP command overlays both catalog timeouts")
  check(acp.switch_target() == "dsh" and finished(), "switch returns while the candidate is still being checked")
  local live = acp.status().job_id
  check(ai.status_badge(0).text == "AI(dsh:flash)",
    "#181: DSh validates session/new and captures configOptions before promotion")
  check(live and acp.status().active_bin == "dsh" and acp.status().mode == "dsh"
    and vim.deep_equal(backend.choose("dev"), { "dsh-tui" }),
    "manual switch promotes checked ACP after validation and selects dsh-tui for next Dev")
  local function restored_mode()
    return dofile(tests_dir .. "/../lua/inkstone/plugins/ai_backend.lua").mode()
  end
  local restart = helpers.write_lua_cmd(other, "reopen_backend", [[
vim.opt.runtimepath:prepend(arg[1])
local backend = require("inkstone.plugins.ai_backend")
assert(backend.mode() == "dsh" and backend.choose("dev")[1] == "dsh-tui")
]], { vim.fs.normalize(tests_dir .. "/..") })
  check(vim.system(restart):wait(4000).code == 0, "a separate Neovim restores the saved service and Dev profile")
  local picker = require("inkstone.plugins.picker")
  vim.cmd("AI switch")
  local menu = picker._active()
  local function rows()
    return vim.api.nvim_buf_get_lines(menu.results_buf, 0, -1, false)
  end
  check(rows()[1]:find("检查中") and ai.is_analyse_busy(), "switch menu opens immediately with live probes")
  check(vim.api.nvim_win_get_cursor(menu.results_win)[1] == 3 and rows()[3]:find("^▸ ●  3%. dsh"),
    "switch menu starts on the current service with Chat cursor and active markers")
  vim.api.nvim_win_set_cursor(menu.results_win, { 2, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buf = menu.results_buf })
  check(vim.wait(4000, function() return not ai.is_analyse_busy() end)
    and rows()[1]:find("agy +不可用 +<?%d+ ms +额度 72%% %(") and rows()[2]:find("codex +可用 +<?%d+ ms +额度 65%% %(")
    and rows()[3]:find("^  ●  3%. dsh +可用 +<?%d+ ms +额度 无适配") and rows()[4]:find("自动选择")
    and rows()[2]:find("^▸    2%. codex") and vim.api.nvim_win_get_cursor(menu.results_win)[1] == 2 and acp.status().job_id == live,
    "switch menu renders ACP round trips and remaining quotas without changing selection or active job (#178)")
  check(rows()[3]:find("延时为冷启动", 1, true),
    "#190 dsh labels a cold-only RTT when session close is unavailable")
  local function display_col(line, needle)
    local b = line:find(needle, 1, true)
    if not b then return nil end
    return vim.fn.strdisplaywidth(line:sub(1, b - 1))
  end
  local menu_lines = rows()
  local qcol1, qcol2, qcol3 = display_col(menu_lines[1], "额度"), display_col(menu_lines[2], "额度"), display_col(menu_lines[3], "额度")
  check(qcol1 and qcol1 == qcol2 and qcol2 == qcol3,
    "#182: switch menu aligns service, status, latency, quota and detail columns")
  picker.close()
  vim.env.INKSTONE_MOCK_CODEX_QUOTA = "empty"
  vim.cmd("AI switch")
  menu = picker._active()
  check(vim.wait(4000, function() return not ai.is_analyse_busy() end)
    and rows()[2]:find("codex +已耗尽 +<?%d+ ms +额度 0%%")
    and vim.wo[menu.results_win].winhighlight:find("FloatTitle:InkstonePickerPrompt", 1, true)
    and vim.iter(vim.api.nvim_buf_get_extmarks(menu.results_buf, -1, {1, 0}, {1, -1}, { details = true }))
      :any(function(mark) return mark[4].hl_group == "Title" end),
    "#182 F1: zero Codex quota overrides handshake success and refresh preserves titles")
  vim.env.INKSTONE_MOCK_CODEX_QUOTA = nil
  picker.close()
  vim.wait(100, function() return not vim.api.nvim_win_is_valid(menu.results_win) end)
  vim.env.PATH = dir .. sep .. path
  vim.cmd("AI switch")
  picker.close()
  check(vim.wait(1000, function() return not ai.is_analyse_busy() end) and acp.status().job_id == live,
    "closing switch menu cancels pending probes without switching")
  local previous_timeout = vim.g.inkstone_acp_request_timeout_ms
  vim.g.inkstone_acp_request_timeout_ms = 150
  vim.cmd("AI switch")
  menu = picker._active()
  check(vim.wait(2000, function() return not ai.is_analyse_busy() end)
    and rows()[2]:find("超时 +%-%- +额度 .- +codex%-acp 等待") and acp.status().job_id == live,
    "timeout in switch menu clears spinner and has no round-trip sample")
  picker.close()
  vim.g.inkstone_acp_request_timeout_ms = previous_timeout
  vim.env.PATH = empty
  vim.cmd("AI switch")
  menu = picker._active()
  check(rows()[1]:find("未找到 +%-%-") and rows()[2]:find("PATH: codex-acp", 1, true)
    and rows()[3]:find("PATH: dsh", 1, true) and not ai.is_analyse_busy(),
    "switch menu immediately reports missing adapters without fabricated latency")
  picker.close()
  vim.env.PATH = other .. sep .. path
  vim.cmd("AI switch agy")
  check(finished() and level == vim.log.levels.ERROR and notice:find("切换失败") and notice:find("login required")
    and acp.status().job_id == live and acp.status().mode == "dsh" and not acp.failover(),
    "failed authentication reports failure and leaves the live pinned service untouched")
  -- #178: Pinned switch to a healthy ACP with 0% remaining quota must be rejected;
  -- auto switch skips exhausted agy and picks codex with pre-populated quota cache.
  do
    local qdir = helpers.tempdir()
    helpers.make_mock_cli(qdir, "agy", agy_usage .. ready .. [=[
local sreq = vim.json.decode(io.read("*l"))
assert(sreq.method == "session/new")
io.write(vim.json.encode({ jsonrpc = "2.0", id = sreq.id, result = { sessionId = "agy-q-sess", models = { currentModelId = "gemini-4-neon-high", availableModels = { { modelId = "gemini-4-neon-high", name = "Neon" } } } } }) .. "\n")
io.flush()
io.read("*a")
]=])
    helpers.make_mock_cli(qdir, "codex-acp", ready .. [=[
local sreq = vim.json.decode(io.read("*l"))
assert(sreq.method == "session/new")
io.write(vim.json.encode({ jsonrpc = "2.0", id = sreq.id, result = { sessionId = "codex-q-sess" } }) .. "\n")
io.flush()
io.read("*a")
]=])
    helpers.make_mock_cli(qdir, "codex", codex_limits .. tui("CODEX"))
    vim.env.INKSTONE_MOCK_AGY_PCT = "0"
    vim.env.PATH = qdir .. sep .. path
    notice, level = nil, nil
    vim.cmd("AI switch agy")
    check(finished() and level == vim.log.levels.ERROR and notice:find("0%%") and notice:find("后恢复")
      and acp.status().job_id == live and acp.status().mode == "dsh",
      "pinned switch refuses 0% quota backend with countdown and keeps active service (#178)")
    notice, level = nil, nil
    vim.cmd("AI switch auto")
    check(finished() and acp.status().mode == "auto" and acp.status().active_bin == "codex-acp"
      and ai.active_quota_pct() == 65,
      "auto switch skips 0% quota agy and promotes codex with cached quota (#178)")
    vim.env.INKSTONE_MOCK_CODEX_QUOTA = "error"
    vim.cmd("AI switch codex")
    check(finished() and acp.status().mode == "codex" and acp.status().active_bin == "codex-acp",
      "independent quota query error does not block healthy codex ACP switch (#178)")
    vim.env.INKSTONE_MOCK_CODEX_QUOTA = nil
    vim.env.INKSTONE_MOCK_AGY_PCT = nil
    vim.env.PATH = other .. sep .. path
    vim.cmd("AI switch dsh")
    finished()
    live = acp.status().job_id
  end
  local timeout = vim.g.inkstone_acp_request_timeout_ms
  vim.env.PATH = dir .. sep .. path
  vim.cmd("AI switch codex")
  check(ai.status_badge(0) == nil, "switch hides the regular AI status badge")
  local frames = {}
  local before = vim.api.nvim_get_current_line()
  vim.cmd("normal! Atest")
  check(acp.switch_target() == "codex" and vim.api.nvim_get_current_line() == before .. "test",
    "buffer editing remains responsive during a pending switch")
  vim.api.nvim_set_current_line(before)
  check(vim.wait(1000, function()
    local frame = statusline.render():match("%%#InkstoneAnalyseBusy# (.- AI:switch codex) ")
    if frame then frames[frame] = true end
    return vim.tbl_count(frames) >= 2
  end, 20), "switch spinner advances and names the target service")
  vim.cmd("AI cancel")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
  check(acp.switch_target() == "codex", "AI cancel defaults to keeping the pending switch")
  vim.cmd("AI cancel")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(ai.status_badge(0) ~= nil and not acp.is_busy() and not statusline._spinner_running() and acp.status().job_id == live
    and notice:find("已取消"), "cancel stops the switch spinner and keeps the active service")
  vim.g.inkstone_acp_request_timeout_ms = 600
  vim.cmd("AI switch codex")
  check(finished() and notice:find("超时") and notice:find("codex") and notice:find("session/new")
    and notice:find("initialize %d+ ms") and notice:find("session/new %d+ ms")
    and notice:find("模型列表") and not notice:find("private%-test%-data")
    and acp.status().job_id == live and not acp.is_busy(),
    "timeout reports stage, timings and safe backend diagnostics without replacing active job")
  vim.g.inkstone_acp_request_timeout_ms = timeout
  local continued
  acp.new_session(other, function(_, id) continued = id end, { skip_mcp = true })
  check(vim.wait(2000, function() return continued == "still-live" end),
    "original ACP still answers new requests after a switch timeout")
  vim.env.PATH = empty
  vim.cmd("AI switch codex")
  check(notice:find("找不到 codex%-acp") and acp.status().job_id == live, "missing adapter preserves existing job")
  vim.env.PATH = other .. sep .. path
  vim.cmd("AI switch codex")
  check(finished() and acp.status().mode == "codex" and acp.status().active_bin == "codex-acp", "manual Codex uses ACP adapter")
  local dev = require("inkstone.plugins.agent_term")
  local origin = vim.api.nvim_get_current_win()
  dev.open({ mode = "new", enter = false, cwd = other })
  local function ready(label)
    local started = vim.wait(4000, function()
      local st = dev._state()
      return st.buf and vim.tbl_contains(vim.api.nvim_buf_get_lines(st.buf, 0, -1, false), label) and not st.busy
    end, 20)
    if started then
      local lines = vim.api.nvim_buf_get_lines(dev._state().buf, 0, -1, false)
      local intact = vim.tbl_contains(lines, "任务：修复切换") and vim.tbl_contains(lines, "进度：验证中")
      check(intact, label .. " preserves UTF-8 handoff text" .. (intact and "" or " got " .. vim.inspect(lines)))
    end
    return started
  end
  check(ready("CODEX_READY"), "opens Codex drawer before changing service")
  local initial = dev._state()
  local select_ui, choice = vim.ui.select, 1
  vim.ui.select = function(items, _, cb) cb(items[choice], choice) end
  local input, review, accept = vim.ui.input
  vim.ui.input = function(opts, cb) review, accept = opts, cb end
  local original_dev_cmd = vim.g.inkstone_dev_cmd
  vim.g.inkstone_dev_cmd = { "inkstone-test-missing-dev" }
  vim.cmd("AI switch auto")
  check(finished() and notice:find("找不到 Dev") and dev._state().job_id == initial.job_id
    and acp.status().mode == "codex" and restored_mode() == "codex",
    "unavailable Dev command prevents a partial switch and leaves saved mode intact")
  vim.g.inkstone_dev_cmd = original_dev_cmd
  vim.cmd("AI switch agy")
  check(finished() and dev._state().job_id == initial.job_id and restored_mode() == "codex",
    "failed service switch leaves drawer and saved choice intact")
  vim.cmd("AI switch dsh")
  check(finished() and ready("DSH_READY") and dev._state().win == initial.win and dev._state().cwd == initial.cwd
    and vim.api.nvim_get_current_win() == origin, "service switch updates live Dev in place without stealing focus")
  check(review and review.multiline and review.allow_insert == false and review.start_insert == false
    and review.width and review.width >= math.min(math.max(84, math.floor(vim.o.columns * 0.8)), math.max(40, vim.o.columns - 8))
    and review.height and review.height >= math.min(math.max(8, vim.o.lines - 6), math.floor(vim.o.lines * 0.75))
    and review.default:find("修复切换") and review.default:find("验证中")
    and not review.default:find("╭", 1, true) and not review.default:find("│", 1, true),
    "switch offers sanitized enlarged Dev context locked to normal/visual mode (#180 #F1)")
  local dsh_job, dsh_acp = dev._state().job_id, acp.status().job_id
  notice = nil
  vim.cmd("AI switch dsh")
  check(not acp.switch_target() and notice and level ~= vim.log.levels.ERROR
    and acp.status().job_id == dsh_acp and dev._state().job_id == dsh_job,
    "selecting the current service succeeds immediately without replacing ACP or Dev")
  local stale = accept
  review, accept = nil, nil
  dev.hide()
  choice = 2
  vim.cmd("AI switch codex")
  check(not review and ai.is_handoff_busy() and acp.status().job_id == dsh_acp,
    "#180: choosing source summary directly starts the request")
  vim.cmd("AI cancel")
  vim.api.nvim_feedkeys("2", "mx", false)
  check(vim.wait(2000, function() return not acp.is_busy() end) and acp.status().job_id == dsh_acp
    and not ai.is_handoff_busy(), "#180: cancellation discards late session creation")
  vim.cmd("AI switch codex")
  review, accept = nil, nil
  check(vim.wait(3000, function() return not ai.is_handoff_busy() end), "#180: summary completes")
  vim.ui.select = select_ui
  check(finished() and dev._state().job_id == initial.job_id and not dev._state().win,
    "hidden Dev restores the original provider PTY without opening a split")
  vim.ui.input = input
  check(vim.wait(1000, function() return review ~= nil end) and review.default == "目标：修复切换\n\n进展：验证中", "#180: review formatted source summary before drafting")
  local sends, send = {}, vim.fn.chansend
  vim.fn.chansend = function(id, msg)
    if id ~= initial.job_id then return send(id, msg) end
    sends[#sends + 1] = msg
    return #msg
  end
  if stale then stale("stale") end
  if accept then accept("已检查\n继续测试\027\r") end
  vim.wait(2500, function() return #sends > 0 end)
  vim.wait(350, function() return #sends > 1 end)
  vim.fn.chansend = send
  check(#sends == 1 and sends[1]:find("已检查") and sends[1]:find("继续测试")
    and not sends[1]:find("%c") and not sends[1]:find("DSH_READY"),
    "only reviewed text reaches the selected job without terminal controls or automatic submit")
  vim.ui.select = function(items, _, cb) cb(items[2], 2) end
  vim.ui.input = function(opts, cb) review, accept = opts, cb end
  local new_session = acp.new_session
  acp.new_session = function(_, cb, opts)
    check(opts.isolated, "#180: never forward a summary request on automatic failover")
    cb({ message = "unavailable" })
  end
  vim.cmd("AI switch dsh")
  acp.new_session = new_session
  check(finished() and vim.wait(1500, function() return review and review.default and review.default:find("CODEX_READY") end),
    "#180: failed summary previews the local excerpt without submitting")
  review, accept = nil, nil
  vim.ui.select = function(_, _, cb) cb(nil, nil) end
  vim.cmd("AI switch codex")
  check(not acp.switch_target() and dev._state().job_id == dsh_job and acp.status().mode == "dsh",
    "#189: cancelling the handoff menu keeps the source service")
  local summary, sent = false, false
  local send_text = dev.send_text
  dev.send_text = function() sent = true end
  acp.new_session = function(...) summary = true; return new_session(...) end
  vim.ui.select = function(items, _, cb)
    local index = vim.fn.index(items, "不交接工作") + 1
    check(index > 0 and items[1] == "本地整理", "#189: skip is distinct from the default local handoff")
    cb(items[index], index)
  end
  vim.cmd("AI switch codex")
  check(finished() and acp.status().mode == "codex" and dev._state().job_id == initial.job_id,
    "#189: skip switches both ACP and Dev")
  local drained = false
  vim.schedule(function() drained = true end)
  vim.wait(500, function() return drained end)
  check(drained and not review and not summary and not sent and not ai.is_handoff_busy(),
    "#189: no summary, draft preview or terminal input after skip")
  acp.new_session, dev.send_text = new_session, send_text
  vim.ui.select, vim.ui.input = select_ui, input
  dev.stop()
  check(vim.fn.jobwait({ dsh_job }, 2000)[1] ~= -1, "stopping Dev also releases inactive terminals")
  vim.cmd("AI switch auto")
  check(finished() and restored_mode() == "auto" and acp.status().mode == "auto" and acp.status().active_bin == "codex-acp" and backend.choose("dev")[1] == "codex",
    "auto validates candidates in order and skips quota-blocked agy for Dev selection (#178)")
  local auto_job = acp.status().job_id
  vim.cmd("AI switch auto")
  check(not acp.switch_target() and acp.status().job_id == auto_job,
    "reselecting auto keeps the current live provider")
  vim.cmd("AI switch")
  menu = picker._active()
  check(rows()[4]:find("^▸ ●  4%. auto") and vim.api.nvim_win_get_cursor(menu.results_win)[1] == 4,
    "automatic mode stays visibly selected even when Codex is the active process")
  picker.close()
  vim.wait(1000, function() return not ai.is_analyse_busy() end)
  -- #181: warm session RTT & cold-start model-listing fallback detail, plus background preemption on switch
  local warm_dir = helpers.tempdir()
  local warm_probe = [=[
local req = vim.json.decode(io.read("*l"))
assert(req.method == "initialize")
if fallback then
  io.stderr:write("[llm-deepseek-api-key] model listing from private-test-data failed (LlmError: DeepSeek model listing request timed out after 20000 ms); using the bundled catalog\n")
  io.stderr:flush()
  vim.uv.sleep(180)
end
io.write(vim.json.encode({ jsonrpc = "2.0", id = req.id, result = {
  protocolVersion = 1,
  agentCapabilities = { sessionCapabilities = { close = vim.empty_dict() } },
} }) .. "\n")
io.flush()
local count = 0
while true do
  local line = io.read("*l")
  if not line then return end
  local msg = vim.json.decode(line)
  if msg.method == "session/new" then
    count = count + 1
    if count == 1 and fallback then
      io.stderr:write("[llm-deepseek-account] model listing from https://api.deepseek.com/models failed (LlmError: DeepSeek model listing request timed out after 20000 ms); using the bundled catalog\n")
      io.stderr:flush()
      vim.uv.sleep(30)
    end
    io.write(vim.json.encode({ jsonrpc = "2.0", id = msg.id, result = {
      sessionId = "warm-s-" .. count,
      configOptions = {
        { id = "model", category = "model", currentValue = '["deepseek-account","deepseek-flash"]' },
      },
    } }) .. "\n")
    io.flush()
  end
end
]=]
  helpers.make_mock_cli(warm_dir, "dsh", "local fallback = true\n" .. warm_probe)
  vim.env.PATH = warm_dir .. sep .. other .. sep .. path
  local wp_status, wp_ms, wp_detail
  acp.probe_service("dsh", function(st, ms, detail)
    wp_status, wp_ms, wp_detail = st, ms, detail
  end)
  check(vim.wait(4000, function() return wp_status ~= nil end)
    and wp_status == "可用"
    and wp_ms and wp_ms < 80
    and wp_detail and wp_detail:find("冷启动", 1, true) and wp_detail:find("模型列表超时已回退", 1, true),
    string.format("probe_service reports warm session RTT and cold-start fallback detail (#181) (st=%s ms=%s detail=%s)",
      tostring(wp_status), tostring(wp_ms), tostring(wp_detail)))
  local cold = wp_detail and (tonumber(wp_detail:match("冷启动 (%d+) ms")) or
    (tonumber(wp_detail:match("冷启动 ([%d.]+)s")) or 0) * 1000)
  check(cold and cold >= 200 and wp_detail:find("API Key", 1, true) and wp_detail:find("账号", 1, true)
    and not wp_detail:find("private-test-data", 1, true),
    "#190 F1: dsh cold time includes initialize and keeps both timeout routes without raw stderr")
  local fast_dir = helpers.tempdir()
  helpers.make_mock_cli(fast_dir, "dsh", "local fallback = false\n" .. warm_probe)
  vim.env.PATH = fast_dir .. sep .. other .. sep .. path
  vim.cmd("AI switch")
  menu = picker._active()
  check(vim.wait(4000, function() return not ai.is_analyse_busy() end)
    and rows()[3]:find("dsh +可用 +<?%d+ ms +额度 无适配 +冷启动 <?%d+ ms")
    and not rows()[3]:find("回退"), "#190 fast dsh shows both warm and cold RTT without a catalog warning")
  picker.close()
  vim.env.PATH = other .. sep .. path
  -- Preempt background turn during manual :AI switch dsh
  local bg_done, bg_err, bg_res = false, nil, nil
  acp.prompt("codex-test-session", "slow bg l1", {
    background = true,
    label = "自动代码分析",
    on_done = function(perr, _, res)
      bg_done, bg_err, bg_res = true, perr, res
    end,
  })
  notice = nil
  vim.cmd("AI switch dsh")
  check(finished()
    and acp.status().mode == "dsh"
    and acp.status().active_bin == "dsh"
    and bg_done and bg_err == nil and type(bg_res) == "table" and bg_res.stopReason == "cancelled",
    "manual switch preempts background auto-analysis without ACP busy error (#181)")
  -- Block and explain when foreground Chat turn is active
  local fg_live = acp.status().job_id
  local fg_sid
  acp.new_session(other, function(_, id) fg_sid = id end, { skip_mcp = true })
  check(vim.wait(2000, function() return fg_sid ~= nil end), "created session for foreground busy check (#181)")
  acp.prompt(fg_sid, "active chat", {
    label = "AI Chat",
    on_done = function() end,
  })
  notice = nil
  vim.cmd("AI switch codex")
  check(not acp.switch_target()
    and notice and notice:find("正忙", 1, true) and notice:find("AI Chat", 1, true) and notice:find(":AI cancel", 1, true)
    and acp.status().job_id == fg_live,
    "manual switch refuses foreground task with task label and :AI cancel hint (#181)")
  acp.cancel(fg_sid)
  acp.stop({ force = true })
  -- Suppress background auto-L1 dispatch while switch is pending
  vim.env.PATH = dir .. sep .. path
  local sup_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(sup_buf, 0, -1, false, { "local x = 1" })
  vim.bo[sup_buf].filetype = "lua"
  vim.cmd("AI switch codex")
  check(acp.switch_target() == "codex", "started slow switch for auto-L1 suppression (#181)")
  local orig_ns, orig_pr = acp.new_session, acp.prompt
  local dispatched = false
  acp.new_session = function(...) dispatched = true; return orig_ns(...) end
  acp.prompt = function(...) dispatched = true; return orig_pr(...) end
  ai.analyze(sup_buf, { manual = false, force = true })
  acp.new_session, acp.prompt = orig_ns, orig_pr
  check(not dispatched, "auto-L1 analysis is suppressed while switch is pending (#181)")
  vim.cmd("AI cancel")
  vim.api.nvim_feedkeys("2", "mx", false)
  pcall(vim.api.nvim_buf_delete, sup_buf, { force = true })
  -- #182: agy quota timeout extension, auto retry, and separate menu spinners
  local prev_quota_timeout = vim.g.inkstone_ai_quota_timeout_ms
  local prev_req_timeout = vim.g.inkstone_acp_request_timeout_ms
  local fail_marker = helpers.tempdir() .. "/agy_usage_failed_once"
  vim.env.PATH = other .. sep .. path
  vim.env.INKSTONE_MOCK_AGY_USAGE_DELAY_MS = "420"
  vim.env.INKSTONE_MOCK_AGY_FAIL_ONCE = fail_marker
  vim.env.INKSTONE_MOCK_DSH_DELAY_MS = "420"
  vim.g.inkstone_acp_request_timeout_ms = 150
  vim.g.inkstone_ai_quota_timeout_ms = 2000
  vim.cmd("AI switch")
  menu = picker._active()
  local retry_ok = vim.wait(4000, function()
    return (rows()[1] or ""):find("额度 72%", 1, true) ~= nil
      and vim.fn.filereadable(fail_marker) == 1
  end, 25)
  check(retry_ok, "#182: agy quota uses its own extended timeout and retries once after failure")
  picker.close()
  vim.wait(300, function() return not vim.api.nvim_win_is_valid(menu.results_win) end)
  vim.env.INKSTONE_MOCK_AGY_FAIL_ONCE = nil
  vim.env.INKSTONE_MOCK_AGY_USAGE_DELAY_MS = "600"
  vim.env.INKSTONE_MOCK_DSH_DELAY_MS = "600"
  vim.g.inkstone_acp_request_timeout_ms = nil
  vim.g.inkstone_ai_quota_timeout_ms = nil
  vim.cmd("AI switch")
  menu = picker._active()
  local function muted(row)
    local line = rows()[row]
    local parts = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(menu.results_buf, -1, {row-1, 0}, {row-1, -1}, { details = true })) do
      if mark[4].hl_group == "Comment" then parts[#parts+1] = line:sub(mark[3]+1, mark[4].end_col) end
    end
    return table.concat(parts)
  end
  local seen_probe, seen_quota = {}, {}
  local got_probe_anim, got_quota_anim = false, false
  vim.wait(2500, function()
    local lines = rows()
    local r3, r1 = lines[3] or "", lines[1] or ""
    local pg = r3:match("([^ ]+) 探测")
    if pg then
      seen_probe[pg] = true
      got_probe_anim = vim.tbl_count(seen_probe) >= 2
    end
    local qg = r1:match("额度 ([^ ]+) 查询")
    if qg then
      seen_quota[qg] = true
      got_quota_anim = vim.tbl_count(seen_quota) >= 2
    end
    return got_probe_anim and got_quota_anim
  end, 30)
  check(muted(3):find("探测") and muted(1):find("查询") and not muted(3):find("无适配"),
    "#182: only pending cells are dimmed after animation refresh")
  check(vim.wait(3500, function() return not ai.is_analyse_busy() end) and muted(1) == "" and muted(3) == "",
    "#182: completed rows restore normal text")
  check(got_probe_anim and got_quota_anim,
    "#182: switch menu animates pending probe latency and quota query separately")
  picker.close()
  vim.wait(1000, function() return not ai.is_analyse_busy() end)
  vim.env.INKSTONE_MOCK_AGY_USAGE_DELAY_MS = nil
  vim.env.INKSTONE_MOCK_DSH_DELAY_MS = nil
  vim.g.inkstone_acp_request_timeout_ms = prev_req_timeout
  vim.g.inkstone_ai_quota_timeout_ms = prev_quota_timeout
  backend.set_mode("auto")
  vim.notify = saved_notify
  acp.stop({ force = true })
  vim.g.inkstone_acp_cmd = { "unavailable-inkstone-test-cli" }
  check(not acp.is_available() and acp.status().cmd[1] == "unavailable-inkstone-test-cli",
    "explicit ACP command overrides automatic selection even when missing")
  vim.g.inkstone_acp_cmd = saved_cmd
  vim.env.PATH = path
end
do
  local models = acp.models
  local default_model = "gemini-pro-orchestrator-neon"
  acp.models = function()
    return {
      current = "gemini-4-neon-high",
      available = { { id = "gemini-4-neon-high" }, { id = default_model } },
    }
  end
  local initial = require("inkstone.plugins.ai_chat").get_state().active_model
  acp.models = models
  check(vim.g.inkstone_ai_model == default_model and initial == default_model,
    "new chat prefers Orchestrator (Neon) default over the backend's current model")
end
vim.g.inkstone_acp_cmd = dofile(tests_dir .. "/test_helpers.lua").mock_acp_cmd(tests_dir)
vim.g.inkstone_ai_headless = true

local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, vim.fs.joinpath(dofile(tests_dir .. "/test_helpers.lua").tempdir(), "mock_unsaved_test.c"))
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  "int div(int a, int b) { // UNSAVED_MARKER SLOW_SPINNER_TEST",
  "    return a / b;",
  "}",
})
vim.bo[buf].filetype = "c"
vim.api.nvim_set_current_buf(buf)

local an_hl = vim.api.nvim_get_hl(0, { name = "InkstoneAnalyseBusy", link = false })
check(type(an_hl) == "table" and next(an_hl) ~= nil, "highlight group defined: InkstoneAnalyseBusy")

vim.g.inkstone_telemetry_headless = true
vim.g.inkstone_feedback_path = vim.fn.stdpath("state") .. "/ai_feedback.md"
ai.analyze(0, { force = true, manual = true })
-- Sample statusline animation frames while mock server sleeps 450ms
local seen_spinner = {}
local spinner_on = false
local busy_sl = ""
local saw_dup_acp = false
local saw_ctx_analyse = false
vim.wait(350, function()
  if ai._spinner_running() and statusline._spinner_running() then
    spinner_on = true
  end
  local b = ai.status_badge(buf)
  if b and b.text:find("ACP:analyzing", 1, true) then
    saw_dup_acp = true
  end
  local stl = statusline.render()
  local m = stl:match("%%#InkstoneAnalyseBusy# (.-) %%#StatusLine#")
  if m and m:find("Analyse", 1, true) then
    busy_sl = m
    seen_spinner[m] = true
  end
  local saved_ft = vim.bo[buf].filetype
  vim.bo[buf].filetype = "inkstone_explorer"
  if statusline.render():find("InkstoneAnalyseBusy", 1, true) then
    saw_ctx_analyse = true
  end
  vim.bo[buf].filetype = saved_ft
  return vim.tbl_count(seen_spinner) >= 2 and saw_ctx_analyse
end, 40)
check(spinner_on and ai.is_analyse_busy(), "statusline Analyse spinner ran during active ACP analysis")
check(vim.tbl_count(seen_spinner) >= 2 and not saw_dup_acp and saw_ctx_analyse,
  "statusline Analyse spinner frames advanced in normal & contextual bars without duplicate ACP:analyzing (count=" .. vim.tbl_count(seen_spinner) .. " sample=" .. busy_sl .. ")")

local ok_an = vim.wait(4000, function()
  return #vim.diagnostic.get(buf, { namespace = ai._diag_ns }) == 2 and not ai._spinner_running() and not statusline._spinner_running()
end, 50)
check(ok_an, "AiAnalyze populated InkstoneAi diagnostics and stopped Analyse spinner")
check(not ai._spinner_running() and not statusline._spinner_running(), "spinner stopped cleanly when idle")

local diags = vim.diagnostic.get(buf, { namespace = ai._diag_ns })
local fix_diag = nil
for _, d in ipairs(diags) do
  if d.lnum == 1 then fix_diag = d end
end
check(fix_diag ~= nil and fix_diag.severity == vim.diagnostic.severity.WARN, "diagnostic line=2 & severity=WARN")
check(fix_diag ~= nil and fix_diag.source == "ai", "diagnostic source is generic 'ai'")
check(fix_diag ~= nil and fix_diag.message:find("unsaved=YES", 1, true) ~= nil, "fs/read_text_file served live unsaved buffer")
check(acp.models().current == "gemini-pro-orchestrator-neon", "switched to default gemini-pro-orchestrator-neon (got " .. tostring(acp.models().current) .. ")")
check(statusline.render():find("AI(custom:orch-neon):2", 1, true) ~= nil, "custom ACP retains model and suggestion count")

-- 2b. Model switcher popup & :AiModel direct switch tests
check(ai._short_model_label("gemini-helium-medium") == "helium-m", "short_model_label helium-m")
check(ai._short_model_label("gemini-4-neon-high") == "neon-h", "short_model_label neon-h")
check(ai._short_model_label("claude-opus-5-5-high") == "opus-h", "short_model_label opus-h")
check(ai._short_model_label("gemini-pro-orchestrator-neon") == "orch-neon", "short_model_label orch-neon")

ai.select_model()
local picker = require("inkstone.plugins.picker")
local mp = picker._active()
check(mp ~= nil and #mp.items == 5, "AiModel picker opened with 5 candidates")
if mp then
  local hints = vim.inspect(vim.b[mp.prompt_buf].inkstone_status_hints)
  check(not hints:find("分屏") and not hints:find("<M-j>", 1, true) and not hints:find("<M-h", 1, true), "model picker hides unavailable split and preview actions (#145)")
  vim.api.nvim_feedkeys(vim.keycode("<C-x><C-v><C-s>i<C-x><C-v><C-s>"), "mx", false)
  check(picker._active() == mp, "split keys cannot confirm a model (#145)")
  local first_disp = mp.items[1] and mp.items[1].display or ""
  local second_disp = mp.items[2] and mp.items[2].display or ""
  check(mp.title == "AI Models"
    and first_disp == "  Gemini Neon (High) (gemini-4-neon-high)"
    and second_disp == "* Orchestrator (Neon) (gemini-pro-orchestrator-neon)"
    and mp.items[2].model.id == "gemini-pro-orchestrator-neon",
    "model picker preserves ACP order and marks the current model without inferred tiers")
  -- Verify universal Bash Readline in picker.open (shared by <C-p> & :AiModel)
  local function p_isend(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("i" .. keys, true, false, true), "tx", false)
  end
  local function p_line()
    return vim.api.nvim_buf_get_lines(mp.prompt_buf, 0, 1, false)[1] or ""
  end
  vim.api.nvim_set_current_win(mp.prompt_win)
  vim.api.nvim_buf_set_lines(mp.prompt_buf, 0, 1, false, { "helium fast" })
  p_isend("<C-e><C-w>")
  check(p_line() == "helium ", "picker readline <C-w> killed word (got '" .. p_line() .. "')")
  p_isend("<C-e><C-u>")
  check(p_line() == "", "picker readline <C-u> killed to BOL and restored all items (got '" .. p_line() .. "')")
  check(#mp.filtered == 5, "picker on_change restored 5 items after <C-u>")
  p_isend("helium")
  vim.api.nvim_exec_autocmds("TextChangedI", { buffer = mp.prompt_buf })
  check(#mp.filtered == 2, "picker live-filtered to 2 Helium models (got " .. #mp.filtered .. ")")
  p_isend("<C-a><C-k>")
  check(p_line() == "" and #mp.filtered == 5, "picker readline <C-a><C-k> cleared filter and restored 5 items")
  p_isend("<C-y>")
  check(p_line() == "helium" and #mp.filtered == 2, "picker readline <C-y> yanked filter and re-filtered")
  picker.close()
end

do
  local models = acp.models
  acp.models = function()
    return { current = "local-proxy", available = {
      { id = "gpt-5", name = "GPT-5" }, { id = "local-proxy", name = "local-proxy" },
    } }
  end
  local picked
  ai.select_model({ on_select = function(m) picked = m.id end })
  local active = picker._active()
  check(active and active.title == "AI Models" and active.items[1].display == "  GPT-5 (gpt-5)"
    and active.items[2].display == "* local-proxy", "custom models have no invented tier or duplicate ID (#96)")
  picker.close()
  ai.select_model({ query = "local-proxy", on_select = function(m) picked = m.id end })
  check(picked == "local-proxy", "custom model direct selection still resolves the actual ID")
  acp.models = models
end

vim.cmd("AI model neon")
local sw_ok = vim.wait(2000, function()
  return acp.models().current == "gemini-4-neon-high"
end, 50)
check(sw_ok, ":Ai model neon switched active model to gemini-4-neon-high (got " .. tostring(acp.models().current) .. ")")
check(statusline.render():find("AI(custom:neon-h):2", 1, true) ~= nil, "model change retains backend and count")

-- Switch back to helium-high via direct command
vim.cmd("AI model gemini-helium-high")
vim.wait(2000, function() return acp.models().current == "gemini-helium-high" end, 50)
vim.wait(80, function() return false end)
check(acp.models().current == "gemini-helium-high", ":Ai model switched back to gemini-helium-high")
-- Regression: config_option_update with fewer base model families MUST NOT shrink available models!
check(#acp.models().available == 5,
  "config_option_update did NOT shrink available models list (got " .. #acp.models().available .. ")")
check(#acp.cached_models() == 5,
  "model list persisted to disk cache (got " .. #acp.cached_models() .. ")")

do
  local sid, results = nil, {}
  acp.new_session(vim.fn.getcwd(), function(_, id) sid = id end, { skip_mcp = true })
  assert(vim.wait(2000, function() return sid ~= nil end))
  local function record(_, _, result, metrics)
    results[#results + 1] = { result.effort, metrics.reasoning_effort }
  end
  acp.prompt(sid, "read effort", { background = true, low_effort = true, on_done = record })
  local skipped = false
  acp.prompt(sid, "read effort", {
    background = true,
    skip_queued = function() return #results == 1 end,
    on_done = function(_, _, res) skipped = res.stopReason == "cancelled" end,
  })
  acp.prompt(sid, "read effort", { on_done = record })
  check(vim.wait(2000, function() return #results == 2 end)
    and vim.deep_equal(results, { { "low", "low" }, { "high" } }),
    "#133: advertised effort is lowered for automatic focus and restored before queued manual prompts")
  check(skipped and not acp.is_busy(), "#138 queued auto work can be dropped without blocking a manual retry")
  local request = acp.request
  local reject = "low"
  acp.request = function(method, params, cb, opts)
    if method == "session/set_config_option" and params.value == reject then
      return cb({ code = -32602, message = "unavailable" })
    end
    return request(method, params, cb, opts)
  end
  acp.prompt(sid, "read effort", { background = true, low_effort = true, on_done = record })
  check(vim.wait(2000, function() return #results == 3 end) and vim.deep_equal(results[3], { "high", "fallback" }),
    "#133: rejected effort setting keeps the backend default")
  reject = "high"
  local failed, blocked
  acp.prompt(sid, "read effort", { background = true, low_effort = true,
    on_done = function(_, _, _, metrics) failed = metrics.effort_reset_failed end })
  acp.prompt(sid, "read effort", { on_done = function(err) blocked = err ~= nil end })
  check(vim.wait(2000, function() return failed and blocked end),
    "#133: failed restoration never runs queued manual work at low effort")
  acp.request = request
  acp.close_session(sid)
end

-- Regression: after cold stop, AiModel picker opens INSTANTLY from disk cache
acp.stop({ force = true })
check(acp.status().state == "stopped" and #acp.models().available == 0, "ACP stopped cleanly before cache test")
ai.select_model()
local cp = picker._active()
check(cp ~= nil and #cp.items == 5 and cp.loading == false,
  "AiModel opened INSTANTLY from cache while ACP was stopped (items=" .. tostring(cp and #cp.items) .. ")")
picker.close()

-- Regression: true cold miss (no cache, stopped) opens picker immediately in loading=true state
acp.clear_model_cache()
acp.stop({ force = true })
ai.select_model()
local lp = picker._active()
check(lp ~= nil and lp.loading == true and #lp.items == 0,
  "AiModel opened immediately in loading=true state on cold miss")
local ctl_badge = ai.status_badge(buf)
check(not (ctl_badge and ctl_badge.text:find("ACP:", 1, true)),
  "ai.status_badge does not emit ACP:working/ACP:starting during control RPC")
local lp_loaded = vim.wait(3000, function()
  return picker._active() == lp and #lp.items == 5 and lp.loading == false
end, 40)
check(lp_loaded, "AiModel cold-miss loading picker populated 5 live models")
local idle_badge = ai.status_badge(buf)
check(not (idle_badge and idle_badge.text:find("ACP:", 1, true)),
  "ai.status_badge does not emit ACP:working when idle")
picker.close()
vim.wait(80, function() return false end)

do
  local samples = require("inkstone.plugins.telemetry")._state().stats.ai.l1_turn_latency
  local sample = samples[#samples]
  check(sample and sample.session_prepare_ms and sample.session_prepare_ms >= 0
    and sample.session_reused == false and sample.dispatch_prepare_ms >= 0 and sample.send_ms >= 0
    and sample.backend_wait_ms >= 400 and sample.first_response_kind == "agent_message_chunk",
    "L1 persists session preparation, dispatch, send and first meaningful response separately")
  check(sample and sample.session and #sample.session == 16 and sample.turn == 1 and sample.input == 123
    and sample.cache_read == 0 and sample.first_response_ms >= 400 and sample.generation_ms >= 0
    and sample.queue_ms >= 0 and sample.outcome == "ok", "L1 end-to-end records hashed session, phases and explicit zero (#112)")
  vim.g.inkstone_telemetry_headless = nil
end

-- 3. Long-output cursor hint tests
local hint_short = ai._line_hint(buf, 3, 0)
check(hint_short == nil, "short inline AI hint on short line returns nil (got " .. tostring(hint_short) .. ")")
local hint_fix = ai._line_hint(0, 2, 0)
check(hint_fix ~= nil and hint_fix:find("<Space>d", 1, true) ~= nil and hint_fix:find("<Space>af", 1, true) ~= nil and hint_fix:find("<Space>al", 1, true) ~= nil,
  "fix/long AI hint mentions <Space>d, <Space>af, <Space>al")
check(hint_fix ~= nil and vim.fn.strdisplaywidth(hint_fix) <= math.max(24, vim.o.columns - 14),
  "AI hint fits safely within terminal width")

-- 3b. Verify bufnr=0 bug is fixed: suggestions stored on real bufnr & 4-pane popup works
check(#ai._get_suggestions(buf) == 2, "analyze(0) stored suggestions on real bufnr (got " .. #ai._get_suggestions(buf) .. ")")

-- Resize headless UI dimensions wide enough for 4-pane preview layout
vim.o.columns = 120
vim.o.lines = 36

-- Long code line cursor hint check (when avail <= 0)
local long_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_lines(long_buf, 0, -1, false, { string.rep("x", 140) })
vim.api.nvim_set_current_buf(long_buf)
-- Populate a short non-fix suggestion via mock analyze? Call internal hint on buf with a long line check instead:
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_buf_delete(long_buf, { force = true })

-- Same line, different providers. Picker filtering must not clear the AI namespace.
do
  local ns = vim.api.nvim_create_namespace("InkstoneTestOtherDiagnostics")
  local pos = vim.api.nvim_win_get_cursor(0)
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.diagnostic.set(ns, buf, { { lnum = 1, col = 4, end_col = 6, message = "other-provider" } })
  vim.api.nvim_feedkeys(vim.keycode("<Space>fd"), "mx", false)
  local fd = picker._active()
  local rows = fd and vim.tbl_filter(function(item) return item.bufnr == buf end, fd.items) or {}
  check(#rows == 1 and rows[1].display:find("other-provider", 1, true) and rows[1].lnum == 2,
    "fd excludes AI findings and keeps non-AI diagnostics on the same line (#142)")
  check(#rows == 1 and rows[1].col == 5 and rows[1].end_col == 7, "fd preserves diagnostic range (#117)")
  picker.close()
  vim.api.nvim_feedkeys(vim.keycode("<Space>d"), "mx", false)
  local both = false
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
      if text:find("other-provider", 1, true) and text:find("除零风险", 1, true) then
        both = true
        vim.api.nvim_win_close(win, true)
        break
      end
    end
  end
  check(both, "leader d shows all sources on the current line (#142)")
  vim.diagnostic.reset(ns, buf)
  vim.api.nvim_win_set_cursor(0, pos)
end
vim.api.nvim_win_set_cursor(0, { 3, 0 })
vim.api.nvim_feedkeys(vim.keycode("<Space>al"), "mx", false)
local pop = ai._suggestions_popup()
check(pop and pop.filtered[pop.cursor].target.bufnr == buf and pop.filtered[pop.cursor].finding.line == 3
  and vim.api.nvim_win_get_cursor(pop.list_win)[1] == pop.cursor,
  "al selects the finding at the source cursor and scrolls to it (#199)")
check(pop and #pop.filtered == 2, "al keeps both AI suggestions after fd (#142)")
check(pop ~= nil
  and pop.prompt_win and vim.api.nvim_win_is_valid(pop.prompt_win)
  and pop.list_win and vim.api.nvim_win_is_valid(pop.list_win)
  and pop.detail_win and vim.api.nvim_win_is_valid(pop.detail_win)
  and pop.preview_win and vim.api.nvim_win_is_valid(pop.preview_win),
  "AiList opened all 4 panes (prompt, list, detail, preview)")

if pop then
  local pw = vim.api.nvim_win_get_config(pop.preview_win)
  check(pw.col + pw.width + 2 <= vim.o.columns and pw.row + pw.height + 2 <= vim.o.lines - 1
    and pw.height + 2 > math.floor(vim.o.lines * 0.8)
    and pw.width + vim.api.nvim_win_get_width(pop.list_win) + 4 > vim.o.columns * 0.9,
    "suggestion panel uses more space within 120x36 (#144)")
  ai._apply_popup_preview_now(pop)
  -- Verify bottom-left detail pane shows full untruncated message and wraps
  local dlines = table.concat(vim.api.nvim_buf_get_lines(pop.detail_buf, 0, -1, false), "\n")
  check(vim.wo[pop.detail_win].wrap == true, "detail_win has wrap=true")
  check(dlines:find("unsaved=YES", 1, true) ~= nil or #pop.filtered >= 1, "detail_win populated full suggestion")

  -- Find which item has suggestion (FIX) vs non-fix and inspect preview extmarks
  local saw_diff_add, saw_target_hl = false, false
  for _ = 1, #pop.filtered do
    ai._apply_popup_preview_now(pop)
    local marks = vim.api.nvim_buf_get_extmarks(pop.preview_buf, vim.api.nvim_create_namespace("InkstoneAiPopup"), 0, -1, { details = true })
    for _, m in ipairs(marks) do
      local lh = m[4] and m[4].line_hl_group
      if lh == "DiffAdd" then saw_diff_add = true end
      if lh and lh:match("^InkstoneAiTarget") then saw_target_hl = true end
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-n>", true, false, true), "tx", false)
  end
  check(saw_diff_add, "preview_win shows DiffAdd extmark for pure-insertion fix suggestion")
  check(saw_target_hl, "preview_win shows InkstoneAiTarget* extmark for non-fix suggestion")

  -- Also verify replacement diff produces both DiffDelete and DiffAdd
  local del_found, add_found = false, false
  local rep_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(rep_buf, 0, -1, false, { "int x = 1;", "int y = a / b;", "return y;" })
  vim.api.nvim_set_current_buf(rep_buf)
  local rep_preview = ai._build_preview_data({ "int x = 1;", "int y = a / b;", "return y;" }, {
    line = 2,
    end_line = 2,
    severity = vim.diagnostic.severity.WARN,
    suggestion = "int y = b ? a / b : 0;",
  })
  for _, mk in ipairs(rep_preview.marks) do
    if mk.line_hl == "DiffDelete" then del_found = true end
    if mk.line_hl == "DiffAdd" then add_found = true end
  end
  check(del_found and add_found, "build_preview_data emits both DiffDelete and DiffAdd for replacements")
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_delete(rep_buf, { force = true })

  -- Re-open clean popup for readline & <M-a> tests
  ai._close_suggestions_popup()
  ai.list_suggestions()
  pop = ai._suggestions_popup()

  -- Test Bash/Readline editing in prompt_buf (mixed ASCII + Chinese)
  -- In --headless mode, feedkeys("...", "tx") exits insert mode when returning to Lua,
  -- so execute each insert-mode edit sequence as a single feedkeys("i<keys>", "tx") turn.
  vim.api.nvim_set_current_win(pop.prompt_win)
  local function isend(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("i" .. keys, true, false, true), "tx", false)
  end
  local function send(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "tx", false)
  end
  local function pline()
    return vim.api.nvim_buf_get_lines(pop.prompt_buf, 0, 1, false)[1] or ""
  end
  local function pcol()
    return vim.api.nvim_win_get_cursor(pop.prompt_win)[2]
  end

  -- Check jk is neutralized (no mapping to <Esc>) and prompt flag disables auto-pairs
  check(vim.b[pop.prompt_buf].inkstone_prompt == true, "prompt_buf has inkstone_prompt=true (disables auto-pairs)")
  local jk_map = vim.fn.maparg("jk", "i", false, true)
  check(jk_map and jk_map.rhs == "jk" and jk_map.nowait == 1, "prompt_buf neutralizes jk with nowait")

  isend("Ggg")
  check(pline() == "Ggg", "AI search accepts literal G and gg (#111 F1)")
  -- Check cursor movements & deletions inside real insert mode
  vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, 1, false, { "hello 世界" })
  local recorded = {}
  local function rl_call(lhs)
    local m = vim.fn.maparg(lhs, "i", false, true)
    assert(m and type(m.callback) == "function", "missing readline callback for " .. lhs)
    m.callback()
  end
  vim.api.nvim_win_set_cursor(pop.prompt_win, { 1, #"hello 世界" })
  rl_call("<C-a>")
  check(pcol() == 0, "readline <C-a> moves to BOL")
  rl_call("<C-f>")
  rl_call("<C-f>")
  check(pcol() == 2, "readline <C-f> moves right")
  rl_call("<C-b>")
  check(pcol() == 1, "readline <C-b> moves left")
  rl_call("<C-d>")
  check(pline() == "hllo 世界", "readline <C-d> deletes char under cursor (got '" .. pline() .. "')")
  rl_call("<C-t>")
  check(pline() == "lhlo 世界", "readline <C-t> transposes chars (got '" .. pline() .. "')")
  -- Verify <C-e>, <C-w>, <C-u>, <C-y>, <C-k>, <C-l> on mixed ASCII + Chinese in real insert mode
  vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, 1, false, { "lhlo 世界" })
  vim.api.nvim_win_set_cursor(pop.prompt_win, { 1, 0 })
  isend("<C-e><C-w>")
  check(pline() == "lhlo ", "readline <C-e><C-w> kills Chinese word in insert mode (got '" .. pline() .. "')")
  isend("<C-e><C-y>")
  check(pline() == "lhlo 世界", "readline <C-y> yanks killed Chinese word (got '" .. pline() .. "')")
  isend("<C-a><C-k>")
  check(pline() == "", "readline <C-a><C-k> kills to EOL (got '" .. pline() .. "')")
  isend("<C-y>")
  check(pline() == "lhlo 世界", "readline <C-y> restores killed line (got '" .. pline() .. "')")
  isend("<C-e><C-u>")
  check(pline() == "", "readline <C-e><C-u> kills to BOL in insert mode (got '" .. pline() .. "')")
  isend("<C-y><C-l>")
  check(pline() == "", "readline <C-l> clears line (got '" .. pline() .. "')")
  -- Also test <M-b> / <M-f> / <M-d>
  vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, 1, false, { "foo bar baz" })
  vim.api.nvim_win_set_cursor(pop.prompt_win, { 1, 11 })
  rl_call("<M-b>")
  rl_call("<M-b>")
  check(pcol() == 4, "readline <M-b> jumps word backward (col=" .. pcol() .. ")")
  rl_call("<M-d>")
  check(pline() == "foo  baz", "readline <M-d> kills word forward (got '" .. pline() .. "')")
  -- Verify real feedkeys insert-mode round-trip triggers <C-a> + typing + filter
  vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, 1, false, { "saved" })
  vim.api.nvim_win_set_cursor(pop.prompt_win, { 1, 5 })
  isend("<C-a>un")
  -- Because feedkeys("i") starts at col 4 for "saved", test via map callback end-of-line/BOL:
  check(pline():find("un", 1, true) ~= nil, "real insert-mode feedkeys <C-a> inserts at BOL (got '" .. pline() .. "')")

  -- Filter test (case-insensitive substring over message/title/category)
  vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, 1, false, { "unsaved" })
  vim.api.nvim_exec_autocmds("TextChangedI", { buffer = pop.prompt_buf })
  check(#pop.filtered == 1, "AiList filter narrows to 1 item for 'unsaved' (got " .. #pop.filtered .. ")")
  -- Clear filter
  vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, 1, false, { "" })
  vim.api.nvim_exec_autocmds("TextChangedI", { buffer = pop.prompt_buf })
  check(#pop.filtered == 2, "AiList clearing filter restores 2 items")

  -- Popup opens in Normal mode (action-first)
  check(vim.fn.mode(1) == "n", "AiList opened in Normal mode")

  send("G")
  check(pop.cursor == #pop.filtered, "AI G selects last suggestion (#111 F1)")
  send("gg")
  check(pop.cursor == 1, "AI gg selects first suggestion (#111 F1)")
  -- Verify non-fix item hides Y/y in footer & prompt title and ignores Y/y
  local nonfix_idx = nil
  for i, rec in ipairs(pop.filtered) do
    if not rec.finding.suggestion then nonfix_idx = i end
  end
  check(nonfix_idx ~= nil, "found non-fix item in popup")
  if nonfix_idx then
    while pop.cursor ~= nonfix_idx do
      send("j")
    end
    local nf_detail = table.concat(vim.api.nvim_buf_get_lines(pop.detail_buf, 0, -1, false), "\n")
    check(nf_detail:find("y 同意", 1, true) == nil,
      "non-fix detail footer hides y shortcut")
    check(not (pop.last_prompt_title or ""):find("y: 同意", 1, true),
      "non-fix prompt title hides y shortcut")
    local ui_mod = require("inkstone.plugins.ui")
    send("y")
    check(ui_mod._active_confirm() == nil, "non-fix ignores y (no confirm dialog)")
    send("Y")
    check(ui_mod._active_confirm() == nil and pop.filtered[pop.cursor] and not pop.filtered[pop.cursor].finding.accepted, "non-fix ignores Y")
  end

  -- Move to fix item: test y/Y unified ui.confirm + <Esc> cancel + y2 apply (kept in list & marked green)
  local fix_idx = nil
  for i, rec in ipairs(pop.filtered) do
    if rec.finding.suggestion then fix_idx = i end
  end
  check(fix_idx ~= nil, "found fix item in popup")
  if fix_idx then
    local ui_mod = require("inkstone.plugins.ui")
    while pop.cursor ~= fix_idx do
      send("j")
    end
    local f_detail = table.concat(vim.api.nvim_buf_get_lines(pop.detail_buf, 0, -1, false), "\n")
    check(f_detail:find("y 同意", 1, true) ~= nil,
      "fix detail footer shows y shortcut")
    send("y")
    check(ui_mod._active_confirm() ~= nil,
      "y opens ui.confirm without mutating buffer")
    check(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    return a / b;", "buffer unchanged before confirm")
    send("<Esc>")
    check(ai._suggestions_popup() ~= nil and ui_mod._active_confirm() == nil,
      "<Esc> cancels y confirmation without closing popup")

    -- Confirm apply with y + 2
    send("y")
    check(ui_mod._active_confirm() ~= nil, "y opens apply confirm")
    send("2")
    vim.wait(100, function() return false end)
    local after_pop_fix = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local still_pop = ai._suggestions_popup()
    check(still_pop ~= nil and vim.api.nvim_get_current_win() == still_pop.prompt_win,
      "popup y+2 kept AI suggestions popup open and focused")
    check(after_pop_fix[2] == "    if (b == 0) return 0;", "popup y+2 applied fix directly in-buffer")
    check(#still_pop.records == 2 and #still_pop.filtered == 2,
      "popup kept accepted suggestion in list (count=" .. #still_pop.records .. ")")
    local acc_rec = still_pop.filtered[still_pop.cursor]
    check(acc_rec and acc_rec.finding.accepted == true, "accepted suggestion marked accepted=true")
    check(#vim.diagnostic.get(buf, { namespace = ai._diag_ns }) == 1,
      "accepted suggestion cleared from editor diagnostics (1 pending remains)")
    -- Verify green highlight applied to accepted row in list_buf
    local list_hls = vim.api.nvim_buf_get_extmarks(still_pop.list_buf, vim.api.nvim_create_namespace("InkstoneAiPopup"), 0, -1, { details = true })
    local saw_green = false
    for _, ex in ipairs(list_hls) do
      local hg = ex[4] and ex[4].hl_group
      if hg == "InkstoneAiAccepted" or hg == "InkstoneAiAcceptedCursor" then saw_green = true end
    end
    check(saw_green, "accepted suggestion row highlighted green (InkstoneAiAccepted*)")
    -- Verify y hidden after applied & detail says applied
    local acc_detail = table.concat(vim.api.nvim_buf_get_lines(still_pop.detail_buf, 0, -1, false), "\n")
    check(acc_detail:find("已同意", 1, true) ~= nil and acc_detail:find("y 同意", 1, true) == nil,
      "applied detail hides y and shows applied status")
    -- Verify other suggestion shifted from line 3 -> 4
    local other_rec = nil
    for _, r in ipairs(still_pop.filtered) do
      if not r.finding.accepted then other_rec = r end
    end
    check(other_rec ~= nil and other_rec.finding.line == 4,
      "popup shifted remaining suggestion line 3 -> 4 (got " .. tostring(other_rec and other_rec.finding.line) .. ")")
    -- Verify preview switched to Applied Preview
    ai._apply_popup_preview_now(still_pop)
    local pcfg = vim.api.nvim_win_get_config(still_pop.preview_win)
    local ptitle = type(pcfg.title) == "string" and pcfg.title or (type(pcfg.title) == "table" and pcfg.title[1][1] or "")
    check(ptitle:find("Applied Preview", 1, true) ~= nil, "preview title switched to Applied Preview (got '" .. ptitle .. "')")

    -- Verify u rollback shortcut shown on applied item & unified danger ui.confirm
    check(acc_detail:find("u 回退", 1, true) ~= nil,
      "applied detail shows u revert shortcut")
    check((still_pop.last_prompt_title or ""):find("u: 回退", 1, true) ~= nil,
      "applied prompt title shows u: 回退")

    for _, cancel_key in ipairs({ "1", "q", "<Esc>", "<CR>" }) do
      send("u")
      local ucf = ui_mod._active_confirm()
      check(ucf ~= nil and vim.wo[ucf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
        "u opens danger ui.confirm before " .. cancel_key)
      send(cancel_key)
      check(ai._suggestions_popup() ~= nil and ui_mod._active_confirm() == nil,
        "pressing " .. cancel_key .. " during confirm cancels without closing popup")
      check(vim.fn.mode(1) == "n" and vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    if (b == 0) return 0;",
        "pressing " .. cancel_key .. " did not revert or leak into editing buffer")
    end

    -- Confirm revert with u + 2
    send("u2")
    vim.wait(100, function() return false end)
    check(ai._suggestions_popup() ~= nil, "u+2 kept popup open")
    check(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    return a / b;",
      "u+2 reverted buffer line back to original")
    check(still_pop.filtered[still_pop.cursor].finding.accepted == false,
      "u+2 restored accepted=false")
    check(#vim.diagnostic.get(buf, { namespace = ai._diag_ns }) == 2,
      "u+2 restored editor diagnostics back to 2")
    ai._apply_popup_preview_now(still_pop)
    local rtitle = ""
    if still_pop.preview_win and vim.api.nvim_win_is_valid(still_pop.preview_win) then
      local rcfg = vim.api.nvim_win_get_config(still_pop.preview_win)
      rtitle = type(rcfg.title) == "string" and rcfg.title or ""
      if type(rcfg.title) == "table" then
        local parts = {}
        for _, c in ipairs(rcfg.title) do parts[#parts + 1] = tostring(c[1] or "") end
        rtitle = table.concat(parts, "")
      end
    end
    check(rtitle:find("Diff Preview", 1, true) ~= nil and rtitle:find("<M-h/j/k/l>", 1, true) ~= nil,
      "u+2 switched preview back to Diff Preview with <M-h/j/k/l> title hint (got '" .. rtitle .. "')")

    -- Test Y and U ALSO require ui.confirm
    send("Y")
    check(ui_mod._active_confirm() ~= nil and vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    return a / b;",
      "Y also opens ui.confirm before applying")
    send("2")
    vim.wait(50, function() return false end)
    check(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    if (b == 0) return 0;",
      "Y+2 applied fix")
    send("U")
    check(ui_mod._active_confirm() ~= nil and vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    if (b == 0) return 0;",
      "U also opens danger ui.confirm before reverting")
    send("2")
    vim.wait(50, function() return false end)
    check(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    return a / b;",
      "U+2 reverted fix")

    -- Test d and D both require danger ui.confirm
    send("d")
    local dcf = ui_mod._active_confirm()
    check(dcf ~= nil and vim.wo[dcf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
      "d opens danger ui.confirm")
    check(#still_pop.records == 2, "d does not delete before confirm")
    send("2")
    check(#still_pop.records == 1, "d+2 deletes selected suggestion")
    send("D")
    check(ui_mod._active_confirm() ~= nil and #still_pop.records == 1, "D also opens danger ui.confirm")
    send("2")
    check(#still_pop.records == 0, "D+2 deletes remaining suggestion")

    ai._close_suggestions_popup()
    -- Clear dismissed fingerprints from the D/d popup test above so step 4 receives fresh suggestions
    ai.clear(0, true)
    -- Re-run analyze(0) and verify fresh 2 suggestions are ready for step 4
    ai.analyze(0, { force = true, manual = true })
    vim.wait(4000, function() return #ai._get_suggestions(buf) == 2 and not ai._spinner_running() end, 50)
  end
  ai._close_suggestions_popup()
end

-- 4. AiFix -> diff preview float + apply + undo
vim.api.nvim_win_set_cursor(0, { 2, 4 })
ai.fix_at_cursor()
local diff_win = nil
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "diff" then
    diff_win = w
  end
end
check(diff_win ~= nil, "AiFix opened diff preview float")
local ui_mod_fix = require("inkstone.plugins.ui")
vim.api.nvim_feedkeys("a", "tx", false)
check(ui_mod_fix._active_confirm() ~= nil, "AiFix 'a' opens ui.confirm")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
check(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "    return a / b;", "AiFix default cancel leaves buffer untouched")
vim.api.nvim_feedkeys("a2", "tx", false)
vim.wait(100, function() return false end)
local fixed_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
check(fixed_lines[2] == "    if (b == 0) return 0;" and fixed_lines[3] == "    return a / b;", "AiFix applied replacement in-buffer")
check(#vim.diagnostic.get(buf, { namespace = ai._diag_ns }) == 1, "AiFix cleared applied diagnostic")
vim.cmd("undo")
local undone_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
check(undone_lines[2] == "    return a / b;" and #undone_lines == 3, "AiFix is undoable with u")

-- 5. AiRefactor -> hunk review preview -> confirm apply all -> close
ai.refactor({ start_line = 1, end_line = 3, instruction = "handle divide by zero" })
local ref_win_id = nil
local ref_win = vim.wait(3000, function()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local wb = vim.api.nvim_win_get_buf(w)
    local h = vim.b[wb].inkstone_status_hints
    if vim.bo[wb].filetype == "diff" or (type(h) == "table" and h.label == "REFACTOR") then
      ref_win_id = w
      return true
    end
  end
  return false
end, 50)
check(ref_win, "AiRefactor opened hunk review preview float")
vim.api.nvim_feedkeys("a", "tx", false)
check(ui_mod_fix._active_confirm() ~= nil, "AiRefactor 'a' opens ui.confirm")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
check(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]:find("safe_div", 1, true) == nil, "AiRefactor default cancel leaves buffer untouched")
vim.api.nvim_feedkeys("a2", "tx", false)
vim.wait(100, function() return false end)
local ref_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
check(ref_lines[1]:find("safe_div", 1, true) ~= nil, "AiRefactor applied new code in-buffer")
if ref_win_id and vim.api.nvim_win_is_valid(ref_win_id) then
  pcall(vim.api.nvim_win_close, ref_win_id, true)
end

-- 6. AiAsk -> streaming markdown float
ai.ask({ question = "这个函数有什么风险？", start_line = 1, end_line = 3 })
local ask_ok = vim.wait(3000, function()
  local ab = ai._ask_buf()
  if not ab then return false end
  local text = table.concat(vim.api.nvim_buf_get_lines(ab, 0, -1, false), "\n")
  return text:find("这是流式回答（", 1, true) ~= nil and text:find("除零风险", 1, true) ~= nil
end, 50)
check(ask_ok, "AiAsk streamed chunks into markdown float")
if ai._ask_win() then ai._chat.hide() end

-- 7. Toggle / Status / Clear / Cancel / Stop
ai.toggle_auto()
check(statusline.render():find("AI:off", 1, true) ~= nil, "AiToggle shows AI:off")
ai.toggle_auto()
check(statusline.render():find("AI:off", 1, true) == nil, "AiToggle restores auto-analysis")

-- 7b. Quota usage parser + async :AiStatus live update test
local sample_usage = vim.json.encode({
  status = "SUCCESS",
  command = {
    name = "usage",
    data = {
      groups = {
        {
          name = "Gemini Models",
          buckets = {
            { window = "weekly", remaining_fraction = 0.52, reset_time = "2026-12-23T13:23:51Z" },
            { window = "5h", remaining_fraction = 0.99, reset_time = "2026-12-21T12:58:47Z" },
          },
        },
        {
          name = "Claude and GPT models",
          buckets = {
            { window = "weekly", remaining_fraction = 0.93, reset_time = "2026-12-22T06:08:45Z" },
          },
        },
      },
    },
  },
})
local ug, uerr = quota.parse_usage(sample_usage)
check(uerr == nil and ug and #ug == 2 and ug[1].buckets[1].used_pct == 48 and ug[1].buckets[1].remaining_pct == 52,
  "quota.parse_usage parses agy usage --json groups")

do
  local h = dofile(tests_dir .. "/test_helpers.lua")
  local d = h.tempdir()
  vim.g.inkstone_ai_usage_cmd = h.write_lua_cmd(d, "usage_sample.lua",
    "io.write(" .. string.format("%q", sample_usage) .. " .. '\\n'); io.flush()\n")
end
ai.show_status()
local sbuf = ai._status_buf()
local quota_ok = vim.wait(3000, function()
  if not sbuf or not vim.api.nvim_buf_is_valid(sbuf) then return false end
  local txt = table.concat(vim.api.nvim_buf_get_lines(sbuf, 0, -1, false), "\n")
  return txt:find("Gemini Models", 1, true) ~= nil and txt:find("48% used ( 52% left)", 1, true) ~= nil and txt:find("Claude and GPT models", 1, true) ~= nil
end, 40)
check(quota_ok, "AiStatus asynchronously fetched and rendered quota usage")
-- Verify Float Key Shield blocks window-escape, leader, and edit keys inside readonly float
local st_win = vim.api.nvim_get_current_win()
local orig_buf_snap = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-h><C-w>w<Space>exdd", true, false, true), "tx", false)
check(vim.api.nvim_get_current_win() == st_win, "readonly float blocked <C-h>/<C-w>/<Space>e escape")
check(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") == orig_buf_snap,
  "readonly float did not mutate editing buffer")
local st_ok = false
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "inkstone_help" then
    st_ok = true
    vim.api.nvim_win_close(w, true)
  end
end
check(st_ok, "AiStatus float opened and closed")
-- 7c. <C-z> suspend/resume resilience:
-- (a) Benign changedtick bump while suspended does NOT discard in-flight analysis result
-- (b) ACP exit mid-analysis while suspended schedules automatic retry on VimResume
vim.api.nvim_set_current_buf(buf)
ai.clear(buf)
local orig_lines_7c = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
vim.api.nvim_exec_autocmds("VimSuspend", {})
ai.analyze(buf, { force = true, manual = true })
-- Bump changedtick with identical buffer text (simulating checktime/autoread on resume)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, orig_lines_7c)
local got_7c = vim.wait(4000, function()
  return #ai._get_suggestions(buf) == 2 and not ai._spinner_running()
end, 50)
check(got_7c, "suspend: benign changedtick bump preserved in-flight analysis results")
vim.api.nvim_exec_autocmds("VimResume", {})
vim.wait(100, function() return false end)

-- (b) ACP process dies mid-analysis while suspended -> auto-retry on VimResume
ai.clear(buf)
vim.api.nvim_exec_autocmds("VimSuspend", {})
ai.analyze(buf, { force = true, manual = true })
vim.wait(80, function() return acp.is_busy() end, 10)
acp.stop({ force = true })
vim.wait(80, function() return acp.status().state == "stopped" end, 10)
vim.api.nvim_exec_autocmds("VimResume", {})
local retried_ok = vim.wait(4000, function()
  return #ai._get_suggestions(buf) == 2 and not ai._spinner_running()
end, 50)
check(retried_ok, string.format("suspend: ACP exit mid-analysis auto-retried on VimResume (sug=%d st=%s err=%s spin=%s)",
  #ai._get_suggestions(buf), acp.status().state, tostring(acp.status().last_error), tostring(ai._spinner_running())))

ai.cancel()
ai.clear(buf)
acp.stop({ force = true })
check(acp.status().state == "stopped" and not ai._spinner_running(), "acp.stop() stopped server & spinner cleanly")

-- 8. Centered jump-to-def & <C-o> jump-back test
local tall = {}
for i = 1, 100 do tall[i] = "line " .. i end
local jbuf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_lines(jbuf, 0, -1, false, tall)
vim.api.nvim_set_current_buf(jbuf)
vim.api.nvim_win_set_cursor(0, { 85, 0 })
vim.cmd("normal! zb")
lsp._smart_list_handler("Definitions").on_list({
  items = { { bufnr = jbuf, lnum = 20, col = 1 } },
})
local wh = vim.api.nvim_win_get_height(0)
local wl1 = vim.fn.winline()
local cur1 = vim.api.nvim_win_get_cursor(0)[1]
check(cur1 == 20 and math.abs(wl1 - math.ceil(wh / 2)) <= 1,
  string.format("gd jumped to line 20 centered (cur=%d winline=%d height=%d)", cur1, wl1, wh))
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-o>", true, false, true), "tx", false)
local wl2 = vim.fn.winline()
local cur2 = vim.api.nvim_win_get_cursor(0)[1]
check(cur2 == 85 and math.abs(wl2 - math.ceil(wh / 2)) <= 1,
  string.format("<C-o> jumped back to line 85 centered (cur=%d winline=%d height=%d)", cur2, wl2, wh))

-- 9. P0 + P1 + P2 Context Engine, Multi-Turn Chat & Multi-File Review Suite
local ctx = ai._context
local chat = ai._chat

check(vim.fn.exists(":AI") == 2, ":AI command registered for P0/P1/P2 subcommands")
check(ctx.budget_chars() == 200000, "ai_context default budget is 200000 (got " .. tostring(ctx.budget_chars()) .. ")")

-- 9a. Semantic range & file header extraction
local hdr_buf = vim.api.nvim_create_buf(true, false)
vim.bo[hdr_buf].filetype = "c"
local hdr_lines = {
  "#include <stdio.h>",
  "#include <stdlib.h>",
  "",
  "int helper(int x) {",
  "    return x;",
  "}",
}
for i = 1, 50 do hdr_lines[#hdr_lines + 1] = "// pad " .. i end
vim.api.nvim_buf_set_lines(hdr_buf, 0, -1, false, hdr_lines)
local hdr_text = ctx.file_header(hdr_buf, { exclude_from_line = 20 })
check(hdr_text ~= nil and hdr_text:find("#include <stdio.h>", 1, true) ~= nil and hdr_text:find("#include <stdlib.h>", 1, true) ~= nil,
  "ai_context.file_header extracted top #include lines")
local sem_res = ctx.semantic_range(hdr_buf, 5)
check(sem_res and sem_res.start_line >= 1 and sem_res.end_line >= 5 and sem_res.end_line <= #hdr_lines,
  "ai_context.semantic_range returned valid range (" .. tostring(sem_res.source) .. ":" .. tostring(sem_res.start_line) .. "-" .. tostring(sem_res.end_line) .. ")")
vim.api.nvim_buf_delete(hdr_buf, { force = true })

-- 9b. Repo map & project rules discovery (using temp directory with 0755)
local tmp_repo = dofile(tests_dir .. "/test_helpers.lua").tempdir()
vim.fn.mkdir(tmp_repo .. "/.git", "p", 0x1ed) -- Keep parent Git markers from taking precedence over go.mod.
vim.fn.writefile({ "# Project Rules", "Always keep functions pure." }, tmp_repo .. "/.inkstone-ai.md")
vim.fn.writefile({ "module example.com/demo", "go 1.22" }, tmp_repo .. "/go.mod")
vim.fn.writefile({ "package main", "func main() {}" }, tmp_repo .. "/main.go")
local other_path = tmp_repo .. "/mock_other_file.c"
local primary_path = tmp_repo .. "/mock_unsaved_test.c"
vim.fn.writefile({ "int other(int x) {", "    return x;", "}" }, other_path)
vim.fn.writefile({ "int main_fn(int a, int b) {", "    return a / b;", "}" }, primary_path)

ctx.invalidate_cache(tmp_repo)
local rmap, fcnt = ctx.repo_map(tmp_repo, { max_files = 50, max_chars = 2000 })
check(rmap ~= nil and fcnt >= 4 and rmap:find("go.mod", 1, true) ~= nil and rmap:find("main.go", 1, true) ~= nil,
  "ai_context.repo_map indexed files and manifest")
local prules = ctx.project_rules(tmp_repo, nil, 100)
check(prules.text ~= nil and #prules.text <= 100 and #prules.files == 1 and prules.files[1] == ".inkstone-ai.md",
  "ai_context.project_rules discovered .inkstone-ai.md and respected max_chars cap")

-- 9c. @mention parser & Context Tray + budget clamping
local ment = ctx.parse_mentions("Check @mock_other_file.c @diff @buffers @diagnostics @tree @file:main.go email user@example.com", tmp_repo)
local mkeys = {}
for _, it in ipairs(ment.items) do mkeys[it.kind] = (mkeys[it.kind] or 0) + 1 end
check((mkeys.file or 0) == 2 and mkeys.diff == 1 and mkeys.buffers == 1 and mkeys.diagnostics == 1 and mkeys.tree == 1,
  "ai_context.parse_mentions parsed @file/@diff/@buffers/@diag/@tree and ignored email")

ctx.tray_clear()
ctx.tray_toggle("tree", tmp_repo)
ctx.tray_toggle("buffers", tmp_repo)
check(#ctx.tray_items() == 2, "Context Tray added 2 items")
local hooks_before_tray = vim.on_key()
local tst = ctx.open_tray({ root = tmp_repo })
check(tst ~= nil and vim.api.nvim_win_is_valid(tst.win), "AiContext tray float opened")
do
  local function move(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
    return vim.api.nvim_win_get_cursor(tst.win)[1]
  end
  local last = vim.api.nvim_buf_line_count(tst.buf) - 2
  check(move("<Up>") == 3 and move("j") == 4 and move("k") == 3 and move("<Down>") == 4
    and move("999j") == last and move("j") == last, "Context Tray clamps entry navigation (#111)")
  check(move("gg") == 3 and move("G") == last and tst.cursor == last - 2 and move("k") == last - 1 and move("gg") == 3,
    "Tray gg/G select first and last entries")
end
local tray_h0 = vim.api.nvim_win_get_height(tst.win)
local tray_text = table.concat(vim.api.nvim_buf_get_lines(tst.buf, 0, -1, false), "\n")
check(tray_text:find("@file", 1, true) == nil
  and tray_text:find("@buffers", 1, true) ~= nil
  and tray_text:find("@diff", 1, true) ~= nil
  and tray_text:find("@staged", 1, true) ~= nil
  and tray_text:find("@refs", 1, true) ~= nil
  and tray_text:find("@diagnostics", 1, true) ~= nil
  and tray_text:find("@tree", 1, true) ~= nil
  and tray_text:find("已打开的其他代码缓冲区", 1, true) ~= nil,
  "AiContext tray is direct checklist of 6 special items without @file")
-- Verify <Space> toggles cursor row, 't' toggles @tree, height stays constant, 'C' clears all
vim.api.nvim_feedkeys(" ", "tx", false)
local tray_h1 = vim.api.nvim_win_get_height(tst.win)
check(#ctx.tray_items() == 1 and tray_h1 == tray_h0, "AiContext tray <Space> toggled @buffers with fixed height")
vim.api.nvim_feedkeys("t", "tx", false)
check(#ctx.tray_items() == 0 and vim.api.nvim_win_get_height(tst.win) == tray_h0, "AiContext tray 't' toggled @tree off with fixed height")
vim.api.nvim_feedkeys("b", "tx", false)
check(#ctx.tray_items() == 1, "AiContext tray 'b' toggled @buffers on")
vim.api.nvim_feedkeys("C2", "tx", false)
check(#ctx.tray_items() == 0, "AiContext tray 'C' cleared all items")
vim.api.nvim_feedkeys("q", "tx", false)
check(ctx._tray_state() == nil, "AiContext tray 'q' closed cleanly")
check(vim.on_key() == hooks_before_tray, "closing Tray releases item navigation listener (#111 F1)")

-- Token budget enforcement in build_bundle
local bundle_done = false
local bundle_res = nil
ctx.build_bundle({
  root = tmp_repo,
  include_rules = true,
  include_repo_map = true,
  budget_chars = 400,
}, function(b)
  bundle_res = b
  bundle_done = true
end)
vim.wait(1000, function() return bundle_done end, 20)
check(bundle_done and bundle_res and bundle_res.total_chars <= 400 and bundle_res.est_tokens > 0,
  "ai_context.build_bundle respected budget_chars=400 (got " .. tostring(bundle_res and bundle_res.total_chars) .. ")")

-- 9d. Persistent Multi-Session AI Chat (:AiChat / :AiAsk / :AiChatNew / :AiChatSessions)
local pbuf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(pbuf, primary_path)
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, { "int main_fn(int a, int b) {", "    return a / b;", "}" })
vim.bo[pbuf].filetype = "c"
vim.api.nvim_set_current_buf(pbuf)

-- Entering chat panel defaults to Normal mode focused on input_win
chat.clear_persisted_store(tmp_repo)
chat.reload_workspace(tmp_repo)
local sess1_id = chat.get_state().active_session_id
ai.ask()
check(chat.get_state().open and vim.api.nvim_get_current_win() == chat.get_input_win() and vim.fn.mode(1) == "n",
  "AiChat opens in Normal mode focused on input_win (mode=" .. tostring(vim.fn.mode(1)) .. ")")

-- Pressing M opens model picker; pressing <Esc> returns to chat panel intact!
vim.api.nvim_feedkeys("M", "tx", false)
local m_opened = vim.wait(2000, function() return picker._active() ~= nil end, 20)
check(m_opened, "AiChat 'M' opened model picker")
if m_opened then
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
  vim.wait(100, function() return false end)
  check(picker._active() == nil and chat.get_state().open and vim.api.nvim_get_current_win() == chat.get_input_win(),
    "Esc in model picker returned cleanly to AiChat panel")
end

-- <C-x> opens multi-select file picker with start_insert = true; <Tab> selects multiple files, <CR> inserts all!
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-x>", true, false, true), "tx", false)
local fx_opened = vim.wait(2000, function() return picker._active() ~= nil and #picker._active().items >= 2 end, 20)
check(fx_opened and picker._active().start_insert == true and picker._active().multi == true,
  "AiChat <C-x> opened multi-select file picker with start_insert=true")
if fx_opened then
  -- Select 2 files using <Tab> (toggle & advance) then confirm with <CR>
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab><Tab>", true, false, true), "tx", false)
  local sel_cnt = #picker._active().selected
  check(sel_cnt == 2, "AiChat <C-x> <Tab><Tab> selected 2 files (got " .. tostring(sel_cnt) .. ")")
  local chosen_names = {}
  for _, it in ipairs(picker._active().selected) do
    chosen_names[#chosen_names + 1] = "@" .. (type(it) == "string" and it or (it.display or it.path))
  end
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  vim.wait(100, function() return false end)
  local inserted_line = vim.api.nvim_buf_get_lines(chat.get_input_buf(), 0, 1, false)[1] or ""
  local all_present = (#chosen_names == 2)
  for _, tag in ipairs(chosen_names) do
    if not inserted_line:find(tag, 1, true) then all_present = false end
  end
  check(chat.get_state().open and all_present,
    "AiChat <C-x> <CR> inserted all selected @files (got '" .. inserted_line .. "')")
  -- Clear draft before sending Turn 1
  vim.api.nvim_buf_set_lines(chat.get_input_buf(), 0, -1, false, { "" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = chat.get_input_buf() })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
end

ai.ask({ question = "第一轮问题 @mock_other_file.c", start_line = 1, end_line = 3 })
local t1_ok = vim.wait(4000, function()
  local tb = chat.get_transcript_buf()
  if not tb then return false end
  local txt = table.concat(vim.api.nvim_buf_get_lines(tb, 0, -1, false), "\n")
  return txt:find("turn=1", 1, true) ~= nil and txt:find("rules=1", 1, true) ~= nil and txt:find("at=1", 1, true) ~= nil
end, 50)
local t1_txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
check(t1_ok, "AiChat turn 1 streamed with rules=1 and @mention attached" .. (t1_ok and "" or (" [got: " .. t1_txt:gsub("\n", " | ") .. "]")))
local t1_sid = t1_txt:match("sid=([%w_%-]+)")
check(chat.get_input_buf() and vim.b[chat.get_input_buf()].inkstone_prompt == true,
  "AiChat input_buf uses universal Bash/Readline (inkstone_prompt=true)")

-- Bottom footer displays non-file special context ONLY (Rules/RepoMap, NO @mock_other_file.c)
local ftxt = chat.get_footer_text()
local icfg = vim.api.nvim_win_get_config(chat.get_input_win())
check(ftxt:find("Rules(.inkstone-ai.md)", 1, true) ~= nil
  and ftxt:find("RepoMap", 1, true) ~= nil
  and ftxt:find("mock_other_file.c", 1, true) == nil
  and ftxt:find("mock_unsaved_test.c", 1, true) == nil
  and icfg.footer ~= nil,
  "AiChat bottom footer shows non-file special context only (got '" .. ftxt .. "')")

-- Verify unsent draft survives q (hide), M (model picker), C (tray), F (files viewer), N (new session), and S (switch back)
local function set_chat_draft(text)
  local ib = chat.get_input_buf()
  vim.api.nvim_buf_set_lines(ib, 0, -1, false, { text })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = ib })
end
local function get_chat_draft()
  return vim.api.nvim_buf_get_lines(chat.get_input_buf(), 0, 1, false)[1] or ""
end

set_chat_draft("草稿内容未发送")
vim.api.nvim_feedkeys("q", "tx", false)
check(not chat.get_state().open and chat.get_state().draft == "草稿内容未发送", "hide preserved unsent draft in state")
ai.ask()
check(get_chat_draft() == "草稿内容未发送", "reopen restored unsent draft in input_buf")

vim.api.nvim_feedkeys("M", "tx", false)
if vim.wait(1000, function() return picker._active() ~= nil end, 20) then
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
  vim.wait(80, function() return false end)
end
check(get_chat_draft() == "草稿内容未发送", "M -> Esc preserved unsent draft")

vim.api.nvim_feedkeys("C", "tx", false)
check(ctx._tray_state() ~= nil, "AiChat 'C' opened Context Tray")
vim.api.nvim_feedkeys("q", "tx", false)
check(get_chat_draft() == "草稿内容未发送", "C -> q preserved unsent draft")

vim.api.nvim_feedkeys("F", "tx", false)
local fui = chat._files_ui()
check(fui ~= nil and vim.api.nvim_win_is_valid(fui.win), "AiChat 'F' opened Injected Files viewer")
local fui_txt = table.concat(vim.api.nvim_buf_get_lines(fui.buf, 0, -1, false), "\n")
check(fui_txt:find("mock_unsaved_test.c", 1, true) ~= nil and fui_txt:find("mock_other_file.c", 1, true) ~= nil,
  "Injected Files viewer lists active file and @mock_other_file.c")
vim.api.nvim_feedkeys("q", "tx", false)
check(get_chat_draft() == "草稿内容未发送", "F -> q preserved unsent draft")

-- Hide & reopen must preserve history and continue on same session
chat.hide()
check(not chat.get_state().open and chat.get_state().history_count == 2,
  "AiChat hide preserved 2 history messages")
ai.ask()
check(vim.fn.mode(1) == "n", "AiChat reopen stays in Normal mode")
local reopen_txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
check(reopen_txt:find("第一轮问题", 1, true) ~= nil, "AiChat reopen restored turn 1 transcript")

chat.send("第二轮追问")
local t2_ok = vim.wait(4000, function()
  local tb = chat.get_transcript_buf()
  if not tb then return false end
  local txt = table.concat(vim.api.nvim_buf_get_lines(tb, 0, -1, false), "\n")
  return txt:find("turn=2", 1, true) ~= nil
end, 50)
local t2_txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
check(t2_ok, "AiChat turn 2 appended on same session" .. (t2_ok and "" or (" [got: " .. t2_txt:gsub("\n", " | ") .. "]")))
local t2_sid = t2_txt:match("turn=2 sid=([%w_%-]+)")
check(t1_sid ~= nil and t1_sid == t2_sid, "AiChat preserved sessionId across turns (" .. tostring(t1_sid) .. ")")

-- Test jumpable path:line parsing
local jref = chat._jump_ref_from_line("参考 " .. other_path .. ":2", tmp_repo, pbuf)
check(jref ~= nil and jref.path == other_path and jref.line == 2, "AiChat parsed jumpable path:line reference")

-- Multi-session: N creates new session WITHOUT losing Session #1 or its unsent draft!
local prev_count = chat.get_state().session_count
chat.new_session()
local st_s2 = chat.get_state()
check(st_s2.session_count == prev_count + 1 and st_s2.history_count == 0 and st_s2.active_session_id ~= sess1_id
  and get_chat_draft() == "",
  "AiChatNew created new empty session with blank draft while preserving previous sessions (count=" .. st_s2.session_count .. ")")

chat.send("会话2的问题")
local s2_ok = vim.wait(4000, function()
  local st = chat.get_state()
  return st.history_count == 2 and st.active_acp_sid ~= nil and st.active_acp_sid ~= t1_sid
end, 50)
check(s2_ok, "Session #2 runs on its own distinct acp_sid (s1=" .. tostring(t1_sid) .. " s2=" .. tostring(chat.get_state().active_acp_sid) .. ")")

-- Per-session independent model: switch Session #2 to neon-high via M picker; Session #1 & global stay helium-medium!
local global_model_before = acp.models().current
vim.api.nvim_feedkeys("M", "tx", false)
local mp2 = vim.wait(2000, function() return picker._active() ~= nil end, 20)
check(mp2, "Session #2 'M' opened model picker")
if mp2 then
  check(picker._active().title == "AI Model for Session #" .. st_s2.active_session_id, "chat model picker title only identifies the session")
  local neon_idx = nil
  for i, it in ipairs(picker._active().filtered) do
    if it.model and it.model.id == "gemini-4-neon-high" then neon_idx = i; break end
  end
  if neon_idx then
    while picker._active().cursor ~= neon_idx do
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-n>", true, false, true), "tx", false)
    end
  end
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  vim.wait(300, function() return false end)
end
check(chat.get_state().active_model == "gemini-4-neon-high",
  "Session #2 switched to gemini-4-neon-high (got " .. tostring(chat.get_state().active_model) .. ")")
check(acp.models().current == global_model_before,
  "per-session model change did NOT mutate global model (global=" .. tostring(acp.models().current) .. ")")
chat.send("会话2用neon")
local s2_neon_ok = vim.wait(4000, function()
  local txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
  return txt:find("model=gemini-4-neon-high", 1, true) ~= nil
end, 50)
check(s2_neon_ok, "Session #2 wire turn executed on model=gemini-4-neon-high")

-- Session manager: open via S, verify per-session model labels, switch back to Session #1, verify history, draft AND helium model!
vim.api.nvim_feedkeys("S", "tx", false)
local sm = chat._sessions_ui()
check(sm ~= nil and vim.api.nvim_win_is_valid(sm.win), "AiChat 'S' opened Sessions Manager")
local sm_lines = table.concat(vim.api.nvim_buf_get_lines(sm.buf, 0, -1, false), "\n")
check(sm_lines:find("第一轮问题", 1, true) ~= nil and sm_lines:find("会话2的问题", 1, true) ~= nil
  and sm_lines:find("helium-h", 1, true) ~= nil and sm_lines:find("neon-h", 1, true) ~= nil,
  "Sessions Manager lists both sessions with titles and independent model tags")
-- Move up to previous session and hit <CR> to switch back
vim.api.nvim_feedkeys("k", "tx", false)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
check(chat.get_state().active_session_id == sess1_id and chat.get_state().history_count == 4
  and get_chat_draft() == "草稿内容未发送"
  and chat.get_state().active_model == "gemini-helium-high",
  "Sessions Manager switched back to Session #1 with 4 messages, draft AND helium-high intact")
chat.send("会话1仍在helium")
local s1_helium_ok = vim.wait(4000, function()
  local txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
  return txt:find("turn=3", 1, true) ~= nil and txt:find("model=gemini-helium-high", 1, true) ~= nil
end, 50)
check(s1_helium_ok, "Session #1 wire turn STILL executed on model=gemini-helium-high")

-- Session manager: statusline hints + ui.confirm default Cancel & '2' confirms (#38/#85)
vim.api.nvim_feedkeys("S", "tx", false)
sm = chat._sessions_ui()
check(sm and vim.b[sm.buf].inkstone_status_hints ~= nil,
  "Sessions Manager registers contextual statusline hints (#38/#85)")
local count_before_del = chat.get_state().session_count
vim.api.nvim_feedkeys("d", "tx", false)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
check(chat._sessions_ui() ~= nil and chat.get_state().session_count == count_before_del,
  "Sessions Manager 'd' + <CR> cancels deletion by default (#38/#85)")
vim.api.nvim_feedkeys("d2", "tx", false)
check(chat.get_state().session_count == count_before_del - 1,
  "Sessions Manager 'd' + '2' deleted selected session (#38/#85)")
vim.api.nvim_feedkeys("q", "tx", false)

-- 9d-2. Hybrid Local Snapshot + Online ACP Session Persistence (resume/fork/import/fallback)
chat.flush()
local spath = chat._store_path(tmp_repo)
local sdir = chat._store_dir()
check(vim.fn.filereadable(spath) == 1, "chat snapshot saved to " .. spath)
check(dofile(tests_dir .. "/test_helpers.lua").check_dir_mode_0755(sdir), "inkstone_ai_chats dir mode is 0755 (got " .. vim.fn.getfperm(sdir) .. ")")

-- Remember active session state before cold stop + reload
local pre_st = chat.get_state()
local pre_sid = pre_st.active_acp_sid
local pre_hist_cnt = pre_st.history_count
local pre_model = pre_st.active_model
local pre_draft = pre_st.draft

-- Simulate full Neovim + ACP restart
acp.stop({ force = true })
chat.reload_workspace(tmp_repo)
local post_st = chat.get_state()
check(post_st.active_acp_sid == pre_sid and post_st.history_count == pre_hist_cnt
  and post_st.active_model == pre_model and post_st.draft == pre_draft
  and #post_st.injected_special >= 1 and #post_st.injected_files >= 1,
  "cold reload restored history, draft, model, injected context & acp_sid instantaneously")

-- Send follow-up turn: MUST seamlessly resume exact same acp_sid via session/resume!
local expected_turn = math.floor(pre_hist_cnt / 2) + 1
chat.send("重启后继续追问")
local res_ok = vim.wait(4000, function()
  local txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
  return txt:find("turn=" .. expected_turn, 1, true) ~= nil and txt:find("sid=" .. tostring(pre_sid), 1, true) ~= nil
end, 50)
check(res_ok, "cold restart follow-up resumed exact server sessionId via session/resume (turn=" .. expected_turn .. " sid=" .. tostring(pre_sid) .. ")")

-- Verify session/fork creates distinct server sid with cloned history
local forked_done = false
local forked_sess = nil
chat.fork_session(nil, function(_, fs)
  forked_sess = fs
  forked_done = true
end)
vim.wait(3000, function() return forked_done end, 40)
check(forked_done and forked_sess and forked_sess.acp_sid ~= nil and forked_sess.acp_sid ~= pre_sid
  and #forked_sess.history == chat.get_state().history_count,
  "fork_session created distinct server acp_sid with cloned history")

-- Verify session/list + session/load remote import
local listed = nil
local list_done = false
acp.list_sessions(tmp_repo, function(lerr, res)
  if not lerr then listed = res end
  list_done = true
end)
vim.wait(2000, function() return list_done end, 30)
check(list_done and listed and #listed >= 2, "acp.list_sessions returned persisted sessions (count=" .. tostring(listed and #listed) .. ")")

-- Clear local store & import a remote session back via session/load replay
chat.clear_persisted_store(tmp_repo)
chat.reload_workspace(tmp_repo)
local imp_done = false
local imp_sess = nil
chat.import_remote_session({ id = pre_sid, cwd = tmp_repo, title = "Imported Session" }, function(_, s)
  imp_sess = s
  imp_done = true
end)
vim.wait(3000, function() return imp_done end, 40)
check(imp_done and imp_sess and imp_sess.acp_sid == pre_sid and #imp_sess.history >= 2,
  "import_remote_session replayed history via session/load (msgs=" .. tostring(imp_sess and #imp_sess.history) .. ")")

-- The same remote id can exist on two providers. Never hand it to the other one.
local migrated = chat.new_session({ force = true, quiet = true })
migrated.acp_sid, migrated.acp_backend = pre_sid, "other-provider"
migrated.history = { { role = "user", text = "context" }, { role = "assistant", text = "answer" } }
chat.send("continue after backend switch")
check(vim.wait(4000, function()
  return not migrated.streaming and migrated.acp_backend == acp.status().active_bin
    and migrated.acp_sid ~= pre_sid and (migrated.history[#migrated.history].text or ""):find("recap=1", 1, true)
end, 30), "backend change starts a fresh session with local recap instead of resuming a foreign ID")

-- Verify expired/unknown acp_sid gracefully falls back to session/new with local recap!
local ghost = chat.new_session({ force = true, quiet = true })
ghost.acp_sid = "expired-nonexistent-sid"
ghost.acp_backend = acp.status().active_bin
ghost.acp_attached = false
ghost.history = {
  { role = "user", text = "旧上下文问题" },
  { role = "assistant", text = "旧上下文回答" },
}
chat.send("续聊触发降级")
local fb_ok = vim.wait(4000, function()
  local txt = table.concat(vim.api.nvim_buf_get_lines(chat.get_transcript_buf(), 0, -1, false), "\n")
  return txt:find("recap=1", 1, true) ~= nil
end, 50)
check(fb_ok and chat.get_state().active_acp_sid ~= "expired-nonexistent-sid",
  "expired acp_sid gracefully fell back to session/new with local recap=1")

chat.clear_persisted_store(tmp_repo)
chat.hide()

-- 9e. L2 Deep Review (:AiReview) + Read-Only Permission Policy + Multi-File 4-Pane Popup
ai.clear(0, true)
ai.review({ focus = "检查跨文件问题" })
local rev_ok = vim.wait(4000, function()
  return #ai._review_findings() == 2 and not ai._spinner_running()
end, 50)
check(rev_ok, "AiReview populated 2 multi-file findings (with read allowed & edit blocked)")
local rfs = ai._review_findings()
check(rfs[1] and rfs[1].message:find("rules=1", 1, true) ~= nil
  and rfs[1].message:find("map=1", 1, true) ~= nil
  and rfs[1].message:find("read_ok=1", 1, true) ~= nil
  and rfs[1].message:find("edit_blocked=1", 1, true) ~= nil,
  "AiReview injected rules + repo map and enforced read-only permission policy")

-- Statusline badge reflects workspace total (1 local / 2 total)
check(ai.status_badge(pbuf).text:find(":1/2", 1, true) ~= nil,
  "statusline badge shows local/workspace count (got " .. tostring(ai.status_badge(pbuf).text) .. ")")

-- Open multi-file 4-pane popup
vim.api.nvim_set_current_buf(pbuf)
ai.list_suggestions()
local mpop = ai._suggestions_popup()
check(mpop ~= nil and mpop.scope == "all" and mpop.multi_file == true and #mpop.filtered == 2,
  "AiList opened multi-file workspace popup with 2 items")
if mpop then
  -- Find cross-file fix item (mock_other_file.c)
  local other_idx = nil
  for i, r in ipairs(mpop.filtered) do
    if r.target and r.target.rel_path and r.target.rel_path:find("mock_other_file.c", 1, true) then
      other_idx = i
    end
  end
  check(other_idx ~= nil, "AiList displays relative filename for second file")
  if other_idx then
    while mpop.cursor ~= other_idx do
      vim.api.nvim_feedkeys("j", "tx", false)
    end
    ai._apply_popup_preview_now(mpop)
    local pcfg = vim.api.nvim_win_get_config(mpop.preview_win)
    local ptitle = type(pcfg.title) == "string" and pcfg.title or (type(pcfg.title) == "table" and pcfg.title[1][1] or "")
    check(ptitle:find("mock_other_file.c", 1, true) ~= nil, "multi-file preview title shows target file ('" .. ptitle .. "')")

    -- Apply cross-file fix with Y (popup MUST stay open & focused!)
    vim.api.nvim_feedkeys("Y2", "tx", false)
    vim.wait(100, function() return false end)
    check(ai._suggestions_popup() ~= nil and vim.api.nvim_get_current_win() == mpop.prompt_win,
      "cross-file Y kept popup open and focused")
    local obuf = mpop.filtered[mpop.cursor].target.bufnr
    check(obuf ~= nil and vim.api.nvim_buf_get_lines(obuf, 1, 2, false)[1] == "    return x + 1;",
      "cross-file Y edited mock_other_file.c buffer in-place")

    -- Revert cross-file fix with U
    vim.api.nvim_feedkeys("U2", "tx", false)
    vim.wait(100, function() return false end)
    check(vim.api.nvim_buf_get_lines(obuf, 1, 2, false)[1] == "    return x;",
      "cross-file U reverted mock_other_file.c buffer cleanly")

    -- Scope toggle S -> Buffer (1 item) -> Workspace (2 items)
    vim.api.nvim_feedkeys("S", "tx", false)
    check(mpop.scope == "buffer" and #mpop.filtered == 1, "AiList 'S' toggled to buffer scope (1 item)")
    vim.api.nvim_feedkeys("S", "tx", false)
    check(mpop.scope == "all" and #mpop.filtered == 2, "AiList 'S' toggled back to workspace scope (2 items)")

    -- Cross-file jump <CR>
    for i, r in ipairs(mpop.filtered) do
      if r.target and r.target.rel_path and r.target.rel_path:find("mock_other_file.c", 1, true) then
        while mpop.cursor ~= i do vim.api.nvim_feedkeys("j", "tx", false) end
        break
      end
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
    check(ai._suggestions_popup() == nil and vim.api.nvim_buf_get_name(0):find("mock_other_file.c", 1, true) ~= nil
      and vim.api.nvim_win_get_cursor(0)[1] == 2,
      "AiList <CR> jumped across files to mock_other_file.c:2")
  end
  ai._close_suggestions_popup()
end

-- Test :AiReviewDiff on a real temp git repo
local git_repo = dofile(tests_dir .. "/test_helpers.lua").tempdir()
vim.system({ "git", "init", "-q" }, { cwd = git_repo }):wait()
vim.system({ "git", "config", "user.email", "test@example.com" }, { cwd = git_repo }):wait()
vim.system({ "git", "config", "user.name", "Test" }, { cwd = git_repo }):wait()
vim.fn.writefile({ "int f() {", "    return 0;", "}" }, git_repo .. "/app.c")
for _, file in ipairs({ "mock_unsaved_test.c", "mock_other_file.c" }) do
  vim.fn.writefile({ "int f() {", "    return 0;", "}" }, git_repo .. "/" .. file)
end
vim.system({ "git", "add", "app.c", "mock_unsaved_test.c", "mock_other_file.c" }, { cwd = git_repo }):wait()
vim.system({ "git", "commit", "-qm", "init" }, { cwd = git_repo }):wait()
vim.fn.writefile({ "int f() {", "    return 1 / 0;", "}" }, git_repo .. "/app.c")
local gbuf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(gbuf, git_repo .. "/app.c")
vim.fn.bufload(gbuf)
vim.api.nvim_set_current_buf(gbuf)
ai.clear(0, true)
ai.review_diff()
local rdiff_ok = vim.wait(4000, function()
  return #ai._review_findings() == 2 and not ai._spinner_running()
end, 50)
check(rdiff_ok and ai._review_findings()[1].message:find("diff=1", 1, true) ~= nil,
  "AiReviewDiff sent real git diff and parsed multi-file findings")

-- 9f. Persistent Code Analysis Findings (ai_store.lua)
local astore = ai._store
ai.clear(0, true)
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, {
  "int main_fn(int a, int b) { // UNSAVED_MARKER",
  "    return a / b;",
  "}",
})
vim.api.nvim_set_current_buf(pbuf)
ai.analyze(pbuf, { force = true, manual = true })
local p9f_ok = vim.wait(4000, function()
  return #ai._get_suggestions(pbuf) == 2 and not ai._spinner_running()
end, 50)
check(p9f_ok, "9f: analyzed pbuf and persisted 2 findings")

local fdir = astore.store_dir()
local fpath = astore.store_path(tmp_repo)
check(vim.fn.filereadable(fpath) == 1, "9f: findings snapshot saved to " .. fpath)
check(dofile(tests_dir .. "/test_helpers.lua").check_dir_mode_0755(fdir), "9f: inkstone_ai_findings dir mode is 0755 (got " .. vim.fn.getfperm(fdir) .. ")")

-- Apply fix (Y) on pbuf inside popup, then simulate cold restart
local tel9f = require("inkstone.plugins.telemetry")
vim.g.inkstone_telemetry_headless = true
ai.list_suggestions()
local spop = ai._suggestions_popup()
check(spop ~= nil, "9f: opened popup to apply fix")
if spop then
  local fix_i = nil
  for i, r in ipairs(spop.filtered) do
    if r.finding.suggestion then fix_i = i; break end
  end
  while fix_i and spop.cursor ~= fix_i do
    vim.api.nvim_feedkeys("j", "tx", false)
  end
  vim.api.nvim_feedkeys("Y2", "tx", false)
  vim.wait(80, function() return false end)
  ai._close_suggestions_popup()
end
check(vim.api.nvim_buf_get_lines(pbuf, 1, 2, false)[1] == "    if (b == 0) return 0;",
  "9f: Y applied fix before simulated restart")

local applied9f = tel9f._events()[#tel9f._events()]
-- Simulate full Neovim cold restart (reset in-memory runtime + reload JSON from disk)
ai._reset_runtime_for_test(pbuf, tmp_repo)
check(#ai._get_suggestions(pbuf) == 0 and ai._get_buf_state(pbuf).last_hash == nil,
  "9f: runtime reset cleared in-memory suggestions and last_hash")
ai._restore_buf(pbuf)
local restored_sugs = ai._get_suggestions(pbuf)
local restored_bs = ai._get_buf_state(pbuf)
local restored_acc = nil
for _, f in ipairs(restored_sugs) do
  if f.accepted then restored_acc = f end
end
check(#restored_sugs == 2 and restored_acc ~= nil and restored_bs.last_hash ~= nil,
  "9f: cold restart restored 2 findings, accepted=true & last_hash (got n=" .. #restored_sugs .. ")")

check(restored_acc and restored_acc.applied_at and restored_acc.feedback_id == applied9f.meta.finding_id,
  "9f: finding identity and apply time survive restart (#122)")
check(restored_acc and restored_acc.l1_session and restored_acc.l1_turn
  and restored_acc.l1_session == applied9f.meta.session and restored_acc.l1_turn == applied9f.meta.turn,
  "#134: finding retains its analysis session and turn across restart")
-- Verify U rollback works AFTER cold restart!
ai.list_suggestions()
spop = ai._suggestions_popup()
if spop then
  local acc_i = nil
  for i, r in ipairs(spop.filtered) do
    if r.finding.accepted then acc_i = i; break end
  end
  while acc_i and spop.cursor ~= acc_i do
    vim.api.nvim_feedkeys("j", "tx", false)
  end
  vim.api.nvim_feedkeys("U2", "tx", false)
  vim.wait(80, function() return false end)
  ai._close_suggestions_popup()
end
check(vim.api.nvim_buf_get_lines(pbuf, 1, 2, false)[1] == "    return a / b;",
  "9f: U reverted applied fix cleanly after cold restart")

local reverted9f = tel9f._events()[#tel9f._events()]
check(reverted9f.kind == "ai_reverted" and reverted9f.meta.finding_id == applied9f.meta.finding_id
  and reverted9f.meta.elapsed_sec >= 0 and reverted9f.meta.method == "panel", "9f: panel reversion linked to earlier apply (#122)")
vim.g.inkstone_telemetry_headless = nil
-- External edit validation: modify unrelated line -> findings kept, last_hash=nil
local cur_p = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
cur_p[1] = "int main_fn(int a, int b) { // UNSAVED_MARKER EDITED_HEADER"
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, cur_p)
ai._reset_runtime_for_test(pbuf, tmp_repo)
ai._restore_buf(pbuf)
check(#ai._get_suggestions(pbuf) == 2 and ai._get_buf_state(pbuf).last_hash == nil,
  "9f: unrelated line edit kept both findings with last_hash=nil")

-- External edit validation: modify target line -> changed finding pruned, unrelated finding kept
cur_p = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
cur_p[2] = "    return (b != 0) ? (a / b) : 0;"
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, cur_p)
ai._reset_runtime_for_test(pbuf, tmp_repo)
ai._restore_buf(pbuf)
check(#ai._get_suggestions(pbuf) == 1,
  "9f: target line edit pruned stale finding and kept unchanged finding (got " .. #ai._get_suggestions(pbuf) .. ")")

-- Restore original pbuf lines for dismissed fingerprint test
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, {
  "int main_fn(int a, int b) { // UNSAVED_MARKER",
  "    return a / b;",
  "}",
})
ai.clear(0, true)
ai.analyze(pbuf, { force = true, manual = true })
vim.wait(4000, function() return #ai._get_suggestions(pbuf) == 2 and not ai._spinner_running() end, 50)
-- Dismiss the fix suggestion via D in popup
ai.list_suggestions()
spop = ai._suggestions_popup()
if spop then
  local fix_i = nil
  for i, r in ipairs(spop.filtered) do
    if r.finding.suggestion then fix_i = i; break end
  end
  while fix_i and spop.cursor ~= fix_i do
    vim.api.nvim_feedkeys("j", "tx", false)
  end
  vim.api.nvim_feedkeys("D2", "tx", false)
  vim.wait(80, function() return false end)
  ai._close_suggestions_popup()
end
check(astore.dismissed_count(tmp_repo) == 1, "9f: D persisted 1 dismissed fingerprint")

-- Re-run analyze on unchanged code -> dismissed finding suppressed (only 1 returned)
ai.analyze(pbuf, { force = true, manual = true })
local sup_ok = vim.wait(4000, function()
  return not ai._spinner_running() and #ai._get_suggestions(pbuf) == 1
end, 50)
check(sup_ok and #ai._get_suggestions(pbuf) == 1,
  "9f: dismissed fingerprint suppressed repeated suggestion on unchanged code (got " .. #ai._get_suggestions(pbuf) .. ")")

-- :AiClear (non-bang) clears findings while preserving dismissed fingerprints
ai.clear(pbuf, false)
check(#ai._get_suggestions(pbuf) == 0 and astore.dismissed_count(tmp_repo) == 1,
  "9f: :AiClear cleared current file findings but preserved dismissed fingerprint")

-- Modify target line code -> dismissed fingerprint auto-expires and suggestion reappears!
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, {
  "int main_fn(int a, int b) { // UNSAVED_MARKER",
  "    return a / b + 0; // changed line",
  "}",
})
ai.analyze(pbuf, { force = true, manual = true })
local exp_ok = vim.wait(4000, function()
  return not ai._spinner_running() and #ai._get_suggestions(pbuf) == 2
end, 50)
check(exp_ok and #ai._get_suggestions(pbuf) == 2,
  "9f: modifying target line auto-expired dismissed fingerprint (got " .. #ai._get_suggestions(pbuf) .. ")")

-- #194: <leader>ax / <leader>aX require danger confirmation (default cancel; empty skips modal)
vim.api.nvim_set_current_buf(pbuf)
do
  local pre_n = #ai._get_suggestions(pbuf)
  local prev_dis = astore.dismissed_count(tmp_repo)
  vim.api.nvim_feedkeys(vim.keycode("<Space>ax"), "mx", false)
  local ax_win = vim.api.nvim_get_current_win()
  local ax_wh = vim.wo[ax_win].winhighlight
  vim.api.nvim_feedkeys("1", "tx", false)
  check(ax_wh:find("InkstoneFloatBorderDanger", 1, true) ~= nil and #ai._get_suggestions(pbuf) == pre_n,
    "#194: <leader>ax opens danger confirm and cancelling preserves current file suggestions")
  vim.api.nvim_feedkeys(vim.keycode("<Space>ax"), "mx", false)
  vim.api.nvim_feedkeys("2", "tx", false)
  check(#ai._get_suggestions(pbuf) == 0 and astore.dismissed_count(tmp_repo) == prev_dis,
    "#194: <leader>ax confirmed clears current file suggestions while preserving dismissed fingerprints")
  local before_empty_w = vim.api.nvim_get_current_win()
  vim.api.nvim_feedkeys(vim.keycode("<Space>ax"), "mx", false)
  check(vim.api.nvim_get_current_win() == before_empty_w,
    "#194: <leader>ax skips confirmation modal when current file has nothing to clear")
end

-- Restore one suggestion before verifying <leader>aX cancel + confirm flow
do
  ai.analyze(pbuf, { force = true, manual = true })
  vim.wait(4000, function() return not ai._spinner_running() and #ai._get_suggestions(pbuf) >= 1 end, 50)
  vim.api.nvim_feedkeys(vim.keycode("<Space>aX"), "mx", false)
  local ax_all_win = vim.api.nvim_get_current_win()
  local ax_all_wh = vim.wo[ax_all_win].winhighlight
  vim.api.nvim_feedkeys("1", "tx", false)
  check(ax_all_wh:find("InkstoneFloatBorderDanger", 1, true) ~= nil and #ai._get_suggestions(pbuf) >= 1,
    "#194: <leader>aX opens danger confirm and cancelling preserves workspace suggestions")
  vim.api.nvim_feedkeys(vim.keycode("<Space>aX"), "mx", false)
  vim.api.nvim_feedkeys("2", "tx", false)
  check(#ai._get_suggestions(pbuf) == 0 and astore.dismissed_count(tmp_repo) == 0,
    "#186/#194: aX confirmed clears all suggestions and dismissed fingerprints")
end
ai.review({ focus = "persist review test" })
local rrev_ok = vim.wait(4000, function()
  return #ai._review_findings() == 2 and not ai._spinner_running()
end, 50)
check(rrev_ok, "9f: AiReview persisted 2 multi-file findings")
ai._reset_runtime_for_test(pbuf, tmp_repo)
check(#ai._review_findings() == 0, "9f: runtime reset cleared in-memory review_findings")
ai.list_suggestions()
local rpop = ai._suggestions_popup()
check(rpop ~= nil and #ai._review_findings() == 2 and #rpop.filtered == 2 and rpop.scope == "all",
  "9f: AiList restored 2 workspace review findings after cold restart (rev=" .. #ai._review_findings() .. " filt=" .. tostring(rpop and #rpop.filtered) .. " scope=" .. tostring(rpop and rpop.scope) .. ")")
ai._close_suggestions_popup()

-- 9g. Batch 3 AI Chat & Context checks (#35, #36, #37, #38, #39, #57)
check(ctx.tray_select_all(tmp_repo) == true and #ctx.tray_items() == 7,
  "9g: tray_select_all selected all 7 context kinds (#37/@org)")
check(ctx.tray_select_all(tmp_repo) == false and #ctx.tray_items() == 0,
  "9g: second tray_select_all cleared all context kinds (#37)")
local dm_res = ctx.parse_mentions("@dir:" .. tmp_repo, tmp_repo)
check(dm_res.items and #dm_res.items >= 3, "9g: parse_mentions expanded @dir: recursively (" .. #dm_res.items .. " files) (#39)")

-- 9i. Org context integration (repo TODO/NOTES, :INKSTONE-AI: incl. journal/, :<repo>: excl. journal/, skip archive/reports)
do
  local saved_org_dir = vim.g.inkstone_org_dir
  local saved_org_ctx = vim.g.inkstone_ai_org_context
  local org_root = tmp_repo .. "_org_notes"
  local proj_dir = tmp_repo .. "/my-app"
  vim.fn.mkdir(proj_dir, "p", 0x1ed)
  vim.fn.mkdir(org_root .. "/journal", "p", 0x1ed)
  vim.fn.mkdir(org_root .. "/archive", "p", 0x1ed)
  vim.fn.mkdir(org_root .. "/reports", "p", 0x1ed)
  vim.g.inkstone_org_dir = org_root
  vim.g.inkstone_ai_org_context = true

  vim.fn.writefile({
    "## DOING [#A] 实现缓存层 @due(2026-12-30)",
    "## TODO 支持流式解析",
    "## DONE 已完成旧任务",
    "## CANCEL 已取消任务",
  }, proj_dir .. "/TODO.md")
  vim.fn.writefile({
    "## 架构设计",
    "保持零外部依赖。",
    "## DONE 废弃方案",
    "不要包含我。",
  }, proj_dir .. "/NOTES.md")
  vim.fn.writefile({
    "## 个人偏好 :INKSTONE-AI:",
    "优先简洁正交设计，避免过度抽象。",
    "## 其他项目 :otherproj:",
    "不应串入当前项目。",
    "## My App 设计备忘 :my-app:",
    "后续会接入多后端插件。",
  }, org_root .. "/design.md")
  vim.fn.writefile({
    "## 今日思考 :INKSTONE-AI:",
    "报错信息需要附带可执行修复建议。",
    "## 私密日记",
    "绝不应泄露。",
    "## 日记项目杂念 :my-app:",
    "未打 INKSTONE-AI 的日记不应抽取。",
  }, org_root .. "/journal/2026-12-25.md")
  vim.fn.writefile({
    "## 归档偏好 :INKSTONE-AI:",
    "archive 目录不应被抽取。",
  }, org_root .. "/archive/old.md")
  vim.fn.writefile({
    "## 报告 :INKSTONE-AI:",
    "reports 目录不应被抽取。",
  }, org_root .. "/reports/weekly.md")

  local oc = ctx.org_context(proj_dir, { max_chars = 4000 })
  check(oc.text ~= nil and oc.hash ~= nil and oc.badge ~= nil,
    "9i: org_context returned text, hash, and badge (badge=" .. tostring(oc.badge) .. ")")
  check(oc.text:find("实现缓存层", 1, true) ~= nil
    and oc.text:find("支持流式解析", 1, true) ~= nil
    and oc.text:find("已完成旧任务", 1, true) == nil
    and oc.text:find("已取消任务", 1, true) == nil,
    "9i: org_context included open repo TODOs and excluded DONE/CANCEL")
  check(oc.text:find("保持零外部依赖", 1, true) ~= nil
    and oc.text:find("废弃方案", 1, true) == nil,
    "9i: org_context included repo NOTES.md and excluded DONE subtree")
  check(oc.text:find("优先简洁正交设计", 1, true) ~= nil
    and oc.text:find("后续会接入多后端插件", 1, true) ~= nil
    and oc.text:find("不应串入当前项目", 1, true) == nil,
    "9i: org_context extracted :INKSTONE-AI: and :<repo>: while excluding other repos")
  check(oc.text:find("报错信息需要附带可执行修复建议", 1, true) ~= nil
    and oc.text:find("绝不应泄露", 1, true) == nil
    and oc.text:find("未打 INKSTONE-AI 的日记不应抽取", 1, true) == nil,
    "9i: journal/ only extracted entries tagged :INKSTONE-AI:")
  check(oc.text:find("archive 目录不应被抽取", 1, true) == nil
    and oc.text:find("reports 目录不应被抽取", 1, true) == nil,
    "9i: archive/ and reports/ strictly excluded even with :INKSTONE-AI:")

  -- @org mention parsing & bundle inclusion
  local om = ctx.parse_mentions("请检查 @org 计划冲突", proj_dir)
  check(#om.items == 1 and om.items[1].kind == "org", "9i: parse_mentions parsed @org")
  local got_bundle = nil
  ctx.build_bundle({
    bufnr = buf,
    root = proj_dir,
    include_org = true,
    include_rules = false,
    include_repo_map = false,
  }, function(b) got_bundle = b end)
  vim.wait(300, function() return got_bundle ~= nil end, 20)
  check(got_bundle ~= nil and got_bundle.org_hash == oc.hash
    and got_bundle.text:find("实现缓存层", 1, true) ~= nil
    and table.concat(got_bundle.special_injected or {}, ","):find("Org(", 1, true) ~= nil,
    "9i: build_bundle injected Org context with hash and Org(...) special tag")

  -- L1 prompt embeds Org context & design category
  local l1_prompt = ai._build_analysis_prompt(buf, 1, 3, { org_context_text = oc.text })
  check(l1_prompt:find("Project Org Context", 1, true) ~= nil
    and l1_prompt:find("design", 1, true) ~= nil
    and l1_prompt:find("实现缓存层", 1, true) ~= nil,
    "9i: L1 analysis prompt embeds Org context and design category")

  -- Hash updates immediately when TODO.md changes
  vim.fn.writefile({ "## DOING [#A] 新增并发限流" }, proj_dir .. "/TODO.md")
  local oc2 = ctx.org_context(proj_dir, { max_chars = 4000 })
  check(oc2.hash ~= oc.hash and oc2.text:find("新增并发限流", 1, true) ~= nil,
    "9i: org_context hash updates immediately when TODO.md changes")

  -- L1 rotation limit = 8 and rotation re-injects rules & org_context (regression for stale sid check)
  check(ai._config().max_turns_per_session == 8,
    "9i: L1 max_turns_per_session defaults to 8 (got " .. tostring(ai._config().max_turns_per_session) .. ")")
  ai._set_analysis_session_for_test("sid_rot_test", proj_dir, 3, true, oc.hash)
  local wr1, nb1, no1 = ai._should_inject_l1_context(proj_dir, oc.hash)
  check(not wr1 and not nb1 and not no1,
    "9i: L1 mid-session same org_hash skips redundant rules/org re-injection")
  local wr2, nb2, no2 = ai._should_inject_l1_context(proj_dir, oc2.hash)
  check(not wr2 and not nb2 and no2,
    "9i: L1 mid-session changed org_hash re-injects only org_context")
  ai._set_analysis_session_for_test("sid_rot_test", proj_dir, 8, true, oc.hash)
  local wr3, nb3, no3 = ai._should_inject_l1_context(proj_dir, oc.hash)
  check(wr3 and nb3 and no3,
    "9i: L1 rotation at turn 8 re-injects both project_rules and org_context")

  vim.g.inkstone_org_dir = saved_org_dir
  vim.g.inkstone_ai_org_context = saved_org_ctx
  vim.fn.delete(org_root, "rf")
  vim.fn.delete(proj_dir, "rf")
end
local cur_sid = chat.get_state().active_session_id
check(chat.rename_session(cur_sid, "重构网络层") == true and chat.get_state().sessions[chat.get_state().active_idx].title == "重构网络层",
  "9g: rename_session updated session title (#35)")
local tstats = chat._session_token_stats()
check(type(tstats) == "table" and tstats.hl ~= nil and tstats.limit == 200000 and tstats.estimated == true,
  "9g: _session_token_stats defaults to 200k estimated (#36)")
check(ctx.estimate_text_tokens("hello world") == ctx.estimate_tokens(11),
  "9g: estimate_text_tokens matches ASCII byte estimate")
check(ctx.estimate_text_tokens(string.rep("中", 100)) == 65
  and ctx.estimate_text_tokens(string.rep("中", 100)) < ctx.estimate_tokens(300),
  "9g: estimate_text_tokens avoids overestimating CJK UTF-8")
do
  local saved_lim = vim.g.inkstone_ai_session_token_limit
  vim.g.inkstone_ai_session_token_limit = nil
  local mock_s = { history = { { role = "user", text = "hi" } }, injected_files = {}, ctx_used = 42000, ctx_size = 1000000 }
  local ts_real = chat._session_token_stats(mock_s)
  check(ts_real.tokens == 42000 and ts_real.limit == 1000000 and ts_real.pct == 4 and ts_real.estimated == false,
    "9g: _session_token_stats prefers ACP usage_update used/size")
  mock_s.ctx_used, mock_s.ctx_size = 512, 1024
  local ts_small = chat._session_token_stats(mock_s)
  check(ts_small.tokens == 512 and ts_small.limit == 200000 and ts_small.estimated == false,
    "9g: _session_token_stats ignores tiny ctx_size < 4000")
  mock_s.ctx_used, mock_s.ctx_size = 42000, 1000000
  vim.g.inkstone_ai_session_token_limit = 150000
  local ts_override = chat._session_token_stats(mock_s)
  check(ts_override.limit == 150000 and ts_override.tokens == 42000,
    "9g: explicit inkstone_ai_session_token_limit overrides ACP ctx_size")
  vim.g.inkstone_ai_session_token_limit = saved_lim
end
local st_ui = chat.open_sessions_manager({ reopen_chat = false })
local sbuf_txt = table.concat(vim.api.nvim_buf_get_lines(st_ui.buf, 0, -1, false), "\n")
check(sbuf_txt:find("token使用量:", 1, true) ~= nil and sbuf_txt:find(">=90%", 1, true) ~= nil and sbuf_txt:find("重构网络层", 1, true) ~= nil,
  "9g: sessions manager renders ASCII >=90% token heatmap legend and renamed session (#23/#35/#36)")
local dprev = ctx.preview_dir_files(tmp_repo, 50)
check(type(dprev) == "table" and #dprev.files >= 3 and dprev.total_tokens >= 0,
  "9g: ai_context.preview_dir_files summarizes files and token estimate (#24)")
vim.api.nvim_win_close(st_ui.win, true)

-- Sessions manager: adaptive width, titles truncated to 30 chars (ASCII ...), columns aligned by display width
do
  local saved_cols = vim.o.columns
  vim.o.columns = 160
  local short_ui = chat.open_sessions_manager({ reopen_chat = false })
  local short_w = vim.api.nvim_win_get_width(short_ui.win)
  local short_max = 0
  for i, l in ipairs(vim.api.nvim_buf_get_lines(short_ui.buf, 0, -1, false)) do
    if i ~= 3 then
      short_max = math.max(short_max, vim.fn.strdisplaywidth(l))
    end
  end
  check(short_w < 100 and short_w <= math.max(68, short_max + 4),
    "9g: sessions manager stays compact on wide terminal for short titles (w=" .. short_w .. " max=" .. short_max .. ")")
  vim.api.nvim_win_close(short_ui.win, true)

  local mid_s = chat.new_session({ force = true, quiet = true })
  chat.rename_session(mid_s.id, "这是一个超过二十个字符的超长会话名称测试一二")
  local long_s = chat.new_session({ force = true, quiet = true })
  chat.rename_session(long_s.id, "这是一个超过三十个字符的超长会话名称测试一二三四五六七八九十甲乙")
  local al_ui = chat.open_sessions_manager({ reopen_chat = false })
  local al_w = vim.api.nvim_win_get_width(al_ui.win)
  local al_lines = vim.api.nvim_buf_get_lines(al_ui.buf, 0, -1, false)
  local al_txt = table.concat(al_lines, "\n")
  local al_max = 0
  for i, l in ipairs(al_lines) do
    if i ~= 3 then
      al_max = math.max(al_max, vim.fn.strdisplaywidth(l))
    end
  end
  check(al_w > short_w and al_w >= al_max and al_w <= 132,
    "9g: sessions manager expands width for long titles (short=" .. short_w .. " long=" .. al_w .. " max=" .. al_max .. ")")
  check(al_txt:find("这是一个超过二十个字符的超长会话名称测试一二", 1, true) ~= nil,
    "9g: sessions manager keeps 22-char CJK title untruncated (<= 30 chars)")
  check(al_txt:find("这是一个超过三十个字符的超长会话名称测试一二三四五六七...", 1, true) ~= nil
    and al_txt:find("…", 1, true) == nil
    and al_txt:find("一二三四五六七八", 1, true) == nil,
    "9g: sessions manager truncates long titles to 30 chars with ASCII ...")
  local function dcol(row, pat)
    local s = row:find(pat)
    return s and vim.fn.strdisplaywidth(row:sub(1, s - 1)) or nil
  end
  local cols_id, cols_model, cols_tok, cols_tag = {}, {}, {}, {}
  local row_count = 0
  for _, row in ipairs(al_lines) do
    if row:find("#%d+") and (row:find("%[live%]$") or row:find("%[saved%]$") or row:find("%[new%]$")) then
      row_count = row_count + 1
      cols_id[dcol(row, "#%d+") or -1] = true
      cols_model[dcol(row, "%[[^%]]+%]") or -1] = true
      cols_tok[dcol(row, "~[%d%.k]+%(") or -1] = true
      cols_tag[dcol(row, "%[[%a]+%]$") or -1] = true
    end
  end
  local function single(t) local n = 0; for k in pairs(t) do if k < 0 then return false end n = n + 1 end return n == 1 end
  check(row_count >= 3 and single(cols_id) and single(cols_model) and single(cols_tok) and single(cols_tag),
    "9g: sessions manager columns aligned by display width across CJK/ASCII titles (rows=" .. row_count .. ")")
  vim.api.nvim_win_close(al_ui.win, true)
  vim.o.columns = saved_cols
end
local f_ui = chat.open_files_viewer({ reopen_chat = false })
local fbuf_txt = table.concat(vim.api.nvim_buf_get_lines(f_ui.buf, 0, -1, false), "\n")
check(fbuf_txt:find("tokens", 1, true) ~= nil and fbuf_txt:find("个文件", 1, true) ~= nil,
  "9g: files viewer shows file count and total token summary (#38)")
vim.api.nvim_win_close(f_ui.win, true)

-- 9h. Batch 5 checks: tolerant JSON parsing (#3), AI Chat bubbles (#4/#65), chat telemetry (#6), ACP queue (#1/#64)
local parsed_tc, ok_tc = ai._parse_findings('Some intro\n```json\n[{"line":1,"title":"old","message":"stale"}]\n```\nRevised:\n```json\n[{"line":2,"title":"fixed","message":"ok",},]\n```', 10)
check(ok_tc and #parsed_tc == 1 and parsed_tc[1].title == "fixed",
  "9h: _parse_findings strips trailing commas and prefers last valid JSON array (#3)")

-- Verify AI Chat renders right-aligned user bubble & left-aligned assistant bubble with distinct bg highlights
local prev_tel_headless = vim.g.inkstone_telemetry_headless
vim.g.inkstone_telemetry_headless = true
chat.open({ focus = "input", keep_context = true, start_insert = false })
local t_before = chat.get_state()
local prev_chats = require("inkstone.plugins.telemetry")._state().stats.ai.chats or 0
chat.send("这是一条用于验证右侧气泡对齐和最大宽度换行限制的测试消息，确保不会铺满整个对话框。")
local q_done = vim.wait(4000, function()
  local st = chat.get_state()
  return not st.streaming and st.history_count >= t_before.history_count + 2
end, 50)
check(q_done, "9h: chat.send completed reply for bubble layout check")
local tbuf = chat.get_transcript_buf()
local twin = chat.get_transcript_win()
if tbuf and twin then
  local tlines = vim.api.nvim_buf_get_lines(tbuf, 0, -1, false)
  local marks = vim.api.nvim_buf_get_extmarks(tbuf, chat._chat_ns, 0, -1, { details = true })
  local saw_user_hl, saw_asst_hl, user_right_aligned = false, false, false
  for _, m in ipairs(marks) do
    local row0, col0, det = m[2], m[3], m[4]
    if det.hl_group == "InkstoneChatUserBg" or det.hl_group == "InkstoneChatUserHeader" then
      saw_user_hl = true
      if col0 > 0 then user_right_aligned = true end
    elseif det.hl_group == "InkstoneChatAssistantBg" or det.hl_group == "InkstoneChatAssistantHeader" then
      saw_asst_hl = true
    end
  end
  check(saw_user_hl and saw_asst_hl and user_right_aligned,
    "9h: chat transcript renders right-aligned user bubble & left-aligned assistant bubble (#4/#65)")
  check(#tlines >= 4, "9h: chat bubble transcript populated lines")
end
chat.hide()
local new_chats = require("inkstone.plugins.telemetry")._state().stats.ai.chats or 0
vim.g.inkstone_telemetry_headless = prev_tel_headless
check(new_chats >= prev_chats + 1, "9h: chat.send recorded telemetry stats.ai.chats (#6)")

-- Verify rapid consecutive chat.send() calls queue cleanly and BOTH receive replies (#1/#64)
local before_cnt = chat.get_state().history_count
chat.send("rapid first message")
chat.send("rapid second message")
local both_done = vim.wait(6000, function()
  local st = chat.get_state()
  return not st.streaming and st.history_count >= before_cnt + 4
end, 50)
local st_after = chat.get_state()
local h_len = #st_after.history
local r1_ok = h_len >= 4 and (st_after.history[h_len - 2].text or "") ~= ""
local r2_ok = h_len >= 4 and (st_after.history[h_len].text or "") ~= ""
check(both_done and r1_ok and r2_ok, "9h: rapid consecutive chat.send queued and delivered both replies (#1/#64)")
chat.hide()

-- #100/#103: AI Chat Bash-style <C-p>/<C-n> input history navigation + draft stash/restore
do
  ai.ask()
  local ib = chat.get_input_buf()
  local cp_map = nil
  local cn_map = nil
  vim.api.nvim_buf_call(ib, function()
    cp_map = vim.fn.maparg("<C-p>", "i", false, true)
    cn_map = vim.fn.maparg("<C-n>", "i", false, true)
  end)
  check(cp_map ~= nil and type(cp_map.callback) == "function" and cn_map ~= nil and type(cn_map.callback) == "function",
    "10: AiChat input_buf maps <C-p>/<C-n> for Bash-style history (#100/#103)")
  vim.api.nvim_buf_set_lines(ib, 0, -1, false, { "unsent draft" })
  vim.api.nvim_win_set_cursor(chat.get_input_win(), { 1, #"unsent draft" })
  -- Exercise Insert-mode <C-p>/<C-n> callbacks + real TextChangedI events between steps (#103)
  local function fire_changedi(buf)
    vim.api.nvim_exec_autocmds("TextChangedI", { buffer = buf })
    vim.wait(20, function() return false end)
  end
  cp_map.callback()
  fire_changedi(ib)
  local h1 = vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1]
  cp_map.callback()
  fire_changedi(ib)
  local h2 = vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1]
  cn_map.callback()
  fire_changedi(ib)
  local h3 = vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1]
  cn_map.callback()
  fire_changedi(ib)
  local h4 = vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1]
  check(h1 == "rapid second message" and h2 == "rapid first message" and h3 == "rapid second message" and h4 == "unsent draft",
    string.format("10: AiChat Insert <C-p>/<C-n> survived TextChangedI and restored draft (%q/%q/%q/%q) (#103)", h1, h2, h3, h4))

  -- Also verify real Normal-mode <C-p>/<C-n> keymaps via feedkeys (#103)
  local tc = function(k) return vim.api.nvim_replace_termcodes(k, true, false, true) end
  vim.api.nvim_set_current_win(chat.get_input_win())
  vim.api.nvim_feedkeys(tc("<C-p>"), "tx", false)
  vim.wait(20, function() return false end)
  local n_h1 = vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1]
  vim.api.nvim_feedkeys(tc("<C-n>"), "tx", false)
  vim.wait(20, function() return false end)
  local n_h2 = vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1]
  check(n_h1 == "rapid second message" and n_h2 == "unsent draft",
    string.format("10: AiChat Normal <C-p>/<C-n> feedkeys navigated history (%q/%q) (#103)", n_h1, n_h2))

  -- Brand-new empty session can still recall workspace history with <C-p> (#103)
  chat.new_session({ force = true, quiet = true })
  local ib2 = chat.get_input_buf()
  vim.api.nvim_set_current_win(chat.get_input_win())
  vim.api.nvim_feedkeys(tc("<C-p>"), "tx", false)
  vim.wait(20, function() return false end)
  local cross_h = vim.api.nvim_buf_get_lines(ib2, 0, 1, false)[1]
  check(cross_h == "rapid second message",
    "10: AiChat new empty session recalled workspace history via <C-p> (got " .. tostring(cross_h) .. ") (#103)")
  chat.hide()
end

-- #102, #102 #F1 & #102 #F2: Statusline running spinner + blinking unread notification when hidden
do
  local statusline = require("inkstone.plugins.statusline")
  local n_hl = vim.api.nvim_get_hl(0, { name = "InkstoneAiNotify", link = false })
  local nd_hl = vim.api.nvim_get_hl(0, { name = "InkstoneAiNotifyDim", link = false })
  local cb_hl = vim.api.nvim_get_hl(0, { name = "InkstoneChatBusy", link = false })
  check(type(n_hl) == "table" and (n_hl.bg ~= nil or n_hl.ctermbg ~= nil),
    "11: highlight group defined: InkstoneAiNotify (#102)")
  check(type(nd_hl) == "table" and (nd_hl.bg ~= nil or nd_hl.ctermbg ~= nil),
    "11: highlight group defined: InkstoneAiNotifyDim (#102 #F2)")
  check(type(cb_hl) == "table" and (cb_hl.fg ~= nil or cb_hl.ctermfg ~= nil),
    "11: highlight group defined: InkstoneChatBusy (#102 #F1)")
  vim.g.inkstone_notify_blink_ms = 50
  chat.clear_unread_reply()
  local before_n = chat.get_state().history_count
  chat.send("notify while hidden test")
  local busy_stl = statusline.render()
  local cur_b = vim.api.nvim_get_current_buf()
  local prev_hints = vim.b[cur_b].inkstone_status_hints
  vim.b[cur_b].inkstone_status_hints = { label = "MockPanel", hints = { { "q", "关" } } }
  local busy_ctx_stl = statusline.render()
  vim.b[cur_b].inkstone_status_hints = prev_hints
  check(chat.is_busy()
    and statusline._spinner_running()
    and busy_stl:find("InkstoneChatBusy", 1, true) ~= nil
    and busy_stl:find("Chat", 1, true) ~= nil
    and busy_ctx_stl:find("InkstoneChatBusy", 1, true) ~= nil,
    "11: statusline shows dedicated InkstoneChatBusy spinner while Chat runs (#102 #F1)")
  chat.hide()
  local hidden_done = vim.wait(4000, function()
    local st = chat.get_state()
    return not st.streaming and st.history_count >= before_n + 2 and chat.has_unread_reply()
  end, 40)
  local stl = statusline.render()
  local saw_dim = vim.wait(400, function()
    return statusline.render():find("InkstoneAiNotifyDim", 1, true) ~= nil
  end, 15)
  check(hidden_done and chat.has_unread_reply()
    and not chat.is_busy()
    and not statusline._spinner_running()
    and statusline._blink_running()
    and saw_dim
    and (stl:find("InkstoneAiNotify", 1, true) ~= nil)
    and stl:find("! Chat新回复", 1, true) ~= nil
    and stl:find("★", 1, true) == nil,
    "11: statusline shows blinking '! Chat新回复' (InkstoneAiNotify <-> InkstoneAiNotifyDim) when reply completes while hidden (#102/#102 #F2)")
  chat.open({ focus = "input", keep_context = true, start_insert = false })
  local stl_after = statusline.render()
  check(not chat.has_unread_reply()
    and not statusline._blink_running()
    and stl_after:find("Chat新回复", 1, true) == nil,
    "11: opening AI Chat clears unread notification pill and stops blink timer (#102/#102 #F2)")
  vim.g.inkstone_notify_blink_ms = nil
  chat.hide()

  -- Cancelled turn while hidden must NOT raise unread notification
  chat.send("will cancel before reply")
  chat.hide()
  chat.cancel()
  vim.wait(120, function() return false end)
  check(not chat.has_unread_reply() and not chat.is_busy(),
    "11: cancelled AI Chat turn clears busy state and does not raise unread notification (#102/#102 #F1)")
end

-- #56: open_diff_preview enforces readonly, status_hints, strict navigation & no bare g/G
do
  local dbuf, dwin = ai._open_diff_preview(buf, 1, 1, "local fixed = 1", "DiffTest", function() end)
  local gmap = vim.fn.maparg("g", "n", false, true)
  local Gmap = vim.fn.maparg("G", "n", false, true)
  local imap = vim.fn.maparg("i", "n", false, true)
  check(vim.bo[dbuf].readonly == true
    and vim.bo[dbuf].modifiable == false
    and vim.b[dbuf].inkstone_status_hints ~= nil
    and imap.rhs == "<Nop>"
    and (not gmap or gmap.buffer ~= 1)
    and (not Gmap or Gmap.buffer ~= 1),
    "open_diff_preview is readonly with status_hints, blocks edits, keeps bare g/G unbound (#56)")
  pcall(vim.api.nvim_win_close, dwin, true)
end

-- #47: undoing an applied AI fix via editor `u` syncs finding.accepted = false
do
  local ubuf = vim.api.nvim_create_buf(false, true)
  vim.bo[ubuf].buftype = ""
  local ufile = tmp_repo .. "/undo_sync.lua"
  vim.fn.writefile({ "local a = 1", "local b = 2", "local c = 3" }, ufile)
  vim.cmd("edit " .. vim.fn.fnameescape(ufile))
  local real_b = vim.api.nvim_get_current_buf()
  local f1 = { line = 1, end_line = 1, severity = "warn", title = "Fix a", message = "m", suggestion = "local a = 10\nlocal a2 = 20", accepted = false }
  local f2 = { line = 3, end_line = 3, severity = "info", title = "Note c", message = "m", accepted = false }
  local st_b = ai._get_buf_state(real_b)
  st_b.suggestions = { f1, f2 }
  vim.bo[real_b].readonly = true
  check(not ai._apply_finding_fix(real_b, f1, 1) and not f1.accepted and f2.line == 3,
    "read-only AI fix leaves finding state and sibling positions intact")
  vim.bo[real_b].readonly = false
  ai._apply_finding_fix(real_b, f1, 1)
  local applied_ok = f1.accepted == true and f2.line == 4
  vim.cmd("normal! u")
  local synced = ai._sync_undone_findings(real_b)
  check(applied_ok and synced == 1 and f1.accepted == false and f2.line == 3,
    string.format("undoing applied AI fix syncs accepted=false and restores sibling line (applied=%s synced=%d f2=%d) (#47)",
      tostring(applied_ok), synced, f2.line))
  pcall(vim.api.nvim_buf_delete, ubuf, { force = true })
end

-- #52: global :AI context removed; per-session context_tray isolated & forked
do
  check(vim.fn.exists(":AI") == 2, ":AI command exists")
  local s1 = chat.new_session({ force = true, quiet = true })
  s1.context_tray = { { kind = "org", key = "org", label = "@org" } }
  local s2 = chat.new_session({ force = true, quiet = true })
  s2.context_tray = { { kind = "diff", key = "diff", label = "@diff" } }
  check(#(s1.context_tray or {}) == 1 and s1.context_tray[1].kind == "org"
    and #(s2.context_tray or {}) == 1 and s2.context_tray[1].kind == "diff",
    "sessions maintain isolated per-session context_tray (#52)")
  chat.switch_session({ id = s1.id })
  local fk = chat.fork_session(nil)
  fk.context_tray[1].kind = "tree"
  check(s1.context_tray[1].kind == "org", "fork_session deep-copies context_tray (#52)")
end

-- #46: offline sessions are excluded from non_custom_sids() / all_sids()
do
  local osess = chat.new_session({ force = true, quiet = true })
  osess.acp_sid = "offline-stale-sid-123"
  osess.acp_attached = false
  osess.model_custom = false
  local found_offline = false
  for _, sid in ipairs(chat.non_custom_sids()) do
    if sid == "offline-stale-sid-123" then found_offline = true break end
  end
  check(not found_offline, "non_custom_sids skips unattached offline sessions (#46)")
  osess.acp_sid = nil
end

-- #53: switching sessions does NOT cancel background turn & unread badge renders in Sessions Manager
do
  local bg_sess = chat.new_session({ force = true, quiet = true })
  bg_sess.streaming = true
  bg_sess.in_flight_turns = 1
  local fg_sess = chat.new_session({ force = true, quiet = true })
  chat.switch_session({ id = fg_sess.id })
  check(bg_sess.streaming == true and bg_sess.in_flight_turns == 1,
    "switching chat session does not cancel background session streaming (#53)")
  bg_sess.streaming = false
  bg_sess.in_flight_turns = 0
  bg_sess.unread_reply = true
  local sm = chat.open_sessions_manager({ reopen_chat = false })
  local sm_lines = vim.api.nvim_buf_get_lines(sm.buf, 0, -1, false)
  local saw_new = table.concat(sm_lines, "\n"):find("[NEW]", 1, true) ~= nil
  local had_timer = sm.blink_timer ~= nil
  pcall(vim.api.nvim_win_close, sm.win, true)
  vim.wait(40, function() return false end)
  check(saw_new and had_timer and (sm.blink_timer == nil or sm.blink_timer:is_closing()),
    "Sessions Manager shows blinking [NEW] badge and cleans timer on close (#53)")
  bg_sess.unread_reply = false
end

-- #56 #F1, #62, #62 #F1, #62 #F2, #62 #F3 & #62 #F4: spacious 2-column 3-pane refactor preview with blank-line spacing & related reasoning highlight
;(function()
  local parsed_ref = ai._parse_refactor_output("### 重构思路\n- 优化 `alpha_val` 初始化值\n- 调整 `gamma_val` 返回配置\n```lua\nlocal alpha_val = 10\nlocal beta_val = 2\nlocal gamma_val = 30\n```")
  check(#parsed_ref.reasoning == 2 and parsed_ref.code:find("local alpha_val = 10", 1, true) ~= nil,
    "_parse_refactor_output extracts reasoning bullets and replacement code (#62)")
  -- Patch JSON protocol: replacement + insertion (end=start-1) + deletion (code=""), plus fallback & overlap rejection
  local orig30 = {}
  for i = 1, 30 do orig30[i] = "local line_" .. i .. " = " .. i end
  local patch_resp = "### 重构思路\n- 替换第 5 行、在第 10 行前插入注释、删除第 20 行\n```json\n"
    .. '[{"start":5,"end":5,"code":"local line_5 = 500"},'
    .. '{"start":10,"end":9,"code":"-- inserted"},'
    .. '{"start":20,"end":20,"code":""}]\n```'
  local p_ok = ai._parse_refactor_output(patch_resp, {
    allow_patch_json = true,
    orig_lines = orig30,
    start_line = 1,
    end_line = 30,
  })
  local p_lines = vim.split(p_ok.code, "\n", { plain = true })
  check(p_ok.used_patch_json == true
    and #p_lines == 30
    and p_lines[5] == "local line_5 = 500"
    and p_lines[10] == "-- inserted"
    and p_lines[11] == "local line_10 = 10"
    and p_lines[20] == "local line_19 = 19"
    and p_lines[21] == "local line_21 = 21",
    "_parse_refactor_output applies non-overlapping JSON replace/insert/delete patches")
  local fb_resp = "### 重构思路\n- 回退完整代码块\n```lua\nlocal full = 1\n```"
  local p_fb = ai._parse_refactor_output(fb_resp, {
    allow_patch_json = true,
    orig_lines = orig30,
    start_line = 1,
    end_line = 30,
  })
  check(p_fb.used_patch_json == false and p_fb.code == "local full = 1",
    "_parse_refactor_output falls back to fenced code block when no JSON patch")
  local bad_resp = '```json\n[{"start":5,"end":8,"code":"x"},{"start":7,"end":9,"code":"y"}]\n```\n```lua\nlocal safe = 1\n```'
  local p_bad = ai._parse_refactor_output(bad_resp, {
    allow_patch_json = true,
    orig_lines = orig30,
    start_line = 1,
    end_line = 30,
  })
  check(p_bad.used_patch_json == false and p_bad.code == "local safe = 1",
    "_parse_refactor_output rejects overlapping JSON patch and falls back cleanly")
  local rf = tmp_repo .. "/ref_hunks.lua"
  vim.fn.writefile({ "local alpha_val = 1", "local beta_val = 2", "local gamma_val = 3" }, rf)
  vim.cmd("edit " .. vim.fn.fnameescape(rf))
  local rb = vim.api.nvim_get_current_buf()
  local rfb, rfw, ctrl = ai._open_refactor_preview(rb, 1, 3, "local alpha_val = 10\nlocal beta_val = 2\nlocal gamma_val = 30", {
    title = "RefactorHunkTest",
    reasoning = parsed_ref.reasoning,
  })
  local reason_lines = vim.api.nvim_buf_get_lines(ctrl.reason_buf, 0, -1, false)
  local reason_txt = table.concat(reason_lines, "\n")
  local list_txt = table.concat(vim.api.nvim_buf_get_lines(rfb, 0, -1, false), "\n")
  local diff_txt1 = table.concat(vim.api.nvim_buf_get_lines(ctrl.diff_buf, 0, -1, false), "\n")
  local reason_pos = vim.api.nvim_win_get_position(ctrl.reason_win)
  local list_pos = vim.api.nvim_win_get_position(rfw)
  local diff_pos = vim.api.nvim_win_get_position(ctrl.diff_win)
  local reason_h = vim.api.nvim_win_get_height(ctrl.reason_win)
  local diff_h = vim.api.nvim_win_get_height(ctrl.diff_win)
  local r_marks1 = vim.api.nvim_buf_get_extmarks(ctrl.reason_buf, -1, 0, -1, { details = true })
  local has_bullet_hl = false
  local bg_rows1 = {}
  for _, m in ipairs(r_marks1) do
    if m[4] and m[4].hl_group == "Special" then has_bullet_hl = true end
    if m[4] and m[4].line_hl_group == "InkstoneAiTargetInfo" then bg_rows1[m[2]] = true end
  end
  local up_m, mj_m, tab_m = {}, {}, {}
  vim.api.nvim_buf_call(rfb, function()
    up_m = vim.fn.maparg("<Down>", "n", false, true)
    mj_m = vim.fn.maparg("<M-j>", "n", false, true)
    tab_m = vim.fn.maparg("<Tab>", "n", false, true)
  end)
  check(vim.bo[rfb].readonly == true
    and vim.bo[ctrl.reason_buf].readonly == true
    and vim.bo[ctrl.diff_buf].readonly == true
    and reason_pos[2] == list_pos[2]
    and reason_pos[1] < list_pos[1]
    and diff_pos[2] > list_pos[2]
    and reason_h >= math.floor((diff_h - 2) * 2 / 3)
    and vim.wo[ctrl.reason_win].wrap == true
    and has_bullet_hl
    and #reason_lines == 3 and reason_lines[2] == ""
    and bg_rows1[0] == true and not bg_rows1[2]
    and #ctrl.hunks == 2
    and ctrl.hunks[1].file == "ref_hunks.lua"
    and ctrl.hunks[2].file == "ref_hunks.lua"
    and reason_txt:find("alpha_val", 1, true) ~= nil
    and list_txt:find("#1 ref_hunks.lua:1", 1, true) ~= nil
    and list_txt:find("#2 ref_hunks.lua:3", 1, true) ~= nil
    and diff_txt1:find("ref_hunks.lua:1", 1, true) ~= nil
    and diff_txt1:find("local alpha_val = 10", 1, true) ~= nil
    and vim.inspect(vim.api.nvim_win_get_config(ctrl.diff_win).title):find("ref_hunks.lua", 1, true) ~= nil
    and type(up_m.callback) == "function"
    and type(mj_m.callback) == "function"
    and (tab_m.rhs == "<Nop>" or tab_m.callback == nil),
    "3-pane refactor preview separates reasoning bullets with blank lines & highlights hunk #1 rationale (#62 #F3/#62 #F4)")
  -- Move cursor onto Hunk #2 row inside bottom-left list buffer and verify diff + reasoning background highlight update live
  vim.api.nvim_win_set_cursor(rfw, { 2, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = rfb })
  local diff_txt2 = table.concat(vim.api.nvim_buf_get_lines(ctrl.diff_buf, 0, -1, false), "\n")
  local r_marks2 = vim.api.nvim_buf_get_extmarks(ctrl.reason_buf, -1, 0, -1, { details = true })
  local bg_rows2 = {}
  for _, m in ipairs(r_marks2) do
    if m[4] and m[4].line_hl_group == "InkstoneAiTargetInfo" then bg_rows2[m[2]] = true end
  end
  check(diff_txt2:find("ref_hunks.lua:3", 1, true) ~= nil
    and diff_txt2:find("local beta_val = 2", 1, true) ~= nil
    and diff_txt2:find("local gamma_val = 30", 1, true) ~= nil
    and not bg_rows2[0] and bg_rows2[2] == true,
    "moving cursor to hunk #2 updates right diff preview & switches reasoning background highlight (#62 #F3/#62 #F4)")
  ctrl.apply_hunk(1)
  local l_after1 = vim.api.nvim_buf_get_lines(rb, 0, -1, false)
  check(l_after1[1] == "local alpha_val = 10" and l_after1[3] == "local gamma_val = 3",
    "applying hunk #1 updates only hunk #1 (#62)")
  ctrl.revert_hunk(1)
  local l_rev1 = vim.api.nvim_buf_get_lines(rb, 0, -1, false)
  check(l_rev1[1] == "local alpha_val = 1", "reverting hunk #1 restores original lines (#62)")
  ctrl.apply_all()
  local l_all = vim.api.nvim_buf_get_lines(rb, 0, -1, false)
  check(l_all[1] == "local alpha_val = 10" and l_all[3] == "local gamma_val = 30",
    "apply_all applies both hunks cleanly (#62)")
  vim.api.nvim_buf_set_lines(rb, 0, 1, false, { "external edit" })
  ctrl.revert_all()
  check(vim.api.nvim_buf_get_lines(rb, 2, 3, false)[1] == l_all[3] and ctrl.hunks[2].applied,
    "conflicting revert leaves every applied hunk intact")
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, l_all)
  ctrl.revert_all()
  vim.api.nvim_buf_set_lines(rb, 2, 3, false, { "changed last hunk" })
  ctrl.apply_all()
  check(vim.api.nvim_buf_get_lines(rb, 0, 1, false)[1] == l_rev1[1] and not ctrl.hunks[1].applied,
    "conflicting apply leaves every pending hunk intact")
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, l_rev1)
  vim.bo[rb].modifiable = false
  local ok, applied = pcall(ctrl.apply_hunk, 1)
  vim.bo[rb].modifiable = true
  check(ok and not applied and not ctrl.hunks[1].applied, "locked refactor target fails without changing preview state")
  pcall(vim.api.nvim_win_close, rfw, true)
  vim.wait(30, function() return false end)
  check(not vim.api.nvim_win_is_valid(ctrl.reason_win) and not vim.api.nvim_win_is_valid(ctrl.diff_win),
    "closing refactor hunk list cascades to close reasoning and diff panes (#62 #F3)")
  local target = { "first", "second", "last" }
  local lines = { "first", "last" }
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, lines)
  local _, iw, ic = ai._open_refactor_preview(rb, 1, 2, table.concat(target, "\n"))
  vim.api.nvim_buf_set_lines(rb, 1, 2, false, { "changed anchor" })
  check(not ic.apply_all() and vim.api.nvim_buf_line_count(rb) == 2, "stale zero-length insertion refused")
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, lines)
  check(ic.apply_all() and vim.deep_equal(vim.api.nvim_buf_get_lines(rb, 0, -1, false), target)
    and ic.revert_all() and vim.deep_equal(vim.api.nvim_buf_get_lines(rb, 0, -1, false), lines),
    "insertion and rollback preserve unchanged anchors")
  vim.api.nvim_win_close(iw, true)

  -- Whole-buffer pure deletion: conflict detection & exact revert without extra blank line
  local del_lines = { "del_a", "del_b" }
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, del_lines)
  local _, dw, dc = ai._open_refactor_preview(rb, 1, 2, "")
  dc.hunks[1].new_lines = {}
  dc.hunks[1].new_count = 0
  check(dc.apply_all() and vim.deep_equal(vim.api.nvim_buf_get_lines(rb, 0, -1, false), { "" }),
    "whole-buffer pure deletion empties buffer")
  vim.api.nvim_buf_set_lines(rb, 0, -1, false, { "external" })
  check(not dc.revert_all() and vim.deep_equal(vim.api.nvim_buf_get_lines(rb, 0, -1, false), { "external" }),
    "whole-buffer pure deletion detects external edit before revert")
  vim.api.nvim_win_close(dw, true)

  vim.api.nvim_buf_set_lines(rb, 0, -1, false, del_lines)
  local _, dw2, dc2 = ai._open_refactor_preview(rb, 1, 2, "")
  dc2.hunks[1].new_lines = {}
  dc2.hunks[1].new_count = 0
  check(dc2.apply_all() and dc2.revert_all()
    and vim.deep_equal(vim.api.nvim_buf_get_lines(rb, 0, -1, false), del_lines),
    "whole-buffer pure deletion reverts cleanly without extra blank line")
  vim.api.nvim_win_close(dw2, true)
end)()

-- list_suggestions: switching selected record during ui.confirm cancels mutation
;(function()
  local sb = vim.api.nvim_create_buf(false, true)
  local orig_lines = { "local x = 1", "local y = 2" }
  vim.api.nvim_buf_set_lines(sb, 0, -1, false, orig_lines)
  local f1 = {
    line = 1, end_line = 1, severity = "warn", title = "Fix x",
    message = "m1", suggestion = "local x = 10", accepted = false,
  }
  local f2 = {
    line = 2, end_line = 2, severity = "warn", title = "Fix y",
    message = "m2", suggestion = "local y = 20", accepted = false,
  }
  local st = ai._get_buf_state(sb)
  st.suggestions = { f1, f2 }
  vim.api.nvim_set_current_buf(sb)
  ai.list_suggestions({ scope = "buffer" })
  local sp = ai._suggestions_popup()
  assert(sp and #sp.filtered == 2, "expected 2 suggestions in shift test")
  sp.cursor = 1
  vim.api.nvim_feedkeys("y", "mx", false)
  sp.cursor = 2
  vim.api.nvim_feedkeys("2", "mx", false)
  vim.wait(50, function() return false end)
  check(not f1.accepted and not f2.accepted
    and vim.deep_equal(vim.api.nvim_buf_get_lines(sb, 0, -1, false), orig_lines),
    "list_suggestions refuses apply when selection shifts during confirm")
  ai._close_suggestions_popup()
  vim.api.nvim_buf_delete(sb, { force = true })
end)()

-- #126, #126 #F1 & #126 #F2: AI Chat multiline <M-CR>/<BS>/<C-k>, <C-p>/<C-n> vertical move, Insert-only <C-u> & block recall after reply
;(function()
  local rs = chat.new_session({ force = true, quiet = true })
  rs.history = {
    { role = "user", text = "first q\nsecond line" },
    { role = "assistant", text = "first reply" },
  }
  rs.acp_sid = "fake-live-sid"
  rs.acp_attached = true
  chat.open({ focus = "input", keep_context = true, start_insert = false })
  local ib = chat.get_input_buf()
  local iw = chat.get_input_win()
  local mcr, bs_map, ck_map, cu_i, cu_n, u_n, cp_m, cn_m = {}, {}, {}, {}, {}, {}, {}, {}
  vim.api.nvim_buf_call(ib, function()
    mcr = vim.fn.maparg("<M-CR>", "i", false, true)
    bs_map = vim.fn.maparg("<BS>", "i", false, true)
    ck_map = vim.fn.maparg("<C-k>", "i", false, true)
    cu_i = vim.fn.maparg("<C-u>", "i", false, true)
    cu_n = vim.fn.maparg("<C-u>", "n", false, true)
    u_n = vim.fn.maparg("u", "n", false, true)
    cp_m = vim.fn.maparg("<C-p>", "i", false, true)
    cn_m = vim.fn.maparg("<C-n>", "i", false, true)
  end)
  check(type(mcr.callback) == "function", "AI Chat input maps <M-CR> for multiline editing (#126)")
  check(type(cu_i.callback) == "function" and type(u_n.callback) == "function" and cu_n.rhs == "<Nop>",
    "AI Chat Insert <C-u> is Readline kill_to_bol and Normal u recalls (#126 #F2 / #168)")
  -- Replied turn cannot be recalled
  local blocked_recall = chat.recall_last_message()
  check(blocked_recall == nil and #rs.history == 2,
    "recall_last_message blocks recalling a turn that already received a reply (#126 #F2)")
  -- Multiline <BS> shrinks height back to 1
  vim.api.nvim_buf_set_lines(ib, 0, -1, false, { "hello" })
  vim.api.nvim_win_set_cursor(iw, { 1, 5 })
  mcr.callback()
  local h2 = vim.api.nvim_win_get_height(iw)
  bs_map.callback()
  local ib_after_bs = vim.api.nvim_buf_get_lines(ib, 0, -1, false)
  check(h2 == 2 and #ib_after_bs == 1 and vim.api.nvim_win_get_height(iw) == 1,
    "AI Chat <BS> after <M-CR> joins lines and shrinks input_win back to height 1 (#126 #F1)")
  -- Multiline <C-p>/<C-n> moves cursor vertically without clobbering text
  vim.api.nvim_buf_set_lines(ib, 0, -1, false, { "line 1", "line 2" })
  vim.api.nvim_win_set_cursor(iw, { 2, 3 })
  cp_m.callback()
  local r_up = vim.api.nvim_win_get_cursor(iw)[1]
  cn_m.callback()
  local r_dn = vim.api.nvim_win_get_cursor(iw)[1]
  check(r_up == 1 and r_dn == 2 and vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1] == "line 1",
    "AI Chat <C-p>/<C-n> moves cursor vertically in multiline mode (#126 #F2)")
  -- Multiline <C-k> deletes empty line and shrinks height
  vim.api.nvim_buf_set_lines(ib, 0, -1, false, { "line 1", "", "line 3" })
  vim.api.nvim_win_set_cursor(iw, { 2, 0 })
  ck_map.callback()
  local after_ck = vim.api.nvim_buf_get_lines(ib, 0, -1, false)
  check(#after_ck == 2 and after_ck[2] == "line 3" and vim.api.nvim_win_get_height(iw) == 2,
    "AI Chat <C-k> deletes empty line and syncs input_win height (#126 #F2)")
  -- Insert <C-u> kills to BOL in current line (does NOT recall history) (#168)
  vim.api.nvim_buf_set_lines(ib, 0, -1, false, { "prefix keep" })
  vim.api.nvim_win_set_cursor(iw, { 1, 7 })
  cu_i.callback()
  check(vim.api.nvim_buf_get_lines(ib, 0, 1, false)[1] == "keep" and #rs.history == 2,
    "Insert <C-u> kills from cursor to BOL without recalling turn (#168)")
  -- Normal u recalls unreplied multiline prompt (with danger ui.confirm)
  rs.history[2].text = ""
  local ui_chat_cf = require("inkstone.plugins.ui")
  u_n.callback()
  local ucf = ui_chat_cf._active_confirm()
  check(ucf ~= nil and vim.wo[ucf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
    "Normal u in AI Chat opens danger ui.confirm")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
  check(#rs.history == 2, "Normal u default cancel keeps chat history")
  u_n.callback()
  vim.api.nvim_feedkeys("2", "mx", false)
  local ib_lines = vim.api.nvim_buf_get_lines(ib, 0, -1, false)
  check(table.concat(ib_lines, "\n") == "first q\nsecond line"
    and #ib_lines == 2
    and vim.api.nvim_win_get_height(iw) == 2
    and #rs.history == 0
    and rs.acp_attached == false
    and rs.acp_sid == nil,
    "Normal u recalls unreplied multiline prompt, expands input_win, and detaches sid (#126/#126 #F1/#126 #F2/#168)")
  -- <C-c> while streaming requires danger ui.confirm
  do
    local cc_map = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("<C-c>", "n", false, true) end)
    local orig_chat_cancel = chat.cancel
    local cancel_called = 0
    chat.cancel = function(s) cancel_called = cancel_called + 1; if s then s.streaming = false end end
    rs.streaming = true
    cc_map.callback()
    local ccf = ui_chat_cf._active_confirm()
    check(ccf ~= nil and vim.wo[ccf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
      "AI Chat <C-c> while streaming opens danger ui.confirm")
    vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
    check(rs.streaming == true and cancel_called == 0, "AI Chat <C-c> default cancel keeps streaming")
    cc_map.callback()
    vim.api.nvim_feedkeys("2", "mx", false)
    check(cancel_called == 1 and rs.streaming == false, "AI Chat <C-c> confirmed cancels streaming")
    rs.streaming = true
    local insert_cc = vim.api.nvim_buf_call(ib, function() return vim.fn.maparg("<C-c>", "i", false, true) end)
    insert_cc.callback()
    rs.turn_seq = (rs.turn_seq or 0) + 1
    vim.api.nvim_feedkeys("2", "mx", false)
    check(rs.streaming and cancel_called == 1, "An old Insert <C-c> confirmation cannot cancel a new turn")
    rs.streaming = false
    chat.cancel = orig_chat_cancel
  end
  -- Context Tray C with checked items requires danger ui.confirm
  do
    local ctx_mod = require("inkstone.plugins.ai_context")
    local tray_tbl = {}
    ctx_mod.tray_toggle("buffers", vim.fn.getcwd(), tray_tbl)
    local tray_ui = ctx_mod.open_tray({ tray = tray_tbl, root = vim.fn.getcwd() })
    local tc_map = vim.api.nvim_buf_call(tray_ui.buf, function() return vim.fn.maparg("C", "n", false, true) end)
    tc_map.callback()
    local tcf = ui_chat_cf._active_confirm()
    check(tcf ~= nil and vim.wo[tcf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
      "Context Tray C opens danger ui.confirm")
    vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
    check(#tray_tbl == 1, "Context Tray C default cancel keeps checked items")
    tc_map.callback()
    vim.api.nvim_feedkeys("2", "mx", false)
    check(#tray_tbl == 0, "Context Tray C confirmed clears tray")
    if tray_ui.win and vim.api.nvim_win_is_valid(tray_ui.win) then
      pcall(vim.api.nvim_win_close, tray_ui.win, true)
    end
  end
  -- #179: session_writers must survive :InkstoneReload so chat history is still persisted on restart
  do
    local reload_cwd = dofile(tests_dir .. "/test_helpers.lua").tempdir()
    chat.reload_workspace(reload_cwd)
    local s_r = _G._inkstone_ai_chat_state.sessions[1]
    s_r.acp_backend = "dsh"
    s_r.history = {
      { role = "user", text = "before reload" },
      { role = "assistant", text = "dsh reply 1" },
    }
    chat.flush()
    vim.cmd("InkstoneReload")
    chat = require("inkstone.plugins.ai_chat")
    local s_r2 = _G._inkstone_ai_chat_state.sessions[1]
    s_r2.history[#s_r2.history + 1] = { role = "user", text = "after reload" }
    s_r2.history[#s_r2.history + 1] = { role = "assistant", text = "dsh reply 2" }
    chat.flush()
    chat.reload_workspace(reload_cwd)
    local s_loaded = _G._inkstone_ai_chat_state.sessions[1]
    check(#s_loaded.history == 4 and s_loaded.history[4].text == "dsh reply 2" and s_loaded.acp_backend == "dsh",
      "#179: AI Chat persists history and dsh backend across :InkstoneReload and restart")
    pcall(vim.fn.delete, reload_cwd, "rf")
  end
  chat.hide()
end)()


-- #141: AI Suggestions 4-pane popup inherits Layer 2 over an existing float,
-- uses InkstonePickerMatchSel on cursor row, and ui.confirm distinguishes danger vs neutral.
;(function()
  local ui_mod = require("inkstone.plugins.ui")
  local ai_cur = require("inkstone.plugins.ai")
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_set_current_buf(buf)
  end
  local bst = ai_cur._get_buf_state(buf)
  local prev_suggestions = bst.suggestions
  bst.suggestions = {
    { file = vim.api.nvim_buf_get_name(buf), line = 1, end_line = 1, severity = "warn", category = "style", title = "alpha visual token", message = "alpha detail", suggestion = "fix 1" },
    { file = vim.api.nvim_buf_get_name(buf), line = 2, end_line = 2, severity = "warn", category = "style", title = "alpine visual token", message = "alpine detail", suggestion = "fix 2" },
  }
  local _, bg_win = ui_mod.float_win({ "background float" }, { width = 30, height = 3, enter = false, modal = false })
  vim.api.nvim_feedkeys(vim.keycode("<Space>al"), "mx", false)
  local pop = ai_cur._suggestions_popup()
  local l2_ok = pop ~= nil
    and vim.wo[pop.list_win].winhighlight:find("InkstoneFloatLayer2", 1, true) ~= nil
    and vim.wo[pop.detail_win].winhighlight:find("InkstoneFloatLayer2", 1, true) ~= nil
    and vim.wo[pop.prompt_win].winhighlight:find("InkstoneFloatLayer2", 1, true) ~= nil
  local p_ok = true
  if pop and pop.preview_win and vim.api.nvim_win_is_valid(pop.preview_win) then
    p_ok = vim.wo[pop.preview_win].winhighlight:find("InkstoneFloatLayer2", 1, true) ~= nil
      and vim.wo[pop.preview_win].winhighlight:find("Comment:", 1, true) == nil
  end
  local saw_sel, saw_unsel = false, false
  if pop and pop.prompt_buf and vim.api.nvim_buf_is_valid(pop.prompt_buf) then
    vim.api.nvim_buf_set_lines(pop.prompt_buf, 0, -1, false, { "alp" })
    vim.api.nvim_exec_autocmds("TextChangedI", { buffer = pop.prompt_buf })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = pop.prompt_buf })
    vim.wait(100, function() return #pop.filtered == 2 and #(pop.tokens or {}) > 0 end, 10)
    local pns = vim.api.nvim_get_namespaces().InkstoneAiPopup
    local exts = vim.api.nvim_buf_get_extmarks(pop.list_buf, pns, 0, -1, { details = true })
    for _, e in ipairs(exts) do
      local row, g = e[2], e[4] and e[4].hl_group
      if row == 0 and g == "InkstonePickerMatchSel" then saw_sel = true end
      if row == 1 and g == "InkstonePickerMatch" then saw_unsel = true end
    end
  end
  check(l2_ok and p_ok and saw_sel and saw_unsel,
    string.format("#141: AI Suggestions popup shares Layer 2 across panes and uses InkstonePickerMatchSel (l2=%s p=%s sel=%s unsel=%s)",
      tostring(l2_ok), tostring(p_ok), tostring(saw_sel), tostring(saw_unsel)))
  ai_cur._close_suggestions_popup()
  pcall(vim.api.nvim_win_close, bg_win, true)
  bst.suggestions = prev_suggestions

  -- Confirm danger vs neutral styling.
  ui_mod.confirm("Delete item?", { danger = true, silent_cancel = true }, function() end)
  local dw = vim.api.nvim_get_current_win()
  local dwh = vim.wo[dw].winhighlight
  vim.api.nvim_feedkeys("q", "tx", false)
  ui_mod.confirm("Save changes?", { silent_cancel = true }, function() end)
  local nw = vim.api.nvim_get_current_win()
  local nwh = vim.wo[nw].winhighlight
  vim.api.nvim_feedkeys("q", "tx", false)
  check(dwh:find("InkstoneFloatBorderDanger", 1, true) ~= nil
    and dwh:find("InkstoneFloatTitleDanger", 1, true) ~= nil
    and nwh:find("Danger", 1, true) == nil,
    "#141: ui.confirm distinguishes danger border/title from neutral confirm")
end)()

for _, c in ipairs(vim.lsp.get_clients()) do
  c:stop()
end
pcall(vim.fn.delete, tmp_repo, "rf")
pcall(vim.fn.delete, git_repo, "rf")
acp.stop({ force = true })
io.stdout:write("AI ACP E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
