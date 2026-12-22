local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local agent_term = require("inkstone.plugins.agent_term")

-- 1. Keymap discipline: <leader>at stays AI auto-analysis; NO global <leader> bindings for :Inkstone*
local at_info = vim.fn.maparg("<Space>at", "n", false, true)
check(type(at_info) == "table" and at_info.desc and at_info.desc:find("auto%-analysis") ~= nil,
  "<leader>at remains mapped to AI: toggle auto-analysis (desc=" .. tostring(at_info and at_info.desc) .. ")")
check(vim.fn.maparg("<Space>ag", "n") == "", "no global <leader>ag binding registered")
check(vim.fn.maparg("<Space>aG", "n") == "", "no global <leader>aG binding registered")

-- 2. Commands & autoread registered
for _, cmd in ipairs({
  ":InkstoneDev",
  ":InkstoneDevNew",
  ":InkstoneDevSessions",
  ":InkstoneDevSend",
  ":InkstoneReload",
}) do
  check(vim.fn.exists(cmd) == 2, "command registered: " .. cmd)
end
check(vim.o.autoread == true, "autoread option enabled for external edits")

-- 3. Conversation list parser
local sample_list = [[
NAME  ID                                    AGE   SIZE
demo  5464b017-d077-4402-ba3b-d9b6cb352c02  2m    1.2 MB
fix   11111111-2222-3333-4444-555555555555  1d    512 KB
]]
local convs = agent_term._parse_conversations_output(sample_list)
check(#convs == 2
  and convs[1].id == "5464b017-d077-4402-ba3b-d9b6cb352c02"
  and convs[2].id == "11111111-2222-3333-4444-555555555555",
  "_parse_conversations_output extracted 2 UUID sessions")

-- 4. Command builder respects agy flags only when appropriate
vim.g.inkstone_dev_cmd = nil
local c_cont = agent_term._build_launch_cmd({ mode = "continue" })
check(c_cont[#c_cont] == "-c", "default launch cmd passes -c for continue")
local c_res = agent_term._build_launch_cmd({ mode = "resume", conv_id = "5464b017-d077-4402-ba3b-d9b6cb352c02" })
check(c_res[#c_res - 1] == "-r" and c_res[#c_res] == "5464b017-d077-4402-ba3b-d9b6cb352c02",
  "resume launch cmd passes -r <conv_id>")
local c_new = agent_term._build_launch_cmd({ mode = "new" })
check(#c_new == 1, "new launch cmd omits resume flags")

-- 5. Persistent drawer open -> hide -> reopen keeps exact same buf & live job_id
vim.o.columns = 160
vim.g.inkstone_dev_cmd = { "sh", "-c", "cat" }
local b1, w1 = agent_term.open({ enter = true })
local st1 = agent_term._state()
check(b1 ~= nil and w1 ~= nil and st1.job_id ~= nil and st1.job_id > 0,
  "dev drawer opened with live PTY job (job_id=" .. tostring(st1.job_id) .. ")")

agent_term.hide()
local st_hidden = agent_term._state()
check(st_hidden.win == nil and st_hidden.buf == b1 and st_hidden.job_id == st1.job_id,
  "hide() closed window while keeping PTY buffer and job alive")

local b2, w2 = agent_term.open({ enter = false })
local st2 = agent_term._state()
check(b2 == b1 and w2 ~= nil and st2.job_id == st1.job_id,
  "reopen reused exact same buffer and live PTY job")

-- 6. send_text & send_feedback_item deliver text to live PTY
local sent1 = agent_term.send_text("INKSTONE_PTY_ECHO_TOKEN")
check(sent1, "send_text returned true")
local saw_echo = vim.wait(2000, function()
  local lines = vim.api.nvim_buf_get_lines(b2, 0, -1, false)
  return table.concat(lines, "\n"):find("INKSTONE_PTY_ECHO_TOKEN", 1, true) ~= nil
end, 30)
check(saw_echo, "PTY buffer received send_text payload")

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

-- 7. :InkstoneReload reloads modules safely WITHOUT killing live drawer job
vim.cmd("InkstoneReload")
local agent_term_after = require("inkstone.plugins.agent_term")
local st_after_reload = agent_term_after._state()
check(st_after_reload.buf == b1 and st_after_reload.job_id == st1.job_id and st_after_reload.win ~= nil,
  ":InkstoneReload preserved live agent_term PTY handle and window")

-- Clean shutdown so no child process holds stdio open
agent_term_after.stop()
check(agent_term_after._state().job_id == nil and agent_term_after._state().win == nil,
  "stop() terminated drawer job and cleaned state")

io.stdout:write("AGENT TERM E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
