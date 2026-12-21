-- Side-panel file explorer replacing nerdtree with async git status overlay.
local platform = require("inkstone.core.platform")
local M = {}

local ns = vim.api.nvim_create_namespace("InkstoneExplorer")

local state = {
  buf = nil,
  win = nil,
  root = nil,
  expanded = {},
  entries = {},
  show_hidden = false,
  git_status = {},
  git_root = nil,
  width = 32,
}

local function fetch_git_status(cb)
  local root = state.root
  if not root or vim.fn.executable("git") == 0 then
    state.git_status = {}
    state.git_root = nil
    if cb then cb() end
    return
  end
  vim.system({ "git", "-C", root, "rev-parse", "--show-toplevel" }, { text = true }, function(res)
    if res.code ~= 0 then
      state.git_status = {}
      state.git_root = nil
      if cb then vim.schedule(cb) end
      return
    end
    local git_root = platform.normalize(vim.trim(res.stdout or ""))
    state.git_root = git_root
    vim.system({ "git", "-C", git_root, "status", "--porcelain" }, { text = true }, function(res2)
      local map = {}
      if res2.code == 0 and res2.stdout then
        for line in res2.stdout:gmatch("[^\r\n]+") do
          local code = line:sub(1, 2)
          local rel = line:sub(4)
          -- Handle renames "old -> new"
          local renamed = rel:match(" %-%> (.+)$")
          if renamed then rel = renamed end
          rel = rel:gsub('^"(.*)"$', "%1")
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
      state.git_status = map
      if cb then vim.schedule(cb) end
    end)
  end)
end

