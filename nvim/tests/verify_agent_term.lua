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

-- 2. Consolidated commands & autoread registered; redundant commands removed
for _, cmd in ipairs({
  ":InkstoneDev",
  ":InkstoneReload",
}) do
  check(vim.fn.exists(cmd) == 2, "command registered: " .. cmd)
end
for _, old_cmd in ipairs({
  ":InkstoneDevNew",
  ":InkstoneDevSessions",
  ":InkstoneDevSend",
}) do
  check(vim.fn.exists(old_cmd) == 0, "redundant command removed: " .. old_cmd)
end
check(vim.o.autoread == true, "autoread option enabled for external edits")

-- 3. Removed sessions subcommand is gone from API and completion
local dev_comp = vim.fn.getcompletion("InkstoneDev ", "cmdline")
check(agent_term.pick_session == nil and not vim.tbl_contains(dev_comp, "sessions"),
  "InkstoneDev sessions subcommand and pick_session removed")

-- 4. Default agy session commands, explicit Codex commands, and custom launchers
vim.g.inkstone_dev_cmd = nil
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
vim.g.inkstone_dev_cmd = { "sh", "-c", "cat" }
check_launch({}, { "sh", "-c", "cat" })

-- Mock agy launcher verifies cold -c, new without -c, and explicit -r <UUID>.
do
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local mock_agy = dir .. "/agy"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import sys
args = []
i = 1
while i < len(sys.argv):
    if sys.argv[i] == "--settings":
        i += 2
        continue
    args.append(sys.argv[i])
    i += 1
print("AGY_LAUNCH " + " ".join(args or ["new"]), flush=True)
for line in sys.stdin:
    print("AGY_RECV " + line.strip(), flush=True)
]=], "\n"), mock_agy)
  vim.fn.setfperm(mock_agy, "rwxr-xr-x")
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
  vim.cmd("InkstoneDev new")
  check(saw_agy("AGY_LAUNCH new") and agent_term._state().conv_id == nil, ":InkstoneDev new launches agy without -c")
  vim.cmd("InkstoneDev " .. sid)
  check(saw_agy("AGY_LAUNCH -r " .. sid) and agent_term._state().conv_id == sid, ":InkstoneDev <UUID> launches agy -r <UUID>")
  local saved_cwd = agent_term._state().cwd
  agent_term.stop()
  if saved_cwd then agent_term._clear_saved_conv(saved_cwd) end
end

-- Both ACP and TUI are "vscode" here, just as in the local Codex thread index.
do
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local mock = dir .. "/codex"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import json, os, sys
if sys.argv[1:] != ["app-server"]:
    assert sys.argv[1] == "--no-alt-screen"
    print("LAUNCH " + " ".join(sys.argv[2:] or ["new"]), flush=True)
    for line in sys.stdin:
        print("RECEIVED " + line.strip(), flush=True)
    sys.exit()
def reply(req, result):
    print(json.dumps({"id": req["id"], "result": result}), flush=True)
reply(json.loads(input()), {})
assert json.loads(input())["method"] == "initialized"
req = json.loads(input())
assert req["method"] == "thread/list"
p = req["params"]
assert p["currentAccountOnly"] and not p["archived"] and p["sortKey"] == "updated_at" and p["sortDirection"] == "desc"
mode = os.getenv("INKSTONE_MOCK_LIST")
if "includedThreadIds" in p:
    assert "cwd" not in p
    reply(req, {"data":[{"id":"5464b017-d077-4402-ba3b-d9b6cb352c02"}]})
elif mode == "error":
    print(json.dumps({"id":req["id"], "error":{"message":"lookup failed"}}), flush=True)
elif mode == "empty":
    reply(req, {"data":[], "nextCursor":None})
