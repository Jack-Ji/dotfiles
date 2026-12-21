-- Session manager replacing vsession, storing files in stdpath("state")/sessions.
local platform = require("inkstone.core.platform")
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
    vim.fn.mkdir(dir, "p", 0x1ed)
  end
  return dir
end

local function sanitize(name)
  return (name:gsub("[^%w%._%-]", "_"))
end

function M.cwd_session_name(cwd_override)
  local cwd = cwd_override or vim.fn.getcwd()
  return sanitize(cwd:gsub("[/\\:]+", "__"))
end

local function session_path(name)
  return platform.join(session_dir(), sanitize(name) .. ".vim")
end

function M.list()
  local dir = session_dir()
  local files = vim.fn.glob(dir .. "/*.vim", false, true)
  local names = {}
  for _, path in ipairs(files) do
    names[#names + 1] = vim.fn.fnamemodify(path, ":t:r")
  end
  table.sort(names)
  return names
end

local function close_utility_windows()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if side_fts[ft] then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
end

function M.save(name)
  if not name or name == "" then
    name = M.cwd_session_name()
  end
  close_utility_windows()
  local path = session_path(name)
  local old_opts = vim.o.sessionoptions
  vim.o.sessionoptions = "buffers,curdir,folds,help,tabpages,winsize,winpos"
  vim.cmd("mksession! " .. vim.fn.fnameescape(path))
  vim.o.sessionoptions = old_opts
  vim.notify("Session saved: " .. name, vim.log.levels.INFO)
  return path
end

function M.load(name)
  if not name or name == "" then
    name = M.cwd_session_name()
  end
  local path = session_path(name)
  if vim.fn.filereadable(path) == 0 then
    vim.notify("Session not found: " .. name, vim.log.levels.WARN)
    return false
  end
  vim.cmd("silent! %bdelete")
  vim.cmd("source " .. vim.fn.fnameescape(path))
  vim.notify("Session loaded: " .. name, vim.log.levels.INFO)
  return true
end

function M.delete(name)
  if not name or name == "" then
    return false
  end
  local path = session_path(name)
  if vim.fn.filereadable(path) == 1 then
    vim.fn.delete(path)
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

function M.setup()
  vim.api.nvim_create_user_command("SessionSave", function(args)
    M.save(args.args ~= "" and args.args or nil)
  end, { nargs = "?", desc = "Save current session" })

  vim.api.nvim_create_user_command("SessionLoad", function(args)
    if args.args ~= "" then
      M.load(args.args)
    else
      pick_session("Load session", M.load)
    end
  end, { nargs = "?", complete = function() return M.list() end, desc = "Load a saved session" })

  vim.api.nvim_create_user_command("SessionRestore", function()
    M.load(M.cwd_session_name())
  end, { desc = "Restore session for current directory" })

  vim.api.nvim_create_user_command("SessionDelete", function(args)
    if args.args ~= "" then
      M.delete(args.args)
    else
      pick_session("Delete session", M.delete)
    end
  end, { nargs = "?", complete = function() return M.list() end, desc = "Delete a saved session" })

  vim.keymap.set("n", "<leader>ss", function() M.save() end, { desc = "Session: save cwd session" })
  vim.keymap.set("n", "<leader>sl", function() pick_session("Load session", M.load) end, { desc = "Session: load" })
  vim.keymap.set("n", "<leader>sr", function() M.load(M.cwd_session_name()) end, { desc = "Session: restore cwd" })
  vim.keymap.set("n", "<leader>sd", function() pick_session("Delete session", M.delete) end, { desc = "Session: delete" })
end

return M