local function collect_dir(dir, depth, out)
  local dirs, files = {}, {}
  local iter = vim.fs.dir(dir)
  if iter then
    for name, ftype in iter do
      if state.show_hidden or name:sub(1, 1) ~= "." then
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
    if state.expanded[d.path] then
      collect_dir(d.path, depth + 1, out)
    end
  end
  for _, f in ipairs(files) do
    out[#out + 1] = f
  end
end

local function render()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  local entries = {}
  if state.root then
    collect_dir(state.root, 0, entries)
  end
  state.entries = entries

  local root_label = state.root and vim.fn.fnamemodify(state.root, ":~") or ""
  local lines = { " " .. root_label .. (state.show_hidden and " [.*]" or "") }
  local highlights = {}

  for _, e in ipairs(entries) do
    local indent = string.rep("  ", e.depth)
    local icon = e.is_dir and (state.expanded[e.path] and "▾ " or "▸ ") or "  "
    local suffix = e.is_dir and "/" or ""
    local badge = state.git_status[platform.path_key(e.path)]
    local badge_str = badge and (" [" .. badge .. "]") or ""
    local line = " " .. indent .. icon .. e.name .. suffix .. badge_str
    local lidx = #lines
    lines[#lines + 1] = line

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

  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(state.buf, ns, "Title", 0, 0, -1)
  for _, h in ipairs(highlights) do
    vim.api.nvim_buf_add_highlight(state.buf, ns, h[2], h[1], h[3], h[4])
  end
end

local function current_entry()
  if not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(state.win)[1]
  if row <= 1 then
    return nil
  end
  return state.entries[row - 1]
end

local function find_target_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if win ~= state.win and ft ~= "inkstone_outline" then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" then
        return win
      end
    end
  end
  return nil
end

local function open_entry(split_cmd)
  local e = current_entry()
  if not e then
    return
  end
  if e.is_dir then
    state.expanded[e.path] = not state.expanded[e.path]
    render()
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

local function collapse_or_parent()
  local e = current_entry()
  if not e then
    return
  end
  if e.is_dir and state.expanded[e.path] then
    state.expanded[e.path] = nil
    render()
    return
  end
  if e.parent and e.parent ~= state.root then
    state.expanded[e.parent] = nil
    render()
    for i, item in ipairs(state.entries) do
      if item.path == e.parent then
        pcall(vim.api.nvim_win_set_cursor, state.win, { i + 1, 0 })
        break
      end
    end
  end
end

local function create_item()
  local e = current_entry()
  local base = state.root
  if e then
    base = e.is_dir and e.path or e.parent
  end
  vim.ui.input({ prompt = "Create (trailing / for dir)" }, function(name)
    if not name or name == "" then
      return
    end
    local target = platform.join(base, name)
    if name:sub(-1) == "/" then
      vim.fn.mkdir(target, "p", 0x1ed)
    else
      vim.fn.mkdir(vim.fn.fnamemodify(target, ":h"), "p", 0x1ed)
      local f = io.open(target, "a")
      if f then f:close() end
    end
    state.expanded[base] = true
    M.refresh()
  end)
end

local function rename_item()
  local e = current_entry()
  if not e then return end
  vim.ui.input({ prompt = "Rename to", default = e.name }, function(new_name)
    if not new_name or new_name == "" or new_name == e.name then
      return
    end
    local dst = platform.join(e.parent, new_name)
    local ok, err = os.rename(e.path, dst)
    if not ok then
      vim.notify("Rename failed: " .. tostring(err), vim.log.levels.ERROR)
    end
    M.refresh()
  end)
end

local function delete_item()
  local e = current_entry()
  if not e then return end
  local choice = vim.fn.confirm("Delete " .. e.name .. "?", "&Yes\n&No", 2)
  if choice ~= 1 then
    return
  end
  vim.fn.delete(e.path, "rf")
  M.refresh()
end

local function setup_keymaps(buf)
  local o = { buffer = buf, silent = true, nowait = true }
  local map = vim.keymap.set
  map("n", "<CR>", function() open_entry(nil) end, o)
  map("n", "l", function() open_entry(nil) end, o)
  map("n", "o", function() open_entry(nil) end, o)
  map("n", "s", function() open_entry("split") end, o)
  map("n", "v", function() open_entry("vsplit") end, o)
  map("n", "h", collapse_or_parent, o)
  map("n", "<BS>", collapse_or_parent, o)
  map("n", "-", function()
    if state.root then
      local parent = vim.fn.fnamemodify(state.root, ":h")
      if parent ~= state.root then
        state.root = parent
        M.refresh()
      end
    end
  end, o)
  map("n", ".", function()
    state.show_hidden = not state.show_hidden
    render()
  end, o)
  map("n", "a", create_item, o)
  map("n", "r", rename_item, o)
  map("n", "d", delete_item, o)
  map("n", "y", function()
    local e = current_entry()
    if e then
      local rel = vim.fn.fnamemodify(e.path, ":.")
      pcall(vim.fn.setreg, "+", rel)
      pcall(vim.fn.setreg, '"', rel)
      vim.notify("Copied: " .. rel, vim.log.levels.INFO)
    end
  end, o)
  map("n", "R", function() M.refresh() end, o)
  map("n", "q", function() M.close() end, o)
end

function M.refresh()
  render()
  fetch_git_status(render)
end

function M.is_open()
  return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
  state.win = nil
end

function M.open(root, opts)
  opts = opts or {}
  local focus = opts.focus == true
  local prev_win = vim.api.nvim_get_current_win()

  if root then
    state.root = platform.normalize(root)
  elseif not state.root then
    state.root = platform.normalize(vim.fn.getcwd())
  end

  if M.is_open() then
    if focus then
      vim.api.nvim_set_current_win(state.win)
    end
    M.refresh()
    return
  end

  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.buf].filetype = "inkstone_explorer"
    vim.bo[state.buf].buftype = "nofile"
    vim.bo[state.buf].bufhidden = "hide"
    vim.bo[state.buf].swapfile = false
    vim.bo[state.buf].buflisted = false
    setup_keymaps(state.buf)
  end

  vim.cmd("topleft vertical " .. state.width .. "split")
  state.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.win, state.buf)
  vim.wo[state.win].number = false
  vim.wo[state.win].relativenumber = false
  vim.wo[state.win].signcolumn = "no"
  vim.wo[state.win].cursorline = true
  vim.wo[state.win].wrap = false
  vim.wo[state.win].winfixwidth = true
  vim.wo[state.win].winbar = " Explorer"

  M.refresh()
  if not focus and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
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
  local cwd_key = platform.path_key(cwd)
  if file_key:sub(1, #cwd_key) == cwd_key then
    state.root = cwd
  else
    state.root = platform.normalize(vim.fn.fnamemodify(file, ":h"))
  end
  local dir = platform.normalize(vim.fn.fnamemodify(file, ":h"))
  while dir and #dir >= #state.root do
    state.expanded[dir] = true
    local parent = platform.normalize(vim.fn.fnamemodify(dir, ":h"))
    if parent == dir then break end
    dir = parent
  end
  M.open(state.root, { focus = false })
  for i, item in ipairs(state.entries) do
    if platform.path_key(item.path) == file_key then
      pcall(vim.api.nvim_win_set_cursor, state.win, { i + 1, 0 })
      vim.api.nvim_win_call(state.win, function()
        vim.cmd("normal! zz")
      end)
      break
    end
  end
end

function M.setup()
  vim.api.nvim_create_user_command("Explorer", function(args)
    if args.args ~= "" then
      M.open(args.args)
    else
      M.toggle()
    end
  end, { nargs = "?", complete = "dir", desc = "Toggle file explorer" })

  vim.keymap.set("n", "<leader>e", M.toggle, { desc = "Explorer: toggle" })
  vim.keymap.set("n", "<leader>E", M.reveal, { desc = "Explorer: reveal current file" })
end

return M
