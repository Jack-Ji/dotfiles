-- Dual-mode file explorer:
--   1) Dedicated left-side Project Explorer (<leader>e / <leader>E, filetype: inkstone_explorer)
--   2) In-window directory tree browser for any split (nvim <dir> / :e <dir> / :vsplit <dir>, filetype: inkstone_dir)
local platform = require("inkstone.core.platform")
local files = require("inkstone.core.file")
local M = {}

local ns = vim.api.nvim_create_namespace("InkstoneExplorer")

-- Persist live sidebar handle and tree state across :InkstoneReload.
_G._inkstone_explorer_state = _G._inkstone_explorer_state or {
  buf = nil,
  win = nil,
  root = nil,
  expanded = {},
  entries = {},
  show_hidden = false,
  git_status = {},
  git_root = nil,
  width = 32,
  is_inline = false,
}
local sidebar_state = _G._inkstone_explorer_state

local dir_views = {} -- bufnr -> inline directory view table
local hijacking = false

local function view_win(view)
  if not view.is_inline then
    return sidebar_state.win
  end
  if view.buf and vim.api.nvim_buf_is_valid(view.buf) then
    if vim.api.nvim_get_current_buf() == view.buf then return vim.api.nvim_get_current_win() end
    local w = vim.fn.bufwinid(view.buf)
    if w ~= -1 and vim.api.nvim_win_is_valid(w) then
      return w
    end
  end
  return vim.api.nvim_get_current_win()
end

local function fetch_git_status(view, cb)
  local root = view.root
  local request = {}
  view.git_request = request
  local function current() return view.git_request == request and view.root == root end
  if not root or vim.fn.executable("git") == 0 then
    view.git_status = {}
    view.git_root = nil
    if cb then cb() end
    return
  end
  vim.system({ "git", "-C", root, "rev-parse", "--show-toplevel" }, { text = true, timeout = 5000 }, function(res)
    if not current() then return end
    if res.code ~= 0 then
      view.git_status = {}
      view.git_root = nil
      if cb then vim.schedule(cb) end
      return
    end
    local git_root = platform.normalize(vim.trim(res.stdout or ""))
    view.git_root = git_root
    vim.system({ "git", "-C", git_root, "status", "--porcelain", "-z" }, { timeout = 10000 }, function(res2)
      if not current() then return end
      local map = {}
      if res2.code == 0 and res2.stdout then
        for code, rel in platform.git_status_entries(res2.stdout) do
          local full = platform.path_key(platform.join(git_root, rel))
          local badge = "M"
          if code:find("?", 1, true) then
            badge = "?"
          elseif code:find("A", 1, true) then
            badge = "A"
          elseif code:find("D", 1, true) then
            badge = "D"
          end
          map[full] = badge
        end
      end
      view.git_status = map
      if cb then vim.schedule(cb) end
    end)
  end)
end

