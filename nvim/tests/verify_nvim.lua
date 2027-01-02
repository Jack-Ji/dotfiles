local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local nvim_root = vim.fn.fnamemodify(tests_dir, ":h")
local helpers = dofile(tests_dir .. "/test_helpers.lua")
local tmp_test_dir = helpers.tempdir()

local failures = {}
local function assert_ok(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    print("FAIL: " .. msg)
  else
    print("PASS: " .. msg)
  end
end

-- 1. Colorscheme & highlight groups
assert_ok(vim.g.colors_name == "inkstone", "colors_name == 'inkstone' (got " .. tostring(vim.g.colors_name) .. ")")
for _, grp in ipairs({
  "Normal",
  "NormalFloat",
  "DiagnosticError",
  "LspInlayHint",
  "@lsp.type.function",
  "InkstoneGitAdd",
  "odinAttribute",
}) do
  local hl = vim.api.nvim_get_hl(0, { name = grp })
  assert_ok(next(hl) ~= nil, "highlight group exists: " .. grp)
end

-- 2. Filetype detection
local ft_cases = {
  ["a.go"] = "go",
  ["a.rs"] = "rust",
  ["a.zig"] = "zig",
  ["a.zon"] = "zig",
  ["a.odin"] = "odin",
  ["a.dart"] = "dart",
  ["a.php"] = "php",
  ["a.templ"] = "templ",
  ["a.kage"] = "kage",
  ["a.glsl"] = "glsl",
  ["a.vert"] = "glsl",
  ["a.frag"] = "glsl",
  ["a.hlsl"] = "hlsl",
  ["a.fx"] = "hlsl",
  ["a.goose"] = "goose",
}
for fname, expected in pairs(ft_cases) do
  local got = vim.filetype.match({ filename = fname })
  assert_ok(got == expected, string.format("filetype %s -> %s (got %s)", fname, expected, tostring(got)))
end

-- 3. Syntax files load cleanly
for _, ft in ipairs({ "templ", "kage", "glsl", "hlsl" }) do
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = ft
  local ok, err = pcall(function()
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("set syntax=" .. ft)
    end)
  end)
  assert_ok(ok and vim.v.errmsg == "", string.format("syntax load %s ok=%s errmsg='%s'", ft, tostring(ok), tostring(err or vim.v.errmsg)))
  vim.v.errmsg = ""
  vim.api.nvim_buf_delete(buf, { force = true })
end

