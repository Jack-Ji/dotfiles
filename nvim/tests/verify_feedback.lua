-- Regression cases from the feedback audit. Use only files under isolated XDG state.
local function verify()
  local api = vim.api
  local function plugin(name) return require("inkstone.plugins." .. name) end
  local dir = vim.fn.stdpath("state") .. "/audit"
  vim.fn.mkdir(dir, "p", 0x1ed)
  vim.g.inkstone_org_dir = dir
  vim.g.inkstone_org_include_repo = false
  local function check(value, label)
    assert(value, label)
    io.stdout:write("PASS: " .. label .. "\n")
  end
  local file = require("inkstone.core.file")
  local json = dir .. "/test.json"
  local _, first = file.snapshot(json)
  local _, stale = file.snapshot(json)
  check(first({ id = 1 }) and not stale({ id = 2 }) and file.snapshot(json).id == 1, "stale snapshot cannot overwrite a newer save")
  vim.fn.writefile({ "{" }, json)
  local _, broken = file.snapshot(json)
  check(not broken({}) and vim.fn.readfile(json)[1] == "{", "invalid JSON is preserved")
  local org, parser = plugin("org"), plugin("org_parser")
  local inbox = dir .. "/inbox.md"
  vim.fn.writefile({ "one\r", "two" }, inbox, "b")
  vim.fn.setfperm(inbox, "rw-------")
  api.nvim_buf_set_name(0, dir .. "/current.lua")
  local _, line = org.capture({ text = "item", no_ref = true })
  local raw = vim.fn.readfile(inbox, "b")
  check(line == "- [ ] item" and raw[2] == "two\r" and raw[3] == line and #raw == 3, "Capture keeps CRLF, missing final EOL and no_ref")
  if not require("inkstone.core.platform").is_win then
    check(vim.fn.getfperm(inbox) == "rw-------", "Capture keeps 0600")
  end
  vim.cmd.edit(inbox)
  vim.bo.modifiable = false
  check(not org.capture({ text = "locked" }) and vim.deep_equal(raw, vim.fn.readfile(inbox, "b")), "Capture stops on locked buffer")
  vim.bo.modifiable = true
  vim.fn.writefile({ "## DONE finished" }, dir .. "/archive.md")
  vim.fn.mkdir(dir .. "/archive", "p", 0x1ed)
  vim.fn.writefile({ "## TODO archived" }, dir .. "/archive/old.md")
  check(#org._collect_source_files(0) == 1 and #org._collect_source_files(0, { include_archive = true }) == 3, "Agenda excludes both archive forms, search includes both")
  local old = dir .. "/old.md"
  vim.fn.writefile({ "new" }, old)
  check(not org._archive_note_file(old) and vim.fn.readfile(dir .. "/archive/old.md")[1] == "## TODO archived", "archive collision keeps both files")
  local fresh = dir .. "/fresh.md"
  vim.fn.writefile({ "fresh" }, fresh)
  check(org._archive_note_file(fresh) and vim.fn.readfile(dir .. "/archive/fresh.md")[1] == "fresh", "exclusive archive succeeds")
  check(not parser.parse_date("2026-02-31") and parser.parse_date("2024-02-29"), "calendar round trip")
  check(parser.set_state_on_line("# DOING work", "DONE"):find("@done(", 1, true), "clock completion sets date")
  check(parser.smart_newline_template("| a\\|b | c |") == "|  |  |"
    and parser.smart_newline_template("| `a|b` | c |") == "|  |  |", "table templates skip literal pipes")
  check(parser.normalize_checkbox_line("- [x](url)") == "- [x](url)" and not parser.smart_newline_template("# API docs"), "links and ordinary headings remain intact")
  do
    local root = org._clock_store_dir()
    vim.fn.mkdir(root, "p", 0x1ed)
    local path, task = root .. "/clock.json", dir .. "/clock.md"
    local initial = "- [ ] Audit clock"
    vim.fn.writefile({ initial }, task)
    local function start()
      return org.clock_in_entry({ file = task, task = parser.parse_lines(vim.fn.readfile(task), task).tasks[1] })
    end
    local messages, notify = {}, vim.notify
    vim.notify = function(msg) messages[#messages + 1] = msg end
    local function reload()
      vim.cmd("InkstoneReload org")
      org = plugin("org")
    end
    local valid = vim.json.encode({ version = 1, entries = {} })
    vim.fn.writefile({ valid }, path)
    org._reload_clock()
    local _, other = file.snapshot(path)
    assert(other({ version = 1, entries = { { title = "other" } } }))
    check(not start() and messages[#messages]:find("Snapshot changed", 1, true)
      and vim.fn.readfile(task)[1] == initial, "clock conflict stops before task edits (#124)")
    messages = {}
    reload()
    check(org._clock_state().entries[1].title == "other" and not table.concat(messages):find("Snapshot"),
      "clean reload reads the other clock without a stale write (#124)")
    local _, unchanged = file.snapshot(path)
    reload()
    check(unchanged({ version = 1, entries = {} }), "clean reload does not change clock revision (#124)")
    vim.fn.writefile({ "{" }, path)
    reload()
    check(not start() and messages[#messages]:find("Snapshot unreadable", 1, true)
      and vim.fn.readfile(path)[1] == "{" and vim.fn.readfile(task)[1] == initial,
      "broken clock is reported separately and preserved (#124)")
    vim.fn.writefile({ valid }, path)
    reload()
    file = require("inkstone.core.file")
    local replace = file.replace
    file.replace = function(target, data)
      if target == path then error("simulated clock write failure") end
      return replace(target, data)
    end
    messages = {}
    check(not start() and org._clock_state().dirty and org.status_badge(0).text:find("未保存")
      and not table.concat(messages):find("Clocked in") and not vim.uv.fs_stat(path .. ".lock"),
      "failed clock-in keeps pending state and releases the lock (#124)")
    local started = org._clock_state().active.started_at
    reload()
    check(org._clock_state().dirty and org._clock_state().active.started_at == started
      and not file.snapshot(path).active, "failed save survives hot reload (#124)")
    file.replace = replace
    reload()
    check(not org._clock_state().dirty and file.snapshot(path).active.started_at == started,
      "retry saves original start time (#124)")
    vim.fn.writefile({ "held" }, path .. ".lock")
    messages = {}
    check(not org.clock_out(false) and org._clock_state().dirty and not table.concat(messages):find("Clocked out")
      and file.snapshot(path).active, "locked clock-out does not report success (#124)")
    reload()
    check(#org._clock_state().entries == 1 and org._clock_state().dirty,
      "unsaved clock-out survives reload once (#124)")
    api.nvim_exec_autocmds("VimLeavePre", { group = "InkstoneOrg" })
    local backups = vim.fn.globpath(root, "clock.pending.*.json", false, true)
    check(#backups == 1 and #file.snapshot(backups[1]).entries == 1 and file.snapshot(path).active,
      "exit saves pending clock separately without replacing a locked snapshot (#124)")
    assert(vim.uv.fs_unlink(path .. ".lock"))
    reload()
    local saved = file.snapshot(path)
    check(not saved.active and #saved.entries == 1 and not org._clock_state().dirty,
      "recovery commits exactly one clock entry (#124)")
    vim.notify = notify
  end
  local ctx = plugin("ai_context")
  check(#ctx.parse_mentions("@/ @~ @dir:/", dir).items == 0, "no implicit root directory enumeration")
  check(#ctx.parse_mentions("@dir:.", dir).items > 0, "explicit current directory works")
  for i = 1, 64 do
    local s = ctx.clamp_text(("中📝"):rep(20), i)
    local prefix = s:gsub("\n%.%.%. %[truncated%]$", "")
    assert(#s <= i and (#prefix % 7 == 0 or #prefix % 7 == 3))
  end
  check(true, "64 UTF-8 budgets preserve complete codepoints")
  local clients, callbacks = vim.lsp.get_clients, {}
  vim.lsp.get_clients = function()
    local function mock(enc)
      return { offset_encoding = enc, supports_method = function(_, m) return m == "textDocument/definition" end,
        request = function(_, _, params, cb) callbacks[enc] = cb; return true end }
    end
    return { mock("utf-8"), mock("utf-16") }
  end
  local calls = 0
  ctx.gather_lsp_context(api.nvim_get_current_buf(), dir, {}, function() calls = calls + 1 end)
  vim.lsp.get_clients = clients
  callbacks["utf-16"](nil, {})
  assert(calls == 0)
  callbacks["utf-8"](nil, {})
  check(calls == 1, "LSP context waits for both clients in reverse order")
  local ai = plugin("ai")
  check(ai._extract_code_block("说明\n```c++\nint i;\n```") == "int i;", "refactor recognizes c++ fence")
  local b = api.nvim_get_current_buf()
  check(not ai._apply_finding_fix(b, { line = 99, end_line = 99, suggestion = "bad" }, 1)
    and api.nvim_buf_line_count(b) == 3, "AI refuses out-of-range write")
  local session = plugin("session")
  check(session.cwd_session_name("/tmp/甲") ~= session.cwd_session_name("/tmp/乙"), "Chinese session names differ")
  local a, z = session.save("中文甲"), session.save("中文乙")
  check(a and z and a ~= z and vim.list_contains(session.list(), "中文乙"), "explicit session names round trip")
  vim.bo.modified = true
  check(not session.load("中文乙"), "refuse session switch while modified")
  vim.bo.modified = false
  vim.g.inkstone_feedback_path = dir .. "/FEEDBACK.md"
  local tel = plugin("telemetry")
  check(not tel.export_markdown(dir), "feedback export rejects directory without truncation")
  local parsed = tel._parse_markdown_lines({ "## 待确认验收", "### [?] #1 [P1] `ui` 标题", "  - **处理说明**：说明",
    "```md", "### [ ] #2 [P1] `ui` 示例", "```" })
  check(#parsed.insights == 1 and parsed.insights[1].resolution == "说明", "feedback parser skips fences and reads indented resolution")
  vim.o.columns = 140
  local origin = api.nvim_get_current_win()
  local picker = plugin("picker")
  local p = picker.open({ title = "Audit", start_insert = false, items = { "one", "two" },
    preview_fn = function() return { "binary\nline" } end })
  check(api.nvim_buf_get_lines(p.preview_buf, 0, 1, false)[1] == "(binary file)" and not vim.bo[p.preview_buf].modifiable, "binary preview is read-only")
  for _, w in ipairs({ p.results_win, p.preview_win }) do
    local cfg = api.nvim_win_get_config(w)
    check(not cfg.focusable and not cfg.mouse, "passive window cannot take mouse focus")
    local pos = api.nvim_win_get_position(w)
    for _, action in ipairs({ "press", "release" }) do
      api.nvim_input_mouse("left", action, "", 0, pos[1] + 1, pos[2] + 1)
    end
    vim.wait(30)
    check(api.nvim_get_current_win() == p.prompt_win, "mouse leaves focus in prompt")
    api.nvim_set_current_win(w)
    check(vim.wait(500, function() return api.nvim_get_current_win() == p.prompt_win end), "forced focus returns to prompt")
  end
  api.nvim_feedkeys(vim.keycode("<Esc>"), "tx", false)
  check(not api.nvim_win_is_valid(p.prompt_win) and api.nvim_get_current_win() == origin, "Esc restores picker origin")
  do
    local path = dir .. "/preview.txt"
    local lines = vim.fn["repeat"]({ "context" }, 1000)
    lines[1] = "中📝target"
    lines[2] = "	" .. string.rep("中文", 23)
    vim.fn.writefile(lines, path)
    local s = picker.open({ start_insert = false, items = {
      { path = path, display = "first", lnum = 1, col = 4, end_col = 10, encoding = "utf-16" },
      { path = path, display = "last", lnum = 1000 },
      { path = path, display = "file" },
    } })
    local function marks()
      return api.nvim_buf_get_extmarks(s.preview_buf, api.nvim_get_namespaces().InkstonePickerPreview, 0, -1, { details = true })
    end
    local m = marks()
    check(#m == 2 and m[1][2] == 0 and m[2][3] == 7 and m[2][4].end_col == 13, "preview converts UTF-16 range (#117)")
    local function pan(keys)
      api.nvim_feedkeys(vim.keycode(keys), "mx", false)
      vim.cmd.redraw()
      return api.nvim_win_call(s.preview_win, function() return vim.fn.winsaveview().leftcol end)
    end
    local info = vim.fn.getwininfo(s.preview_win)[1]
    local limit = api.nvim_win_call(s.preview_win, function() return vim.fn.strdisplaywidth(lines[2]) end)
      - info.width + info.textoff
    local function check_preview_title(win)
      local title = api.nvim_win_get_config(win).title
      local text = table.concat(vim.tbl_map(function(chunk) return chunk[1] end, title))
      check(vim.trim(text) == "Preview <M-h/j/k/l>", "preview title shows all directions exactly once (#117 F2)")
    end
    check_preview_title(s.preview_win)
    local function bar()
      local chunks = api.nvim_win_get_config(s.preview_win).footer or {}
      return table.concat(vim.tbl_map(function(chunk) return chunk[1] end, chunks))
    end
    check(bar():match("^=+%-+$"), "horizontal scrollbar starts left on long visible lines (#117 F3)")
    local hints = vim.b[s.prompt_buf].inkstone_status_hints
    for _, mode in ipairs({ "normal", "insert" }) do
      check(vim.inspect(hints[mode]):find("<M-h/j/k/l>", 1, true), "preview pan hints in " .. mode .. " (#118)")
    end
    check(pan("<M-h>") == 0 and pan("<M-l>") == 8 and pan("i<M-l><M-h><M-l>") == 16,
      "preview pans by display columns in both modes (#118)")
    check(bar():match("^%-+=+%-+$"), "preview thumb moves away from the left edge (#117 F3)")
    check(pan(string.rep("<M-l>", 15)) == limit and api.nvim_get_current_win() == s.prompt_win
      and vim.deep_equal(marks(), m), "pan stops at CJK/tab boundary without changing focus or highlight (#118)")
    check(bar():match("^%-+=+$"), "preview thumb reaches the right edge (#117 F3)")
    pan("<M-j>")
    check(bar() == "" and pan("<M-k>") == 0 and bar():match("^=+%-+$"),
      "vertical scrolling clears and restores the horizontal scrollbar (#117 F3)")
    check(pan(string.rep("<M-h>", 15)) == 0 and pan("<M-l>") == 8 and pan("j") == 0 and pan("<M-l>") == 0,
      "selection resets pan and short lines stay at column zero (#118)")
    check(bar() == "", "short candidate removes horizontal scrollbar (#117 F3)")
    m = marks()
    check(#m == 1 and m[1][2] == 200 and api.nvim_win_get_cursor(s.preview_win)[1] == 201, "preview centers last line (#117)")
    api.nvim_feedkeys("j", "mx", false)
    check(#marks() == 0, "plain file clears preview marks (#117)")
    picker.close()
    s = picker.open({ start_insert = false, items = {
      { display = "wide", preview_lines = { lines[2] } },
    } })
    check_preview_title(s.preview_win)
    check(bar():match("^=+%-+$"), "single wide line has a horizontal scrollbar (#117 F3)")
    api.nvim_win_set_width(s.preview_win, 114)
    api.nvim_exec_autocmds("WinResized", {})
    check(bar() == "", "widening the preview removes redundant scrollbar (#117 F3)")
    picker.close()
    local list_uis = api.nvim_list_uis
    api.nvim_list_uis = function() return { {} } end
    plugin("lsp")._smart_list_handler("References").on_list({ items = {
      { filename = path, lnum = 1, col = 8, end_lnum = 1, end_col = 14 },
      { filename = path, lnum = 2, col = 1 },
    } })
    api.nvim_list_uis = list_uis
    s = picker._active()
    check(s and #s.items == 2 and #marks() == 2 and marks()[2][3] == 7, "grr preserves reference ranges (#115)")
    picker.close()
    if vim.fn.executable("rg") == 1 then
      local cwd = vim.fn.getcwd()
      vim.cmd.lcd(vim.fn.fnameescape(dir))
      picker.live_grep()
      s = picker._active()
      s.dynamic_query(s, "tar.et")
      check(vim.wait(3000, function() return not s.loading end) and #marks() == 2
        and s.items[1].col == 8 and s.items[1].end_col == 14, "grep highlights regex byte range (#117)")
      picker.close()
      vim.cmd.lcd(vim.fn.fnameescape(cwd))
    end
  end
  do
    for _, key in ipairs({ "<C-p>", "<leader>ff", "]b", "[b", "<leader>bd", "<leader>:" }) do
      check(vim.fn.maparg(key, "n") ~= "", "retained mapping " .. key .. " (#116)")
    end
    for _, key in ipairs({ "<leader>bn", "<leader>bp", "<leader>rn", "<leader>ca", "<leader>cl", "gr", "gi", "gy" }) do
      check(vim.fn.maparg(key, "n") == "", "removed alias " .. key .. " (#115/#116)")
    end
    local old, b = api.nvim_get_current_buf(), api.nvim_create_buf(false, true)
    api.nvim_set_current_buf(b)
    api.nvim_buf_set_lines(b, 0, -1, false, { "a", "b", "c", "d" })
    local ns = api.nvim_create_namespace("AuditJump")
    vim.diagnostic.set(ns, b, vim.tbl_map(function(i) return { lnum = i, col = 0, message = "test" } end, { 1, 2, 3 }))
    for _, jump in ipairs({ { "2]d", 3 }, { "]d", 4 }, { "2[d", 2 } }) do
      api.nvim_feedkeys(jump[1], "mx", false)
      check(vim.fn.line(".") == jump[2], "diagnostic jump " .. jump[1] .. " (#113)")
    end
    vim.diagnostic.reset(ns, b)
    local get, by_id = vim.lsp.get_clients, vim.lsp.get_client_by_id
    local function client(id, methods)
      return { id = id, supports_method = function(_, method) return methods[method:match("/(.+)$")] end }
    end
    local a = client(1, { definition = true, declaration = true, references = true, formatting = true })
    local c = client(2, { definition = true, rangeFormatting = true })
    local clients = { a }
    vim.lsp.get_clients = function(opts) if opts and opts.bufnr == b then return clients end return get(opts) end
    vim.lsp.get_client_by_id = function(id) return id == 1 and a or c end
    local function event(name, id)
      api.nvim_exec_autocmds(name, { group = "InkstoneLsp", buffer = b, data = { client_id = id } })
    end
    local function local_map(lhs, mode) return vim.fn.maparg(lhs, mode or "n", false, true).buffer == 1 end
    vim.keymap.set("n", "gD", "<Nop>", { buf = b, desc = "custom" })
    event("LspAttach", 1)
    check(local_map("grr") and local_map("<leader>lf") and not local_map("<leader>lf", "x")
      and vim.fn.maparg("gD", "n", false, true).desc == "custom", "LSP respects capabilities and local maps (#114)")
    clients = { a, c }
    event("LspAttach", 2)
    event("LspDetach", 1)
    clients = { c }
    check(local_map("gd") and not local_map("grr") and not local_map("<leader>lf") and local_map("<leader>lf", "x"),
      "LSP retains shared methods and distinguishes range formatting (#114)")
    vim.keymap.set("n", "gd", "<Nop>", { buf = b })
    event("LspDetach", 2)
    vim.lsp.get_clients, vim.lsp.get_client_by_id = get, by_id
    check(local_map("gd") and not local_map("<leader>lf", "x"), "LSP keeps user replacements on detach (#114)")
    api.nvim_set_current_buf(old)
    api.nvim_buf_delete(b, { force = true })
  end
  local ui = plugin("ui")
  local _, w = ui.float_win(vim.fn["repeat"]({ "row" }, 30), { width = 40, height = 10, filetype = "inkstone_help" })
  api.nvim_win_set_cursor(w, { 30, 0 })
  vim.fn.winrestview({ topline = 30 })
  vim.cmd.redraw()
  api.nvim_exec_autocmds("WinScrolled", {})
  check(vim.fn.line("w0", w) <= 21, "panel last page stays filled")
  api.nvim_win_close(w, true)
  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc123 0xFA 3.5+2 cross" })
  vim.cmd("syntax clear")
  vim.b.current_syntax = nil
  vim.cmd("runtime syntax/kage.vim")
  vim.cmd("runtime syntax/kage.vim")
  local function syntax(col) return vim.fn.synIDattr(vim.fn.synID(1, col, 1), "name") end
  check(syntax(4) ~= "kageNumber" and syntax(9) == "kageNumber" and syntax(16) ~= "kageNumber"
    and syntax(19) == "kageBuiltin", "Kage numbers avoid identifiers and operators")
  vim.cmd("enew!")
  vim.cmd("runtime syntax/templ.vim")
  check(vim.fn.exists("main_syntax") == 0, "templ releases main_syntax")
  vim.cmd("setfiletype cpp")
  check(vim.bo.cinoptions:find(":0,g0,N-s", 1, true), "cpp inherits c indentation")
  local git = plugin("git")
  local function run(...)
    local r = vim.system({ "git", "-C", dir, ... }):wait(3000)
    assert(r.code == 0, r.stderr)
    return r.stdout
  end
  run("init", "-q")
  local sync, system = plugin("org_sync"), vim.system
  for fail_at = 1, 2 do
    local steps, result = {}, nil
    vim.system = function(cmd, opts, cb)
      if cmd[3] ~= dir then return system(cmd, opts, cb) end
      steps[#steps + 1] = cmd[4]
      assert(opts.timeout == 30000)
      cb({ code = #steps >= fail_at and 1 or 0, stdout = "main", stderr = "" })
    end
    sync.sync(dir, {}, function(ok) result = ok end)
    vim.wait(500, function() return result ~= nil end)
    vim.system = system
    check(result == false and not sync.is_syncing() and #steps == fail_at and steps[1] == "symbolic-ref"
      and (fail_at == 1 or steps[2] == "ls-files"), "sync stops before add on preflight error " .. fail_at)
  end
  run("config", "core.autocrlf", "false")
  for idx, data in ipairs({ "A\r\nB\r\n", "A\nB" }) do
    local name = "中文 " .. idx .. ".txt"
    local path = dir .. "/" .. name
    assert(file.replace(path, data))
    run("add", "--", name)
    vim.cmd.edit(path)
    local buf = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(buf, 1, 2, false, { "X" })
    git.refresh_index(buf)
    check(vim.wait(2000, function() return (git.status_summary(buf) or {}).changed == 1 end), "Git index ready")
    api.nvim_win_set_cursor(0, { 2, 0 })
    git.stage_hunk()
    check(vim.wait(2000, function() return (git.status_summary(buf) or {}).changed == 0 end) and run("show", ":" .. name) == data:gsub("B", "X"), "staging preserves raw line endings")
    api.nvim_buf_set_lines(buf, 1, 2, false, { "Y" })
    git.update_hunks(buf)
    api.nvim_buf_set_lines(buf, 0, 0, false, { "P" })
    api.nvim_win_set_cursor(0, { 2, 0 })
    git.reset_hunk()
    check(vim.fn.getline(2) == "A", "reset does not use a stale line number")
    run("rm", "--cached", "-f", "--", name)
    git.refresh_index(buf)
    vim.wait(100)
    check(not git.status_summary(buf), "missing index clears hunks")
    vim.cmd("enew!")
  end
  do
    vim.g.inkstone_ai_debounce_ms = 40
    vim.g.inkstone_ai_headless = true
    vim.g.inkstone_telemetry_headless = true
    vim.g.inkstone_telemetry_auto_analyze = false
    vim.cmd("InkstoneReload ai")
    local ai, acp = plugin("ai"), plugin("acp")
    local b = api.nvim_get_current_buf()
    vim.bo[b].filetype = "odin"
    ai._set_analysis_session_for_test("audit-l1", vim.fs.normalize(vim.fn.getcwd()), 0, true)
    local calls = {}
    local prompt, available = acp.prompt, acp.is_available
    acp.is_available = function() return true end
    acp.prompt = function(_, text, opts)
      calls[#calls + 1] = { text = text, finish = opts.on_done }
      opts.on_dispatch()
    end
    local function edit(text, event)
      api.nvim_buf_set_lines(b, 0, -1, false, { text })
      api.nvim_exec_autocmds(event or "TextChanged", { buffer = b, group = "InkstoneAi" })
    end
    local function finish(n)
      calls[n].finish(nil, "[]", {})
      check(vim.wait(500, function() return not ai._get_buf_state(b).in_flight end, 5), "L1 completed turn " .. n)
    end
    edit("version_1")
    check(vim.wait(500, function() return #calls == 1 end, 5), "initial L1 dispatch (#120)")
    for n = 1, 2 do
      if n == 1 then
        api.nvim_buf_set_lines(b, -1, -1, false, { "new last line" })
        api.nvim_exec_autocmds("TextChanged", { buffer = b, group = "InkstoneAi" })
      else
        edit("discard_this")
        edit("latest_" .. n, "BufWritePost")
      end
      vim.wait(15)
      check(#calls == n, "edits and saves coalesce during L1 analysis (#120)")
      finish(n)
      local samples = tel._state().stats.ai.l1_turn_latency
      local sample = samples[#samples]
      check(sample.stale_reason == "edited" and sample.stale_streak == n, "L1 records consecutive stale turns (#120)")
      local started = vim.uv.now()
      edit("stable_" .. n)
      check(vim.wait(800, function() return #calls == n + 1 end, 5)
        and vim.uv.now() - started >= 40 * 2 ^ n - 5 and calls[n + 1].text:find("stable_" .. n, 1, true),
        "L1 backs off and dispatches only the latest version (#120)")
    end
    finish(3)
    edit("version_4")
    check(vim.wait(500, function() return #calls == 4 end, 5), "L1 resumes after success (#120)")
    finish(4)
    local samples = tel._state().stats.ai.l1_turn_latency
    check(samples[#samples].debounce_ms == 40 and samples[#samples].stale_streak == 0
      and samples[#samples].edit_to_result_ms >= 35
      and ai._config().max_turns_per_session == 8, "L1 resets debounce and retains eight turns (#120)")
    edit("disabled")
    ai.toggle_auto()
    vim.wait(90)
    check(#calls == 4, "disabling auto cancels pending L1 (#120)")
    acp.prompt, acp.is_available = prompt, available
  end
  -- #127: gopls InlayHint missing package metadata throttling with telemetry & recovery.
  do
    local lsp = plugin("lsp")
    check(vim.lsp.config.gopls and vim.lsp.config.gopls.handlers
      and vim.lsp.config.gopls.handlers["textDocument/inlayHint"] == lsp._handle_gopls_inlay_hint,
      "gopls configures custom textDocument/inlayHint handler (#127)")
    local fake_now = 1000
    lsp._reset_inlay_hint_throttle(function() return fake_now end, 300)
    local orig_get_client = vim.lsp.get_client_by_id
    local orig_default_handler = vim.lsp.handlers["textDocument/inlayHint"]
    local orig_on_inlayhint = vim.lsp.inlay_hint.on_inlayhint
    local orig_notify = _G._inkstone_telemetry_orig_notify
    local clients = {
      [101] = { id = 101, name = "gopls", config = { root_dir = "/tmp/kaiju_a" } },
      [102] = { id = 102, name = "gopls", config = { root_dir = "/tmp/kaiju_a" } },
      [103] = { id = 103, name = "gopls", config = { root_dir = "/tmp/kaiju_b" } },
      [201] = { id = 201, name = "clangd", config = { root_dir = "/tmp/kaiju_a" } },
    }
    local notices, delegated, cleared = {}, {}, 0
    vim.lsp.get_client_by_id = function(id) return clients[id] end
    vim.lsp.handlers["textDocument/inlayHint"] = function(e, r, c)
      delegated[#delegated + 1] = { err = e, result = r, client_id = c and c.client_id }
      if e then vim.notify(tostring(e.message), vim.log.levels.ERROR) end
    end
    vim.lsp.inlay_hint.on_inlayhint = function() cleared = cleared + 1 end
    _G._inkstone_telemetry_orig_notify = function(msg, level)
      notices[#notices + 1] = { msg = tostring(msg), level = level }
    end

    local orig_tel_events = tel._events
    local before_n = #tel._events()
    local meta_err = { code = -32603, message = "getting file for InlayHint: no package metadata" }
    local function make_buf(path)
      local b = api.nvim_create_buf(false, true)
      api.nvim_buf_set_name(b, path)
      return b
    end
    local b1 = make_buf("/tmp/kaiju_a/build/editor.go")
    local b2 = make_buf("/tmp/kaiju_a/build/generator.go")
    local b3 = make_buf("/tmp/kaiju_a/main.ed.dbg.go")
    local b4 = make_buf("/tmp/kaiju_a/main.ed.sources.go")

    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 101, bufnr = b1 })
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 101, bufnr = b2 })
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 101, bufnr = b3 })
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 101, bufnr = b4 })
    check(#notices == 1 and notices[1].level == vim.log.levels.WARN
      and notices[1].msg:find("go.work", 1, true) and notices[1].msg:find("构建标签", 1, true),
      "gopls InlayHint metadata error warns once per client+root with actionable hint (#127)")
    check(cleared == 4, "on_inlayhint clears active_request on every suppressed/warned error (#127)")

    local evs = orig_tel_events()
    local meta_evs, dup_warns = 0, 0
    for i = before_n + 1, #evs do
      if evs[i].kind == "lsp_inlay_hint_no_metadata" then meta_evs = meta_evs + 1 end
      if evs[i].kind == "notify_warn" and tostring(evs[i].msg):find("go.work", 1, true) then dup_warns = dup_warns + 1 end
    end
    check(meta_evs == 4 and dup_warns == 0, "all 4 metadata errors kept in telemetry with zero duplicate notify_warn (#127)")

    -- Different client_id and cooldown expiry warn again.
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 102, bufnr = b1 })
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 103, bufnr = b1 })
    check(#notices == 3, "distinct gopls client/root each warn once (#127)")
    fake_now = fake_now + 301
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 101, bufnr = b1 })
    check(#notices == 4, "cooldown expiry allows re-warning for original client+root (#127)")

    -- Metadata recovery, other gopls errors, and non-gopls clients delegate untouched.
    lsp._handle_gopls_inlay_hint(nil, {}, { client_id = 101, bufnr = b1 })
    lsp._handle_gopls_inlay_hint({ code = -32603, message = "internal error" }, nil, { client_id = 101, bufnr = b1 })
    lsp._handle_gopls_inlay_hint(meta_err, nil, { client_id = 201, bufnr = b1 })
    check(#delegated == 3 and delegated[1].err == nil and delegated[2].err ~= nil and delegated[3].client_id == 201,
      "normal hints, other gopls errors, and other LSP clients bypass throttle (#127)")

    for _, b in ipairs({ b1, b2, b3, b4 }) do pcall(api.nvim_buf_delete, b, { force = true }) end
    vim.lsp.get_client_by_id = orig_get_client
    vim.lsp.handlers["textDocument/inlayHint"] = orig_default_handler
    vim.lsp.inlay_hint.on_inlayhint = orig_on_inlayhint
    _G._inkstone_telemetry_orig_notify = orig_notify
    lsp._reset_inlay_hint_throttle()
  end

  -- #151 #F1: unfocused float title defaults to <M-h/j/k/l> (including wide wrap=false overflow),
  -- while focused float defaults to <C-f>/<C-b>.
  do
    local ui_mod = require("inkstone.plugins.ui")
    local function flat_title(w)
      local t = api.nvim_win_get_config(w).title
      if type(t) == "string" then return t end
      if type(t) == "table" then
        local out = {}
        for _, ch in ipairs(t) do out[#out + 1] = tostring(ch[1] or "") end
        return table.concat(out, "")
      end
      return ""
    end
    local b_wide = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(b_wide, 0, -1, false, { string.rep("x", 90) })
    local w_wide = api.nvim_open_win(b_wide, false, {
      relative = "editor", row = 2, col = 2, width = 30, height = 3,
      style = "minimal", border = "rounded", title = " Hover ",
    })
    vim.wo[w_wide].wrap = false
    ui_mod.update_scrollbar(w_wide)
    check(flat_title(w_wide):find("<M-h/j/k/l>", 1, true) ~= nil,
      "unfocused wide wrap=false float shows <M-h/j/k/l> in title (#151 #F1, got=" .. flat_title(w_wide) .. ")")
    pcall(api.nvim_win_close, w_wide, true)
    pcall(api.nvim_buf_delete, b_wide, { force = true })

    local b_tall = api.nvim_create_buf(false, true)
    local tall_lines = {}
    for i = 1, 20 do tall_lines[i] = "line " .. i end
    api.nvim_buf_set_lines(b_tall, 0, -1, false, tall_lines)
    local w_tall = api.nvim_open_win(b_tall, false, {
      relative = "editor", row = 2, col = 2, width = 30, height = 5,
      style = "minimal", border = "rounded", title = " Hover ",
    })
    ui_mod.update_scrollbar(w_tall)
    check(flat_title(w_tall):find("<M-h/j/k/l>", 1, true) ~= nil,
      "unfocused tall float defaults to <M-h/j/k/l> in title (#151 #F1, got=" .. flat_title(w_tall) .. ")")
    api.nvim_set_current_win(w_tall)
    ui_mod.update_scrollbar(w_tall)
    check(flat_title(w_tall):find("<C-f>/<C-b>", 1, true) ~= nil,
      "focused tall float defaults to <C-f>/<C-b> in title (#151 #F1, got=" .. flat_title(w_tall) .. ")")
    pcall(api.nvim_win_close, w_tall, true)
    pcall(api.nvim_buf_delete, b_tall, { force = true })
  end

  -- #149: statusline shortcut hints omit trivial standard Vim motions (j/k, gg/G, h/j/k/l)
  do
    local stl = require("inkstone.plugins.statusline")
    local tel = require("inkstone.plugins.telemetry")
    tel.open_panel()
    local fb_win = api.nvim_get_current_win()
    local fb_buf = api.nvim_get_current_buf()
    assert(vim.bo[fb_buf].filetype == "inkstone_help" and vim.api.nvim_win_is_valid(fb_win))
    local fb_hints = vim.b[fb_buf].inkstone_status_hints
    local fb_str = vim.inspect(fb_hints and fb_hints.hints or {})
    check(fb_str:find("<C-d>", 1, true) ~= nil and fb_str:find("后台解决", 1, true) ~= nil,
      "Feedback panel statusline advertises <C-d> background Dev shortcut (#148)")
    check(not fb_str:find('"j/k"', 1, true) and not fb_str:find('"gg/G"', 1, true),
      "Feedback panel statusline omits trivial j/k and gg/G hints (#149)")

    -- #148: <C-d> in Feedback panel prompts secondary confirmation before launching background Dev
    local orig_fb_path = vim.g.inkstone_feedback_path
    local tmp_fb = vim.fn.tempname() .. "_FEEDBACK.md"
    vim.g.inkstone_feedback_path = tmp_fb
    tel.add_note("test background dev fix note")
    local ui_mod = require("inkstone.plugins.ui")
    local agent_term = require("inkstone.plugins.agent_term")
    local orig_confirm = ui_mod.confirm
    local orig_send_all = agent_term.send_feedback_all
    local confirm_seen = nil
    local sent_items = nil
    agent_term.send_feedback_all = function(items)
      sent_items = items
      return true
    end
    -- First cancel via confirmation callback
    ui_mod.confirm = function(title, opts, cb)
      confirm_seen = { title = title, opts = opts }
      cb(false)
    end
    api.nvim_set_current_win(fb_win)
    api.nvim_feedkeys(vim.keycode("<C-d>"), "mx", false)
    check(confirm_seen ~= nil and confirm_seen.title:find("InkstoneDev", 1, true) ~= nil and sent_items == nil,
      "Feedback <C-d> asks confirmation and respects cancel (#148)")
    -- Then confirm
    ui_mod.confirm = function(_, _, cb) cb(true) end
    api.nvim_feedkeys(vim.keycode("<C-d>"), "mx", false)
    check(type(sent_items) == "table" and #sent_items >= 1,
      "Feedback <C-d> calls agent_term.send_feedback_all when confirmed (#148)")
    ui_mod.confirm = orig_confirm
    agent_term.send_feedback_all = orig_send_all
    pcall(api.nvim_win_close, fb_win, true)
    vim.g.inkstone_feedback_path = orig_fb_path
    pcall(vim.fn.delete, tmp_fb)

    -- Check common context_providers omit j/k and gg/G
    local orig_cols = vim.o.columns
    vim.o.columns = 200
    for _, ft in ipairs({ "inkstone_blame", "inkstone_ai_context", "inkstone_help", "qf" }) do
      local tmpb = api.nvim_create_buf(false, true)
      vim.bo[tmpb].filetype = ft
      local old_b = api.nvim_get_current_buf()
      api.nvim_set_current_buf(tmpb)
      local rendered = stl.render()
      api.nvim_set_current_buf(old_b)
      pcall(api.nvim_buf_delete, tmpb, { force = true })
      check(not rendered:find("j/k", 1, true) and not rendered:find("gg/G", 1, true),
        ft .. " statusline omits trivial j/k and gg/G hints (#149)")
    end
    vim.o.columns = orig_cols

    -- #148: agent_term.send_feedback_all runs in background without opening a split window
    local old_dev_cmd = vim.g.inkstone_dev_cmd
    local old_dev_cwd = vim.g.inkstone_dev_cwd
    vim.g.inkstone_dev_cmd = { "sh", "-c", "sleep 5" }
    vim.g.inkstone_dev_cwd = vim.fn.getcwd()
    agent_term.stop({ force = true })
    local wins_before = #api.nvim_list_wins()
    local ok_bg = agent_term.send_feedback_all({
      { kind = "note", item = { id = 999, text = "bg check" } },
    })
    check(ok_bg == true and #api.nvim_list_wins() == wins_before and agent_term.is_busy() == true,
      "agent_term.send_feedback_all launches in background without opening split (#148)")
    agent_term.stop({ force = true })
    vim.g.inkstone_dev_cmd = old_dev_cmd
    vim.g.inkstone_dev_cwd = old_dev_cwd

    -- #151/#160: wrapped prose float keeps wrap=true on <M-l>, shows <M-j>/<M-k>, and never duplicates title hints.
    local hbuf = api.nvim_create_buf(false, true)
    vim.bo[hbuf].buftype = "nofile"
    vim.bo[hbuf].filetype = "markdown"
    local hlines = {}
    for i = 1, 20 do hlines[i] = string.format("line %02d %s", i, string.rep("abcdefgh ", 10)) end
    api.nvim_buf_set_lines(hbuf, 0, -1, false, hlines)
    local hwin = api.nvim_open_win(hbuf, false, {
      relative = "editor", row = 2, col = 2, width = 30, height = 6, style = "minimal", border = "rounded",
      title = " Detail ",
    })
    vim.wo[hwin].wrap = true
    local ui_mod = require("inkstone.plugins.ui")
    ui_mod.update_scrollbar(hwin)
    local main_win = api.nvim_get_current_win()
    local main_cur = api.nvim_win_get_cursor(main_win)
    api.nvim_feedkeys(vim.keycode("<M-l>"), "mx", false)
    local left_prose = api.nvim_win_call(hwin, function() return vim.fn.winsaveview().leftcol end)
    local wrap_prose = vim.wo[hwin].wrap
    api.nvim_feedkeys(vim.keycode("<M-j>"), "mx", false)
    local top_after = api.nvim_win_call(hwin, function() return vim.fn.winsaveview().topline end)
    ui_mod.update_scrollbar(hwin)
    local ht = api.nvim_win_get_config(hwin).title
    local ht_str = type(ht) == "string" and ht or ""
    if type(ht) == "table" then
      local p = {}
      for _, ch in ipairs(ht) do p[#p + 1] = tostring(ch[1] or "") end
      ht_str = table.concat(p, "")
    end
    local _, hint_cnt = ht_str:gsub("<M%-j>/<M%-k>", "")
    check(wrap_prose == true and left_prose == 0 and top_after > 1 and hint_cnt == 1
      and vim.deep_equal(api.nvim_win_get_cursor(main_win), main_cur),
      string.format("wrapped prose float preserves wrap, scrolls vertically, and avoids duplicate hints (wrap=%s left=%d top=%d title=%q) (#160)",
        tostring(wrap_prose), left_prose, top_after, ht_str))
    pcall(api.nvim_win_close, hwin, true)
    pcall(api.nvim_buf_delete, hbuf, { force = true })

    -- #160: wrapped markdown float with fenced code block DOES auto-unwrap on <M-l>,
    -- and restores wrap=true when panning back to leftcol=0 with <M-h>.
    local cbuf = api.nvim_create_buf(false, true)
    vim.bo[cbuf].buftype = "nofile"
    vim.bo[cbuf].filetype = "markdown"
    api.nvim_buf_set_lines(cbuf, 0, -1, false, { "```lua", "local x = '" .. string.rep("abcdefgh", 12) .. "'", "```" })
    local cwin = api.nvim_open_win(cbuf, false, {
      relative = "editor", row = 2, col = 2, width = 30, height = 5, style = "minimal", border = "rounded",
      title = " Code ",
    })
    vim.wo[cwin].wrap = true
    ui_mod.update_scrollbar(cwin)
    api.nvim_feedkeys(vim.keycode("<M-l>"), "mx", false)
    local c_left = api.nvim_win_call(cwin, function() return vim.fn.winsaveview().leftcol end)
    local c_unwrapped = vim.wo[cwin].wrap == false
    ui_mod.update_scrollbar(cwin)
    local ct = api.nvim_win_get_config(cwin).title
    local ct_str = type(ct) == "string" and ct or ""
    if type(ct) == "table" then
      local p = {}
      for _, ch in ipairs(ct) do p[#p + 1] = tostring(ch[1] or "") end
      ct_str = table.concat(p, "")
    end
    local _, c_hint_cnt = ct_str:gsub("<M%-h/j/k/l>", "")
    api.nvim_feedkeys(vim.keycode("<M-h>"), "mx", false)
    local c_back = api.nvim_win_call(cwin, function() return vim.fn.winsaveview().leftcol end)
    check(c_unwrapped and c_left == 8 and c_back == 0 and vim.wo[cwin].wrap == true and c_hint_cnt == 1,
      string.format("markdown fenced code unwraps on <M-l>, re-wraps on <M-h>, single hint (unw=%s left=%d back=%d wrap=%s hints=%d title=%q) (#160)",
        tostring(c_unwrapped), c_left, c_back, tostring(vim.wo[cwin].wrap), c_hint_cnt, ct_str))
    pcall(api.nvim_win_close, cwin, true)
    pcall(api.nvim_buf_delete, cbuf, { force = true })

    -- #151 #F2: pan_float works when cursor is on a short line (virtualedit="all")
    -- and counts inline virt_text gutter width.
    local pbuf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(pbuf, 0, -1, false, { "", string.rep("w", 120) })
    local pns = api.nvim_create_namespace("TestPanInlineGutter")
    api.nvim_buf_set_extmark(pbuf, pns, 1, 0, {
      virt_text = { { "  123 | ", "LineNr" } },
      virt_text_pos = "inline",
    })
    local pwin = api.nvim_open_win(pbuf, false, {
      relative = "editor", row = 3, col = 3, width = 30, height = 4, style = "minimal", border = "rounded",
    })
    vim.wo[pwin].wrap = false
    local left_short = ui_mod.pan_float(pwin, 8)
    local left_end = ui_mod.pan_float(pwin, 200)
    local left_zero = ui_mod.pan_float(pwin, -300)
    check(left_short == 8 and left_end >= 98 and left_zero == 0 and vim.wo[pwin].wrap == false,
      string.format("pan_float pans on short cursor line with inline gutter (step=%d end=%d back=%d wrap=%s) (#151 #F2)",
        left_short, left_end, left_zero, tostring(vim.wo[pwin].wrap)))
    pcall(api.nvim_win_close, pwin, true)
    pcall(api.nvim_buf_delete, pbuf, { force = true })
    -- #151 #F2: ui.input supports on_pan_ref (<M-h>/<M-l>) for Follow-up pinned reference float.
    local pan_calls = {}
    vim.ui.input({
      prompt = "PanRef: ",
      on_pan_ref = function(d) pan_calls[#pan_calls + 1] = d end,
    }, function() end)
    local ibuf = api.nvim_get_current_buf()
    local m_h = api.nvim_buf_call(ibuf, function() return vim.fn.maparg("<M-h>", "i", false, true) end)
    local m_l = api.nvim_buf_call(ibuf, function() return vim.fn.maparg("<M-l>", "i", false, true) end)
    if type(m_h.callback) == "function" then m_h.callback() end
    if type(m_l.callback) == "function" then m_l.callback() end
    check(#pan_calls == 2 and pan_calls[1] == -8 and pan_calls[2] == 8,
      "ui.input on_pan_ref invokes horizontal pan callbacks (#151 #F2)")
    pcall(vim.cmd, "stopinsert")
    pcall(api.nvim_feedkeys, api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

    -- #151 #F2: ai_chat transcript advertises <M-h/j/k/l> and pans horizontally from input_buf.
    local chat = require("inkstone.plugins.ai_chat")
    chat.open({ force = true })
    local cst = chat.get_state()
    if cst and cst.transcript_win and api.nvim_win_is_valid(cst.transcript_win) then
      local tbuf = api.nvim_win_get_buf(cst.transcript_win)
      vim.bo[tbuf].modifiable = true
      api.nvim_buf_set_lines(tbuf, 0, -1, false, { "", string.rep("z", 160) })
      vim.bo[tbuf].modifiable = false
      local t_hint = vim.w[cst.transcript_win].inkstone_scroll_hint
      local ib = api.nvim_win_get_buf(cst.input_win)
      local cm_l = api.nvim_buf_call(ib, function() return vim.fn.maparg("<M-l>", "n", false, true) end)
      local cm_h = api.nvim_buf_call(ib, function() return vim.fn.maparg("<M-h>", "n", false, true) end)
      if type(cm_l.callback) == "function" then cm_l.callback() end
      local c_left = api.nvim_win_call(cst.transcript_win, function() return vim.fn.winsaveview().leftcol end)
      if type(cm_h.callback) == "function" then cm_h.callback() end
      local c_back = api.nvim_win_call(cst.transcript_win, function() return vim.fn.winsaveview().leftcol end)
      check(t_hint == "<M-h/j/k/l>" and c_left == 8 and c_back == 0,
        string.format("ai_chat transcript advertises <M-h/j/k/l> and pans (hint=%s left=%d back=%d) (#151 #F2)",
          tostring(t_hint), c_left, c_back))
    end
    chat.hide()
  end
end
local ok, err = xpcall(verify, debug.traceback)
if not ok then io.stderr:write(err .. "\n"); vim.cmd("cquit 1") end
vim.cmd("qa!")
