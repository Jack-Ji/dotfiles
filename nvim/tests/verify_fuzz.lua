-- Cross-platform real-UI PTY human simulation + deterministic seeded UI & Org editing fuzzer.
-- Zero Python dependency: uses Neovim's built-in jobstart(..., { term = true }).

local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local helpers = dofile(tests_dir .. "/test_helpers.lua")
local tmp_root = helpers.tempdir()
local tmp_org_dir = vim.fs.joinpath(tmp_root, "notes")
local tmp_fb_path = vim.fs.joinpath(tmp_root, "FEEDBACK.md")
vim.fs.mkdir(tmp_org_dir, { parents = true, mode = 0x1ed })

vim.g.inkstone_acp_cmd = helpers.mock_acp_cmd(tests_dir)
vim.g.inkstone_ai_auto = false
vim.g.inkstone_telemetry_auto_analyze = false
vim.g.inkstone_telemetry_enabled = true
vim.g.inkstone_org_dir = tmp_org_dir
vim.g.inkstone_org_auto_sync = false
vim.g.inkstone_feedback_path = tmp_fb_path

local function count_floats()
  local n = 0
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then
      n = n + 1
    end
  end
  return n
end

local function close_all_overlays()
  pcall(function() require("inkstone.plugins.picker").close() end)
  pcall(function() require("inkstone.plugins.ai_chat").hide() end)
  pcall(function()
    local ui = require("inkstone.plugins.ui")
    if type(ui.close_all_modals) == "function" then ui.close_all_modals() end
  end)
  for _ = 1, 10 do
    local closed = false
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(w) then
        local cfg = vim.api.nvim_win_get_config(w)
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.bo[b].filetype
        if cfg.relative ~= "" then
          pcall(vim.api.nvim_win_close, w, true)
          closed = true
        elseif ft == "inkstone_explorer" or ft == "inkstone_outline"
          or ft == "inkstone_feedback" or ft == "inkstone_org_agenda"
          or ft == "inkstone_git" or ft == "inkstone_help" then
          pcall(vim.api.nvim_win_close, w, true)
          closed = true
        end
      end
    end
    if not closed then break end
  end
  pcall(function() require("inkstone.plugins.ui").sweep_orphaned_scrollbars() end)
end