else:
    t = dict(id="11111111-1111-4111-8111-111111111111", originator="codex-tui", cwd=p["cwd"], source="vscode")
    reply(req, {"data":[dict(t, originator="inkstone-nvim"), dict(t, cwd="/other"),
                         dict(t, parentThreadId="parent"), dict(t, source="subAgent"), dict(t, id="--all")],
                "nextCursor":"more"})
    req = json.loads(input())
    assert req["params"]["cursor"] == "more"
    reply(req, {"data":[dict(t, id="5464b017-d077-4402-ba3b-d9b6cb352c02", parentThreadId=None), t]})
]=], "\n"), mock)
  vim.fn.setfperm(mock, "rwxr-xr-x")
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
  agent_term.send_text("PENDING_TOKEN\nSECOND_TOKEN", { enter = false })
  check(saw("LAUNCH resume " .. sid) and agent_term._state().conv_id == sid and saw("RECEIVED PENDING_TOKEN") and saw("RECEIVED SECOND_TOKEN"),
    "cold drawer skips ACP, other roots, children and invalid IDs across pages, then delivers queued input")
  local live = agent_term._state().job_id
  for _, arg in ipairs({ "sned", "--all", "new extra", sid .. " extra" }) do
    vim.cmd("InkstoneDev " .. arg)
  end
  check(live and agent_term._state().job_id == live, "invalid resume arguments keep the live drawer (#70)")
  vim.cmd("InkstoneDev 22222222-2222-4222-8222-222222222222")
  check(vim.wait(3000, function() return not _G._inkstone_agent_term_state.lookup end)
    and agent_term._state().job_id == live, "unavailable UUID keeps the live drawer (#70)")
  vim.env.INKSTONE_MOCK_LIST = "error"
  vim.cmd("InkstoneDev!")
  check(vim.wait(3000, function() return not _G._inkstone_agent_term_state.lookup end)
    and agent_term._state().job_id == live, "failed lookup leaves the live PTY untouched")
  vim.env.INKSTONE_MOCK_LIST = "empty"
  agent_term.open({ force_restart = true, enter = false })
  check(saw("LAUNCH new") and agent_term._state().conv_id == nil
    and vim.api.nvim_get_current_win() == code_win and vim.api.nvim_get_current_buf() == code_buf
    and vim.bo[code_buf].buftype ~= "terminal", "empty history starts fresh in drawer and preserves code focus (#70)")
  vim.cmd("InkstoneDev " .. sid)
  check(saw("LAUNCH resume " .. sid) and agent_term._state().conv_id == sid, "validated UUID replaces a live drawer")
  agent_term.stop()
  vim.env.INKSTONE_MOCK_LIST = nil
  vim.cmd("InkstoneDev")
  vim.cmd("InkstoneDev new")
  check(saw("LAUNCH new") and not _G._inkstone_agent_term_state.lookup, "new supersedes pending resume")
  agent_term.stop()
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
      return vim.fn.filereadable(stat) == 1 and (vim.fn.readfile(stat)[1] or ""):find(") Z ", 1, true) ~= nil
    end), "forced drawer shutdown stops the Unix PTY child")
  end
end