local function collect_dir(view, dir, depth, out)
  local dirs, files = {}, {}
  local iter = vim.fs.dir(dir)
  if iter then
    for name, ftype in iter do
      if view.show_hidden or name:sub(1, 1) ~= "." then
        local full = platform.join(dir, name)
        if ftype == "directory" then
          dirs[#dirs + 1] = { name = name, path = full, is_dir = true, depth = depth, parent = dir }
        else
          files[#files + 1] = { name = name, path = full, is_dir = false, depth = depth, parent = dir }
        end
      end
    end
  end
  table.sort(dirs, function(a, b) return a.name:lower() < b.name:lower() end)
  table.sort(files, function(a, b) return a.name:lower() < b.name:lower() end)

  for _, d in ipairs(dirs) do
    out[#out + 1] = d
    if view.expanded[d.path] then
      collect_dir(view, d.path, depth + 1, out)
    end
  end
  for _, f in ipairs(files) do
    out[#out + 1] = f
  end
end

local function render_view(view)
  if not view.buf or not vim.api.nvim_buf_is_valid(view.buf) then
    return
  end
  local entries = {}
  if view.root then
    local parent = platform.parent_dir(view.root)
    if parent then
      entries[1] = { name = "..", path = parent, is_dir = true, is_parent = true, depth = 0 }
    end
    collect_dir(view, view.root, 0, entries)
  end
  view.entries = entries

  local root_label = view.root and vim.fn.fnamemodify(view.root, ":~") or ""
  local lines = { " " .. root_label .. (view.show_hidden and " [.*]" or "") }
  local highlights = {}

  for _, e in ipairs(entries) do
    local line
    local lidx = #lines
    if e.is_parent then
      line = " ../  返回上级目录  [-]"
      highlights[#highlights + 1] = { lidx, "InkstoneExplorerDir", 1, 4 }
      highlights[#highlights + 1] = { lidx, "InkstoneFeedbackMuted", 6, #line }
    else
      local indent = string.rep("  ", e.depth)
      local icon = e.is_dir and (view.expanded[e.path] and "▾ " or "▸ ") or "  "
      local suffix = e.is_dir and "/" or ""
      local badge = view.git_status[platform.path_key(e.path)]
      local badge_str = badge and (" [" .. badge .. "]") or ""
      line = " " .. indent .. icon .. e.name .. suffix .. badge_str

      if e.is_dir then
        highlights[#highlights + 1] = { lidx, "InkstoneExplorerDir", 0, #line }
      elseif badge then
        local hl = "InkstoneExplorerGitModified"
        if badge == "A" then
          hl = "InkstoneExplorerGitAdded"
        elseif badge == "?" then
          hl = "InkstoneExplorerGitUntracked"
        elseif badge == "D" then
          hl = "InkstoneGitDelete"
        end
        highlights[#highlights + 1] = { lidx, hl, #line - #badge_str, #line }
      end
    end
    lines[#lines + 1] = line
  end

  vim.bo[view.buf].modifiable = true
  vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, lines)
  vim.bo[view.buf].modifiable = false

  local ui = require("inkstone.plugins.ui")
  vim.api.nvim_buf_clear_namespace(view.buf, ns, 0, -1)
  ui.add_hl(view.buf, ns, "Title", 0, 0, -1)
  for _, h in ipairs(highlights) do
    ui.add_hl(view.buf, ns, h[2], h[1], h[3], h[4])
  end
end

local function refresh_view(view)
  render_view(view)
  fetch_git_status(view, function()
    if view.buf and vim.api.nvim_buf_is_valid(view.buf) then
      render_view(view)
    end
  end)
end

local function current_entry(view)
  local win = view_win(view)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  if row <= 1 then
    return nil
  end
  return view.entries[row - 1]
end

local function find_target_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if win ~= sidebar_state.win and ft ~= "inkstone_outline" and vim.bo[buf].buftype == "" then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" then
        return win
      end
    end
  end
  return nil
end

local function change_root(view, root)
  if not root or root == view.root then return end
  view.root = root
  view.git_status, view.git_root = {}, nil
  refresh_view(view)
  local win = view_win(view)
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_win_set_cursor(win, { math.min(2, #view.entries + 1), 0 })
  end
end

local function open_entry(view, split_cmd)
  local e = current_entry(view)
  if not e then
    return
  end
  local win = view_win(view)
  if e.is_parent then
    change_root(view, e.path)
    return
  end
  if e.is_dir then
    view.expanded[e.path] = not view.expanded[e.path]
    render_view(view)
    return
  end

  if view.is_inline then
    if win and vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_set_current_win(win)
    end
    if split_cmd then
      vim.cmd(split_cmd)
    end
    vim.cmd("edit " .. vim.fn.fnameescape(e.path))
    return
  end

  local target = find_target_win()
  if target then
    vim.api.nvim_set_current_win(target)
  else
    vim.cmd("rightbelow vsplit")
  end
  if split_cmd then
    vim.cmd(split_cmd)
  end
  local cur_name = vim.api.nvim_buf_get_name(0)
  local same_buf = (not split_cmd)
    and cur_name ~= ""
    and platform.path_key(e.path) == platform.path_key(cur_name)
  if not same_buf then
    vim.cmd("edit " .. vim.fn.fnameescape(e.path))
  end
end

local function collapse_or_parent(view)
  local e = current_entry(view)
  if not e then
    return
  end
  local win = view_win(view)
  if e.is_parent then
    return
  end
  if e.is_dir and view.expanded[e.path] then
    view.expanded[e.path] = nil
    render_view(view)
    return
  end
  if e.parent and e.parent ~= view.root then
    view.expanded[e.parent] = nil
    render_view(view)
    for i, item in ipairs(view.entries) do
      if item.path == e.parent then
        if win and vim.api.nvim_win_is_valid(win) then
          pcall(vim.api.nvim_win_set_cursor, win, { i + 1, 0 })
        end
        break
      end
    end
  end
end

local function guard_entry(view, entry)
  local win = view_win(view)
  local limit = 1024 * 1024
  local rev, kind = files.revision(entry.path, limit)
  return function()
    local selected = current_entry(view)
    if not rev or rev == "missing" or entry.is_dir ~= (kind == "directory")
      or not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= view.buf
      or not selected or selected.path ~= entry.path or files.revision(entry.path, limit) ~= rev then
      vim.notify("Selection changed, refresh and retry: " .. entry.path, vim.log.levels.WARN)
      return false
    end
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified and vim.bo[b].buftype == "" then
        local path = vim.api.nvim_buf_get_name(b)
        local rel = platform.relative_to(path, entry.path)
        if rel == "" or (entry.is_dir and rel) then
          vim.notify("Save modified buffer first: " .. path, vim.log.levels.WARN)
          return false
        end
      end
    end
    return true
  end
end

local function valid_name(name)
  local path = name:gsub("\\", "/")
  if path:match("^/") or path:match("^%a:") or ("/" .. path .. "/"):find("/../", 1, true) then
    vim.notify("请输入相对路径，不能包含上级目录: " .. name, vim.log.levels.WARN)
    return false
  end
  return true
end

local function create_item(view)
  local e = current_entry(view)
  local root, win = view.root, view_win(view)
  local base = e and not e.is_parent and (e.is_dir and e.path or e.parent) or root
  local rev = files.revision(base)
  vim.ui.input({ prompt = "Create (trailing / for dir)" }, function(name)
    if not name or name == "" or not valid_name(name) then return end
    local target = platform.join(base, (name:gsub("/+$", "")))
    local directory = name:sub(-1) == "/"
    require("inkstone.plugins.ui").confirm("创建 " .. target .. "？", { confirm_label = "确认创建" }, function(yes)
      if not yes or view.root ~= root or not vim.api.nvim_win_is_valid(win)
        or vim.api.nvim_win_get_buf(win) ~= view.buf then return end
      if not rev or rev == "missing" or files.revision(base) ~= rev then
        vim.notify("Directory changed, refresh and retry: " .. base, vim.log.levels.WARN)
        return
      end
      local ok, err = pcall(function()
        if vim.uv.fs_lstat(target) then error("Destination exists: " .. target) end
        vim.fs.mkdir(vim.fs.dirname(target), { parents = true, mode = 0x1ed })
        if directory then assert(vim.uv.fs_mkdir(target, 0x1ed))
        else assert(files.create_lines(target, {})) end
      end)
      if not ok then vim.notify("Create failed: " .. tostring(err), vim.log.levels.ERROR); return end
      view.expanded[base] = true
      refresh_view(view)
    end)
  end)
end

local function destination_open(dst)
  local key = platform.path_key(dst)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and platform.path_key(vim.api.nvim_buf_get_name(b)) == key then return true end
  end
  return false
end

local function rename_entry(src, dst)
  local uv = vim.uv
  local original, why = uv.fs_lstat(src)
  if not original then return nil, why end
  if original.type ~= "file" then return uv.fs_rename(src, dst) end
  -- A hard link publishes the same file without replacing a concurrent creator.
  local linked, err = uv.fs_link(src, dst)
  if not linked then return nil, err end
  local function same(path)
    local st = uv.fs_lstat(path)
    return st and st.dev == original.dev and st.ino == original.ino and st.type == "file"
  end
  if not same(src) or not same(dst) then return nil, "请核对 " .. src .. " 和 " .. dst end
  local removed, reason = uv.fs_unlink(src)
  if removed then return true end
  if not same(src) or not same(dst) or not uv.fs_unlink(dst) then
    return nil, "回滚失败，请核对 " .. src .. " 和 " .. dst
  end
  return nil, reason
end

local function rename_item(view)
  local e = current_entry(view)
  if not e or e.is_parent then return end
  local valid = guard_entry(view, e)
  vim.ui.input({ prompt = "Rename to", default = e.name }, function(new_name)
    if not new_name or new_name == "" or new_name == e.name or not valid_name(new_name) then return end
    local dst = platform.join(e.parent, new_name)
    require("inkstone.plugins.ui").confirm("重命名 " .. e.name .. " 为 " .. new_name .. "？", {
      confirm_label = "确认重命名",
    }, function(yes)
      if not yes or not valid() then return end
      if files.revision(dst) ~= "missing" or destination_open(dst) then
        vim.notify("Destination exists: " .. dst, vim.log.levels.WARN)
        return
      end
      local ok, err = rename_entry(e.path, dst)
      if not ok then vim.notify("Rename failed: " .. tostring(err), vim.log.levels.ERROR) end
      refresh_view(view)
    end)
  end)
end

local function delete_item(view)
  local e = current_entry(view)
  if not e or e.is_parent then return end
  local valid = guard_entry(view, e)
  local kind = e.is_dir and "目录及其内容" or "文件"
  require("inkstone.plugins.ui").confirm(string.format("永久删除%s '%s'？（不可撤销）", kind, e.name), {
    confirm_label = "确认删除",
    cancel_msg = "[Explorer] 已取消删除",
    danger = true,
  }, function(confirmed)
    if not confirmed or not valid() then return end
    if vim.fn.delete(e.path, e.is_dir and "rf" or "") ~= 0 then
      vim.notify("Delete failed: " .. e.path, vim.log.levels.ERROR)
    else
      vim.notify("[Explorer] 已删除 " .. e.path, vim.log.levels.INFO)
    end
    refresh_view(view)
  end)
end

local function close_view(view)
  if not view.is_inline then
    M.close()
    return
  end
  local win = view_win(view)
  if #vim.api.nvim_tabpage_list_wins(0) > 1 and win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
    return
  end
  local alt = vim.fn.bufnr("#")
  if alt > 0 and alt ~= view.buf and vim.api.nvim_buf_is_valid(alt) and vim.bo[alt].buflisted then
    pcall(vim.api.nvim_set_current_buf, alt)
  else
    vim.cmd("enew")
  end
end

local function setup_keymaps(buf, view)
  local o = { buf = buf, silent = true, nowait = true }
  local map = vim.keymap.set
  map("n", "<CR>", function() open_entry(view, nil) end, o)
  map("n", "l", function() open_entry(view, nil) end, o)
  map("n", "o", function() open_entry(view, nil) end, o)
  map("n", "s", function() open_entry(view, "split") end, o)
  map("n", "v", function() open_entry(view, "vsplit") end, o)
  map("n", "h", function() collapse_or_parent(view) end, o)
  map("n", "<BS>", function() collapse_or_parent(view) end, o)
  map("n", "-", function() change_root(view, platform.parent_dir(view.root)) end, o)
  map("n", "g<CR>", function()
    local e = current_entry(view)
    if e and e.is_dir then change_root(view, e.path) end
  end, o)
  map("n", ".", function()
    view.show_hidden = not view.show_hidden
    render_view(view)
  end, o)
  map("n", "a", function() create_item(view) end, o)
  map("n", "r", function() rename_item(view) end, o)
  map("n", "d", function() delete_item(view) end, o)
  map("n", "y", function()
    local e = current_entry(view)
    if e and not e.is_parent then
      local rel = vim.fn.fnamemodify(e.path, ":.")
      pcall(vim.fn.setreg, "+", rel)
      pcall(vim.fn.setreg, '"', rel)
      vim.notify("Copied: " .. rel, vim.log.levels.INFO)
    end
  end, o)
  map("n", "R", function() refresh_view(view) end, o)
  map("n", "q", function() close_view(view) end, o)
end

function M.refresh()
  refresh_view(sidebar_state)
end

function M.is_open()
  return sidebar_state.win ~= nil and vim.api.nvim_win_is_valid(sidebar_state.win)
end

function M.close()
  sidebar_state.git_request = nil
  if sidebar_state.win and vim.api.nvim_win_is_valid(sidebar_state.win) then
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui and type(ui.close_sidebar_win) == "function" then
      ui.close_sidebar_win(sidebar_state.win)
    else
      pcall(vim.api.nvim_win_close, sidebar_state.win, true)
    end
  end
  sidebar_state.win = nil
end

function M.open(root, opts)
  opts = opts or {}
  local focus = opts.focus == true
  local prev_win = vim.api.nvim_get_current_win()
  local root_changed = false

  if root then
    local norm_root = platform.normalize(vim.fn.fnamemodify(root, ":p"))
    if norm_root ~= sidebar_state.root then
      root_changed = true
    end
    sidebar_state.root = norm_root
  elseif not sidebar_state.root then
    sidebar_state.root = platform.normalize(vim.fn.getcwd())
    root_changed = true
  end

  if M.is_open() then
    if focus then
      vim.api.nvim_set_current_win(sidebar_state.win)
    end
    M.refresh()
    if root_changed and sidebar_state.win and vim.api.nvim_win_is_valid(sidebar_state.win) then
      pcall(vim.api.nvim_win_set_cursor, sidebar_state.win, { math.min(2, #sidebar_state.entries + 1), 0 })
    end
    return
  end

  if not sidebar_state.buf or not vim.api.nvim_buf_is_valid(sidebar_state.buf) then
    sidebar_state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[sidebar_state.buf].filetype = "inkstone_explorer"
    vim.bo[sidebar_state.buf].buftype = "nofile"
    vim.bo[sidebar_state.buf].bufhidden = "hide"
    vim.bo[sidebar_state.buf].swapfile = false
    vim.bo[sidebar_state.buf].buflisted = false
    setup_keymaps(sidebar_state.buf, sidebar_state)
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui and type(ui.attach_panel_scroll) == "function" then
      ui.attach_panel_scroll(sidebar_state.buf)
    end
  end

  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local pre_snap = (ok_ui and type(ui.snapshot_fixed_widths) == "function") and ui.snapshot_fixed_widths() or nil
  vim.cmd("topleft vertical " .. sidebar_state.width .. "split")
  sidebar_state.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(sidebar_state.win, sidebar_state.buf)
  vim.wo[sidebar_state.win].number = false
  vim.wo[sidebar_state.win].relativenumber = false
  vim.wo[sidebar_state.win].signcolumn = "no"
  vim.wo[sidebar_state.win].cursorline = true
  vim.wo[sidebar_state.win].wrap = false
  vim.wo[sidebar_state.win].winfixwidth = true
  vim.wo[sidebar_state.win].winbar = " Explorer"
  vim.wo[sidebar_state.win].winhighlight = "Normal:InkstoneSidebar,NormalNC:InkstoneSidebar,WinBar:InkstoneSidebarWinBar,WinBarNC:InkstoneSidebarWinBarNC"

  M.refresh()
  if root_changed and sidebar_state.win and vim.api.nvim_win_is_valid(sidebar_state.win) then
    pcall(vim.api.nvim_win_set_cursor, sidebar_state.win, { math.min(2, #sidebar_state.entries + 1), 0 })
  end
  if not focus and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
  if ok_ui and type(ui.register_sidebar_win) == "function" then
    ui.register_sidebar_win(sidebar_state.win, pre_snap, sidebar_state.width)
  end
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

function M.reveal()
  local file = platform.normalize(vim.api.nvim_buf_get_name(0))
  if file == "" then
    M.open()
    return
  end
  local cwd = platform.normalize(vim.fn.getcwd())
  local file_key = platform.path_key(file)
  if platform.relative_to(file, cwd) then
    sidebar_state.root = cwd
  else
    sidebar_state.root = platform.normalize(vim.fn.fnamemodify(file, ":h"))
  end
  local dir = platform.normalize(vim.fn.fnamemodify(file, ":h"))
  while dir and #dir >= #sidebar_state.root do
    sidebar_state.expanded[dir] = true
    local parent = platform.normalize(vim.fn.fnamemodify(dir, ":h"))
    if parent == dir then break end
    dir = parent
  end
  M.open(sidebar_state.root, { focus = false })
  for i, item in ipairs(sidebar_state.entries) do
    if platform.path_key(item.path) == file_key then
      pcall(vim.api.nvim_win_set_cursor, sidebar_state.win, { i + 1, 0 })
      vim.api.nvim_win_call(sidebar_state.win, function()
        vim.cmd("normal! zz")
      end)
      break
    end
  end
end

--- Open an interactive directory tree directly inside target_win (no forced left sidebar).
---@param dir string
---@param target_win integer|nil
---@param raw_buf integer|nil
function M.open_dir_in_win(dir, target_win, raw_buf)
  local norm_dir = platform.normalize(vim.fn.fnamemodify(dir, ":p"))
  target_win = (target_win and vim.api.nvim_win_is_valid(target_win)) and target_win or vim.api.nvim_get_current_win()

  local buf = vim.api.nvim_create_buf(false, true)
  local view = {
    buf = buf,
    root = norm_dir,
    expanded = {},
    entries = {},
    show_hidden = false,
    git_status = {},
    git_root = nil,
    is_inline = true,
  }
  dir_views[buf] = view

  vim.bo[buf].filetype = "inkstone_dir"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  setup_keymaps(buf, view)
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui and type(ui.attach_panel_scroll) == "function" then
    ui.attach_panel_scroll(buf)
  end

  vim.api.nvim_create_autocmd("BufWipeout", {
    buf = buf,
    once = true,
    callback = function()
      view.git_request = nil
      dir_views[buf] = nil
    end,
  })

  vim.api.nvim_win_set_buf(target_win, buf)
  vim.wo[target_win].number = false
  vim.wo[target_win].relativenumber = false
  vim.wo[target_win].signcolumn = "no"
  vim.wo[target_win].cursorline = true
  vim.wo[target_win].wrap = false

  if raw_buf and vim.api.nvim_buf_is_valid(raw_buf) and #vim.fn.win_findbuf(raw_buf) == 0 then
    pcall(vim.api.nvim_buf_delete, raw_buf, {})
  end

  refresh_view(view)
  pcall(vim.api.nvim_win_set_cursor, target_win, { math.min(2, #view.entries + 1), 0 })
  return buf
end

local function queue_directory(win)
  if hijacking or not vim.api.nvim_win_is_valid(win) then return end
  local buf = vim.api.nvim_win_get_buf(win)
  local bt = vim.bo[buf].buftype
  -- A running Neovim may already have a native listing when Inkstone is reloaded.
  if bt ~= "" and not (bt == "nowrite" and vim.b[buf].nvim_dir) then return end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.fn.isdirectory(name) ~= 1 then return end
  vim.schedule(function()
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf
      or vim.api.nvim_buf_get_name(buf) ~= name or vim.bo[buf].modified then
      return
    end
    hijacking = true
    local ok, err = pcall(M.open_dir_in_win, name, win, buf)
    hijacking = false
    if not ok then
      vim.notify("Explorer failed to open directory: " .. tostring(err), vim.log.levels.ERROR)
    end
  end)
end

local function open_visible_directories()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    queue_directory(win)
  end
end

function M.setup()
  -- Neovim 0.13's dir.lua runs independently of netrw and claims directories
  -- synchronously, before the scheduled Inkstone view can replace the buffer.
  vim.g.loaded_nvim_dir_plugin = true
  if vim.v.vim_did_enter == 1 then
    pcall(vim.api.nvim_clear_autocmds, { group = "nvim.dir" })
    open_visible_directories()
  end
  if sidebar_state.buf and vim.api.nvim_buf_is_valid(sidebar_state.buf) then
    sidebar_state.git_request = nil
    setup_keymaps(sidebar_state.buf, sidebar_state)
    if not M.is_open() then
      local bw = vim.fn.bufwinid(sidebar_state.buf)
      if bw and bw ~= -1 and vim.api.nvim_win_is_valid(bw) then
        sidebar_state.win = bw
      end
    end
    if M.is_open() then render_view(sidebar_state) end
  end
  local group = vim.api.nvim_create_augroup("InkstoneExplorer", { clear = true })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function()
      queue_directory(vim.api.nvim_get_current_win())
    end,
  })
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    once = true,
    callback = open_visible_directories,
  })

  vim.keymap.set("n", "<leader>e", M.toggle, { desc = "Explorer: toggle project sidebar" })
  vim.keymap.set("n", "<leader>E", M.reveal, { desc = "Explorer: reveal current file" })
end

M._state = function() return sidebar_state end
M._dir_view = function(buf) return dir_views[buf or vim.api.nvim_get_current_buf()] end

return M