-- ============================================================================
-- Part A: Cross-platform real-UI human interactive simulation (nested nvim PTY)
-- Covers Picker, Command Palette, Cheat Sheet, Sidebars, Resize, AND Org Editing!
-- ============================================================================
;(function()
  local ws = vim.fs.joinpath(tmp_root, "pty_ws")
  local pty_org = vim.fs.joinpath(ws, "notes")
  vim.fs.mkdir(pty_org, { parents = true, mode = 0x1ed })
  local f_alpha = vim.fs.joinpath(ws, "alpha_note.lua")
  local f_beta = vim.fs.joinpath(ws, "beta_service.lua")
  local f_gamma = vim.fs.joinpath(ws, "gamma.go")
  local f_org = vim.fs.joinpath(pty_org, "work.md")
  vim.fn.writefile({ "-- alpha file", "local M = {}", "return M" }, f_alpha)
  vim.fn.writefile({ "-- beta 中文服务", "local S = {}", "return S" }, f_beta)
  vim.fn.writefile({ "package main", "func main() {}" }, f_gamma)
  vim.fn.writefile({
    "# 项目计划",
    "",
    "## TODO [#B] 核心任务 [0/2] :inkstone:",
    "- [ ] 子任务一",
    "- [ ] 子任务二",
    "",
    "| 模块 | 状态 | 说明 |",
    "| --- | --- | --- |",
    "| 核心 | 待办 | 初始 |",
    "",
    "## TODO 后续事项",
    "- 保持结构清晰",
    "",
    "```lua",
    "-- FENCE_GUARD_LINE",
    "local keep = 42",
    "```",
  }, f_org)

  local result_json = vim.fs.joinpath(ws, "pty_result.json")
  local inner_lua = vim.fs.joinpath(ws, "inner.lua")
  local init_lua = vim.fs.joinpath(vim.fn.stdpath("config"), "init.lua")

  vim.fn.writefile({
    'vim.g.inkstone_ai_auto = false',
    'vim.lsp.enable("lua_ls", false) -- keep external server prompts out of scripted keystrokes',
    'vim.g.inkstone_telemetry_auto_analyze = false',
    'vim.g.inkstone_org_auto_sync = false',
    'vim.g.inkstone_org_dir = ' .. string.format("%q", pty_org),
    'vim.cmd("cd " .. vim.fn.fnameescape(' .. string.format("%q", ws) .. '))',
    'local out = {}',
    'local function floats()',
    '  local n = 0',
    '  for _, w in ipairs(vim.api.nvim_list_wins()) do',
    '    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then n = n + 1 end',
    '  end',
    '  return n',
    'end',
    'local function step(tag, delay, fn)',
    '  vim.defer_fn(function()',
    '    local ok, err = pcall(fn)',
    '    if not ok then out[tag .. "_err"] = tostring(err) end',
    '  end, delay)',
    'end',
    'local function press(keys)',
    '  vim.api.nvim_feedkeys(vim.keycode(keys), "tm", false)',
    'end',
    'step("s1_open_picker", 150, function()',
    '  out.uis = #vim.api.nvim_list_uis()',
    '  press("<Space>ff")',
    'end)',
    'step("s2_type_work", 420, function()',
    '  out.picker_opened = require("inkstone.plugins.picker")._active() ~= nil',
    '  press("work")',
    'end)',
    'step("preview_markdown", 520, function()',
    '  local p = require("inkstone.plugins.picker")._active()',
    '  out.markdown_preview = p and p.preview_buf and vim.bo[p.preview_buf].syntax == "markdown" and vim.bo[p.preview_buf].filetype == ""',
    '  press("<C-w>beta")',
    'end)',
    'step("s3_retype_alpha", 620, function()',
    '  local p = require("inkstone.plugins.picker")._active()',
    '  out.beta_matches = p and #p.filtered or -1',
    '  press("<C-w>alpha")',
    'end)',
    'step("s4_nav_preview", 820, function()',
    '  press("<C-n><C-p><M-l><M-h><M-j><M-k>")',
    'end)',
    'step("s5_confirm_file", 1020, function()',
    '  press("<CR>")',
    'end)',
    'step("s6_check_file_and_palette", 1250, function()',
    '  out.opened_file = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")',
    '  press("<Space>:")',
    'end)',
    'step("s7_palette_filter", 1480, function()',
    '  out.palette_opened = require("inkstone.plugins.picker")._active() ~= nil',
    '  press("Lsp")',
    'end)',
    'step("s8_palette_close", 1680, function()',
    '  press("<Esc><Esc>")',
    'end)',
    'step("s9_help_open", 1900, function()',
    '  out.palette_closed = require("inkstone.plugins.picker")._active() == nil',
    '  press("<Space>?")',
    'end)',
    'step("s10_help_tab_scroll_close", 2150, function()',
    '  press("<Tab><C-f>q")',
    'end)',
    'step("s11_sidebars", 2400, function()',
    '  out.help_closed_floats = floats()',
    '  local main_buf = vim.api.nvim_get_current_buf()',
    '  press("<Space>e")',
    '  vim.defer_fn(function()',
    '    out.explorer_keeps_focus = vim.api.nvim_get_current_buf() == main_buf',
    '    press("<Space>e<Space>o<Space>o")',
    '  end, 140)',
    'end)',
    -- Org buffer interactive editing walkthrough inside real UI PTY
    'step("s12_org_open", 2720, function()',
    '  vim.cmd("edit " .. vim.fn.fnameescape(' .. string.format("%q", f_org) .. '))',
    '  vim.api.nvim_win_set_cursor(0, { 4, 0 })',
    '  press("<Space>nt")',
    'end)',
    'step("s13_org_checkbox_done", 2900, function()',
    '  press("<Space>nt")',
    'end)',
    'step("s14_org_prio_and_smart_cr", 3080, function()',
    '  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)',
    '  out.org_cb_done = (lines[4] or ""):find("- [x]", 1, true) ~= nil',
    '  out.org_cookie_updated = (lines[3] or ""):find("[1/2]", 1, true) ~= nil',
    '  vim.api.nvim_win_set_cursor(0, { 3, 0 })',
    '  press("<Space>np")',
    'end)',
    'step("s15_org_newline_template", 3240, function()',
    '  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)',
    '  out.org_prio_cycled = (lines[3] or ""):find("[#C]", 1, true) ~= nil',
    '  press("o新增子项<Esc>")',
    'end)',
    'step("s16_org_table_and_subtree", 3440, function()',
    '  local txt = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")',
    '  out.org_smart_child = txt:find("- [ ] 新增子项", 1, true) ~= nil',
    '  local hdr = nil',
    '  for idx, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do',
    '    if l:find("| 模块 |", 1, true) then hdr = idx; break end',
    '  end',
    '  if hdr then',
    '    vim.api.nvim_win_set_cursor(0, { hdr, 0 })',
    '    vim.api.nvim_feedkeys(vim.keycode("o测试<Tab>进行中<Esc>"), "tm", false)',
    '  end',
    'end)',
    'step("s17_org_table_align_and_subtree", 3640, function()',
    '  local tbl_l = nil',
    '  local sub_l = nil',
    '  for idx, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do',
    '    if l:find("进行中", 1, true) then tbl_l = idx end',
    '    if l:find("后续事项", 1, true) then sub_l = idx end',
    '  end',
    '  out.org_table_inserted = tbl_l ~= nil',
    '  if tbl_l then',
    '    vim.api.nvim_win_set_cursor(0, { tbl_l, 0 })',
    '    vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "mx", false)',
    '  end',
    '  if sub_l then',
    '    vim.api.nvim_win_set_cursor(0, { sub_l, 0 })',
    '    vim.api.nvim_feedkeys(vim.keycode("<M-l>"), "mx", false)',
    '    out.org_demoted = (vim.api.nvim_buf_get_lines(0, sub_l - 1, sub_l, false)[1] or ""):match("^### ") ~= nil',
    '    vim.api.nvim_feedkeys(vim.keycode("<M-h>"), "mx", false)',
    '    out.org_promoted = (vim.api.nvim_buf_get_lines(0, sub_l - 1, sub_l, false)[1] or ""):match("^## ") ~= nil',
    '  end',
    'end)',
    'step("s18_narrow_resize_and_finish", 3840, function()',
    '  local txt = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")',
    '  out.org_fence_intact = txt:find("-- FENCE_GUARD_LINE", 1, true) ~= nil',
    '  vim.o.columns = 72',
    '  vim.o.lines = 22',
    '  press("<Space>?q")',
    '  vim.defer_fn(function()',
    '    vim.o.columns = 120',
    '    vim.o.lines = 30',
    '    out.final_floats = floats()',
    '    out.final_mode = vim.fn.mode(1)',
    '    out.errmsg = vim.v.errmsg',
    '    vim.fn.writefile({ vim.json.encode(out) }, ' .. string.format("%q", result_json) .. ')',
    '    vim.cmd("qa!")',
    '  end, 220)',
    'end)',
  }, inner_lua)

  vim.o.columns = 120
  vim.o.lines = 30
  local term_buf = vim.api.nvim_create_buf(false, true)
  local prev_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(prev_win, term_buf)
  local jid = vim.fn.jobstart({
    vim.v.progpath, "--cmd", "lua vim.g.inkstone_ai_auto = false; vim.g.inkstone_acp_cmd = { 'inkstone-test-disabled-acp' }",
    "-u", init_lua, "-S", inner_lua,
  }, {
    term = true,
    cwd = ws,
  })
  check(jid and jid > 0, "Part A: started nested real-UI nvim via built-in PTY")

  local got = vim.wait(12000, function()
    return vim.fn.filereadable(result_json) == 1
  end, 40)
  pcall(vim.fn.jobstop, jid)
  pcall(vim.fn.jobwait, { jid }, 500)

  local data = nil
  if got then
    local ok_j, decoded = pcall(vim.json.decode, table.concat(vim.fn.readfile(result_json), "\n"))
    if ok_j and type(decoded) == "table" then data = decoded end
  end
  check(data ~= nil, "Part A: nested real-UI PTY simulation completed and wrote result JSON")
  if data then
    check(data.uis == 1, "Part A: nested nvim had active UI (uis=" .. tostring(data.uis) .. ")")
    check(data.markdown_preview == true, "Part A: Markdown preview highlights without loading filetype mappings")
    check(data.picker_opened == true, "Part A: <Space>ff opened fuzzy file picker")
    check(type(data.beta_matches) == "number" and data.beta_matches >= 1,
      "Part A: typing 'beta' filtered picker candidates (matches=" .. tostring(data.beta_matches) .. ")")
    check(data.opened_file == "alpha_note.lua",
      "Part A: <C-w>alpha + nav + <CR> opened alpha_note.lua (got=" .. tostring(data.opened_file) .. ")")
    check(data.palette_opened == true and data.palette_closed == true,
      "Part A: <Space>: Command Palette opened, filtered, and closed cleanly")
    check(data.help_closed_floats == 0,
      "Part A: <Space>? cheat sheet <Tab>/<C-f>/q left 0 floats (got=" .. tostring(data.help_closed_floats) .. ")")
    check(data.explorer_keeps_focus == true,
      "Part A: <Space>e Explorer toggle preserved editing buffer focus")
    check(data.org_cb_done == true and data.org_cookie_updated == true,
      string.format("Part A Org: checkbox cycle updated [x] and parent cookie [1/2] (cb=%s ck=%s)",
        tostring(data.org_cb_done), tostring(data.org_cookie_updated)))
    check(data.org_prio_cycled == true and data.org_smart_child == true,
      string.format("Part A Org: priority cycle & smart child newline (prio=%s child=%s)",
        tostring(data.org_prio_cycled), tostring(data.org_smart_child)))
    check(data.org_table_inserted == true and data.org_demoted == true and data.org_promoted == true,
      string.format("Part A Org: table row insert + subtree demote/promote (tbl=%s dem=%s prom=%s)",
        tostring(data.org_table_inserted), tostring(data.org_demoted), tostring(data.org_promoted)))
    check(data.org_fence_intact == true, "Part A Org: fenced code block stayed intact")
    check(data.final_floats == 0 and data.final_mode == "n" and data.errmsg == "",
      string.format("Part A: clean final UI state (floats=%s mode=%s errmsg=%q)",
        tostring(data.final_floats), tostring(data.final_mode), tostring(data.errmsg)))
  end

  local back_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(prev_win, back_buf)
  pcall(vim.api.nvim_buf_delete, term_buf, { force = true })
end)()