-- Draw a full-width composer and footer at the actual PTY dimensions.
if vim.fn.has("unix") == 1 then
  local api = vim.api
  local code = api.nvim_get_current_win()
  local old_so, old_siso = vim.wo[code].scrolloff, vim.wo[code].sidescrolloff
  vim.g.inkstone_dev_cmd = { "python3", "-u", "-c", [=[
import os, signal, sys
for i in range(100):
    print("history", i)
def draw():
    w, h = os.get_terminal_size()
    print(f"\x1b[{h-1};1H\x1b[2K" + "中" * ((w-1)//2) + "." * ((w-1)%2) + ">"
          + f"\x1b[{h};1H\x1b[2Kfooter {w}x{h}\x1b[{h-1};{w}H", end="", flush=True)
signal.signal(signal.SIGWINCH, lambda *_: draw())
draw()
for line in sys.stdin:
    draw()
]=] }
  local b, w = agent_term.open({ enter = true })
  local function aligned()
    local width, height = api.nvim_win_get_width(w), api.nvim_win_get_height(w)
    return vim.wait(1500, function()
      local tail = api.nvim_buf_get_lines(b, -3, -1, false)
      return tail[2] == ("footer %dx%d"):format(width, height) and vim.fn.strdisplaywidth(tail[1]) == width
        and tail[1]:sub(-1) == ">" and vim.fn.line("w$") == api.nvim_buf_line_count(b)
        and vim.fn.winsaveview().leftcol == 0
    end, 20)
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
vim.g.inkstone_dev_cmd = { "sh", "-c", "cat" }
local b1, w1 = agent_term.open({ enter = true })
local st1 = agent_term._state()
check(b1 ~= nil and w1 ~= nil and st1.job_id ~= nil and st1.job_id > 0,
  "dev drawer opened with live PTY job (job_id=" .. tostring(st1.job_id) .. ")")

-- 5b. Statusline displays dedicated InkstoneDev badge & mode-aware shortcuts when inside drawer
local key_hl = vim.api.nvim_get_hl(0, { name = "InkstoneStatusKey", link = false })
check(type(key_hl) == "table" and (key_hl.fg ~= nil or key_hl.ctermfg ~= nil),
  "highlight group defined: InkstoneStatusKey")
local statusline = require("inkstone.plugins.statusline")
local sl_dev = statusline.render()
check(sl_dev:find("InkstoneDev", 1, true) ~= nil
  and sl_dev:find("<C-h>", 1, true) ~= nil
  and sl_dev:find("<M-q>", 1, true) ~= nil
  and sl_dev:find("InkstoneStatusKey", 1, true) ~= nil,
  "statusline shows InkstoneDev badge and shortcut hints inside drawer")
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
check(statusline.render():find("InkstoneDev", 1, true) == nil,
  "statusline omits InkstoneDev hints outside drawer")

local b2, w2 = agent_term.open({ enter = false })
local st2 = agent_term._state()
check(b2 == b1 and w2 ~= nil and st2.job_id == st1.job_id,
  "reopen reused exact same buffer and live PTY job")

-- 6. send_text, :InkstoneDev send, & send_feedback_item deliver text to live PTY
local sent1 = agent_term.send_text("INKSTONE_PTY_ECHO_TOKEN")
check(sent1, "send_text returned true")
local saw_echo = vim.wait(2000, function()
  local lines = vim.api.nvim_buf_get_lines(b2, 0, -1, false)
  return table.concat(lines, "\n"):find("INKSTONE_PTY_ECHO_TOKEN", 1, true) ~= nil
end, 30)
check(saw_echo, "PTY buffer received send_text payload")

vim.cmd("InkstoneDev send SUBCMD_SEND_TOKEN")
local saw_subcmd = vim.wait(2000, function()
  local lines = vim.api.nvim_buf_get_lines(b2, 0, -1, false)
  return table.concat(lines, "\n"):find("SUBCMD_SEND_TOKEN", 1, true) ~= nil
end, 30)
check(saw_subcmd, ":InkstoneDev send delivered payload to live PTY")

do
  local original, sent = agent_term.send_text
  agent_term.send_text = function(msg) sent = msg; return true end
  vim.cmd("1,2InkstoneDev send")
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
  local batch1 = {}
  for i = 1, 35 do batch1[#batch1 + 1] = "FOLLOW_LINE_" .. i end
  agent_term.send_text(table.concat(batch1, "\n"), { enter = false })
  vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(b2, 0, -1, false), "\n"):find("FOLLOW_LINE_35", 1, true) ~= nil
  end, 30)

  -- Switch from drawer (at bottom) to code window -> follow MUST stay true
  vim.api.nvim_set_current_win(w2)
  local last1 = math.max(1, vim.api.nvim_buf_line_count(b2))
  vim.api.nvim_win_set_cursor(w2, { last1, 0 })
  vim.api.nvim_set_current_win(code_win)
  check(agent_term._state().follow == true, "leaving drawer at bottom keeps follow=true")

  local batch2 = {}
  for i = 36, 55 do batch2[#batch2 + 1] = "FOLLOW_LINE_" .. i end
  agent_term.send_text(table.concat(batch2, "\n"), { enter = false })
  vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(b2, 0, -1, false), "\n"):find("FOLLOW_LINE_55", 1, true) ~= nil
  end, 30)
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
  vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(b2, 0, -1, false), "\n"):find("FOLLOW_LINE_65", 1, true) ~= nil
  end, 30)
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
  vim.fn.chansend(st1.job_id, table.concat(batch4, "\n") .. "\n")
  vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(b2, 0, -1, false), "\n"):find("NORM_FOLLOW_80", 1, true) ~= nil
  end, 30)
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
  vim.fn.chansend(st1.job_id, "VIEWPORT_ONLY\n")
  vim.wait(180)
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
  vim.fn.chansend(st1.job_id, table.concat(batch5, "\n") .. "\n")
  vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(b2, 0, -1, false), "\n"):find("NORM_STOP_85", 1, true) ~= nil
  end, 30)
  vim.wait(100, function() return false end)
  check(vim.api.nvim_win_get_cursor(w2)[1] == up_row,
    "Normal mode kept cursor still after moving upward (cur=" .. tostring(vim.api.nvim_win_get_cursor(w2)[1]) .. " want=" .. tostring(up_row) .. ")")

  -- #89: Normal-mode <C-f> paging inside :InkstoneDev clamps topline so no trailing blank lines appear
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
    string.format(":InkstoneDev <C-f> clamps topline without blank tail (top=%d max=%d bot=%d tot=%d) (#89)",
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
    ":InkstoneDev preserves <C-\\><C-n> and <C-\\><C-o> as buffer-local noremap t-mode escapes")
  check(cp_t ~= nil and cp_t.rhs == "<Up>" and cp_t.noremap == 1 and cp_t.buffer == 1
    and cn_t ~= nil and cn_t.rhs == "<Down>" and cn_t.noremap == 1 and cn_t.buffer == 1,
    ":InkstoneDev maps <C-p>/<C-n> to native <Up>/<Down> noremap in t-mode (#100)")
  check(ch_t ~= nil and type(ch_t.callback) == "function" and ch_t.noremap == 1 and ch_t.buffer == 1
    and mq_t ~= nil and type(mq_t.callback) == "function" and mq_t.noremap == 1 and mq_t.buffer == 1,
    ":InkstoneDev maps <C-h> and <M-q> as buffer-local pure Lua noremap callbacks (#64)")

  vim.api.nvim_set_current_win(w2)
  agent_term._leave_to_left()
  check(vim.api.nvim_get_current_win() ~= w2 and agent_term._state().follow == true,
    ":InkstoneDev _leave_to_left() focuses left window and keeps follow=true")

  -- Verify resolve_term_win() + hide() recovers even if term_state.win was cleared
  _G._inkstone_agent_term_state.win = nil
  agent_term.hide()
  check(not vim.api.nvim_win_is_valid(w2) and agent_term._state().win == nil,
    ":InkstoneDev hide() closes drawer window via bufwinid fallback when term_state.win is nil")
  _, w2 = agent_term.open({ enter = false })

  local th = agent_term.statusline_hints("t")
  local has_hist_hint = false
  for _, h in ipairs(th.hints or {}) do
    if h[1] == "<C-p>/<C-n>" then has_hist_hint = true end
  end
  check(has_hist_hint, ":InkstoneDev terminal statusline hints advertise <C-p>/<C-n> (#100)")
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
  ":InkstoneDev", ":InkstoneFeedback", ":InkstoneNote", ":InkstoneReload",
  ":AI", ":Org", ":Lsp", ":Kaiju", ":Session", ":Git",
}) do
  check(vim.fn.exists(active_cmd) == 2, "active command preserved after reload: " .. active_cmd)
