-- Session manager replacing vsession, storing files in stdpath("state")/sessions.
local platform = require("inkstone.core.platform")
local file = require("inkstone.core.file")
local M = {}

local side_fts = {
  inkstone_explorer = true,
  inkstone_outline = true,
  inkstone_git = true,
  inkstone_blame = true,
  inkstone_help = true,
}

local function session_dir()
  local dir = platform.join(vim.fn.stdpath("state"), "sessions")
  if vim.fn.isdirectory(dir) == 0 then
    vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
  end
  return dir
end

local function sanitize(name)
  return (name:gsub("[^%w%._%-]", function(c) return ("%%%02X"):format(c:byte()) end))
end

function M.cwd_session_name(cwd_override)
  local cwd = platform.path_key(cwd_override or vim.fn.getcwd())
  return (vim.fs.basename(cwd):gsub("[^%w%._%-]", "_"):sub(1, 60)) .. "-" .. vim.fn.sha256(cwd):sub(1, 20)
end

function M.kaiju_session_name(cwd_override)
  return "kaiju-" .. M.cwd_session_name(cwd_override)
end

local function session_path(name)
  return platform.join(session_dir(), sanitize(name) .. ".vim")
end

function M.list()
  local dir = session_dir()
  local names = {}
  for entry, kind in vim.fs.dir(dir) do
    local stem = entry:match("^(.+)%.vim$")
    if stem and kind == "file" then
      names[#names + 1] = stem:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    end
  end
  table.sort(names)
  return names
end

local function close_utility_windows(opts)
  opts = opts or {}
  local wins = vim.api.nvim_list_wins()
  local non_float = 0
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      non_float = non_float + 1
    end
  end
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      local is_float = vim.api.nvim_win_get_config(win).relative ~= ""
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.bo[buf].filetype
      local bt = vim.bo[buf].buftype
      if is_float and opts.close_floats then
        pcall(vim.api.nvim_win_close, win, true)
      elseif (not is_float) and non_float > 1 and (side_fts[ft] or (opts.close_terminals and bt == "terminal")) then
        if pcall(vim.api.nvim_win_close, win, true) then
          non_float = non_float - 1
        end
      end
    end
  end
end

local function has_named_file_buffer()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" and vim.api.nvim_buf_get_name(b) ~= "" then
      return true
    end
  end
  return false
end

local function session_name(name)
  return name and name ~= "" and name or M.cwd_session_name()
end

function M.save_quiet(name, opts)
  opts = opts or {}
  local path = session_path(session_name(name))
  local rev, kind = file.revision(path, true)
  if not rev or (rev ~= "missing" and kind ~= "file") then return nil, "Cannot save session: " .. path end
  close_utility_windows(opts)
  if file.revision(path, true) ~= rev then return nil, "Session changed: " .. path end
  if opts.require_named_file and not has_named_file_buffer() then
    if kind == "file" then vim.uv.fs_unlink(path) end
    return nil
  end
  local old_opts, previous = vim.o.sessionoptions, vim.v.this_session
  local ok, err = file.generate(path, rev, function(tmp)
    vim.o.sessionoptions = "buffers,curdir,folds,help,tabpages,winsize,winpos"
    vim.cmd("silent mksession! " .. vim.fn.fnameescape(tmp))
  end)
  vim.o.sessionoptions = old_opts
  vim.v.this_session = ok and path or previous
  if not ok then return nil, err end
  return path
end

function M.load_quiet(name)
  local path = session_path(session_name(name))
  local _, kind = file.revision(path)
  if kind ~= "file" or vim.fn.filereadable(path) == 0 then
    return false, "Session not readable: " .. path
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified and vim.bo[b].buftype == "" then
      return false, "Save modified buffers before loading a session."
    end
  end
  local previous = vim.v.this_session
  local ok, err = pcall(vim.cmd, "silent source " .. vim.fn.fnameescape(path))
  if not ok then vim.v.this_session = previous end
  return ok, err
end

function M.save(name)
  name = session_name(name)
  local path, err = M.save_quiet(name)
  if not path then vim.notify(tostring(err), vim.log.levels.ERROR); return nil end
  vim.notify("Session saved: " .. name, vim.log.levels.INFO)
  return path
end

function M.load(name)
  name = session_name(name)
  local ok, err = M.load_quiet(name)
  if not ok then vim.notify(tostring(err), vim.log.levels.WARN); return false end
  vim.notify("Session loaded: " .. name, vim.log.levels.INFO)
  return true
end

function M.delete(name)
  if not name or name == "" then
    return false
  end
  local path = session_path(name)
  local _, kind = file.revision(path)
  if kind == "file" then
    if not vim.uv.fs_unlink(path) then
      vim.notify("Failed to delete session: " .. path, vim.log.levels.ERROR)
      return false
    end
    vim.notify("Session deleted: " .. name, vim.log.levels.INFO)
    return true
  end
  vim.notify("Session not found: " .. name, vim.log.levels.WARN)
  return false
end

local function pick_session(prompt, cb)
  local names = M.list()
  if #names == 0 then
    vim.notify("No saved sessions found.", vim.log.levels.INFO)
    return
  end
  vim.ui.select(names, { prompt = prompt }, function(choice)
    if choice then
      cb(choice)
    end
  end)
end

local function confirm_session(action, name)
  if not name or name == "" then name = M.cwd_session_name() end
  local path, cwd = session_path(name), vim.fn.getcwd()
  local rev, kind = file.revision(path, true)
  if not rev or (rev ~= "missing" and kind ~= "file") then
    vim.notify("Cannot access session: " .. path, vim.log.levels.WARN)
    return
  end
  local exists = rev ~= "missing"
  if action ~= "save" and not exists then
    vim.notify("Session not found: " .. name, vim.log.levels.WARN)
    return
  end
  local labels = { save = exists and "覆盖" or "保存", load = "恢复", delete = "永久删除" }
  local label = labels[action]
  require("inkstone.plugins.ui").confirm(string.format("%s会话「%s」？", label, name), {
    confirm_label = "确认" .. label,
    danger = action ~= "save" or exists,
  }, function(confirmed)
    if not confirmed then return end
    if vim.fn.getcwd() ~= cwd or file.revision(path, true) ~= rev then
      vim.notify("Session or directory changed, retry: " .. path, vim.log.levels.WARN)
      return
    end
    M[action](name)
  end)
end

local function confirm_load(name) confirm_session("load", name) end
local function confirm_delete(name) confirm_session("delete", name) end

function M.setup()
  local session_subcmds = { "save", "load", "restore", "delete" }
  vim.api.nvim_create_user_command("Session", function(args)
    local raw = vim.trim(args.args or "")
    local sub, name = raw:match("^(%S+)%s*(.*)$")
    sub = sub or "load"
    name = vim.trim(name or "")
    if sub == "save" then
      confirm_session("save", name)
    elseif sub == "load" then
      if name ~= "" then
        confirm_load(name)
      else
        pick_session("Load session", confirm_load)
      end
    elseif sub == "restore" then
      confirm_load(M.cwd_session_name())
    elseif sub == "delete" then
      if name ~= "" then
        confirm_delete(name)
      else
        pick_session("Delete session", confirm_delete)
      end
    else
      vim.notify("Usage: :Session <save|load|restore|delete> [name]", vim.log.levels.WARN)
    end
  end, {
    nargs = "*",
    complete = function(arg_lead, cmd_line)
      local words = vim.split(vim.trim(cmd_line), "%s+", { trimempty = true })
      if #words <= 1 or (#words == 2 and arg_lead ~= "") then
        return vim.tbl_filter(function(s)
          return s:sub(1, #arg_lead) == arg_lead
        end, session_subcmds)
      end
      if words[2] == "load" or words[2] == "delete" then
        return vim.tbl_filter(function(s)
          return s:sub(1, #arg_lead) == arg_lead
        end, M.list())
      end
      return {}
    end,
    desc = "Manage sessions (:Session <save|load|restore|delete> [name])",
  })

  vim.keymap.set("n", "<leader>ss", function() confirm_session("save") end, { desc = "Session: save cwd session" })
  vim.keymap.set("n", "<leader>sl", function() pick_session("Load session", confirm_load) end, { desc = "Session: load" })
  vim.keymap.set("n", "<leader>sr", function() confirm_load(M.cwd_session_name()) end, { desc = "Session: restore cwd" })
  vim.keymap.set("n", "<leader>sd", function() pick_session("Delete session", confirm_delete) end, { desc = "Session: delete" })
end

return M