-- ============================================================================
-- Part B: Deterministic seeded UI + Org editing fuzzer
-- Covers Picker, Sidebars, Help, AI Chat stacked modals, Org Agenda, Feedback,
-- Org buffer interactive editing, unmatched Leader chords, Resize, and Reload.
-- ============================================================================
;(function()
  local seed = tonumber(vim.env.INKSTONE_FUZZ_SEED) or 20261231
  local steps = tonumber(vim.env.INKSTONE_FUZZ_STEPS) or 220
  local state = seed % 2147483647
  if state <= 0 then state = 1 end
  local function rand_int(n)
    state = (state * 48271) % 2147483647
    return (state % n) + 1
  end
  local function pick(list)
    return list[rand_int(#list)]
  end

  local picker = require("inkstone.plugins.picker")
  local explorer = require("inkstone.plugins.explorer")
  local outline = require("inkstone.plugins.outline")
  local ui = require("inkstone.plugins.ui")
  local chat = require("inkstone.plugins.ai_chat")
  local org = require("inkstone.plugins.org")
  local tel = require("inkstone.plugins.telemetry")

  tel.add_note("Fuzz 笔记样本：检查状态栏与折叠")

  local anchor_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[anchor_buf].buftype = ""
  local orig_lines = {
    "-- inkstone fuzz anchor buffer",
    "local function keep_intact(x)",
    "  return x + 1 -- 中文注释保持不变",
    "end",
    "return keep_intact",
  }
  vim.api.nvim_buf_set_lines(anchor_buf, 0, -1, false, vim.deepcopy(orig_lines))
  vim.bo[anchor_buf].modified = false

  local org_fuzz_file = vim.fs.joinpath(tmp_org_dir, "org_fuzz.md")
  vim.fn.writefile({
    "# Fuzz Org 文档",
    "",
    "## TODO [#A] 主任务一 [0/2] :inkstone:",
    "- [ ] 第一项任务",
    "- [ ] 第二项任务",
    "",
    "| 项目 | 状态 | 备注 |",
    "| --- | --- | --- |",
    "| A模块 | 待办 | 中文对齐 |",
    "",
    "## DOING 主任务二",
    "- [/] 正在推进",
    "",
    "```lua",
    "-- ORG_FENCE_SENTINEL",
    "local untouchable = true",
    "```",
  }, org_fuzz_file)
  vim.cmd("edit " .. vim.fn.fnameescape(org_fuzz_file))
  local org_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_buf(0, anchor_buf)

  local history = {}
  local function record(step, desc)
    history[#history + 1] = string.format("#%d:%s", step, desc)
    if #history > 18 then table.remove(history, 1) end
  end

  local fuzz_items = {}
  for i = 1, 60 do
    fuzz_items[i] = string.format("src/mod_%02d/item_%d_%s.lua", i % 10, i, (i % 3 == 0) and "中文模块" or "handler")
  end
  local typing_pool = { "a", "b", "m", "i", "h", "中文", "<C-a>", "<C-e>", "<C-u>", "<C-k>", "<C-w>", "<BS>", "<C-n>", "<C-p>", "<M-h>", "<M-j>", "<M-k>", "<M-l>" }
  local bad_leaders = { "z", "q", "k", ";", "？", "x", "ad", "nu" }
  local widths = { 60, 76, 100, 140, 180 }
  local org_ops = { "<Space>nt", "<Space>np", "<Tab>", "<M-l>", "<M-h>", "<M-j>", "<M-k>", "za", "<Right>", "<Left>", "<S-Tab>", "u" }

  local reload_step_a = math.max(10, math.floor(steps * 0.4))
  local reload_step_b = math.max(20, math.floor(steps * 0.8))
  local err_detected = nil
  local fail_step = nil

  for i = 1, steps do
    local ok, err = pcall(function()
      if i == reload_step_a or i == reload_step_b then
        record(i, "InkstoneReload")
        require("inkstone").reload()
        picker = require("inkstone.plugins.picker")
        explorer = require("inkstone.plugins.explorer")
        outline = require("inkstone.plugins.outline")
        ui = require("inkstone.plugins.ui")
        chat = require("inkstone.plugins.ai_chat")
        org = require("inkstone.plugins.org")
        tel = require("inkstone.plugins.telemetry")
        return
      end

      local action = rand_int(100)
      if action <= 20 then
        local mode = pick({ "custom", "buffers", "palette", "select" })
        record(i, "picker:" .. mode)
        if mode == "custom" then
          picker.open({ title = "Fuzz Picker", items = fuzz_items, preview = false })
        elseif mode == "buffers" then
          picker.buffers()
        elseif mode == "palette" then
          picker.command_palette()
        else
          picker.select({ "选项一", "option two", "item three" }, { prompt = "Fuzz Select" }, function() end)
        end
        local active = picker._active()
        if active and active.prompt_buf and vim.api.nvim_buf_is_valid(active.prompt_buf) then
          local kcount = rand_int(5)
          local keys = {}
          for _ = 1, kcount do keys[#keys + 1] = pick(typing_pool) end
          vim.api.nvim_feedkeys(vim.keycode(table.concat(keys)), "mx", false)
        end
        picker.close()
      elseif action <= 42 then
        -- Org buffer interactive editing fuzz (strictly avoids mutating fenced code block sentinel)
        local op = pick(org_ops)
        record(i, "org_edit:" .. op)
        vim.api.nvim_win_set_buf(0, org_buf)
        local total = vim.api.nvim_buf_line_count(org_buf)
        local fence_row = total
        local olines = vim.api.nvim_buf_get_lines(org_buf, 0, -1, false)
        for idx, l in ipairs(olines) do
          if l:match("^```") then fence_row = idx; break end
        end
        local max_row = math.max(1, fence_row - 1)
        vim.api.nvim_win_set_cursor(0, { rand_int(max_row), 0 })
        vim.api.nvim_feedkeys(vim.keycode(op), "mx", false)
        if rand_int(4) == 1 then
          vim.api.nvim_win_set_cursor(0, { math.min(max_row, 4), 0 })
          vim.api.nvim_feedkeys(vim.keycode("o新条目" .. i .. "<Esc>"), "mx", false)
        end
        vim.api.nvim_win_set_buf(0, anchor_buf)
      elseif action <= 56 then
        -- AI Chat stacked modal fuzz (mode toggle, Readline input, S/F/C sub-popups)
        local sub = pick({ "S", "F", "C" })
        record(i, "chat:" .. sub)
        chat.open()
        assert(chat.get_state().open, "chat.open() failed during fuzz")
        vim.api.nvim_feedkeys(vim.keycode("<C-a>"), "mx", false)
        vim.api.nvim_feedkeys(vim.keycode("i测试输入<C-w>alpha<Esc>"), "mx", false)
        vim.api.nvim_feedkeys(vim.keycode(sub), "mx", false)
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "mx", false)
        chat.hide()
        close_all_overlays()
      elseif action <= 66 then
        record(i, "org:agenda")
        org.open_agenda()
        vim.api.nvim_feedkeys(vim.keycode("jkggG2]3[.v1<Tab>q"), "mx", false)
        close_all_overlays()
      elseif action <= 76 then
        record(i, "feedback:panel")
        tel.open_panel()
        vim.api.nvim_feedkeys(vim.keycode("jkggG<Tab>q"), "mx", false)
        close_all_overlays()
      elseif action <= 82 then
        record(i, "explorer:toggle")
        explorer.toggle()
        if explorer.is_open() then explorer.toggle() end
      elseif action <= 88 then
        record(i, "outline:toggle")
        outline.toggle()
        if outline.is_open() then outline.toggle() end
      elseif action <= 92 then
        record(i, "help:open_nav_close")
        ui.show_keymaps_help()
        vim.api.nvim_feedkeys(vim.keycode("<Tab>ggG<C-f><C-b>q"), "mx", false)
        close_all_overlays()
      elseif action <= 96 then
        local chord = pick(bad_leaders)
        record(i, "bad_leader:" .. chord)
        vim.api.nvim_feedkeys(vim.keycode("<Space>" .. chord), "mx", false)
      else
        local w = pick(widths)
        record(i, "resize:" .. w)
        vim.o.columns = w
        pcall(vim.api.nvim_exec_autocmds, "WinResized", {})
      end

      if i % 25 == 0 then
        close_all_overlays()
        if vim.v.errmsg ~= "" then
          error("v:errmsg=" .. vim.v.errmsg)
        end
        if count_floats() ~= 0 then
          error("orphan floats remaining: " .. count_floats())
        end
        local cur_lines = vim.api.nvim_buf_get_lines(anchor_buf, 0, -1, false)
        if not vim.deep_equal(cur_lines, orig_lines) then
          error("anchor buffer mutated during fuzz step")
        end
        local org_txt = table.concat(vim.api.nvim_buf_get_lines(org_buf, 0, -1, false), "\n")
        if not org_txt:find("-- ORG_FENCE_SENTINEL", 1, true) then
          error("Org fenced code block sentinel lost during editing fuzz")
        end
      end
    end)

    if not ok then
      err_detected = tostring(err)
      fail_step = i
      break
    end
  end

  close_all_overlays()
  vim.api.nvim_win_set_buf(0, anchor_buf)
  local cur_lines = vim.api.nvim_buf_get_lines(anchor_buf, 0, -1, false)
  local org_txt = table.concat(vim.api.nvim_buf_get_lines(org_buf, 0, -1, false), "\n")
  local final_floats = count_floats()
  local repro = string.format("SEED=%d STEP=%s HISTORY=%s", seed, tostring(fail_step or steps), table.concat(history, ","))

  check(err_detected == nil,
    string.format("Part B: deterministic fuzz (%d steps, seed=%d) zero errors (%s %s)",
      steps, seed, tostring(err_detected or "ok"), err_detected and repro or ""))
  check(final_floats == 0,
    string.format("Part B: zero orphan floats after fuzz (got=%d %s)", final_floats, repro))
  check(vim.deep_equal(cur_lines, orig_lines),
    "Part B: anchor buffer remained completely intact after fuzz (" .. repro .. ")")
  check(org_txt:find("-- ORG_FENCE_SENTINEL", 1, true) ~= nil,
    "Part B: Org fenced code block sentinel remained intact after editing fuzz (" .. repro .. ")")
  check(vim.v.errmsg == "",
    "Part B: v:errmsg empty after fuzz (got='" .. vim.v.errmsg .. "')")
  pcall(vim.api.nvim_buf_delete, anchor_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, org_buf, { force = true })
end)()

pcall(vim.fn.delete, tmp_root, "rf")
io.stdout:write("FUZZ E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