-- 4. Statusline render
local statusline = require("inkstone.plugins.statusline")
local sl = statusline.render()
assert_ok(type(sl) == "string" and #sl > 0, "statusline.render() non-empty")

-- 5. Picker (files, buffers, fuzzy filter, close)
local picker = require("inkstone.plugins.picker")
local wins_before = #vim.api.nvim_list_wins()
picker.buffers()
assert_ok(picker._active() ~= nil, "picker.buffers() opened")
picker.close()
assert_ok(#vim.api.nvim_list_wins() == wins_before, "picker.buffers() closed cleanly")

local s = picker.open({
  title = "Test",
  items = { "alpha.lua", "beta.go", "gamma_alpha.rs", "delta.c" },
  preview = false,
})
vim.api.nvim_buf_set_lines(s.prompt_buf, 0, -1, false, { "alpha" })
vim.api.nvim_exec_autocmds("TextChanged", { buffer = s.prompt_buf })
local active = picker._active()
assert_ok(active and #active.filtered == 2, "picker fuzzy filter matched 2 items (got " .. tostring(active and #active.filtered) .. ")")
picker.close()
assert_ok(#vim.api.nvim_list_wins() == wins_before, "picker.open() closed cleanly")

picker.files()
vim.wait(1000, function()
  local a = picker._active()
  return a and not a.loading
end, 20)
local fa = picker._active()
assert_ok(fa and #fa.items > 0, "picker.files() populated items (count=" .. tostring(fa and #fa.items or 0) .. ")")
picker.close()

-- 6. Explorer open / entries / focus preservation / toggle close
local explorer = require("inkstone.plugins.explorer")
local orig_win_exp = vim.api.nvim_get_current_win()
explorer.open(nvim_root)
assert_ok(explorer.is_open(), "explorer opened")
assert_ok(vim.api.nvim_get_current_win() == orig_win_exp, "explorer.open keeps cursor in editing window")
local exp_buf = nil
for _, w in ipairs(vim.api.nvim_list_wins()) do
  local b = vim.api.nvim_win_get_buf(w)
  if vim.bo[b].filetype == "inkstone_explorer" then exp_buf = b end
end
local exp_lines = exp_buf and vim.api.nvim_buf_get_lines(exp_buf, 0, -1, false) or {}
assert_ok(#exp_lines > 5, "explorer populated entries (lines=" .. #exp_lines .. ")")
explorer.toggle()
assert_ok(not explorer.is_open(), "explorer toggled closed")

-- 7. Outline open / focus preservation / close
local outline = require("inkstone.plugins.outline")
local orig_win_out = vim.api.nvim_get_current_win()
outline.open()
assert_ok(outline.is_open(), "outline opened")
assert_ok(vim.api.nvim_get_current_win() == orig_win_out, "outline.open keeps cursor in editing window")
outline.toggle()
assert_ok(not outline.is_open(), "outline toggled closed")

-- 7b. Leader safe guard: valid <leader>e works; unmatched chords never mutate buffer or mode
local lbuf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_lines(lbuf, 0, -1, false, { "abcdef" })
vim.api.nvim_set_current_buf(lbuf)
vim.api.nvim_feedkeys(" e", "tx", false)
assert_ok(explorer.is_open(), "valid <leader>e toggles Explorer open")
assert_ok(vim.api.nvim_get_current_buf() == lbuf, "<leader>e kept focus on editing buffer")
vim.api.nvim_feedkeys(" e", "tx", false)
assert_ok(not explorer.is_open(), "valid <leader>e toggles Explorer closed")
vim.api.nvim_feedkeys(" x", "tx", false)
vim.api.nvim_feedkeys(" ad", "tx", false)
vim.api.nvim_feedkeys(" ki", "tx", false)
vim.api.nvim_feedkeys(" a", "tx", false)
vim.api.nvim_feedkeys(" ", "tx", false)
assert_ok(vim.api.nvim_buf_get_lines(lbuf, 0, 1, false)[1] == "abcdef" and vim.fn.mode(1) == "n",
  "unmatched <Space> chords did not mutate buffer or leave normal mode")
vim.api.nvim_buf_delete(lbuf, { force = true })

-- 8. Git vim.diff hunks & :Git panel
local git_mod = require("inkstone.plugins.git")
local hunks, sum = git_mod._compute_hunks("a\nb\nc\n", "a\nB\nc\nd\n")
assert_ok(#hunks == 2 and sum.added == 1 and sum.changed == 1, "git._compute_hunks computed expected diff")
vim.cmd("Git")
local git_opened = vim.wait(1000, function()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "inkstone_git" then
      return true
    end
  end
  return false
end, 20)
assert_ok(git_opened, ":Git status panel opened")
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "inkstone_git" then
    vim.api.nvim_win_close(w, true)
  end
end

-- 9. Session save -> list -> delete roundtrip
local session = require("inkstone.plugins.session")
local sname = "verify_roundtrip_test"
local spath = session.save(sname)
assert_ok(vim.fn.filereadable(spath) == 1, "session saved: " .. spath)
assert_ok(vim.tbl_contains(session.list(), sname), "session appears in list()")
local sdir = vim.fn.fnamemodify(spath, ":h")
assert_ok(helpers.check_dir_mode_0755(sdir), "session dir mode is 0755 (got " .. vim.fn.getfperm(sdir) .. ")")
assert_ok(session.delete(sname), "session deleted")
assert_ok(not vim.tbl_contains(session.list(), sname), "session removed from list()")
-- :Session delete <name> requires danger ui.confirm
local ui_mod_sess = require("inkstone.plugins.ui")
local sname_cf = "verify_confirm_del_test"
vim.cmd("Session save " .. sname_cf)
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
assert_ok(not vim.tbl_contains(session.list(), sname_cf), ":Session save defaults to cancel")
vim.cmd("Session save " .. sname_cf)
vim.api.nvim_feedkeys("2", "mx", false)
assert_ok(vim.tbl_contains(session.list(), sname_cf), ":Session save confirmed creates session")
vim.cmd("Session load " .. sname_cf)
assert_ok(ui_mod_sess._active_confirm() ~= nil, ":Session load confirms before restoring windows")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
vim.cmd("Session delete " .. sname_cf)
local scf = ui_mod_sess._active_confirm()
assert_ok(scf ~= nil and vim.wo[scf.win].winhighlight:find("InkstoneFloatBorderDanger", 1, true) ~= nil,
  ":Session delete opens danger ui.confirm")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
assert_ok(vim.tbl_contains(session.list(), sname_cf), ":Session delete default cancel preserves session")
vim.cmd("Session delete " .. sname_cf)
vim.api.nvim_feedkeys("2", "mx", false)
assert_ok(not vim.tbl_contains(session.list(), sname_cf), ":Session delete confirmed removes session")
do
  local name = "session 测试"
  local path = session.save_quiet(name)
  assert_ok(path and vim.v.this_session == path, "session name with spaces and CJK points at the published script")
  for _, action in ipairs({ "save", "load", "delete" }) do
    vim.cmd("Session " .. action .. " " .. name)
    local marker = "let g:inkstone_session_marker = '" .. action .. "'"
    vim.fn.writefile({ marker }, path)
    vim.api.nvim_feedkeys("2", "mx", false)
    assert_ok(vim.fn.filereadable(path) == 1 and vim.fn.readfile(path)[1] == marker and not vim.g.inkstone_session_marker,
      "session " .. action .. " refuses a replacement made during confirmation")
    vim.g.inkstone_session_marker = nil
  end
  local bad = "InvalidSessionCommand"
  vim.fn.writefile({ bad }, path)
  assert_ok(not session.load_quiet(name), "embedded restore reports a script error")
  local rename, opts, prev = vim.uv.fs_rename, vim.o.sessionoptions, vim.v.this_session
  vim.uv.fs_rename = function(src, dst)
    if dst == path then return nil, "publish failed" end
    return rename(src, dst)
  end
  local saved = session.save_quiet(name)
  vim.uv.fs_rename = rename
  assert_ok(not saved and vim.fn.readfile(path)[1] == bad and vim.o.sessionoptions == opts
    and vim.v.this_session == prev and #vim.fn.glob(path .. ".*", false, true) == 0,
    "failed session publication preserves original, options and session identity and cleans temp file")
  session.delete(name)
  vim.cmd("Session save " .. name)
  vim.fn.writefile({ bad }, path)
  vim.api.nvim_feedkeys("2", "mx", false)
  assert_ok(vim.fn.readfile(path)[1] == bad, "new session never overwrites a file created during confirmation")
  session.delete(name)
  local real = session.save_quiet(".hidden session")
  assert_ok(vim.tbl_contains(session.list(), ".hidden session"), "named dot sessions can be picked")
  if vim.uv.fs_symlink(real, path) then
    local bytes = vim.fn.readblob(real)
    assert_ok(not session.save_quiet(name) and not session.load_quiet(name)
      and vim.fn.readblob(real) == bytes, "session scripts reject symlinks without changing the target")
    assert_ok(not session.delete(name) and vim.uv.fs_lstat(path) ~= nil, "session deletion rejects symlinks")
    vim.uv.fs_unlink(path)
  end
  session.delete(".hidden session")
end

-- 10. Completion buffer-word fallback & editing.smart_cr
local completion = require("inkstone.plugins.completion")
local cbuf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(cbuf, 0, -1, false, { "local helloWorld = 123", "local helperFn = true" })
local citems = completion._collect_buffer_words("hel", cbuf)
assert_ok(#citems == 2, "completion._collect_buffer_words found 2 matches (got " .. #citems .. ")")
vim.api.nvim_buf_delete(cbuf, { force = true })

local editing = require("inkstone.plugins.editing")
assert_ok(type(editing.smart_cr()) == "string", "editing.smart_cr() returned string")

-- 11. LSP registry, :Lsp info, orthogonal command surface, and real clangd attach
local lsp = require("inkstone.plugins.lsp")
do
  local log, meta = vim.env.LLS_LOG_PATH, vim.env.LLS_META_PATH
  vim.env.LLS_LOG_PATH, vim.env.LLS_META_PATH = "", ""
  local cmd = dofile(nvim_root .. "/lua/inkstone/plugins/lsp.lua").servers.lua_ls.cmd
  vim.env.LLS_LOG_PATH, vim.env.LLS_META_PATH = log, meta
  assert_ok(cmd[2] == "--logpath=" .. vim.fs.joinpath(vim.fn.stdpath("cache"), "lua_ls", "log")
    and cmd[3] == "--metapath=" .. vim.fs.joinpath(vim.fn.stdpath("cache"), "lua_ls", "meta"),
    "LuaLS falls back to cache paths for empty environment variables")
end
assert_ok(lsp.servers.gopls ~= nil and lsp.servers.clangd ~= nil and lsp.servers.ols ~= nil and lsp.servers.goose ~= nil, "lsp.servers registry populated")
assert_ok(vim.fn.exists(":Lsp") == 2 and vim.fn.exists(":Session") == 2 and vim.fn.exists(":Git") == 2,
  "consolidated :Lsp, :Session, :Git commands registered")
vim.cmd("Lsp info")
local lspinfo_ok = false
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "lspinfo" then
    lspinfo_ok = true
    vim.api.nvim_win_close(w, true)
  end
end
assert_ok(lspinfo_ok, ":Lsp info opened and closed cleanly")

if vim.fn.executable("lua-language-server") == 1 then
  local path = tmp_test_dir .. "/sample.lua"
  vim.fn.writefile({ "local name = 'Inkstone'", "return name" }, path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  local b = vim.api.nvim_get_current_buf()
  local function client() return vim.lsp.get_clients({ name = "lua_ls", bufnr = b })[1] end
  local ready = vim.wait(8000, function() return client() ~= nil end, 30)
  local lua = client()
  assert_ok(ready and lua and lua.initialized, "LuaLS initializes for a real Lua file with isolated writable caches")
  if lua then
    lua:stop()
    vim.wait(1500, function() return lua:is_stopped() end, 20)
  end
  vim.api.nvim_buf_delete(b, {})
else
  io.stdout:write("SKIP: lua-language-server not found in PATH\n")
end

if vim.fn.executable("clangd") == 1 then
  local test_c = tmp_test_dir .. "/test.c"
  vim.fn.writefile({
    "int add(int a, int b) {",
    "    return a + b;",
    "}",
    "int main(void) {",
    "    return add(1, 2);",
    "}",
  }, test_c)
  vim.cmd("edit " .. vim.fn.fnameescape(test_c))
  local attached = vim.wait(3000, function()
    return #vim.lsp.get_clients({ bufnr = vim.api.nvim_get_current_buf() }) > 0
  end, 50)
  local client_names = {}
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = vim.api.nvim_get_current_buf() })) do
    client_names[#client_names + 1] = c.name
  end
  assert_ok(attached, "clangd attached to temp test.c (clients=" .. table.concat(client_names, ",") .. ")")

  -- Stop LSP gracefully before continuing
  for _, c in ipairs(vim.lsp.get_clients()) do
    c:stop()
  end
  vim.wait(300, function() return #vim.lsp.get_clients() == 0 end, 20)
else
  io.stdout:write("SKIP: clangd not found in PATH\n")
end

-- 12. Cross-platform unit tests (Windows & macOS paths, CRLF, .cmd wrappers, pure-Lua grep)
local platform = require("inkstone.core.platform")
assert_ok(platform.normalize("C:\\Users\\Jack\\repo\\src\\main.c", true) == "C:/Users/Jack/repo/src/main.c", "platform.normalize Windows backslashes")
assert_ok(platform.normalize("C:\\", true) == "C:/", "platform.normalize preserves Windows drive root C:/")
assert_ok(platform.normalize("/", false) == "/", "platform.normalize preserves POSIX root /")
assert_ok(platform.path_key("C:\\Users\\Jack\\File.LUA", true) == "c:/users/jack/file.lua", "platform.path_key lowercases on Windows")
assert_ok(platform.relative_to("C:\\Users\\Jack\\repo\\src\\main.c", "c:/users/jack/repo", true) == "src/main.c", "platform.relative_to case-insensitive on Windows")
assert_ok(platform.relative_to("/other/dir/file.c", "/repo", false) == nil, "platform.relative_to returns nil outside root")
assert_ok(platform.join("/repo", "src/main.c") == "/repo/src/main.c", "platform.join POSIX")
assert_ok(platform.join("C:/", "src") == "C:/src", "platform.join Windows drive root")

if vim.fn.has("unix") == 1 then
  local real_dir = helpers.tempdir()
  local link_dir = tmp_test_dir .. "/canon_link"
  vim.uv.fs_symlink(real_dir, link_dir)
  assert_ok(platform.path_key(link_dir .. "/a.lua") == platform.path_key(real_dir .. "/a.lua"),
    "platform.path_key matches symlinked dir with non-existent leaf")
  assert_ok(platform.relative_to(real_dir .. "/sub/b.lua", link_dir) == "sub/b.lua",
    "platform.relative_to resolves symlinked root against real path")
  pcall(vim.uv.fs_unlink, link_dir)
  pcall(vim.fn.delete, real_dir, "rf")
end

local cmd_wrapped = platform.resolve_cmd({ "dart", "language-server" }, true, "C:\\dart\\dart.bat")
assert_ok(cmd_wrapped[1] == "cmd.exe" and cmd_wrapped[2] == "/c" and cmd_wrapped[3] == "C:\\dart\\dart.bat" and cmd_wrapped[4] == "language-server", "platform.resolve_cmd wraps .bat via cmd.exe /c")
local cmd_exe = platform.resolve_cmd({ "gopls" }, true, "C:\\go\\bin\\gopls.exe")
assert_ok(cmd_exe[1] == "C:\\go\\bin\\gopls.exe" and #cmd_exe == 1, "platform.resolve_cmd passes .exe directly")

local g_items = picker._parse_grep_lines("C:\\dev\\main.go:12:4:func main() {}\nC:/dev/util.go:7:return nil\nsrc/a.lua:3:9:local x = 1\n")
assert_ok(#g_items == 3, "picker._parse_grep_lines parsed 3 lines (got " .. #g_items .. ")")
assert_ok(g_items[1].path == "C:\\dev\\main.go" and g_items[1].lnum == 12 and g_items[1].col == 4, "picker._parse_grep_lines Windows drive + col")
assert_ok(g_items[2].path == "C:/dev/util.go" and g_items[2].lnum == 7 and g_items[2].col == 1, "picker._parse_grep_lines Windows forward-slash")
assert_ok(g_items[3].path == "src/a.lua" and g_items[3].lnum == 3 and g_items[3].col == 9, "picker._parse_grep_lines POSIX")

local lg_items = picker._lua_live_grep(nvim_root .. "/lua/inkstone/core", "supports_truecolor")
assert_ok(#lg_items >= 1, "picker._lua_live_grep found supports_truecolor (count=" .. #lg_items .. ")")

local crlf_hunks, crlf_sum = git_mod._compute_hunks("a\r\nb\r\nc\r\n", "a\nb\nc\n")
assert_ok(#crlf_hunks == 0 and crlf_sum.added == 0 and crlf_sum.changed == 0 and crlf_sum.removed == 0, "git._compute_hunks ignores CRLF vs LF differences")

local win_sess = session.cwd_session_name("C:\\Users\\Jack\\my project\\")
assert_ok(not win_sess:find(":", 1, true) and not win_sess:find("\\", 1, true) and not win_sess:find("/", 1, true), "session.cwd_session_name sanitizes Windows drive path: " .. win_sess)

-- 13. Two-column keymap cheat sheet & removal of redundant <leader>aC/aN/aS mappings
local ui = require("inkstone.plugins.ui")
local help_wide = ui._build_keymaps_help(130)
local help_narrow = ui._build_keymaps_help(80)
assert_ok(help_wide.two_col == true, "keymaps cheat sheet renders two columns on wide terminal")
assert_ok(help_narrow.two_col == false, "keymaps cheat sheet falls back to single column on narrow terminal")
local row3 = help_wide.lines[3] or ""
assert_ok(row3:find("Basic & Windows", 1, true) ~= nil and row3:find(" │ ", 1, true) ~= nil and row3:find("AI (ACP)", 1, true) ~= nil,
  "keymaps cheat sheet puts AI (ACP) at top of right column (row3='" .. row3 .. "')")
ui.show_keymaps_help()
local help_win = vim.api.nvim_get_current_win()
local help_buf = vim.api.nvim_win_get_buf(help_win)
assert_ok(vim.bo[help_buf].filetype == "inkstone_help", "show_keymaps_help opened float")
assert_ok(type(vim.b[help_buf].inkstone_status_hints) == "table" and vim.b[help_buf].inkstone_status_hints.label == "Keymaps",
  "cheat sheet opens on Keymaps tab")
vim.api.nvim_feedkeys("c", "tx", false)
local cmd_text = table.concat(vim.api.nvim_buf_get_lines(help_buf, 0, -1, false), "\n")
assert_ok(vim.b[help_buf].inkstone_status_hints.label == "Commands"
  and cmd_text:find("开发抽屉", 1, true) ~= nil and cmd_text:find("(默认)", 1, true) ~= nil,
  "pressing c switches cheat sheet to Commands tab")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "tx", false)
assert_ok(vim.b[help_buf].inkstone_status_hints.label == "Keymaps"
  and vim.api.nvim_buf_get_lines(help_buf, 0, 1, false)[1]:find("Keymaps", 1, true) ~= nil,
  "pressing <Tab> switches cheat sheet back to Keymaps tab")
vim.api.nvim_win_close(help_win, true)

local cmds_help = ui._build_commands_help(120)
local cmds_joined = table.concat(cmds_help.lines, "\n")
for _, c in ipairs({ ":InkstoneFeedback", ":InkstoneNote", ":InkstoneReload", ":AI", ":Org", ":Lsp", ":Kaiju", ":Session", ":Git" }) do
  assert_ok(cmds_joined:find(c, 1, true) ~= nil, "commands cheat sheet lists " .. c)
end
assert_ok(cmds_joined:find("weekly(默认)", 1, true) ~= nil and cmds_joined:find("status (默认)", 1, true) ~= nil,
  "commands cheat sheet marks default subcommands")
for _, k in ipairs({ "<leader>as", "<leader>ac", "<leader>na", "<leader>nw", "<leader>nS", "<leader>sl", "<leader>gg" }) do
  assert_ok(cmds_joined:find(k, 1, true) ~= nil, "commands cheat sheet shows paired keymap " .. k)
end

-- Outline hides struct fields, enum members and function locals
local outline_mod = require("inkstone.plugins.outline")
local SK = vim.lsp.protocol.SymbolKind
local function sym(name, kind, line, children)
  return { name = name, kind = SK[kind], range = { start = { line = line, character = 0 }, ["end"] = { line = line + 3, character = 0 } }, children = children }
end
local otree = outline_mod._normalize_lsp_tree({
  sym("Config", "Struct", 0, { sym("Name", "Field", 1), sym("Port", "Field", 2) }),
  sym("Color", "Enum", 5, { sym("Red", "EnumMember", 6) }),
  sym("Server", "Class", 10, { sym("addr", "Property", 11), sym("Start", "Method", 12, { sym("tmp", "Variable", 13) }) }),
  sym("main", "Function", 20, { sym("x", "Variable", 21) }),
})
assert_ok(#otree == 4 and #otree[1].children == 0 and #otree[2].children == 0
  and #otree[3].children == 1 and otree[3].children[1].name == "Start" and #otree[3].children[1].children == 0
  and #otree[4].children == 0,
  "outline drops struct fields / enum members / properties / function locals but keeps methods")

-- Multi-layer float elevation highlights (#54)
for _, hg in ipairs({ "InkstoneFloatLayer2", "InkstoneFloatBorder2", "InkstoneFloatTitle2", "InkstoneFloatLayer3", "InkstoneFloatBorder3", "InkstoneFloatTitle3", "InkstoneTokenLow", "InkstoneTokenMed", "InkstoneTokenHigh", "InkstoneTokenCrit", "InkstoneTokenCritFg" }) do
  local hv = vim.api.nvim_get_hl(0, { name = hg, link = false })
  assert_ok(type(hv) == "table" and (hv.bg ~= nil or hv.fg ~= nil), "highlight group exists: " .. hg)
end
assert_ok(ui.float_winhighlight(2):find("InkstoneFloatLayer2", 1, true) ~= nil
  and ui.float_winhighlight(3):find("InkstoneFloatLayer3", 1, true) ~= nil,
  "ui.float_winhighlight returns distinct layer 2 and 3 highlight specs")

-- Command palette (#32) & fuzzy file absolute-path / current-file-dir (#48)
assert_ok(vim.fn.maparg("<C-S-p>", "n") ~= "" or vim.fn.maparg("<C-S-P>", "n") ~= "", "command palette mapped on <C-S-p>")
assert_ok(vim.fn.maparg("<Space>:", "n") ~= "", "command palette mapped on <leader>:")
do
  local ns = vim.api.nvim_create_namespace("InkstoneDiagnosticPickerTest")
  local b = vim.api.nvim_get_current_buf()
  vim.diagnostic.set(ns, b, { { lnum = 0, col = 0, severity = vim.diagnostic.severity.WARN, message = "non-AI diagnostic" } })
  vim.api.nvim_feedkeys(vim.keycode("<Space>fd"), "mx", false)
  local diagnostic_picker = picker._active()
  assert_ok(diagnostic_picker and vim.iter(diagnostic_picker.items):any(function(item)
    return item.bufnr == b and item.display:find("non-AI diagnostic", 1, true) ~= nil
  end), "fd still lists diagnostics outside AI suggestions (#142)")
  picker.close()
  vim.diagnostic.reset(ns, b)
end
local cp_items = picker._build_command_palette_items()
local has_ai_cp, has_org_cp, has_generic_ex = false, false, false
for _, it in ipairs(cp_items) do
  if it.exec == "AI model" then has_ai_cp = true end
  if it.exec == "Org agenda" then has_org_cp = true end
  if it.display:find("^%[Ex%]") or it.display:find("^%[Cmd%]") then has_generic_ex = true end
end
assert_ok(#cp_items > 10 and has_ai_cp and has_org_cp and not has_generic_ex,
  "command palette includes ONLY Inkstone SSOT commands (no generic Ex/Cmd noise, #19)")
local ui_sel = require("inkstone.plugins.ui")
local km_sel = require("inkstone.core.keymaps")
local sel_chosen_raw, sel_chosen_idx = nil, nil
local parent_buf, parent_win = ui_sel.float_win({ "parent modal line" }, { title = "ParentModal" })
local parent_z = vim.api.nvim_win_get_config(parent_win).zindex or 50
local sel_st = picker.select({ "确认", "取消" }, { prompt = "Compact?" }, function(raw, idx)
  sel_chosen_raw, sel_chosen_idx = raw, idx
end)
local sel_active = picker._active()
local sel_w = sel_active and sel_active.results_win and vim.api.nvim_win_is_valid(sel_active.results_win) and vim.api.nvim_win_get_width(sel_active.results_win) or 999
local sel_z = sel_active and sel_active.results_win and vim.api.nvim_win_is_valid(sel_active.results_win) and (vim.api.nvim_win_get_config(sel_active.results_win).zindex or 50) or 0
assert_ok(sel_w < math.floor(vim.o.columns * 0.7), "picker.select opens compact sized dialog (#21, w=" .. sel_w .. ")")
assert_ok(sel_active ~= nil and sel_active.prompt_win == nil and vim.fn.mode(1) == "n" and sel_z > parent_z,
  string.format("picker.select opens Normal-mode single-window above parent modal (#81, prompt=%s mode=%q z=%d parent_z=%d)",
    tostring(sel_active and sel_active.prompt_win), vim.fn.mode(1), sel_z, parent_z))
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
assert_ok(sel_chosen_raw == "确认" and sel_chosen_idx == 1 and picker._active() == nil,
  "picker.select <CR> returns selected item and closes cleanly (#81)")
pcall(vim.api.nvim_win_close, parent_win, true)
pcall(vim.api.nvim_buf_delete, parent_buf, { force = true })

-- Cheat sheet Org section matches org.lua (#30) & leader hint map (#31)
local km_help = ui_sel._build_keymaps_help(120)
local km_text = table.concat(km_help.lines or {}, "\n")
assert_ok(km_text:find("<leader>no", 1, true) ~= nil
  and km_text:find("Clock out (global)", 1, true) ~= nil
  and km_text:find("za/zA/<Right> fold", 1, true) ~= nil
  and km_text:find("<M-z>", 1, true) == nil,
  "keymaps cheat sheet synced with Org global <leader>no and za/zA/<Right> folding (#30)")
assert_ok((km_sel._leader_hint("<Space>;") or ""):find("<leader>:", 1, true)
  and vim.fn.maparg("<Space>;", "n") == "", "#135: semicolon suggests the palette without binding a new shortcut")
local ng_hint = km_sel._leader_hint("<Space>ng")
assert_ok(type(ng_hint) == "string" and ng_hint:find("<leader>fn", 1, true) ~= nil,
  "keymaps._leader_hint returns contextual suggestions for <Space>ng (#31)")
local pq_tilde = picker._parse_path_query("~/foo/bar")
local pq_abs = picker._parse_path_query("/tmp/abc")
local pq_win = picker._parse_path_query("C:\\dev\\main")
local pq_dot = picker._parse_path_query("./lua/ink", nvim_root)
local pq_up = picker._parse_path_query("../dot", nvim_root)
assert_ok(pq_tilde ~= nil and pq_tilde.filter == "bar" and pq_abs ~= nil and pq_abs.dir == "/tmp" and pq_abs.filter == "abc"
  and pq_win ~= nil and pq_win.dir == "C:/dev" and pq_win.filter == "main"
  and pq_dot ~= nil and pq_dot.filter == "ink" and pq_dot.dir:find("/lua", 1, true) ~= nil
  and pq_up ~= nil and pq_up.filter == "dot"
  and picker._parse_path_query("relative/path.lua") == nil,
  "picker._parse_path_query parses ~/, /, C:\\, ./, and ../ queries while ignoring plain relative queries")
local dir_entries = picker._list_dir_entries(nvim_root .. "/lua/inkstone")
assert_ok(#dir_entries >= 2 and dir_entries[1].is_dir == true, "picker._list_dir_entries lists directories first")
assert_ok(platform.parent_dir("/") == nil and platform.parent_dir("/tmp") == "/"
  and platform.parent_dir("C:/", true) == nil and platform.parent_dir("C:/dev", true) == "C:/"
  and platform.parent_dir("//server/share", true) == nil
  and platform.parent_dir("//server/share/sub", true) == "//server/share",
  "directory navigation stops at POSIX, drive and UNC share roots")

-- 14. In-window directory tree (:vsplit <dir>) opens inside that split without forcing left sidebar
local exp = require("inkstone.plugins.explorer")
local tmp_dir = helpers.tempdir()
vim.fn.mkdir(tmp_dir .. "/sub", "p", 0x1ed)
local sample_file = tmp_dir .. "/hello.txt"
vim.fn.writefile({ "hello from dir" }, sample_file)
vim.fn.writefile({ "nested" }, tmp_dir .. "/sub/nested.txt")

do
  local function press(key)
    vim.api.nvim_feedkeys(vim.keycode(key), "mx", false)
  end
  local empty = tmp_dir .. "/sub/empty"
  vim.fn.mkdir(empty, "p", 0x1ed)
  local initial_cwd = vim.fn.getcwd()
  local code_win = vim.api.nvim_get_current_win()
  local function visible_parent(win)
    vim.cmd("redraw!")
    local pos = vim.fn.screenpos(win, 2, 2)
    if pos.row == 0 then return false end
    local visible = ""
    for col = pos.col, pos.col + 2 do
      visible = visible .. vim.fn.screenstring(pos.row, col)
    end
    return visible == "../"
  end
  exp.open(nvim_root, { focus = true })
  local tree = exp._state()
  assert_ok(tree.entries[1].is_parent and visible_parent(tree.win)
    and vim.fn.getline(2):find("返回上级目录", 1, true),
    "left Explorer displays ../ directly below the nvim directory path")
  vim.api.nvim_win_set_cursor(tree.win, { 2, 0 })
  press("<CR>")
  assert_ok(tree.root == platform.parent_dir(nvim_root) and vim.api.nvim_get_current_win() == tree.win
    and vim.fn.getcwd() == initial_cwd, "sidebar Enter on ../ goes up without changing focus or cwd")
  exp.open(tmp_dir, { focus = true })
  vim.api.nvim_win_set_cursor(tree.win, { 3, 0 })
  press("<CR>")
  assert_ok(tree.root == tmp_dir and tree.expanded[tmp_dir .. "/sub"], "project tree expands in place")
  press("g<CR>")
  assert_ok(tree.root == tmp_dir .. "/sub" and visible_parent(tree.win), "sidebar g<CR> enters a child directory")
  vim.api.nvim_win_set_cursor(tree.win, { 3, 0 })
  press("-")
  assert_ok(tree.root == tmp_dir and vim.fn.getcwd() == initial_cwd, "sidebar - goes up from any row")
  vim.api.nvim_set_current_win(code_win)
  vim.cmd("edit " .. vim.fn.fnameescape(empty .. "/"))
  local view
  vim.wait(500, function()
    view = exp._dir_view()
    return view ~= nil
  end)
  assert_ok(view and #view.entries == 1 and view.entries[1].is_parent and visible_parent(code_win)
    and vim.fn.getline(2):find("返回上级目录", 1, true),
    ":e <empty-dir>/ displays ../ and a parent label even while the project tree is open")
  if view then
    press("<CR>")
    assert_ok(view.root == tmp_dir .. "/sub" and view.entries[1].is_parent, ":e <dir> Enter on ../ moves up one level")
    press("-")
    assert_ok(view.root == tmp_dir and vim.fn.getcwd() == initial_cwd and tree.root == tmp_dir
      and vim.api.nvim_get_current_win() == code_win and vim.api.nvim_win_get_buf(tree.win) == tree.buf,
      ":e <dir> - moves up again without changing cwd, focus or the sidebar")
  end
  exp.close()
  vim.cmd("enew")
end

local origin_win = vim.api.nvim_get_current_win()
vim.cmd("rightbelow vsplit " .. vim.fn.fnameescape(tmp_dir))
local dir_win = vim.api.nvim_get_current_win()
vim.wait(300, function()
  return vim.bo[vim.api.nvim_get_current_buf()].filetype == "inkstone_dir"
end, 20)
assert_ok(dir_win ~= origin_win, ":vsplit <dir> created its own split window")
assert_ok(not exp.is_open(), ":vsplit <dir> did NOT force left Project Explorer sidebar open")
assert_ok(vim.bo[vim.api.nvim_get_current_buf()].filetype == "inkstone_dir",
  ":vsplit <dir> rendered inkstone_dir in-place inside target split")
local dview = exp._dir_view()
assert_ok(dview ~= nil and dview.root == platform.normalize(tmp_dir), "inline dir view root matches opened directory")

do
  local function press(keys) vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false) end
  local function select_item(name)
    press("R")
    for i, entry in ipairs(dview.entries) do
      if entry.name == name then vim.api.nvim_win_set_cursor(dir_win, { i + 1, 0 }); return end
    end
    error("missing " .. name)
  end
  local path = tmp_dir .. "/replace.txt"
  vim.fn.writefile({ "initial" }, path)
  select_item("replace.txt")
  press("d")
  vim.fn.delete(path)
  vim.fn.mkdir(path, "p", 0x1ed)
  vim.fn.writefile({ "replacement" }, path .. "/important")
  press("2")
  assert_ok(vim.fn.filereadable(path .. "/important") == 1, "Explorer file deletion never recursively removes a replacement directory")
  vim.fn.delete(path, "rf")
  vim.fn.writefile({ "initial" }, path)
  select_item("replace.txt")
  press("d")
  local b = vim.fn.bufadd(path)
  vim.fn.bufload(b)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "unsaved" })
  press("2")
  assert_ok(vim.fn.filereadable(path) == 1 and vim.bo[b].modified, "Explorer protects edits made while confirming")
  vim.api.nvim_buf_delete(b, { force = true })
  vim.fn.writefile({ "new" }, path)
  select_item("replace.txt")
  press("d<CR>")
  assert_ok(vim.fn.filereadable(path) == 1, "Explorer defaults to cancel")
  press("d2")
  assert_ok(vim.fn.filereadable(path) == 0, "Explorer deletes an unchanged file after confirmation")

  local function submit(key, name)
    press(key)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { name })
    press("<CR>")
    assert(vim.wait(1000, function() return ui_mod_sess._active_confirm() ~= nil end), "missing confirmation")
  end
  select_item("hello.txt")
  submit("a", "new file.txt")
  press("<CR>")
  local new = tmp_dir .. "/new file.txt"
  assert_ok(not vim.uv.fs_stat(new), "Explorer creation cancels by default")
  submit("a", "new file.txt")
  press("2")
  assert_ok(vim.fn.getfsize(new) == 0, "Explorer creates a new empty file after confirmation")
  select_item("new file.txt")
  submit("r", "renamed.txt")
  local renamed = tmp_dir .. "/renamed.txt"
  vim.fn.writefile({ "conflict" }, renamed)
  press("2")
  assert_ok(vim.fn.filereadable(new) == 1 and vim.fn.readfile(renamed)[1] == "conflict",
    "Explorer rename protects a concurrently created destination")
  vim.fn.delete(renamed)
  select_item("new file.txt")
  submit("r", "renamed.txt")
  press("2")
  assert_ok(not vim.uv.fs_stat(new) and vim.fn.filereadable(renamed) == 1, "Explorer rename succeeds after retry")
  local other = vim.fn.bufadd(tmp_dir .. "/a.txt")
  vim.fn.bufload(other)
  select_item("renamed.txt")
  submit("r", "race.txt")
  local link = vim.uv.fs_link
  vim.uv.fs_link = function(src, dst)
    if dst == tmp_dir .. "/race.txt" then vim.fn.writefile({ "concurrent" }, dst) end
    return link(src, dst)
  end
  press("2")
  vim.uv.fs_link = link
  assert_ok(vim.fn.filereadable(renamed) == 1 and vim.fn.readfile(tmp_dir .. "/race.txt")[1] == "concurrent",
    "Explorer rename cannot overwrite a file created at publication")
  vim.fn.delete(tmp_dir .. "/race.txt")
  select_item("renamed.txt")
  submit("a", "race-dir/")
  local mkdir, notify, rejected = vim.uv.fs_mkdir, vim.notify, false
  vim.uv.fs_mkdir = function(dir, mode)
    if dir == tmp_dir .. "/race-dir" then mkdir(dir, mode) end
    return mkdir(dir, mode)
  end
  vim.notify = function(msg) rejected = msg:find("Create failed", 1, true) ~= nil end
  press("2")
  vim.uv.fs_mkdir, vim.notify = mkdir, notify
  assert_ok(rejected and vim.fn.isdirectory(tmp_dir .. "/race-dir") == 1, "Explorer reports concurrent directory creation")
  vim.fn.delete(tmp_dir .. "/race-dir", "d")
  for _, invalid in ipairs({ "../outside", "/absolute", "C:\\absolute" }) do
    select_item("renamed.txt")
    local warn = false
    vim.notify = function(msg) warn = msg:find("相对路径", 1, true) ~= nil end
    press("r")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { invalid })
    press("<CR>")
    vim.wait(500, function() return warn or ui_mod_sess._active_confirm() ~= nil end)
    vim.notify = notify
    assert_ok(warn and not ui_mod_sess._active_confirm(), "Explorer rejects unsafe rename " .. invalid)
    if ui_mod_sess._active_confirm() then press("1") end
  end
  select_item("renamed.txt")
  submit("r", "rollback.txt")
  local unlink = vim.uv.fs_unlink
  vim.uv.fs_unlink = function(path)
    if path == renamed then return nil, "injected" end
    return unlink(path)
  end
  press("2")
  vim.uv.fs_unlink = unlink
  assert_ok(vim.fn.filereadable(renamed) == 1 and not vim.uv.fs_stat(tmp_dir .. "/rollback.txt"),
    "Explorer undoes the new link when source removal fails")
  select_item("renamed.txt")
  submit("r", "[a].txt")
  press("2")
  assert_ok(vim.fn.filereadable(tmp_dir .. "/[a].txt") == 1, "Explorer compares bracketed destinations literally")
  vim.api.nvim_buf_delete(other, { force = true })
  vim.fn.delete(tmp_dir .. "/[a].txt")
  vim.fn.delete(renamed)

  local system, replies = vim.system, {}
  vim.system = function(cmd, opts, cb)
    if cmd[1] == "git" and cmd[3] == dview.root then
      if cmd[4] == "rev-parse" then cb({ code = 0, stdout = dview.root })
      else replies[#replies + 1] = cb end
      return
    end
    return system(cmd, opts, cb)
  end
  press("RR")
  vim.system = system
  replies[2]({ code = 0, stdout = "?? hello.txt\0" })
  replies[1]({ code = 0, stdout = " M hello.txt\0" })
  assert_ok(dview.git_status[platform.path_key(sample_file)] == "?", "Explorer latest Git refresh wins in the same directory")
end

local dir_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false)
local parent_row, sub_row, hello_row = nil, nil, nil
for i, l in ipairs(dir_lines) do
  if l:find("../", 1, true) then parent_row = i end
  if l:find("sub/", 1, true) then sub_row = i end
  if l:find("hello.txt", 1, true) then hello_row = i end
end
assert_ok(parent_row ~= nil and sub_row ~= nil and hello_row ~= nil,
  "inline dir view lists ../, sub/, and hello.txt")

if sub_row then
  vim.api.nvim_win_set_cursor(dir_win, { sub_row, 0 })
  vim.api.nvim_feedkeys(vim.keycode("g<CR>"), "mx", false)
  assert_ok(dview.root == tmp_dir .. "/sub" and dview.entries[1].is_parent, "inline g<CR> enters sub/ with ../ visible")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
  assert_ok(dview.root == tmp_dir and vim.api.nvim_get_current_win() == dir_win, "inline ../ returns in the same split")
end

-- Expand sub/ inline with <CR>
if sub_row then
  vim.api.nvim_win_set_cursor(0, { sub_row, 0 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  local expanded_txt = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false), "\n")
  assert_ok(expanded_txt:find("nested.txt", 1, true) ~= nil, "pressing <CR> on sub/ expanded nested.txt inline")
end

-- No raw directory buffer left loaded
local raw_dir_buf = false
for _, b in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_is_loaded(b) and vim.fn.isdirectory(vim.api.nvim_buf_get_name(b)) == 1 then
    raw_dir_buf = true
  end
end
assert_ok(not raw_dir_buf, "no raw directory buffer left loaded after hijack")

-- Pressing <CR> on hello.txt opens it INSIDE THE SAME split window
local cur_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false)
for i, l in ipairs(cur_lines) do
  if l:find("hello.txt", 1, true) then hello_row = i; break end
end
if hello_row then
  vim.api.nvim_win_set_cursor(0, { hello_row, 0 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
  assert_ok(vim.api.nvim_get_current_win() == dir_win
    and platform.normalize(vim.api.nvim_buf_get_name(0)) == platform.normalize(sample_file),
    "pressing <CR> on hello.txt opened file in the same split window")
end
if vim.api.nvim_win_is_valid(dir_win) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
  vim.api.nvim_win_close(dir_win, true)
end
local sample_buf = vim.fn.bufnr(sample_file)
if sample_buf > 0 then vim.api.nvim_buf_delete(sample_buf, { force = true }) end
vim.fn.delete(tmp_dir, "rf")

-- 15. Unified contextual statusline shortcut hints across panels & narrow-width trimming
local saved_cols = vim.o.columns
vim.o.columns = 140
local ctx_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(ctx_buf)
for _, spec in ipairs({
  { "inkstone_explorer", "Explorer", "<CR>/l" },
  { "inkstone_dir", "Dir", "g<CR>" },
  { "inkstone_outline", "Outline", "<Space>" },
  { "inkstone_git", "Git", "暂存" },
  { "inkstone_help", "Help", "<C-f>/<C-b>" },
}) do
  vim.bo[ctx_buf].filetype = spec[1]
  local rendered = statusline.render()
  assert_ok(rendered:find(spec[2], 1, true) ~= nil
    and rendered:find("InkstoneStatusKey", 1, true) ~= nil
    and rendered:find(spec[3], 1, true) ~= nil,
    "contextual statusline rendered for " .. spec[1])
end
statusline.register_context("inkstone_custom_test", {
  label = "Custom 100%",
  hints = { { "x", "100%测试" }, { "q", "关闭" } },
})
vim.bo[ctx_buf].filetype = "inkstone_custom_test"
local custom_sl = statusline.render()
assert_ok(custom_sl:find("Custom 100%%", 1, true) ~= nil and custom_sl:find("100%%测试", 1, true) ~= nil,
  "statusline.register_context escaped % and rendered custom hints")

vim.o.columns = 55
vim.bo[ctx_buf].filetype = "inkstone_explorer"
local narrow_sl = statusline.render()
assert_ok(narrow_sl:find("Explorer", 1, true) ~= nil and narrow_sl:find("InkstoneStatusKey", 1, true) ~= nil
  and narrow_sl:find("隐藏文件", 1, true) == nil,
  "contextual statusline trimmed overflow hints cleanly on narrow terminal")
vim.o.columns = saved_cols
vim.api.nvim_buf_delete(ctx_buf, { force = true })

-- EAW=A & Emoji guardrail: normal & contextual statusline must avoid colliding glyphs
do
  local bad_glyphs = { "×", "…", "≥", "★", "±", "⏱", "⚡", "⏳", "🧑", "⚠" }
  local samples = { statusline.render() }
  local gbuf = vim.api.nvim_create_buf(false, true)
  local gwin = vim.api.nvim_get_current_win()
  local saved_b = vim.api.nvim_win_get_buf(gwin)
  vim.api.nvim_win_set_buf(gwin, gbuf)
  for _, ft in ipairs({ "inkstone_explorer", "inkstone_outline", "inkstone_git", "inkstone_ai_sessions" }) do
    vim.bo[gbuf].filetype = ft
    samples[#samples + 1] = statusline.render()
  end
  local cmd_org = statusline._cmdline_context_spec("Org ")
  if cmd_org and cmd_org.hints then
    for _, h in ipairs(cmd_org.hints) do
      samples[#samples + 1] = tostring(h[1] or "") .. " " .. tostring(h[2] or "")
    end
  end
  vim.api.nvim_win_set_buf(gwin, saved_b)
  vim.api.nvim_buf_delete(gbuf, { force = true })
  local hit = nil
  for _, s in ipairs(samples) do
    for _, g in ipairs(bad_glyphs) do
      if s:find(g, 1, true) then
        hit = g
        break
      end
    end
    if hit then break end
  end
  assert_ok(hit == nil, "statusline avoids colliding EAW=A/Emoji glyphs (found=" .. tostring(hit) .. ")")
end

-- Normal statusline 80-col responsive narrowing & explicit-bg guard across all rendered segments
do
  local saved_c = vim.o.columns
  local sbuf = vim.api.nvim_create_buf(true, false)
  -- Keep the displayed path constant even when the runner has a long temporary root.
  vim.api.nvim_buf_set_name(sbuf, "nested/deep/module/statusline_narrow_test.lua")
  vim.bo[sbuf].filetype = "lua"
  vim.bo[sbuf].modified = true
  local swin = vim.api.nvim_get_current_win()
  local orig_b = vim.api.nvim_win_get_buf(swin)
  vim.api.nvim_win_set_buf(swin, sbuf)
  local d_ns = vim.api.nvim_create_namespace("InkstoneVerifyStlDiag")
  vim.diagnostic.set(d_ns, sbuf, {
    { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = "err" },
    { lnum = 0, col = 0, severity = vim.diagnostic.severity.WARN, message = "warn" },
  })
  vim.o.columns = 140
  local stl_wide = statusline.render()
  local missing_bg = {}
  for grp in stl_wide:gmatch("%%#([^#]+)#") do
    local info = vim.api.nvim_get_hl(0, { name = grp, link = false })
    if not info or info.bg == nil or info.ctermbg == nil then
      missing_bg[#missing_bg + 1] = grp
    end
  end
  assert_ok(#missing_bg == 0,
    "all rendered statusline highlight groups define explicit bg/ctermbg (missing=" .. table.concat(missing_bg, ",") .. ")")
  vim.o.columns = 60
  local stl_narrow = statusline.render()
  assert_ok(stl_wide:find("utf%-8%[") ~= nil and stl_narrow:find("utf%-8%[") == nil
    and stl_narrow:find("InkstoneStatusDiagError", 1, true) ~= nil
    and stl_narrow:find("statusline_narrow_test%.lua") ~= nil,
    "normal statusline drops low-priority metadata on narrow width while keeping file & diagnostics")
  vim.o.columns = saved_c
  vim.diagnostic.reset(d_ns, sbuf)
  vim.api.nvim_win_set_buf(swin, orig_b)
  vim.api.nvim_buf_delete(sbuf, { force = true })
end

picker.buffers()
local pb = picker._active()
if pb and pb.prompt_buf and vim.api.nvim_buf_is_valid(pb.prompt_buf) then
  vim.api.nvim_set_current_win(pb.prompt_win)
  local psl = statusline.render()
  assert_ok(psl:find("Picker", 1, true) ~= nil and psl:find("InkstoneStatusKey", 1, true) ~= nil,
    "contextual statusline rendered for Picker prompt buffer")
  picker.close()
end

-- 16. Command-line subcommand hints (prefix filter, level-2 drill-down, range, bang, custom)
local org_spec = statusline._cmdline_context_spec("Org ")
assert_ok(org_spec ~= nil and org_spec.label == ":Org" and #org_spec.hints >= 6,
  "cmdline hint shows all :Org subcommands")
local org_f = statusline._cmdline_context_spec("Org s")
assert_ok(org_f ~= nil and #org_f.hints == 1 and org_f.hints[1][1] == "sync" and org_f.hints[1][2] == "Git同步",
  "cmdline hint prefix-filters ':Org s' to sync")
local org_l2 = statusline._cmdline_context_spec("Org sync ")
assert_ok(org_l2 ~= nil and org_l2.label == ":Org sync" and #org_l2.hints == 3
  and org_l2.hints[1][1] == "(默认)" and org_l2.hints[2][1] == "init" and org_l2.hints[3][1] == "status",
  "cmdline hint drills down to level-2 ':Org sync' subcommands with default first")
for _, case in ipairs({
  { "Org ", "agenda(默认)" },
  { "Org report ", "weekly(默认)" },
  { "Org clock ", "report(默认)" },
  { "AI ", "status(默认)" },
  { "Lsp ", "info(默认)" },
  { "Session ", "load(默认)" },
  { "AI dev ", "(默认)" },
  { "InkstoneFeedback ", "(默认)" },
  { "InkstoneNote ", "(默认)" },
  { "InkstoneReload ", "(默认)" },
  { "Git ", "(默认)" },
}) do
  local sp = statusline._cmdline_context_spec(case[1])
  assert_ok(sp ~= nil and sp.hints[1][1] == case[2],
    "cmdline hint marks default first for ':" .. case[1] .. "' (got " .. tostring(sp and sp.hints[1][1]) .. ")")
end
local dev_r = statusline._cmdline_context_spec("'<,'>AI dev send")
assert_ok(dev_r ~= nil and dev_r.label == ":AI dev" and dev_r.hints[1][1] == "send",
  "cmdline hint strips Ex range for :'<,'>AI dev send")
do
  local choices = picker._filter_command_palette(picker._build_command_palette_items(), "ai clear!")
  local hints = statusline._cmdline_context_spec("AI clear!").hints
  assert_ok(#choices == 1 and choices[1].exec == "AI clear!" and choices[1].key == "<leader>aX"
    and vim.deep_equal(vim.fn.getcompletion("AI cle", "cmdline"), { "clear", "clear!" })
    and #hints == 1 and hints[1][1] == "clear!", "#186: clear variants agree across palette, Tab and hints")
end
assert_ok(statusline._cmdline_context_spec("e Foo.lua") == nil
  and statusline._cmdline_context_spec("s/Org/Ai/") == nil,
  "cmdline hint ignores non-Inkstone Ex commands")
statusline.register_command_hints("MyCmd", { subcommands = { { "run", "运行测试" } } })
local my_c = statusline._cmdline_context_spec("MyCmd ")
assert_ok(my_c ~= nil and my_c.label == ":MyCmd" and my_c.hints[1][2] == "运行测试",
  "statusline.register_command_hints registered custom command hint")

-- 17. Modal focus lock (#2/#62/#63), leader guard (#7), and cursor-avoiding preview placement (#68)
local ui_mod = require("inkstone.plugins.ui")
local keymaps_mod = require("inkstone.core.keymaps")
assert_ok(vim.o.timeoutlen >= 600, "timeoutlen relaxed to >= 600ms (got " .. vim.o.timeoutlen .. ")")
local lk1 = keymaps_mod._classify_leader_chord({ ":" })
local lk2 = keymaps_mod._classify_leader_chord({ "a" })
local lk3 = keymaps_mod._classify_leader_chord({ "z", "z" })
assert_ok(lk1 == "mapped", "leader guard recognizes <Space>: as mapped (got " .. tostring(lk1) .. ")")
assert_ok(lk2 == "prefix", "leader guard treats single valid prefix 'a' as prefix (got " .. tostring(lk2) .. ")")
assert_ok(lk3 == "unmatched", "leader guard classifies <Space>zz as unmatched (got " .. tostring(lk3) .. ")")

-- Modal focus bounce & sweep_orphaned_scrollbars resilience (#2/#32/#33)
local base_win = vim.api.nvim_get_current_win()
local mbuf, mwin = ui_mod.float_win({ "modal line" }, { title = "ModalTest" })
local bd_win = ui_mod._backdrop_win()
assert_ok(ui_mod.is_modal_active() and bd_win ~= nil and vim.api.nvim_win_is_valid(bd_win),
  "ui.float_win registers active modal and backdrop shield (#2)")
local bd_buf = vim.api.nvim_win_get_buf(bd_win)
assert_ok(vim.b[bd_buf].inkstone_no_scrollbar == true and vim.b[bd_buf].inkstone_scrollbar ~= true,
  "modal backdrop uses inkstone_no_scrollbar instead of inkstone_scrollbar (#33)")
local ok_sw, sw_err = pcall(ui_mod._sweep_orphaned_scrollbars)
assert_ok(ok_sw and vim.api.nvim_win_is_valid(bd_win),
  "sweep_orphaned_scrollbars keeps modal backdrop alive without Invalid window id (#32/#33): " .. tostring(sw_err))
vim.api.nvim_set_current_win(base_win)
vim.wait(100, function() return vim.api.nvim_get_current_win() == mwin end, 10)
assert_ok(vim.api.nvim_get_current_win() == mwin, "modal WinEnter guard bounces focus back to modal float")
pcall(vim.api.nvim_win_close, mwin, true)
vim.wait(50, function() return not ui_mod.is_modal_active() end, 10)
assert_ok(not ui_mod.is_modal_active() and ui_mod._backdrop_win() == nil, "closing modal window pops modal stack and removes backdrop")

-- Unified ui.confirm defaults to Cancel (#38)
local c_res1, c_res2 = nil, nil
ui_mod.confirm("Confirm Cancel?", { cancel_label = "取消", confirm_label = "确认" }, function(ok) c_res1 = ok end)
local cf1 = ui_mod._active_confirm()
local cf1_lines = cf1 and vim.api.nvim_buf_get_lines(cf1.buf, 0, -1, false) or {}
assert_ok(cf1 ~= nil and (cf1_lines[1] or ""):find("取消", 1, true) ~= nil,
  "ui.confirm places Cancel on row 1 by default (#38)")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "tx", false)
assert_ok(c_res1 == false and ui_mod._active_confirm() == nil, "ui.confirm <CR> defaults to Cancel (#38)")
ui_mod.confirm("Confirm Accept?", { cancel_label = "取消", confirm_label = "确认" }, function(ok) c_res2 = ok end)
vim.api.nvim_feedkeys("2", "tx", false)
assert_ok(c_res2 == true and ui_mod._active_confirm() == nil, "ui.confirm '2' confirms action (#38)")

-- Leader hint coverage for <Space>nu and fullwidth <Space>？ (#41)
assert_ok((keymaps_mod._leader_hint("<Space>nu") or ""):find("<leader>nU", 1, true) ~= nil,
  "keymaps._leader_hint explains <Space>nu -> <leader>nU (#41)")
assert_ok((keymaps_mod._leader_hint("<Space>？") or ""):find("全角", 1, true) ~= nil,
  "keymaps._leader_hint explains fullwidth <Space>？ (#41)")

-- Verify lsp.lua contains no deprecated vim.lsp.with calls (#34)
local lsp_src = table.concat(vim.fn.readfile(nvim_root .. "/lua/inkstone/plugins/lsp.lua"), "\n")
assert_ok(lsp_src:find("vim.lsp.with", 1, true) == nil, "lsp.lua contains zero vim.lsp.with calls (#34)")

local ui_input_result = "__pending__"
vim.ui.input({ prompt = "StayOpenTest" }, function(val) ui_input_result = val end)
local input_win = vim.api.nvim_get_current_win()
assert_ok(input_win ~= base_win, "vim.ui.input opened modal input float")
vim.api.nvim_set_current_win(base_win)
vim.wait(100, function() return vim.api.nvim_get_current_win() == input_win end, 10)
assert_ok(vim.api.nvim_win_is_valid(input_win) and ui_input_result == "__pending__",
  "vim.ui.input survived BufLeave / outside focus shift without discarding draft")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "tx", false)
vim.wait(100, function() return ui_input_result ~= "__pending__" end, 10)
assert_ok(ui_input_result == nil, "vim.ui.input closes cleanly on <Esc>")

-- Cursor-avoiding preview placement
local pbuf_t = vim.api.nvim_create_buf(false, true)
local plines_t = {}
for i = 1, 30 do plines_t[i] = "line " .. i end
vim.api.nvim_buf_set_lines(pbuf_t, 0, -1, false, plines_t)
local pwin_t = vim.api.nvim_open_win(pbuf_t, true, {
  relative = "editor", row = 1, col = 1, width = 40, height = math.max(8, vim.o.lines - 5), style = "minimal", border = "rounded",
})
vim.api.nvim_win_set_cursor(pwin_t, { 1, 0 })
local r_top, h_top = ui_mod.place_preview_avoiding_cursor(pwin_t, 5)
local cur_top = vim.api.nvim_win_get_position(pwin_t)[1]
assert_ok(cur_top < r_top or cur_top > (r_top + h_top + 1), "preview near top cursor does not cover cursor row")
local bot_l = vim.api.nvim_win_get_height(pwin_t)
vim.api.nvim_win_set_cursor(pwin_t, { bot_l, 0 })
local r_bot, h_bot = ui_mod.place_preview_avoiding_cursor(pwin_t, 5)
local cur_bot = vim.api.nvim_win_get_position(pwin_t)[1] + (bot_l - vim.fn.line("w0", pwin_t))
assert_ok(cur_bot < r_bot or cur_bot > (r_bot + h_bot + 1), "preview near bottom cursor does not cover cursor row")
pcall(vim.api.nvim_win_close, pwin_t, true)
pcall(vim.api.nvim_buf_delete, pbuf_t, { force = true })

-- #92: Short parent window places preview directly adjacent to cursor (not disconnected at panel bottom)
do
  local sb = vim.api.nvim_create_buf(false, true)
  local sl = {}
  for i = 1, 15 do sl[i] = "item " .. i end
  vim.api.nvim_buf_set_lines(sb, 0, -1, false, sl)
  local sw = vim.api.nvim_open_win(sb, true, {
    relative = "editor", row = 1, col = 2, width = 40, height = 10, style = "minimal", border = "rounded",
  })
  vim.api.nvim_win_set_cursor(sw, { 2, 0 })
  local sr, sh = ui_mod.place_preview_avoiding_cursor(sw, 4)
  local sp = vim.fn.screenpos(sw, 2, 1)
  local cur_sr = (sp and sp.row and sp.row > 0) and (sp.row - 1) or (vim.api.nvim_win_get_position(sw)[1] + 2)
  assert_ok(sr == cur_sr + 1,
    string.format("preview sits directly below cursor row on short panel (row=%d want=%d) (#92)", sr, cur_sr + 1))
  pcall(vim.api.nvim_win_close, sw, true)
  pcall(vim.api.nvim_buf_delete, sb, { force = true })
end

-- Scrollbar clamping when wrapped float buffer shrinks below prior w0 (#29)
do
  local sbuf = vim.api.nvim_create_buf(false, true)
  local long_lines = {}
  for i = 1, 25 do
    long_lines[i] = string.rep("wrap-test-" .. i .. " ", 6)
  end
  vim.api.nvim_buf_set_lines(sbuf, 0, -1, false, long_lines)
  local swin = vim.api.nvim_open_win(sbuf, true, {
    relative = "editor", row = 1, col = 1, width = 30, height = 6, style = "minimal", border = "rounded",
  })
  vim.wo[swin].wrap = true
  vim.api.nvim_win_set_cursor(swin, { 20, 0 })
  ui_mod.update_scrollbar(swin)
  vim.v.errmsg = ""
  vim.api.nvim_buf_set_lines(sbuf, 0, -1, false, { "short1", "short2" })
  local ok_sb, sb_err = pcall(ui_mod.update_scrollbar, swin)
  assert_ok(ok_sb and vim.v.errmsg == "",
    "ui.update_scrollbar handles shrunk wrapped buffer without E315 (#29): " .. tostring(sb_err or vim.v.errmsg))
  ui_mod.close_scrollbar(swin)
  pcall(vim.api.nvim_win_close, swin, true)
  pcall(vim.api.nvim_buf_delete, sbuf, { force = true })
end

-- Neovim 0.13 native options, LSP config, highlights, and TextPutPost autocmd
assert_ok(vim.o.winborder == "rounded", "winborder == 'rounded' (got " .. tostring(vim.o.winborder) .. ")")
assert_ok(vim.o.pumborder == "rounded", "pumborder == 'rounded' (got " .. tostring(vim.o.pumborder) .. ")")
assert_ok(vim.o.scrolloffpad == 0, "scrolloffpad == 0 so EOF/terminal/panels stay bottom-anchored (got " .. tostring(vim.o.scrolloffpad) .. ")")
local co = vim.opt.completeopt:get()
assert_ok(vim.tbl_contains(co, "fuzzy") and vim.tbl_contains(co, "popup"),
  "completeopt includes fuzzy and popup")
assert_ok(vim.lsp.config.clangd ~= nil, "vim.lsp.config.clangd registered natively")
for _, hg in ipairs({ "PmenuBorder", "LspReferenceTarget", "DiffTextAdd", "SnippetTabstopActive", "Dimmed" }) do
  local info = vim.api.nvim_get_hl(0, { name = hg, link = false })
  assert_ok(type(info) == "table" and (info.fg ~= nil or info.bg ~= nil or info.ctermfg ~= nil or info.ctermbg ~= nil),
    "0.13 highlight group defined: " .. hg)
end
local put_aus = vim.api.nvim_get_autocmds({ group = "InkstoneCore", event = "TextPutPost" })
assert_ok(#put_aus > 0, "TextPutPost hl_op autocmd registered under InkstoneCore")

-- #89: ui.page_scroll clamps topline at bottom so no trailing blank lines appear
do
  local ui_mod = require("inkstone.plugins.ui")
  local lines30 = {}
  for i = 1, 30 do lines30[i] = string.format("panel line %02d", i) end
  local pb, pw = ui_mod.float_win(lines30, { width = 40, height = 10, title = "ScrollTest" })
  vim.wo[pw].wrap = false
  vim.api.nvim_win_set_cursor(pw, { 1, 0 })
  for _ = 1, 8 do
    ui_mod.page_scroll(pw, 1, false, 1)
  end
  local top_end, cur_end = 0, 0
  vim.api.nvim_win_call(pw, function()
    top_end = vim.fn.line("w0")
    cur_end = vim.fn.line(".")
  end)
  assert_ok(top_end == 21 and cur_end == 30,
    string.format("ui.page_scroll clamps non-wrapped float at EOF (top=%d cur=%d want 21/30) (#89)", top_end, cur_end))
  for _ = 1, 8 do
    ui_mod.page_scroll(pw, -1, false, 1)
  end
  local top_start, cur_start = 0, 0
  vim.api.nvim_win_call(pw, function()
    top_start = vim.fn.line("w0")
    cur_start = vim.fn.line(".")
  end)
  assert_ok(top_start == 1 and cur_start == 1,
    string.format("ui.page_scroll returns cleanly to top (top=%d cur=%d) (#89)", top_start, cur_start))
  pcall(vim.api.nvim_win_close, pw, true)

  -- Short buffer (5 lines in height 10): topline stays 1
  local sb5, sw5 = ui_mod.float_win({ "a", "b", "c", "d", "e" }, { width = 30, height = 10, title = "ShortScroll" })
  ui_mod.page_scroll(sw5, 1, false, 1)
  local st5, sc5 = 0, 0
  vim.api.nvim_win_call(sw5, function() st5 = vim.fn.line("w0"); sc5 = vim.fn.line(".") end)
  assert_ok(st5 == 1 and sc5 == 5,
    string.format("ui.page_scroll keeps short float topline==1 (top=%d cur=%d) (#89)", st5, sc5))
  pcall(vim.api.nvim_win_close, sw5, true)

  -- Wrapped buffer: repeated page_scroll keeps last line visible without trailing blanks
  local wlines = {}
  for i = 1, 16 do wlines[i] = string.format("%02d ", i) .. string.rep("中", 20) end
  local wb, ww = ui_mod.float_win(wlines, { width = 22, height = 8, wrap = true, title = "WrapScroll" })
  for _ = 1, 10 do
    ui_mod.page_scroll(ww, 1, false, 1)
  end
  local w_bot, w_top = 0, 0
  vim.api.nvim_win_call(ww, function() w_top = vim.fn.line("w0"); w_bot = vim.fn.line("w$") end)
  local tail_ok = false
  vim.api.nvim_win_call(ww, function()
    local th = vim.api.nvim_win_text_height(ww, { start_row = w_top - 1, end_row = #wlines - 1 })
    tail_ok = th.all >= 8
  end)
  assert_ok(w_bot == #wlines and tail_ok,
    string.format("ui.page_scroll clamps wrapped float without blank tail (top=%d bot=%d) (#89)", w_top, w_bot))
  pcall(vim.api.nvim_win_close, ww, true)
end

-- #90: vim.ui.input with on_scroll_ref keeps Readline <C-b>/<C-f> cursor movement intact
do
  local ref_scrolls = {}
  local got_val = nil
  vim.ui.input({
    prompt = "RL Test: ",
    default = "a你b好c",
    width = 40,
    height = 3,
    wrap = true,
    on_scroll_ref = function(dir) ref_scrolls[#ref_scrolls + 1] = dir end,
  }, function(val)
    got_val = val
  end)
  local ibuf = vim.api.nvim_get_current_buf()
  local iwin = vim.api.nvim_get_current_win()
  -- Normal-mode set_cursor clamps col to start of last char ('c', byte 8 = #"a你b好").
  vim.api.nvim_win_set_cursor(iwin, { 1, #"a你b好" })
  -- Invoke the buffer-local insert <C-b>/<C-f> and <M-j>/<M-k> mappings directly in headless mode
  local cb_map = vim.fn.maparg("<C-b>", "i", false, true)
  local cf_map = vim.fn.maparg("<C-f>", "i", false, true)
  local mj_map = vim.fn.maparg("<M-j>", "i", false, true)
  local mk_map = vim.fn.maparg("<M-k>", "i", false, true)
  assert_ok(type(cb_map.callback) == "function" and type(cf_map.callback) == "function",
    "vim.ui.input keeps Readline <C-b>/<C-f> mappings when on_scroll_ref is set (#90)")
  cb_map.callback()
  local c1 = vim.api.nvim_win_get_cursor(iwin)[2]
  cb_map.callback()
  local c2 = vim.api.nvim_win_get_cursor(iwin)[2]
  cf_map.callback()
  local c3 = vim.api.nvim_win_get_cursor(iwin)[2]
  assert_ok(c1 == #"a你b" and c2 == #"a你" and c3 == #"a你b" and #ref_scrolls == 0,
    string.format("<C-b>/<C-f> moved over CJK chars without scrolling ref (c1=%d c2=%d c3=%d scrolls=%d) (#90)",
      c1, c2, c3, #ref_scrolls))
  if type(mj_map.callback) == "function" then mj_map.callback() end
  if type(mk_map.callback) == "function" then mk_map.callback() end
  assert_ok(#ref_scrolls == 2 and ref_scrolls[1] == 1 and ref_scrolls[2] == -1,
    "<M-j>/<M-k> still trigger on_scroll_ref (#90)")
  pcall(vim.api.nvim_win_close, iwin, true)
  vim.wait(40, function() return false end)
end

-- #99: Modal float search isolation prevents search highlights bleeding onto background windows
do
  local ui_mod = require("inkstone.plugins.ui")
  local bg_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(bg_buf, 0, -1, false, { "alpha needle_search_test omega" })
  vim.api.nvim_set_current_buf(bg_buf)
  local bg_win = vim.api.nvim_get_current_win()
  vim.cmd("nohlsearch")
  local orig_hl = vim.wo[bg_win].winhighlight or ""
  local mb, mw = ui_mod.float_win({ "modal line", "needle_search_test here" }, { width = 40, height = 6, title = "SearchIso" })
  assert_ok((vim.wo[bg_win].winhighlight or ""):find("Search:InkstoneNoSearch", 1, true) ~= nil,
    "modal float suppresses Search/CurSearch/IncSearch on background editing window (#99)")
  vim.fn.setreg("/", "needle_search_test")
  pcall(vim.cmd, "set hlsearch")
  pcall(vim.api.nvim_win_close, mw, true)
  vim.wait(40, function() return false end)
  assert_ok((vim.wo[bg_win].winhighlight or "") == orig_hl and vim.v.hlsearch == 0,
    string.format("closing modal restores background winhighlight and hlsearch=0 (hl=%s hls=%d) (#99)",
      tostring(vim.wo[bg_win].winhighlight), vim.v.hlsearch))
end

-- #95 #F3: ui.scroll_to_bottom anchors float to last line without trailing blank rows
do
  local ui_mod = require("inkstone.plugins.ui")
  local blines = {}
  for i = 1, 24 do blines[i] = "detail line " .. i end
  local bb, bw = ui_mod.float_win(blines, { width = 36, height = 6, title = "BotScroll" })
  ui_mod.scroll_to_bottom(bw)
  local b_top, b_cur, b_end = 0, 0, 0
  vim.api.nvim_win_call(bw, function()
    b_top = vim.fn.line("w0")
    b_cur = vim.fn.line(".")
    b_end = vim.fn.line("w$")
  end)
  assert_ok(b_top == 19 and b_cur == 24 and b_end == 24,
    string.format("ui.scroll_to_bottom anchors to EOF (top=%d cur=%d w$=%d) (#95 #F3)", b_top, b_cur, b_end))
  pcall(vim.api.nvim_win_close, bw, true)

  -- #173: ui.scroll_to_bottom + ui.page_scroll handle tall wrapped penultimate line via smoothscroll/skipcol
  local tall_lines = {
    "header",
    "  处理 #F1: " .. string.rep("已修复嵌入式工作区焦点让渡与重启恢复机制说明", 35),
    "追问 #F2: 仍然失败，日志见:messages",
  }
  local tb, tw = ui_mod.float_win(tall_lines, { width = 70, height = 12, wrap = true, title = "TallWrap" })
  vim.wo[tw].linebreak = false
  vim.wo[tw].breakindent = false
  ui_mod.scroll_to_bottom(tw)
  local t_w0, t_end, t_skip = 0, 0, 0
  vim.api.nvim_win_call(tw, function()
    t_w0 = vim.fn.line("w0")
    t_end = vim.fn.line("w$")
    t_skip = vim.fn.winsaveview().skipcol or 0
  end)
  assert_ok(t_w0 == 2 and t_end == 3 and t_skip > 0 and vim.wo[tw].smoothscroll,
    string.format("ui.scroll_to_bottom keeps tall wrapped penultimate line visible (w0=%d w$=%d skip=%d smooth=%s) (#173)",
      t_w0, t_end, t_skip, tostring(vim.wo[tw].smoothscroll)))
  for _ = 1, 6 do ui_mod.page_scroll(tw, -1, true) end
  local up_w0, up_skip = 0, 0
  vim.api.nvim_win_call(tw, function()
    up_w0 = vim.fn.line("w0")
    up_skip = vim.fn.winsaveview().skipcol or 0
  end)
  assert_ok(up_w0 == 1 and up_skip == 0,
    string.format("ui.page_scroll smoothly scrolls tall wrapped float back to top (w0=%d skip=%d) (#173)", up_w0, up_skip))
  for _ = 1, 6 do ui_mod.page_scroll(tw, 1, true) end
  local dn_w0, dn_end, dn_skip = 0, 0, 0
  vim.api.nvim_win_call(tw, function()
    dn_w0 = vim.fn.line("w0")
    dn_end = vim.fn.line("w$")
    dn_skip = vim.fn.winsaveview().skipcol or 0
  end)
  assert_ok(dn_w0 == 2 and dn_end == 3 and dn_skip == t_skip,
    string.format("ui.page_scroll smoothly scrolls tall wrapped float back to bottom (w0=%d w$=%d skip=%d want=%d) (#173)",
      dn_w0, dn_end, dn_skip, t_skip))
  pcall(vim.api.nvim_win_close, tw, true)

  -- #173: single super-long last line also retains non-zero skipcol at bottom
  local last_tall = { "header", string.rep("这是一段很长的中文处理说明测试文本。", 40) }
  local lb, lw = ui_mod.float_win(last_tall, { width = 60, height = 8, wrap = true, title = "LastTall" })
  vim.wo[lw].linebreak = false
  vim.wo[lw].breakindent = false
  ui_mod.scroll_to_bottom(lw)
  local l_w0, l_end, l_skip = 0, 0, 0
  vim.api.nvim_win_call(lw, function()
    l_w0 = vim.fn.line("w0")
    l_end = vim.fn.line("w$")
    l_skip = vim.fn.winsaveview().skipcol or 0
  end)
  assert_ok(l_w0 == 2 and l_end == 2 and l_skip > 0,
    string.format("ui.scroll_to_bottom keeps non-zero skipcol on super-long last line (w0=%d w$=%d skip=%d) (#173)",
      l_w0, l_end, l_skip))
  pcall(vim.api.nvim_win_close, lw, true)
end

-- #121: native blinking cursor in insert mode
assert_ok(vim.o.guicursor:find("i%-ci%-ve:.*blinkon%d+") ~= nil,
  "guicursor enables native blinking cursor in insert mode (#121)")

-- #57: lock_float_keys blocks <C-p>/<C-S-p> in readonly & strict floats and picker guards modal wins
do
  local ui_mod = require("inkstone.plugins.ui")
  local picker_mod = require("inkstone.plugins.picker")
  local fb, fw = ui_mod.float_win({ "readonly line" }, { width = 36, height = 4, title = "LockTest" })
  assert_ok(ui_mod.is_modal_win(fw) and ui_mod.has_active_modal(), "ui exposes modal window helpers (#57)")
  local cp_map, vs_map = {}, {}
  vim.api.nvim_buf_call(fb, function()
    cp_map = vim.fn.maparg("<C-p>", "n", false, true)
    vs_map = vim.fn.maparg("<Space>", "v", false, true)
  end)
  assert_ok(cp_map.buffer == 1 and cp_map.rhs == "<Nop>",
    "readonly float blocks <C-p> (#57)")
  assert_ok(vs_map.buffer == 1 and vs_map.rhs == "<Nop>",
    "readonly float blocks Visual <Space> (#57)")
  -- Trigger global <C-p> mapping inside modal float: must NOT open picker
  local keys = vim.api.nvim_replace_termcodes("<C-p>", true, false, true)
  vim.api.nvim_feedkeys(keys, "mx", false)
  assert_ok(picker_mod._active() == nil, "pressing <C-p> inside modal float does not open picker (#57)")
  pcall(vim.api.nvim_win_close, fw, true)
end

-- #48: attach_readline supports undo via <C-/> and <C-_>
do
  local ui_mod = require("inkstone.plugins.ui")
  local rbuf = vim.api.nvim_create_buf(false, true)
  vim.bo[rbuf].buftype = "nofile"
  local rwin = vim.api.nvim_open_win(rbuf, true, { relative = "editor", width = 40, height = 2, row = 1, col = 1, border = "rounded" })
  vim.api.nvim_buf_set_lines(rbuf, 0, -1, false, { "hello world" })
  vim.api.nvim_win_set_cursor(rwin, { 1, 11 })
  ui_mod.lock_float_keys(rbuf, { mode = "strict" })
  ui_mod.attach_readline(rbuf)
  local cw_map, cu_map = {}, {}
  vim.api.nvim_buf_call(rbuf, function()
    cw_map = vim.fn.maparg("<C-w>", "i", false, true)
    cu_map = vim.fn.maparg("<C-_>", "i", false, true)
  end)
  assert_ok(type(cw_map.callback) == "function" and type(cu_map.callback) == "function",
    "attach_readline registers <C-w> and <C-_> undo callbacks (#48)")
  -- In headless Normal mode set_cursor clamps col to last char ('d', byte 10), so <C-w> kills 'worl'.
  vim.api.nvim_win_set_cursor(rwin, { 1, 11 })
  cw_map.callback()
  local after_kill = vim.api.nvim_buf_get_lines(rbuf, 0, 1, false)[1]
  cu_map.callback()
  local after_undo = vim.api.nvim_buf_get_lines(rbuf, 0, 1, false)[1]
  assert_ok(after_kill == "hello d" and after_undo == "hello world",
    string.format("attach_readline <C-_> restores killed text (kill=%q undo=%q) (#48)", tostring(after_kill), tostring(after_undo)))
  pcall(vim.api.nvim_win_close, rwin, true)
  pcall(vim.api.nvim_buf_delete, rbuf, { force = true })
end

-- #58: keymaps/commands help window preserves per-tab cursor across <Tab>
do
  local ui_mod = require("inkstone.plugins.ui")
  ui_mod.show_keymaps_help()
  local hw = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_cursor(hw, { 12, 0 })
  local tab_k = vim.api.nvim_replace_termcodes("<Tab>", true, false, true)
  vim.api.nvim_feedkeys(tab_k, "mx", false) -- -> commands
  local cmd_line = vim.api.nvim_win_get_cursor(hw)[1]
  vim.api.nvim_win_set_cursor(hw, { 7, 0 })
  vim.api.nvim_feedkeys(tab_k, "mx", false) -- -> keymaps
  local back_km = vim.api.nvim_win_get_cursor(hw)[1]
  vim.api.nvim_feedkeys(tab_k, "mx", false) -- -> commands
  local back_cmd = vim.api.nvim_win_get_cursor(hw)[1]
  assert_ok(cmd_line == 1 and back_km == 12 and back_cmd == 7,
    string.format("help <Tab> restores per-tab cursor (cmd=%d km=%d back_cmd=%d) (#58)", cmd_line, back_km, back_cmd))
  pcall(vim.api.nvim_win_close, hw, true)
end

-- #60: Command Palette staged root/subcommand matching with per-segment fuzzy match
do
  local picker_mod = require("inkstone.plugins.picker")
  local all_cmds = picker_mod._build_command_palette_items()
  local roots = picker_mod._filter_command_palette(all_cmds, "")
  local all_root_depth = #roots > 0
  for _, it in ipairs(roots) do
    if it.depth ~= 1 then all_root_depth = false break end
  end
  assert_ok(all_root_depth, "Command Palette shows top-level commands (depth=1) without spaces (#60)")
  local ai_no_sp = picker_mod._filter_command_palette(all_cmds, "ai")
  assert_ok(#ai_no_sp == 1 and ai_no_sp[1].exec == "AI",
    "Command Palette 'ai' prioritizes bare :AI root command (#60)")
  local ai_sp = picker_mod._filter_command_palette(all_cmds, "ai ")
  local has_chat, has_ctx = false, false
  for _, it in ipairs(ai_sp) do
    if it.exec == "AI chat" then has_chat = true end
    if it.exec == "AI context" then has_ctx = true end
  end
  assert_ok(has_chat and not has_ctx,
    "Command Palette 'ai ' expands subcommands and excludes removed :AI context (#60/#52)")
  local osys = picker_mod._filter_command_palette(all_cmds, "o sy s")
  local found_status = false
  for _, it in ipairs(osys) do
    if it.exec == "Org sync status" then found_status = true break end
  end
  assert_ok(found_status, "Command Palette 'o sy s' matches 'Org sync status' per-segment (#60)")
end

-- #171: Systematic consistency audit across SSOT, Ex commands, Tab completion,
-- Commands Cheat Sheet, Command Palette, Statusline cmdline hints, and Keymaps Cheat Sheet.
do
  local command = vim.api.nvim_get_commands({}).InkstoneReload
  assert_ok(command.nargs == "0" and #vim.fn.getcompletion("InkstoneReload ", "cmdline") == 0,
    "InkstoneReload takes no arguments or completions")
  local before = {}
  for _, name in ipairs({ "completion", "ai_backend", "statusline", "org" }) do
    before[name] = require("inkstone.plugins." .. name)
  end
  vim.cmd("InkstoneReload")
  for name, previous in pairs(before) do
    assert_ok(require("inkstone.plugins." .. name) ~= previous, "full reload refreshes " .. name)
  end
  local stl_audit = require("inkstone.plugins.statusline")
  local audit = stl_audit.audit_command_surfaces()
  assert_ok(audit.ok == true, "command surfaces audit failed:\n  " .. table.concat(audit.errors or {}, "\n  "))
  local keymaps_txt = table.concat(require("inkstone.plugins.ui")._build_keymaps_help(140).lines or {}, "\n")
  assert_ok(keymaps_txt:find(":Kaiju", 1, true) == nil, "Keymaps Cheat Sheet omits :Kaiju Ex command (#171)")
  assert_ok(keymaps_txt:find(":AI", 1, true) == nil,
    "Keymaps Cheat Sheet omits Ex command notes (#171)")
end

-- #121 #F1: guicursor blinkwait300-blinkoff450-blinkon450 persists across :InkstoneReload
assert_ok(vim.o.guicursor:find("blinkwait300%-blinkoff450%-blinkon450", 1, false) ~= nil,
  "guicursor uses visible blinkwait300-blinkoff450-blinkon450 (#121 #F1)")

-- #63: static <Space>ad/<Space>nr + dynamic case-flip leader hint
do
  local km = require("inkstone.core.keymaps")
  local h_ad = km._leader_hint("<Space>ad") or ""
  local h_nr = km._leader_hint("<Space>nr") or ""
  local h_flip = km._leader_hint("<Space>aS") or ""
  assert_ok(h_ad:find("<leader>aD", 1, true) ~= nil
    and h_nr:find("<leader>nw", 1, true) ~= nil
    and h_flip:find("<leader>as", 1, true) ~= nil,
    string.format("keymaps._leader_hint covers ad/nr and dynamic case flip (ad=%q nr=%q flip=%q) (#63)", h_ad, h_nr, h_flip))
end

-- #48 #F1 & #61: vim.ui.input multiline (<M-CR>) and on_cancel(draft)
do
  local cancelled_draft = nil
  local submitted_val = nil
  vim.ui.input({
    prompt = "MultiTest: ",
    default = "line1",
    multiline = true,
    on_cancel = function(d) cancelled_draft = d end,
  }, function(v) submitted_val = v end)
  local mb = vim.api.nvim_get_current_buf()
  local mw = vim.api.nvim_get_current_win()
  local mcr = {}
  vim.api.nvim_buf_call(mb, function()
    mcr = vim.fn.maparg("<M-CR>", "i", false, true)
  end)
  assert_ok(type(mcr.callback) == "function", "multiline vim.ui.input binds <M-CR> (#48 #F1)")
  -- In headless Normal mode set_cursor clamps col to last char ('1', byte 4), splitting 'line1' -> 'line' / '1'.
  vim.api.nvim_win_set_cursor(mw, { 1, 5 })
  mcr.callback()
  vim.api.nvim_buf_set_lines(mb, 1, 2, false, { "line2" })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "mx", false)
  vim.wait(40, function() return cancelled_draft ~= nil end, 10)
  assert_ok(cancelled_draft == "line\nline2" and submitted_val == nil,
    string.format("multiline vim.ui.input cancels with draft (draft=%q val=%s) (#61/#48 #F1)", tostring(cancelled_draft), tostring(submitted_val)))
end

-- #48 #F2: multiline vim.ui.input <BS> and <Del> join adjacent lines
do
  local bs_draft = nil
  vim.ui.input({
    prompt = "JoinTest: ",
    default = "alpha",
    multiline = true,
    on_cancel = function(d) bs_draft = d end,
  }, function() end)
  local jb = vim.api.nvim_get_current_buf()
  local jw = vim.api.nvim_get_current_win()
  vim.api.nvim_buf_set_lines(jb, 0, -1, false, { "alpha", "beta" })
  local bs_map = {}
  vim.api.nvim_buf_call(jb, function()
    bs_map = vim.fn.maparg("<BS>", "i", false, true)
  end)
  vim.api.nvim_win_set_cursor(jw, { 2, 0 })
  bs_map.callback()
  local after_bs = vim.api.nvim_buf_get_lines(jb, 0, -1, false)
  assert_ok(#after_bs == 1 and after_bs[1] == "alphabeta" and vim.api.nvim_win_get_cursor(jw)[1] == 1,
    string.format("multiline <BS> at col 0 joins line 2 onto line 1 (got %s) (#48 #F2)", vim.inspect(after_bs)))
  vim.api.nvim_buf_set_lines(jb, 0, -1, false, { "foo", "bar" })
  vim.api.nvim_win_set_cursor(jw, { 1, 0 })
  vim.api.nvim_feedkeys("A" .. vim.api.nvim_replace_termcodes("<Del><Esc>", true, false, true), "mx", false)
  vim.wait(40, function() return bs_draft ~= nil end, 10)
  assert_ok(bs_draft == "foobar",
    string.format("multiline <Del> at EOL joins next line (got %q) (#48 #F2)", tostring(bs_draft)))
end

-- #48 #F3: <C-k> deletes empty lines in multiline vim.ui.input
do
  local ck_draft = nil
  vim.ui.input({
    prompt = "CKTest: ",
    default = "alpha",
    multiline = true,
    on_cancel = function(d) ck_draft = d end,
  }, function() end)
  local cb = vim.api.nvim_get_current_buf()
  local cw = vim.api.nvim_get_current_win()
  local ck_map = {}
  vim.api.nvim_buf_call(cb, function()
    ck_map = vim.fn.maparg("<C-k>", "i", false, true)
  end)
  vim.api.nvim_buf_set_lines(cb, 0, -1, false, { "alpha", "", "beta" })
  vim.api.nvim_win_set_cursor(cw, { 2, 0 })
  ck_map.callback()
  local after_mid = vim.api.nvim_buf_get_lines(cb, 0, -1, false)
  assert_ok(#after_mid == 2 and after_mid[1] == "alpha" and after_mid[2] == "beta",
    string.format("<C-k> deletes empty middle line (got %s) (#48 #F3)", vim.inspect(after_mid)))
  vim.api.nvim_buf_set_lines(cb, 0, -1, false, { "alpha", "" })
  vim.api.nvim_win_set_cursor(cw, { 2, 0 })
  ck_map.callback()
  local after_tail = vim.api.nvim_buf_get_lines(cb, 0, -1, false)
  assert_ok(#after_tail == 1 and after_tail[1] == "alpha",
    string.format("<C-k> deletes trailing empty last line (got %s) (#48 #F3)", vim.inspect(after_tail)))
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "mx", false)
  vim.wait(40, function() return ck_draft ~= nil end, 10)
end

-- #130: unmapped <M-n> never closes float_win or ui.confirm dialogs
do
  local ui_mod = require("inkstone.plugins.ui")
  vim.v.errmsg = ""
  local fb, fw = ui_mod.float_win({ "row 1", "row 2" }, { title = "AltNFloatTest" })
  local mn_n = vim.api.nvim_buf_call(fb, function()
    return vim.fn.maparg("<M-n>", "n", false, true)
  end)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<M-n>", true, false, true), "mx", false)
  local float_alive = vim.api.nvim_win_is_valid(fw)
  assert_ok(mn_n and mn_n.buffer == 1 and float_alive and vim.v.errmsg == "",
    string.format("<M-n> blocked on float_win without closing or E486 (alive=%s err=%q) (#130)", tostring(float_alive), vim.v.errmsg))
  if float_alive then pcall(vim.api.nvim_win_close, fw, true) end

  local cstate = ui_mod.confirm("Alt-n confirm test?", { silent_cancel = true })
  local mn_c = vim.api.nvim_buf_call(cstate.buf, function()
    return vim.fn.maparg("<M-n>", "n", false, true)
  end)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<M-n>", true, false, true), "mx", false)
  local c_alive = vim.api.nvim_win_is_valid(cstate.win)
  assert_ok(mn_c and mn_c.buffer == 1 and c_alive,
    string.format("<M-n> blocked on ui.confirm without closing (alive=%s) (#130)", tostring(c_alive)))
  if c_alive then pcall(vim.api.nvim_win_close, cstate.win, true) end
  vim.wait(30, function() return false end)
end

-- Picker windowed preview for large files, workspace-symbol request sequencing, and README command hygiene
;(function()
  local big_f = tmp_test_dir .. "/big_preview.lua"
  local big_lines = {}
  for i = 1, 1000 do
    big_lines[i] = string.format("local line_%d = %d", i, i)
  end
  vim.fn.writefile(big_lines, big_f)
  local prev_lines, prev_lnum = picker._read_preview({ path = big_f, lnum = 820 })
  assert_ok(prev_lnum ~= nil and prev_lines[prev_lnum] == "local line_820 = 820",
    "picker._read_preview windows large unloaded file around target line 820 (got idx=" .. tostring(prev_lnum) .. " line=" .. tostring(prev_lnum and prev_lines[prev_lnum]) .. ")")

  -- Out-of-order LSP workspace/symbol responses: stale query 1 must NOT overwrite newer query 2
  local orig_get_clients = vim.lsp.get_clients
  local orig_buf_request = vim.lsp.buf_request
  local captured_cbs = {}
  vim.lsp.get_clients = function(opts)
    if opts and opts.method == "workspace/symbol" then
      return { { id = 1, name = "mock_lsp", attached_buffers = {} } }
    end
    return orig_get_clients(opts)
  end
  vim.lsp.buf_request = function(_, _, params, cb)
    captured_cbs[params.query] = cb
    return 1
  end
  picker.lsp_workspace_symbols()
  local ps = picker._active()
  assert_ok(ps ~= nil and type(ps.spec.dynamic_query) == "function", "workspace symbols picker opened with dynamic_query")
  if ps then
    ps.spec.dynamic_query(ps, "old_q")
    ps.spec.dynamic_query(ps, "new_q")
    captured_cbs["new_q"](nil, { { name = "NewSymbol", kind = 12, location = { uri = vim.uri.from_fname(big_f), range = { start = { line = 10, character = 0 } } } } })
    vim.wait(100, function()
      return ps.items and #ps.items == 1 and ps.items[1].display and ps.items[1].display:find("NewSymbol", 1, true) ~= nil
    end, 10)
    captured_cbs["old_q"](nil, { { name = "StaleSymbol", kind = 12, location = { uri = vim.uri.from_fname(big_f), range = { start = { line = 20, character = 0 } } } } })
    vim.wait(80, function() return false end)
    assert_ok(ps.items and #ps.items == 1 and ps.items[1].display and ps.items[1].display:find("NewSymbol", 1, true) ~= nil,
      "workspace symbols picker ignores out-of-order stale LSP response")
    picker.close()
  end
  vim.lsp.get_clients = orig_get_clients
  vim.lsp.buf_request = orig_buf_request
end)()

-- Neovim 0.13 static deprecation guard & default LSP capabilities (#176)
;(function()
  local caps = vim.lsp.protocol.make_client_capabilities()
  local resolve_props = vim.tbl_get(caps, "textDocument", "completion", "completionItem", "resolveSupport", "properties") or {}
  assert_ok(vim.tbl_contains(resolve_props, "command"),
    "default make_client_capabilities() preserves resolveSupport.properties.command (#176)")

  local banned = {
    { "nvim_win_set_width", "nvim_win_set_width" },
    { "nvim_win_set_height", "nvim_win_set_height" },
    { "vim%.hl%.on_yank", "vim.hl.on_yank" },
    { "vim%.diff%(", "vim.diff()" },
    { "vim%.uri_to_", "vim.uri_to_*" },
    { "vim%.uri_from_", "vim.uri_from_*" },
    { "vim%.uri_encode", "vim.uri_encode" },
    { "vim%.uri_decode", "vim.uri_decode" },
    { "get_captures_at_pos", "get_captures_at_pos" },
    { "nvim_buf_add_highlight", "nvim_buf_add_highlight" },
    { "vim%.tbl_islist", "vim.tbl_islist" },
    { "vim%.tbl_flatten", "vim.tbl_flatten" },
    { "vim%.loop", "vim.loop" },
    { "BufModifiedSet", "BufModifiedSet" },
    { "termopen%(", "termopen()" },
    { "vim%.fn%.mkdir%(", "vim.fn.mkdir()" },
    { "%f[%w_]buffer%s*=%s*[^=]", "buffer = option key" },
  }
  local root = nvim_root
  local files = vim.fn.globpath(root .. "/lua/inkstone", "**/*.lua", false, true)
  vim.list_extend(files, vim.fn.globpath(root .. "/ftplugin", "*.lua", false, true))
  local offenders = {}
  for _, path in ipairs(files) do
    for lnum, line in ipairs(vim.fn.readfile(path)) do
      if not line:match("^%s*%-%-") then
        for _, rule in ipairs(banned) do
          if line:match(rule[1]) then
            offenders[#offenders + 1] = string.format("%s:%d(%s)", vim.fn.fnamemodify(path, ":t"), lnum, rule[2])
          end
        end
      end
    end
  end
  assert_ok(#offenders == 0,
    "no deprecated Neovim 0.13 APIs in Inkstone Lua (offenders=" .. table.concat(offenders, ", ") .. ") (#176)")
end)()

-- 18. Functional gap coverage: completion doc/lifecycle, editing auto-pairs, git hunks/blame/diff, indent & ftplugin
;(function()
  local prev_win = vim.api.nvim_get_current_win()
  local prev_buf = vim.api.nvim_get_current_buf()

  -- 18a. completion.lua: path completion, CompleteDone same-tick suppression, doc float scroll & orphan sweep
  local comp = require("inkstone.plugins.completion")
  local path_dir = vim.fs.joinpath(tmp_test_dir, "comp_paths")
  vim.fs.mkdir(path_dir, { parents = true, mode = 0x1ed })
  local pf1 = vim.fs.joinpath(path_dir, "alpha_item.lua")
  local pf2 = vim.fs.joinpath(path_dir, "alpha_other.txt")
  vim.fn.writefile({ "-- a" }, pf1)
  vim.fn.writefile({ "b" }, pf2)

  local doc_lines = {}
  for i = 1, 18 do doc_lines[i] = "Doc line " .. i end
  local dwin = comp._open_doc_for_test(table.concat(doc_lines, "\n"))
  assert_ok(dwin ~= nil and vim.api.nvim_win_is_valid(dwin) and comp._doc_win() == dwin,
    "completion doc float opens and is tracked")
  local top0 = vim.fn.line("w0", dwin)
  local cf_fn = vim.fn.maparg("<C-f>", "i", false, true)
  local cb_fn = vim.fn.maparg("<C-b>", "i", false, true)
  assert_ok(type(cf_fn) == "table" and type(cf_fn.callback) == "function"
    and type(cb_fn) == "table" and type(cb_fn.callback) == "function",
    "completion registers insert <C-f>/<C-b> doc scroll callbacks")
  cf_fn.callback()
  local top1 = vim.fn.line("w0", dwin)
  assert_ok(top1 > top0, "completion <C-f> scrolls long doc float down (w0 " .. top0 .. " -> " .. top1 .. ")")
  cb_fn.callback()
  local top2 = vim.fn.line("w0", dwin)
  assert_ok(top2 < top1, "completion <C-b> scrolls long doc float back up (w0 " .. top1 .. " -> " .. top2 .. ")")

  -- Short doc float consumes <C-f> without moving buffer cursor
  local scratch = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(prev_win, scratch)
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "abcdef" })
  vim.api.nvim_win_set_cursor(prev_win, { 1, 1 })
  local short_dwin = comp._open_doc_for_test("short")
  assert_ok(short_dwin ~= nil and vim.api.nvim_win_is_valid(short_dwin), "short completion doc float opened")
  cf_fn.callback()
  local cur_after = vim.api.nvim_win_get_cursor(prev_win)
  assert_ok(cur_after[1] == 1 and cur_after[2] == 1,
    "short completion doc float consumes <C-f> without moving cursor")

  -- Orphan-tagged completion doc float gets swept on CompleteDone / InsertLeave
  local orphan_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[orphan_buf].bufhidden = "wipe"
  vim.b[orphan_buf].inkstone_completion_doc = true
  local orphan_win = vim.api.nvim_open_win(orphan_buf, false, {
    relative = "editor", row = 3, col = 3, width = 12, height = 2, style = "minimal", border = "rounded",
  })
  vim.api.nvim_exec_autocmds("CompleteDone", { buffer = scratch })
  vim.wait(100, function()
    return not vim.api.nvim_win_is_valid(short_dwin) and not vim.api.nvim_win_is_valid(orphan_win)
  end, 10)
  assert_ok(comp._doc_win() == nil and not vim.api.nvim_win_is_valid(orphan_win),
    "CompleteDone closes active and orphaned completion doc floats")

  -- CompleteDone same-tick suppression: TextChangedI at same changedtick must not trigger completion
  local orig_complete = vim.fn.complete
  local complete_calls = 0
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "helloWorld helloTwo hel" })
  vim.api.nvim_win_set_cursor(prev_win, { 1, 23 })
  vim.api.nvim_exec_autocmds("CompleteDone", { buffer = scratch })
  local orig_trigger = comp.trigger
  comp.trigger = function() complete_calls = complete_calls + 1 end
  vim.api.nvim_exec_autocmds("TextChangedI", { buffer = scratch })
  vim.wait(140)
  comp.trigger = orig_trigger
  vim.fn.complete = orig_complete
  assert_ok(complete_calls == 0, "TextChangedI at same changedtick after CompleteDone does not re-trigger")

  -- 18b. editing.lua: auto-pairs, closing skip, word apostrophe, <BS> pair delete, smart_cr, disabled contexts
  local editing = require("inkstone.plugins.editing")
  vim.bo[scratch].buftype = ""
  vim.b[scratch].inkstone_prompt = nil
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "" })
  vim.api.nvim_win_set_cursor(prev_win, { 1, 0 })
  local function eval_imap(lhs)
    local info = vim.fn.maparg(lhs, "i", false, true)
    if type(info) == "table" and type(info.callback) == "function" then
      return info.callback()
    end
    return nil
  end
  assert_ok(eval_imap("(") == "()<Left>", "editing auto-pairs ( -> ()<Left>")
  assert_ok(eval_imap("[") == "[]<Left>", "editing auto-pairs [ -> []<Left>")
  assert_ok(eval_imap("{") == "{}<Left>", "editing auto-pairs { -> {}<Left>")
  assert_ok(eval_imap('"') == '""<Left>', 'editing auto-pairs " -> ""<Left>')
  assert_ok(eval_imap("'") == "''<Left>", "editing auto-pairs ' -> ''<Left>")

  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "()" })
  vim.api.nvim_win_set_cursor(prev_win, { 1, 1 })
  assert_ok(eval_imap(")") == "<Right>", "editing skips closing ) when next char matches")
  assert_ok(eval_imap("<BS>") == "<BS><Del>", "editing <BS> deletes empty () pair")

  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "don" })
  vim.api.nvim_win_set_cursor(prev_win, { 1, 3 })
  assert_ok(eval_imap("'") == "'", "editing does not auto-pair apostrophe inside word")

  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "{}" })
  vim.api.nvim_win_set_cursor(prev_win, { 1, 1 })
  assert_ok(editing.smart_cr() == "<CR><Esc>O", "editing.smart_cr expands empty {}")

  vim.b[scratch].inkstone_prompt = true
  assert_ok(eval_imap("(") == "(", "editing disables auto-pair when inkstone_prompt is true")
  vim.b[scratch].inkstone_prompt = nil
  vim.bo[scratch].buftype = "nofile"
  assert_ok(eval_imap("(") == "(", "editing disables auto-pair when buftype is non-empty")

  vim.api.nvim_win_set_buf(prev_win, prev_buf)
  vim.api.nvim_buf_delete(scratch, { force = true })

  -- 18c. git.lua: ]h/[h navigation, preview_hunk, blame_line, diff_this in isolated temp git repo
  if vim.fn.executable("git") == 1 then
    local git_mod = require("inkstone.plugins.git")
    local grepo = vim.fs.joinpath(tmp_test_dir, "git_cov_repo")
    vim.fs.mkdir(grepo, { parents = true, mode = 0x1ed })
    local function gsys(args)
      return vim.system(vim.list_extend({ "git", "-C", grepo }, args), { text = true }):wait()
    end
    gsys({ "init" })
    local top = gsys({ "rev-parse", "--show-toplevel" })
    assert(top.code == 0 and platform.path_key(vim.trim(top.stdout)) == platform.path_key(grepo),
      "Git fixture must resolve to the isolated repository")
    assert_ok(not vim.env.GIT_INDEX_FILE and not vim.env.GIT_OBJECT_DIRECTORY,
      "Git fixtures do not inherit an external index or object directory")
    gsys({ "config", "user.email", "inkstone@test.local" })
    gsys({ "config", "user.name", "Inkstone Tester" })
    local gfile = vim.fs.joinpath(grepo, "sample.txt")
    local base_lines = {}
    for i = 1, 10 do base_lines[i] = "line " .. i end
    vim.fn.writefile(base_lines, gfile)
    gsys({ "add", "sample.txt" })
    local cres = gsys({ "commit", "-m", "initial sample commit" })
    assert_ok(cres.code == 0, "temp git repo initial commit succeeded")

    do
      -- Brackets are legal filenames and also Git pathspec metacharacters.
      for _, name in ipairs({ "[a].txt", "a.txt" }) do
        vim.fn.writefile({ name }, vim.fs.joinpath(grepo, name))
      end
      local cwd = vim.fn.getcwd()
      vim.api.nvim_set_current_dir(grepo)
      git_mod.status_panel()
      local function select_file(prefix)
        return vim.wait(2000, function()
          if vim.bo.filetype ~= "inkstone_git" then return false end
          for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
            if line == prefix .. " [a].txt" then
              vim.api.nvim_win_set_cursor(0, { i, 0 })
              return true
            end
          end
        end, 10)
      end
      assert(select_file("??"))
      vim.api.nvim_feedkeys("s2", "mx", false)
      assert_ok(select_file("A ") and vim.trim(gsys({ "diff", "--cached", "--name-only" }).stdout) == "[a].txt",
        "Git panel stages only the literal selected path")
      gsys({ "add", "a.txt" })
      vim.api.nvim_feedkeys("u2", "mx", false)
      assert_ok(select_file("??") and vim.trim(gsys({ "diff", "--cached", "--name-only" }).stdout) == "a.txt",
        "Git panel unstages only the literal selected path")
      vim.api.nvim_feedkeys("q", "mx", false)
      vim.api.nvim_set_current_dir(cwd)
    end

    local mod_lines = vim.deepcopy(base_lines)
    mod_lines[2] = "line 2 MODIFIED"
    mod_lines[8] = "line 8 MODIFIED"
    vim.cmd("edit " .. vim.fn.fnameescape(gfile))
    local gbuf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(gbuf, 0, -1, false, mod_lines)
    git_mod.refresh_index(gbuf)
    local hunks_ready = vim.wait(2000, function()
      local sum = git_mod.status_summary(gbuf)
      return sum ~= nil and (sum.changed or 0) >= 2
    end, 25)
    assert_ok(hunks_ready, "git.refresh_index computed 2 modified hunks")

    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local next_hunk_map = vim.fn.maparg("]h", "n", false, true)
    local prev_hunk_map = vim.fn.maparg("[h", "n", false, true)
    if type(next_hunk_map) == "table" and next_hunk_map.callback then next_hunk_map.callback() end
    local l1 = vim.api.nvim_win_get_cursor(0)[1]
    if type(next_hunk_map) == "table" and next_hunk_map.callback then next_hunk_map.callback() end
    local l2 = vim.api.nvim_win_get_cursor(0)[1]
    if type(prev_hunk_map) == "table" and prev_hunk_map.callback then prev_hunk_map.callback() end
    local l3 = vim.api.nvim_win_get_cursor(0)[1]
    assert_ok(l1 == 2 and l2 == 8 and l3 == 2,
      string.format("git ]h/[h jumps between hunks (l1=%d l2=%d l3=%d)", l1, l2, l3))

    git_mod.preview_hunk()
    local pwin = nil
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(w).relative ~= "" and vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "diff" then
        pwin = w
        break
      end
    end
    local ptext = pwin and table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(pwin), 0, -1, false), "\n") or ""
    assert_ok(pwin ~= nil and ptext:find("MODIFIED", 1, true) ~= nil, "git.preview_hunk opens float with diff text")
    if pwin and vim.api.nvim_win_is_valid(pwin) then vim.api.nvim_win_close(pwin, true) end
    vim.api.nvim_set_current_win(prev_win)
    vim.api.nvim_win_set_buf(prev_win, gbuf)

    vim.api.nvim_win_set_cursor(prev_win, { 1, 0 })
    git_mod.blame_line()
    local bwin = nil
    vim.wait(2000, function()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "inkstone_blame" then
          bwin = w
          return true
        end
      end
      return false
    end, 25)
    local btext = bwin and table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(bwin), 0, -1, false), "\n") or ""
    assert_ok(bwin ~= nil and btext:find("Inkstone Tester", 1, true) ~= nil and btext:find("initial sample commit", 1, true) ~= nil,
      "git.blame_line opens inkstone_blame float with author and summary")
    if bwin and vim.api.nvim_win_is_valid(bwin) then vim.api.nvim_win_close(bwin, true) end
    vim.api.nvim_set_current_win(prev_win)
    vim.api.nvim_win_set_buf(prev_win, gbuf)

    -- Dash-prefixed filename blame uses `--` separator
    do
      local dash_file = vim.fs.joinpath(grepo, "-dash.txt")
      vim.fn.writefile({ "dash line" }, dash_file)
      gsys({ "add", "--", "-dash.txt" })
      gsys({ "commit", "-m", "dash filename commit" })
      vim.cmd("edit " .. vim.fn.fnameescape(dash_file))
      local dbuf = vim.api.nvim_get_current_buf()
      vim.api.nvim_win_set_cursor(prev_win, { 1, 0 })
      git_mod.blame_line()
      local dwin = nil
      vim.wait(2000, function()
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "inkstone_blame" then
            dwin = w
            return true
          end
        end
        return false
      end, 25)
      local dtext = dwin and table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(dwin), 0, -1, false), "\n") or ""
      assert_ok(dwin ~= nil and dtext:find("dash filename commit", 1, true) ~= nil,
        "git.blame_line handles dash-prefixed filename with -- separator")
      if dwin and vim.api.nvim_win_is_valid(dwin) then vim.api.nvim_win_close(dwin, true) end
      vim.api.nvim_set_current_win(prev_win)
      vim.api.nvim_win_set_buf(prev_win, gbuf)
      if vim.api.nvim_buf_is_valid(dbuf) then vim.api.nvim_buf_delete(dbuf, { force = true }) end
    end

    -- Unborn HEAD repo: unstaging [a].txt uses git rm --cached without affecting a.txt
    do
      local unborn = vim.fs.joinpath(tmp_test_dir, "git_unborn_repo")
      vim.fs.mkdir(unborn, { parents = true, mode = 0x1ed })
      local function usys(args)
        return vim.system(vim.list_extend({ "git", "-C", unborn }, args), { text = true }):wait()
      end
      usys({ "init" })
      for _, name in ipairs({ "[a].txt", "a.txt" }) do
        vim.fn.writefile({ name }, vim.fs.joinpath(unborn, name))
      end
      usys({ "add", "--", "[a].txt", "a.txt" })
      local cwd = vim.fn.getcwd()
      vim.api.nvim_set_current_dir(unborn)
      git_mod.status_panel()
      local function select_unborn(prefix)
        return vim.wait(2000, function()
          if vim.bo.filetype ~= "inkstone_git" then return false end
          for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
            if line == prefix .. " [a].txt" then
              vim.api.nvim_win_set_cursor(0, { i, 0 })
              return true
            end
          end
        end, 10)
      end
      assert(select_unborn("A "))
      vim.api.nvim_feedkeys("u2", "mx", false)
      assert_ok(select_unborn("??") and vim.trim(usys({ "diff", "--cached", "--name-only" }).stdout) == "a.txt",
        "Git panel unstages literal path on unborn HEAD without touching a.txt")
      vim.api.nvim_feedkeys("q", "mx", false)
      vim.api.nvim_set_current_dir(cwd)
      vim.api.nvim_set_current_win(prev_win)
      vim.api.nvim_win_set_buf(prev_win, gbuf)
    end

    git_mod.diff_this()
    local dsplit_win = vim.api.nvim_get_current_win()
    local dsplit_buf = vim.api.nvim_get_current_buf()
    local dsplit_name = vim.api.nvim_buf_get_name(dsplit_buf)
    assert_ok(dsplit_name:find("index://", 1, true) == 1 and vim.wo[dsplit_win].diff == true,
      "git.diff_this opens index:// diff split")
    pcall(vim.api.nvim_win_close, dsplit_win, true)
    pcall(vim.cmd, "diffoff!")
    vim.api.nvim_win_set_buf(prev_win, prev_buf)
    pcall(vim.api.nvim_buf_delete, gbuf, { force = true })
  end

  -- 18d. indent/*.vim & ftplugin/*.lua load guards and expected local options
  for _, ift in ipairs({ "glsl", "hlsl", "templ" }) do
    local ib = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_call(ib, function()
      vim.b.did_indent = nil
      vim.bo.filetype = ift
      vim.cmd("runtime! indent/" .. ift .. ".vim")
    end)
    assert_ok(vim.b[ib].did_indent == 1, "indent/" .. ift .. ".vim sets b:did_indent")
    vim.api.nvim_buf_delete(ib, { force = true })
  end

  local ft_checks = {
    { ft = "c", fn = function(b) return vim.bo[b].cinoptions:find(":0", 1, true) ~= nil end },
    { ft = "cpp", fn = function(b) return vim.bo[b].cinoptions:find("g0", 1, true) ~= nil end },
    { ft = "dart", fn = function(b) return vim.bo[b].shiftwidth == 2 and vim.bo[b].tabstop == 2 and vim.bo[b].expandtab == true end },
    { ft = "php", fn = function(b) return vim.bo[b].iskeyword:find("%$") ~= nil end },
    { ft = "go", fn = function()
      local m = vim.fn.maparg("<leader>r", "n", false, true)
      return type(m) == "table" and (m.buffer == 1 or m.buffer == true or m.desc == "Go: run current file")
    end },
  }
  for _, tc in ipairs(ft_checks) do
    local fb = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(prev_win, fb)
    vim.bo[fb].filetype = tc.ft
    vim.cmd("runtime! ftplugin/" .. tc.ft .. ".lua")
    assert_ok(tc.fn(fb), "ftplugin/" .. tc.ft .. ".lua applied expected buffer-local settings")
    vim.api.nvim_win_set_buf(prev_win, prev_buf)
    vim.api.nvim_buf_delete(fb, { force = true })
  end
end)()

-- #141 / #191: visual contrast, monotonic 256/16/8-color layers, host-matched scrollbars,
-- picker selected match highlight, markdown heading weight, and reduced-motion guicursor.
do
  local function hex_lum(n)
    local r = math.floor(n / 65536) % 256 / 255
    local g = math.floor(n / 256) % 256 / 255
    local b = n % 256 / 255
    local function ch(v)
      return v <= 0.03928 and (v / 12.92) or (((v + 0.055) / 1.055) ^ 2.4)
    end
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
  end
  local function contrast(fg_n, bg_n)
    local l1, l2 = hex_lum(fg_n), hex_lum(bg_n)
    if l1 < l2 then l1, l2 = l2, l1 end
    return (l1 + 0.05) / (l2 + 0.05)
  end
  local function hl(name)
    return vim.api.nvim_get_hl(0, { name = name, link = false })
  end

  local normal = hl("Normal")
  local l1 = hl("NormalFloat")
  local l2 = hl("InkstoneFloatLayer2")
  local l3 = hl("InkstoneFloatLayer3")
  local cl = hl("CursorLine")
  local fcl1 = hl("InkstoneFloatCursorLine1")
  local fcl2 = hl("InkstoneFloatCursorLine2")
  local fcl3 = hl("InkstoneFloatCursorLine3")
  local fbp = hl("InkstoneFeedbackPreview")
  local fbp_cl = hl("InkstoneFeedbackPreviewCursorLine")
  local active_item = hl("InkstonePanelActiveItem")
  local picker_cur = hl("InkstonePickerCursor")

  -- Positive luminance progression for CursorLine across Base, L1, L2, L3, and Detail surfaces.
  for _, pair in ipairs({
    { "Base->CursorLine", normal.bg, cl.bg, 1.10 },
    { "L1->FloatCursorLine1", l1.bg, fcl1.bg, 1.15 },
    { "L2->FloatCursorLine2", l2.bg, fcl2.bg, 1.15 },
    { "L3->FloatCursorLine3", l3.bg, fcl3.bg, 1.15 },
    { "Detail->DetailCursorLine", fbp.bg, fbp_cl.bg, 1.15 },
  }) do
    local brighter = hex_lum(pair[3]) > hex_lum(pair[2])
    local r = contrast(pair[2], pair[3])
    assert_ok(brighter and r >= pair[4],
      string.format("positive cursorline step %s = %.2f:1 (brighter=%s, min %.2f)", pair[1], r, tostring(brighter), pair[4]))
  end

  local contrast_checks = {
    { "Normal", normal.fg, normal.bg, 7.0 },
    { "NormalFloat", l1.fg, l1.bg, 7.0 },
    { "InkstoneFloatLayer2", l2.fg, l2.bg, 7.0 },
    { "InkstoneFloatLayer3", l3.fg, l3.bg, 7.0 },
    { "NormalFloat@FloatCL1", l1.fg, fcl1.bg, 7.0 },
    { "Layer2@FloatCL2", l2.fg, fcl2.bg, 7.0 },
    { "Layer3@FloatCL3", l3.fg, fcl3.bg, 7.0 },
    { "Comment@CursorLine", hl("Comment").fg, cl.bg, 4.5 },
    { "FloatMuted1@L1", hl("InkstoneFloatMuted1").fg, l1.bg, 4.5 },
    { "FloatMuted1@FloatCL1", hl("InkstoneFloatMuted1").fg, fcl1.bg, 4.5 },
    { "FloatMuted2@FloatCL2", hl("InkstoneFloatMuted2").fg, fcl2.bg, 4.5 },
    { "FloatMuted3@FloatCL3", hl("InkstoneFloatMuted3").fg, fcl3.bg, 4.5 },
    { "LspInlayHint", hl("LspInlayHint").fg, hl("LspInlayHint").bg, 4.5 },
    { "LspCodeLens", hl("LspCodeLens").fg, normal.bg, 4.5 },
    { "FloatFooter", hl("FloatFooter").fg, hl("FloatFooter").bg, 4.5 },
    { "InkstoneFloatFooter2", hl("InkstoneFloatFooter2").fg, l2.bg, 4.5 },
    { "InkstoneFloatFooter3", hl("InkstoneFloatFooter3").fg, l3.bg, 4.5 },
    { "InkstoneFeedbackMuted@active", hl("InkstoneFeedbackMuted").fg, active_item.bg, 4.5 },
    { "InkstoneFeedbackBracket@active", hl("InkstoneFeedbackBracket").fg, active_item.bg, 4.5 },
    { "InkstoneFeedbackDetail@active", hl("InkstoneFeedbackDetail").fg, active_item.bg, 4.5 },
    { "InkstoneFeedbackBugTitle@active", hl("InkstoneFeedbackBugTitle").fg, active_item.bg, 4.5 },
    { "InkstoneOrgTodo@active", hl("InkstoneOrgTodo").fg, active_item.bg, 4.5 },
    { "InkstoneOrgCancel@active", hl("InkstoneOrgCancel").fg, active_item.bg, 4.5 },
    { "InkstoneFloatError3@L3", hl("InkstoneFloatError3").fg, l3.bg, 4.5 },
    { "InkstoneFloatError3@FloatCL3", hl("InkstoneFloatError3").fg, fcl3.bg, 4.5 },
    { "InkstoneFloatInfo3@L3", hl("InkstoneFloatInfo3").fg, l3.bg, 4.5 },
    { "InkstoneFloatInfo3@FloatCL3", hl("InkstoneFloatInfo3").fg, fcl3.bg, 4.5 },
    { "InkstoneTokenCritFg@PickerCur", hl("InkstoneTokenCritFg").fg, picker_cur.bg, 4.5 },
    { "InkstoneFeedbackPreviewTitle", hl("InkstoneFeedbackPreviewTitle").fg, hl("InkstoneFeedbackPreviewTitle").bg, 4.5 },
    { "InkstoneFeedbackPreviewFooter", hl("InkstoneFeedbackPreviewFooter").fg, hl("InkstoneFeedbackPreviewFooter").bg, 4.5 },
    { "InkstoneStatusDiagError", hl("InkstoneStatusDiagError").fg, hl("InkstoneStatusDiagError").bg, 4.5 },
    { "InkstoneStatusDiagInfo", hl("InkstoneStatusDiagInfo").fg, hl("InkstoneStatusDiagInfo").bg, 4.5 },
    { "InkstonePickerMatchSel", hl("InkstonePickerMatchSel").fg, picker_cur.bg, 4.5 },
    { "InkstoneChatBusy", hl("InkstoneChatBusy").fg, hl("InkstoneChatBusy").bg, 4.5 },
    { "FloatBorder", hl("FloatBorder").fg, hl("FloatBorder").bg, 3.0 },
    { "PmenuThumb", hl("PmenuThumb").bg, hl("PmenuSbar").bg, 3.0 },
  }
  for _, c in ipairs(contrast_checks) do
    local ratio = contrast(c[2], c[3])
    assert_ok(ratio >= c[4],
      string.format("contrast %s = %.2f:1 (expected >= %.1f:1) (#141)", c[1], ratio, c[4]))
  end

  local sb = hl("InkstoneSidebar")
  assert_ok(sb.ctermbg == 233 and normal.ctermbg == 234 and l1.ctermbg == 236 and l2.ctermbg == 237 and l3.ctermbg == 238,
    string.format("monotonic 256-color surfaces (got sb=%s base=%s l1=%s l2=%s l3=%s) (#141)",
      tostring(sb.ctermbg), tostring(normal.ctermbg), tostring(l1.ctermbg), tostring(l2.ctermbg), tostring(l3.ctermbg)))

  -- Full-table 16-color and 8-color collision & range guardrails.
  for _, tc in ipairs({ 16, 8 }) do
    vim.g.inkstone_term_colors = tc
    vim.cmd.colorscheme("inkstone")
    local collisions = {}
    local oob = {}
    for name, spec in pairs(vim.api.nvim_get_hl(0, {})) do
      if name:match("^Inkstone") or name == "NormalFloat" or name == "FloatBorder" or name == "CursorLine" or name == "PmenuSel" then
        local resolved = vim.api.nvim_get_hl(0, { name = name, link = false })
        local fg_i, bg_i = resolved.ctermfg, resolved.ctermbg
        if type(fg_i) == "number" and fg_i >= tc then oob[#oob + 1] = name .. ".fg=" .. fg_i end
        if type(bg_i) == "number" and bg_i >= tc then oob[#oob + 1] = name .. ".bg=" .. bg_i end
        if type(fg_i) == "number" and type(bg_i) == "number" and fg_i == bg_i then
          collisions[#collisions + 1] = string.format("%s(%d/%d)", name, fg_i, bg_i)
        end
      end
    end
    assert_ok(#oob == 0 and #collisions == 0,
      string.format("term_colors=%d zero OOB/fg==bg collisions (oob=%s col=%s)",
        tc, table.concat(oob, ","), table.concat(collisions, ",")))
    local active_low = hl("InkstonePanelActiveItem")
    assert_ok(active_low.ctermbg ~= nil and active_low.ctermbg ~= hl("NormalFloat").ctermbg,
      string.format("term_colors=%d InkstonePanelActiveItem bg differs from NormalFloat", tc))
  end

  -- Transparent mode: clears Normal/Sidebar/inline virtual text bg while keeping solid modal backdrop.
  vim.g.inkstone_term_colors = nil
  vim.g.inkstone_transparent = true
  vim.cmd.colorscheme("inkstone")
  assert_ok(hl("Normal").bg == nil and hl("InkstoneSidebar").bg == nil
    and hl("DiagnosticVirtualTextError").bg == nil and hl("LspInlayHint").bg == nil
    and hl("InkstoneModalBackdrop").bg ~= nil,
    "transparent mode clears editor/inline bg while preserving solid InkstoneModalBackdrop")
  vim.g.inkstone_transparent = nil
  vim.cmd.colorscheme("inkstone")

  -- ui.float_winhighlight options (focused / danger / keep_comment / feedback_preview / CursorLine).
  local wh_f = ui.float_winhighlight(1, nil, { focused = true })
  local wh_d2 = ui.float_winhighlight(2, nil, { danger = true })
  local wh_p3 = ui.float_winhighlight(3, nil, { keep_comment = true })
  local wh_fb = ui.float_winhighlight(2, nil, { theme = "feedback_preview" })
  assert_ok(wh_f:find("FloatBorder:InkstoneFloatBorderFocus", 1, true) ~= nil
    and wh_f:find("CursorLine:InkstoneFloatCursorLine1", 1, true) ~= nil
    and wh_f:find("Comment:InkstoneFloatMuted1", 1, true) ~= nil
    and wh_d2:find("FloatBorder:InkstoneFloatBorderDanger2", 1, true) ~= nil
    and wh_d2:find("FloatTitle:InkstoneFloatTitleDanger", 1, true) ~= nil
    and wh_p3:find("FloatBorder:InkstoneFloatBorder3", 1, true) ~= nil
    and wh_p3:find("CursorLine:InkstoneFloatCursorLine3", 1, true) ~= nil
    and wh_p3:find("Comment:", 1, true) == nil
    and wh_fb:find("FloatTitle:InkstoneFeedbackPreviewTitle", 1, true) ~= nil
    and wh_fb:find("FloatFooter:InkstoneFeedbackPreviewFooter", 1, true) ~= nil,
    "ui.float_winhighlight handles focused/danger/keep_comment/feedback_preview/CursorLine options (#141)")

  -- ui.divider & ui.style_kv_buf produce semantic highlights on KV status buffers.
  local kv_b, kv_w = ui.float_win({ "Info Header", ui.divider(40), "Status: ok", "Error: failed", "  (none)" }, { title = "KVTest" })
  ui.style_kv_buf(kv_b)
  local kv_marks = vim.api.nvim_buf_get_extmarks(kv_b, -1, 0, -1, { details = true })
  local kv_hl_set = {}
  for _, m in ipairs(kv_marks) do
    if m[4] and m[4].hl_group then kv_hl_set[m[4].hl_group] = true end
  end
  assert_ok(vim.wo[kv_w].winhighlight:find("InkstoneFloatBorderFocus", 1, true) ~= nil
    and kv_hl_set.Title and kv_hl_set.FloatBorder and kv_hl_set.DiagnosticOk and kv_hl_set.DiagnosticError and kv_hl_set.InkstoneFeedbackMuted,
    "ui.float_win defaults focused=true and ui.style_kv_buf colors title/divider/status/empty lines")
  pcall(vim.api.nvim_win_close, kv_w, true)

  -- Host-matched scrollbars for Layer 2 and Layer 3 floats.
  local tall_lines = {}
  for i = 1, 30 do tall_lines[i] = "line " .. i end
  local _, w_l2 = ui.float_win(tall_lines, { layer = 2, height = 5, width = 30, enter = false, modal = false })
  local _, w_l3 = ui.float_win(tall_lines, { layer = 3, height = 5, width = 30, enter = false, modal = false })
  local sb2 = ui._scrollbar_for(w_l2)
  local sb3 = ui._scrollbar_for(w_l3)
  assert_ok(sb2 ~= nil and vim.wo[sb2].winhighlight:find("InkstoneFloatSbar2", 1, true) ~= nil
    and sb3 ~= nil and vim.wo[sb3].winhighlight:find("InkstoneFloatSbar3", 1, true) ~= nil,
    "layer 2/3 scrollbars inherit host surface highlights (#141)")
  pcall(vim.api.nvim_win_close, w_l3, true)
  pcall(vim.api.nvim_win_close, w_l2, true)

  -- Picker cursor row uses InkstonePickerMatchSel, non-cursor row uses InkstonePickerMatch.
  local ps = picker.open({
    title = "MatchSelTest",
    items = { "alpha.lua", "alpine.lua" },
    preview = false,
  })
  vim.api.nvim_buf_set_lines(ps.prompt_buf, 0, -1, false, { "alp" })
  vim.api.nvim_exec_autocmds("TextChangedI", { buffer = ps.prompt_buf })
  vim.wait(100, function() return #ps.filtered == 2 and #(ps.match_pos or {}) == 2 end, 10)
  local p_ns = vim.api.nvim_get_namespaces().InkstonePicker
  local exts = vim.api.nvim_buf_get_extmarks(ps.results_buf, p_ns, 0, -1, { details = true })
  local saw_sel_match, saw_unsel_match = false, false
  for _, e in ipairs(exts) do
    local row, g = e[2], e[4] and e[4].hl_group
    if row == 0 and g == "InkstonePickerMatchSel" then saw_sel_match = true end
    if row == 1 and g == "InkstonePickerMatch" then saw_unsel_match = true end
  end
  assert_ok(saw_sel_match and saw_unsel_match,
    "picker highlights cursor match with InkstonePickerMatchSel and others with InkstonePickerMatch (#141)")
  picker.close()

  -- Markdown heading hierarchy: H1..H3 bold, H4..H6 regular weight.
  local md_ok = true
  for i = 1, 3 do
    if hl("markdownH" .. i).bold ~= true then md_ok = false end
  end
  for i = 4, 6 do
    if hl("markdownH" .. i).bold == true then md_ok = false end
  end
  assert_ok(md_ok, "markdownH1..H3 are bold while markdownH4..H6 use regular weight (#141)")

  -- Reduced motion disables guicursor blink; clearing restores default blinkwait300-blinkoff450-blinkon450.
  local cl_bg = hl("CursorLine").bg
  local cursor_groups = {
    "Cursor", "InkstoneCursorInsert", "InkstoneCursorVisual",
    "InkstoneCursorReplace", "InkstoneCursorCommand", "TermCursor", "TermCursorNC",
  }
  for _, cg in ipairs(cursor_groups) do
    local ch = hl(cg)
    local fg_ratio = contrast(ch.fg, ch.bg)
    assert_ok(fg_ratio >= 4.5,
      string.format("cursor %s fg/bg contrast = %.2f:1 (expected >= 4.5:1) (#141)", cg, fg_ratio))
    if cg ~= "TermCursorNC" then
      local vs_cl = contrast(ch.bg, cl_bg)
      assert_ok(vs_cl >= 3.0,
        string.format("cursor %s vs CursorLine = %.2f:1 (expected >= 3.0:1) (#141)", cg, vs_cl))
    end
  end
  local lcur = vim.api.nvim_get_hl(0, { name = "lCursor" })
  local cim = vim.api.nvim_get_hl(0, { name = "CursorIM" })
  assert_ok(lcur.link == "Cursor" and cim.link == "InkstoneCursorInsert",
    "lCursor and CursorIM link to active cursor groups (#141)")

  -- Shared spinner frames: single display cell and static "*" under reduced motion.
  local plat_mod = require("inkstone.core.platform")
  local frames_ok = true
  for _, fr in ipairs(plat_mod.spinner_frames()) do
    if vim.fn.strdisplaywidth(fr) ~= 1 then frames_ok = false end
  end
  assert_ok(frames_ok and #plat_mod.spinner_frames() > 0,
    "platform.spinner_frames() entries all have display width 1 (#141)")

  vim.g.inkstone_reduced_motion = true
  package.loaded["inkstone.core.options"] = nil
  require("inkstone.core.options")
  local reduced_gc = vim.o.guicursor
  local reduced_frame = plat_mod.spinner_frame(1)
  vim.g.inkstone_reduced_motion = nil
  package.loaded["inkstone.core.options"] = nil
  require("inkstone.core.options")
  local gc_groups_ok = true
  for _, token in ipairs({ "Cursor", "InkstoneCursorVisual", "InkstoneCursorCommand", "InkstoneCursorInsert", "InkstoneCursorReplace", "TermCursor", "o:hor20-InkstoneCursorCommand" }) do
    if not reduced_gc:find(token, 1, true) or not vim.o.guicursor:find(token, 1, true) then
      gc_groups_ok = false
    end
  end
  assert_ok(reduced_gc:find("blinkon", 1, true) == nil
    and vim.o.guicursor:find("blinkwait300%-blinkoff450%-blinkon450", 1, false) ~= nil
    and gc_groups_ok
    and reduced_frame == "*",
    "guicursor keeps mode highlight groups in both default/reduced_motion modes and spinner_frame returns '*' (#141)")
end

-- Check vim.v.errmsg
assert_ok(vim.v.errmsg == "", "no unhandled Vim errmsg (got '" .. vim.v.errmsg .. "')")

vim.fn.delete(tmp_test_dir, "rf")
print(string.format("SUMMARY: %d failure(s)", #failures))
if #failures > 0 then
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
