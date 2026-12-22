local tests_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local nvim_root = vim.fn.fnamemodify(tests_dir, ":h")
local tmp_test_dir = vim.fn.tempname()
vim.fn.mkdir(tmp_test_dir, "p", 0x1ed)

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
local smode = vim.fn.getfperm(sdir)
assert_ok(smode == "rwxr-xr-x", "session dir mode is 0755 (got " .. smode .. ")")
assert_ok(session.delete(sname), "session deleted")
assert_ok(not vim.tbl_contains(session.list(), sname), "session removed from list()")

-- 10. Completion buffer-word fallback & editing.smart_cr
local completion = require("inkstone.plugins.completion")
local cbuf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(cbuf, 0, -1, false, { "local helloWorld = 123", "local helperFn = true" })
local citems = completion._collect_buffer_words("hel", cbuf)
assert_ok(#citems == 2, "completion._collect_buffer_words found 2 matches (got " .. #citems .. ")")
vim.api.nvim_buf_delete(cbuf, { force = true })

local editing = require("inkstone.plugins.editing")
assert_ok(type(editing.smart_cr()) == "string", "editing.smart_cr() returned string")

-- 11. LSP registry, :LspInfo, and real clangd attach
local lsp = require("inkstone.plugins.lsp")
assert_ok(lsp.servers.gopls ~= nil and lsp.servers.clangd ~= nil and lsp.servers.ols ~= nil and lsp.servers.goose ~= nil, "lsp.servers registry populated")
vim.cmd("LspInfo")
local lspinfo_ok = false
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "lspinfo" then
    lspinfo_ok = true
    vim.api.nvim_win_close(w, true)
  end
end
assert_ok(lspinfo_ok, ":LspInfo opened and closed cleanly")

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
  c.stop()
end
vim.wait(300, function() return #vim.lsp.get_clients() == 0 end, 20)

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
local help_joined = table.concat(help_wide.lines, "\n")
assert_ok(help_joined:find("<leader>aC", 1, true) == nil
  and help_joined:find("<leader>aN", 1, true) == nil
  and help_joined:find("<leader>aS", 1, true) == nil,
  "cheat sheet omits removed <leader>aC/aN/aS keymaps")
assert_ok(vim.fn.maparg("<Space>aC", "n") == ""
  and vim.fn.maparg("<Space>aN", "n") == ""
  and vim.fn.maparg("<Space>aS", "n") == "",
  "redundant <leader>aC/aN/aS keymaps are unmapped")
ui.show_keymaps_help()
local help_win = vim.api.nvim_get_current_win()
assert_ok(vim.bo[vim.api.nvim_win_get_buf(help_win)].filetype == "inkstone_help", "show_keymaps_help opened float")
vim.api.nvim_win_close(help_win, true)

-- 14. In-window directory tree (:vsplit <dir>) opens inside that split without forcing left sidebar
local exp = require("inkstone.plugins.explorer")
local tmp_dir = vim.fn.tempname()
vim.fn.mkdir(tmp_dir .. "/sub", "p", 0x1ed)
local sample_file = tmp_dir .. "/hello.txt"
vim.fn.writefile({ "hello from dir" }, sample_file)
vim.fn.writefile({ "nested" }, tmp_dir .. "/sub/nested.txt")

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

local dir_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false)
local parent_row, sub_row, hello_row = nil, nil, nil
for i, l in ipairs(dir_lines) do
  if l:find("../", 1, true) then parent_row = i end
  if l:find("sub/", 1, true) then sub_row = i end
  if l:find("hello.txt", 1, true) then hello_row = i end
end
assert_ok(parent_row ~= nil and sub_row ~= nil and hello_row ~= nil,
  "inline dir view lists ../, sub/, and hello.txt")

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
vim.fn.delete(tmp_dir, "rf")

-- Check vim.v.errmsg
assert_ok(vim.v.errmsg == "", "no unhandled Vim errmsg (got '" .. vim.v.errmsg .. "')")

vim.fn.delete(tmp_test_dir, "rf")
print(string.format("SUMMARY: %d failure(s)", #failures))
if #failures > 0 then
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