end

-- 8b. #102 & #102 #F1: Statusline running spinner + unread notification when hidden :InkstoneDev produces output
do
  local sl_after = require("inkstone.plugins.statusline")
  local db_hl = vim.api.nvim_get_hl(0, { name = "InkstoneDevBusy", link = false })
  check(type(db_hl) == "table" and (db_hl.fg ~= nil or db_hl.ctermfg ~= nil),
    "highlight group defined: InkstoneDevBusy (#102 #F1)")
  vim.g.inkstone_dev_notify_idle_ms = 140
  agent_term_after.hide()
  vim.wait(220, function() return false end)
  check(not agent_term_after.has_unread_reply() and not agent_term_after.is_busy(),
    "hidden :InkstoneDev produces no false-positive busy/notification while idle (#102)")
  vim.fn.chansend(st_after_reload.job_id, "HIDDEN_DEV_REPLY_TOKEN\n")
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
    "hidden :InkstoneDev shows InkstoneDevBusy spinner alongside Chat unread pill in normal & contextual statusline (#102 #F1)")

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
    "hidden :InkstoneDev reply stops spinner, blinks, and triggers '! Dev新回复' after idle (#102/#102 #F1/#102 #F2)")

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
    "reopening :InkstoneDev clears unread notification pill and stops blink timer (#102/#102 #F2)")

  -- #120: focused Dev window suppresses '! Dev新回复' even if unread flag was set
  agent_term_after.open({ enter = true })
  _G._inkstone_agent_term_state.unread_reply = true
  check(not agent_term_after.has_unread_reply()
    and sl_after.render():find("Dev新回复", 1, true) == nil,
    "focused :InkstoneDev window suppresses redundant '! Dev新回复' badge (#120)")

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
  vim.fn.delete(code_tmp)
  vim.g.inkstone_dev_notify_idle_ms = nil
end

-- Sidebar width preservation when toggling Outline / Explorer while :InkstoneDev is open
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

  vim.cmd("tabclose")
end

-- #148 #F1/#F2: cold-start agy uses -c -i <prompt> and hot-reload recovers nil ready_for_input.
do
  local cmd_with_prompt = agent_term_after._build_launch_cmd({ initial_prompt = "分析处理所有feedback" }, { "agy" })
  local prompt_base, prompt_sjson = strip_agy_settings(cmd_with_prompt)
  local ok_ps, prompt_cfg = pcall(vim.json.decode, prompt_sjson or "")
  check(vim.deep_equal(prompt_base, platform.resolve_cmd({ "agy", "-c", "-i", "分析处理所有feedback" }))
    and ok_ps and type(prompt_cfg) == "table" and type(prompt_cfg.title) == "table" and prompt_cfg.title.type == "command",
    "cold agy launch with initial_prompt includes -c -i <prompt> and --settings (#148 #F2)")

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local mock_agy = dir .. "/agy"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import sys
print("ARGV:" + " ".join(sys.argv[1:]), flush=True)
for line in sys.stdin:
    print("SUBMITTED:" + line.strip(), flush=True)
]=], "\n"), mock_agy)
  vim.fn.setfperm(mock_agy, "rwxr-xr-x")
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

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local test_cwd = dir .. "/ws"
  vim.fn.mkdir(test_cwd, "p", 0x1ed)
  local mock_agy = dir .. "/agy"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import os, sys
args = []
i = 1
while i < len(sys.argv):
    if sys.argv[i] == "--settings":
        i += 2
        continue
    args.append(sys.argv[i])
    i += 1
if "-r" in args:
    idx = args.index("-r")
    if idx + 1 < len(args) and args[idx + 1] == "deadbeef-2222-4333-8444-999999999999":
        sys.stderr.write("conversation not found\n")
        sys.stderr.flush()
        sys.exit(1)
print("AGY_PERSIST_ARGS:" + " ".join(args or ["new"]), flush=True)
for line in sys.stdin:
    cmd = line.strip()
    if cmd.startswith("TITLE:"):
        sys.stdout.write("\x1b]2;inkstone-dev:" + cmd[6:] + "\x07")
        sys.stdout.flush()
        print("TITLE_SENT:" + cmd[6:], flush=True)
]=], "\n"), mock_agy)
  vim.fn.setfperm(mock_agy, "rwxr-xr-x")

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
  vim.fn.chansend(agent_term_after._state().job_id, "TITLE:" .. u1 .. "\n")
  check(vim.wait(2000, function()
    return agent_term_after._state().conv_id == u1
      and agent_term_after._load_saved_conv(test_cwd) == u1
  end, 15), "OSC 2 title updates conv_id and persists to state store")
  check(agent_term_after.statusline_hints("n").label == "InkstoneDev(" .. u1:sub(1, 8) .. ")",
    "statusline_hints shows captured conv_id prefix")

  -- 2. Simulated restart resumes exact saved u1 via -r.
  agent_term_after.stop({ force = true })
  agent_term_after.open({ enter = false })
  check(saw("AGY_PERSIST_ARGS:-r " .. u1) and agent_term_after._state().conv_id == u1,
    "cold restart resumes exact saved agy UUID via -r")

  -- 3. In-session switch to u2 updates persisted UUID and next restart uses u2.
  vim.fn.chansend(agent_term_after._state().job_id, "TITLE:" .. u2 .. "\n")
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

  -- 5. :InkstoneDev new clears saved UUID and launches fresh without -r/-c; emitting u3 persists u3.
  vim.cmd("InkstoneDev new")
  check(saw("AGY_PERSIST_ARGS:new") and agent_term_after._load_saved_conv(test_cwd) == nil,
    ":InkstoneDev new clears saved UUID and launches fresh")
  vim.fn.chansend(agent_term_after._state().job_id, "TITLE:" .. u3 .. "\n")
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
  vim.g.inkstone_dev_cmd = { "sh", "-c", "cat" }
  agent_term_after.stop({ force = true })
  local b, w = agent_term_after.open({ enter = false })
  local lines = {}
  for i = 1, 60 do lines[i] = "LINE_" .. i end
  vim.fn.chansend(agent_term_after._state().job_id, table.concat(lines, "\n") .. "\n")
  vim.wait(1500, function()
    return table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n"):find("LINE_60", 1, true) ~= nil
  end, 20)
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
  local btw_cmd = "for i in $(seq 1 40); do echo BTW_$i; done; printf 'INPUT_BAR> '; printf '\\n\\n\\n\\n\\n\\n\\n\\n\\n\\n\\n\\n\\n\\n\\n\\033[15A'; sleep 5"
  vim.g.inkstone_dev_cmd = { "sh", "-c", btw_cmd }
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

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local mock_agy = dir .. "/agy"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import os, sys
print("OSC7501_ENV=" + str(os.environ.get("AGY_CLI_OSC7501")), flush=True)
for line in sys.stdin:
    cmd = line.strip()
    if cmd == "START_WORK":
        sys.stdout.write("\x1b]7501;state=working:app=antigravity\x07")
        sys.stdout.flush()
    elif cmd == "IDLE":
        sys.stdout.write("\x1b]7501;state=idle:app=antigravity\x07")
        sys.stdout.flush()
    elif cmd == "REDRAW":
        print("IDLE_REDRAW_LINE", flush=True)
    elif cmd == "DONE":
        print("BG_TASK_FINISHED", flush=True)
        sys.stdout.write("\x1b]7501;state=done:app=antigravity\x07")
        sys.stdout.flush()
]=], "\n"), mock_agy)
  vim.fn.setfperm(mock_agy, "rwxr-xr-x")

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
  vim.fn.chansend(agent_term._state().job_id, "START_WORK\n")
  check(vim.wait(1500, function() return agent_term._state().osc_status == "working" end, 15),
    "OSC 7501 working captured via TermRequest (#170)")
  vim.fn.chansend(agent_term._state().job_id, "IDLE\n")
  check(vim.wait(1500, function() return agent_term._state().osc_status == "idle" end, 15),
    "OSC 7501 idle captured via TermRequest (#170)")
  vim.wait(160, function() return false end)
  check(not agent_term.is_busy() and not agent_term.has_unread_reply(),
    "cold-start working->idle does not trigger false unread reply (#170)")

  -- Idle redraw must NOT falsely activate Dev spinner once OSC 7501 is active.
  vim.fn.chansend(agent_term._state().job_id, "REDRAW\n")
  vim.wait(120, function() return false end)
  check(not agent_term.is_busy(), "idle redraw does not falsely start Dev spinner under OSC 7501 (#170)")

  -- Waiting silently on background task (working with no output > idle_ms) keeps spinner alive.
  vim.fn.chansend(agent_term._state().job_id, "START_WORK\n")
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
  require("inkstone").reload("agent_term")
  local at_reloaded = require("inkstone.plugins.agent_term")
  check(at_reloaded.is_busy() and at_reloaded._state().osc_status == "working",
    "hot reload preserves OSC 7501 working state (#170)")

  -- state=done stops spinner and notifies unread reply when hidden.
  vim.fn.chansend(at_reloaded._state().job_id, "DONE\n")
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
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local mock_agy = dir .. "/agy"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import sys, time
args = sys.argv[1:]
if "-i" in args:
    print("BOOT_BANNER", flush=True)
    print("INIT_ARGS:" + " ".join(args), flush=True)
else:
    sys.stdout.write("\x1b]7501;state=idle:app=antigravity\x07")
    sys.stdout.flush()
for line in sys.stdin:
    cmd = line.strip()
    if cmd == "BOOT_IDLE":
        sys.stdout.write("\x1b]7501;state=idle:app=antigravity\x07")
        sys.stdout.flush()
    elif cmd == "START_WORK":
        sys.stdout.write("\x1b]7501;state=working:app=antigravity\x07")
        sys.stdout.flush()
    elif cmd == "DONE":
        print("REAL_REPLY", flush=True)
        sys.stdout.write("\x1b]7501;state=done:app=antigravity\x07")
        sys.stdout.flush()
    elif cmd != "":
        print("ECHO_PROMPT:" + cmd, flush=True)
]=], "\n"), mock_agy)
  vim.fn.setfperm(mock_agy, "rwxr-xr-x")

  local mock_codex = dir .. "/codex"
  vim.fn.writefile(vim.split([=[#!/usr/bin/env python3
import os, sys, tty
try:
    tty.setraw(0)
except Exception:
    pass
sys.stdout.write("CODEX_READY\r\n")
sys.stdout.flush()
buf = b""
while True:
    chunk = os.read(0, 64)
    if not chunk:
        break
    for b in chunk:
        if b in (10, 13):
            line = buf.decode("utf-8", "ignore").strip()
            buf = b""
            if line == "REPLY_NOW":
                sys.stdout.write("\r\nCODEX_REAL_REPLY\r\n")
                sys.stdout.flush()
        else:
            buf += bytes([b])
            sys.stdout.write(chr(b))
            sys.stdout.flush()
]=], "\n"), mock_codex)
  vim.fn.setfperm(mock_codex, "rwxr-xr-x")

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
  vim.fn.chansend(agent_term_after._state().job_id, "START_WORK\n")
  check(vim.wait(1500, function()
    return agent_term_after._state().osc_status == "working" and not agent_term_after._state().awaiting_osc_turn
  end, 15), "warm OSC-7501 working clears awaiting_osc_turn (#174)")
  vim.wait(180, function() return false end)
  check(agent_term_after.is_busy() and not agent_term_after.has_unread_reply(),
    "warm OSC-7501 remains busy without unread notify during working (#174)")
  vim.fn.chansend(agent_term_after._state().job_id, "DONE\n")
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
  vim.fn.chansend(agent_term_after._state().job_id, "BOOT_IDLE\n")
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
  vim.fn.chansend(agent_term_after._state().job_id, "REPLY_NOW\n")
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
if vim.fn.has("unix") == 1 and vim.fn.executable("python3") == 1 then
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p", 0x1ed)
  local inner_lua = dir .. "/inner.lua"
  local result_json = dir .. "/result.json"
  local runner_py = dir .. "/runner.py"
  local init_lua = vim.fn.stdpath("config") .. "/init.lua"

  vim.fn.writefile(vim.split(string.format([=[
local at = require("inkstone.plugins.agent_term")
vim.g.inkstone_dev_cmd = { "python3", "-u", "-c", [[
import os, sys, time, tty
try:
    tty.setraw(0)
except Exception:
    pass
for i in range(50):
    sys.stdout.write(f"HIST_{i}\r\n")
for i in range(20):
    sys.stdout.write(f"DETAIL_{i}\r\n")
sys.stdout.write("INPUT_BAR> ")
sys.stdout.flush()
time.sleep(0.25)
# Shrink 20 -> 8 lines (12 trailing blanks)
sys.stdout.write("\r\x1b[20A\x1b[J")
for i in range(8):
    sys.stdout.write(f"SHORT_{i}\r\n")
sys.stdout.write("INPUT_BAR> ")
sys.stdout.flush()
time.sleep(0.25)
# Stream growing frame 1 (9 lines, 11 trailing blanks)
sys.stdout.write("\r\x1b[8A\x1b[J")
for i in range(9):
    sys.stdout.write(f"STREAM1_{i}\r\n")
sys.stdout.write("INPUT_BAR> ")
sys.stdout.flush()
time.sleep(0.25)
# Stream growing frame 2 (10 lines, 10 trailing blanks)
sys.stdout.write("\r\x1b[9A\x1b[J")
for i in range(10):
    sys.stdout.write(f"STREAM2_{i}\r\n")
sys.stdout.write("INPUT_BAR> ")
sys.stdout.flush()
while True:
    ch = os.read(0, 64)
    if not ch:
        break
    sys.stdout.write(ch.decode("utf-8", "ignore"))
    sys.stdout.flush()
]] }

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

vim.defer_fn(function() record("T1_tall") end, 180)
vim.defer_fn(function() record("T2_shrink") end, 430)
vim.defer_fn(function() record("T3_stream1") end, 680)
vim.defer_fn(function()
  record("T4_stream2")
  vim.api.nvim_feedkeys("hello", "t", false)
end, 930)
vim.defer_fn(function()
  record("T5_typed")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-\\><C-n>", true, false, true), "nx", false)
end, 1180)
vim.defer_fn(function()
  vim.api.nvim_feedkeys("gg", "nx", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b })
  record("T6_normal_gg")
  vim.fn.writefile({ vim.json.encode(out) }, %q)
  at.stop({ force = true })
  vim.cmd("qa!")
end, 1260)
]=], result_json), "\n"), inner_lua)

  vim.fn.writefile(vim.split([=[
import fcntl, os, pty, select, struct, subprocess, sys, termios, time
nvim_bin, init_lua, inner_lua = sys.argv[1], sys.argv[2], sys.argv[3]
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 120, 0, 0))
env = os.environ.copy()
env["TERM"] = "xterm-256color"
p = subprocess.Popen(
    [nvim_bin, "-u", init_lua, "-S", inner_lua],
    stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True,
)
os.close(slave)
deadline = time.time() + 8
while time.time() < deadline and p.poll() is None:
    r, _, _ = select.select([master], [], [], 0.1)
    if r:
        try:
            os.read(master, 4096)
        except OSError:
            break
if p.poll() is None:
    p.kill()
p.wait(timeout=3)
os.close(master)
]=], "\n"), runner_py)

  vim.system({ "python3", runner_py, vim.v.progpath, init_lua, inner_lua }, { timeout = 10000 }):wait()
  local ok_r, lines = pcall(vim.fn.readfile, result_json)
  local ok_j, data = false, nil
  if ok_r and type(lines) == "table" then
    ok_j, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  end
  check(ok_j and type(data) == "table", "real-PTY #175 harness produced result JSON")
  if ok_j and type(data) == "table" then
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

io.stdout:write("AGENT TERM E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
