-- Centralized cross-platform helpers for Linux, macOS, and Windows.
local M = {}

M.is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
M.is_mac = vim.fn.has("mac") == 1 or vim.fn.has("macunix") == 1
M.is_linux = not M.is_win and not M.is_mac

---@param path string|nil
---@param force_win boolean|nil
---@return string
function M.normalize(path, force_win)
  if not path or path == "" then
    return ""
  end
  local win = M.is_win or force_win == true
  local p = path
  if win then
    p = p:gsub("\\", "/")
  end
  p = vim.fs.normalize(p)
  if win then
    p = p:gsub("\\", "/")
  end
  -- Preserve POSIX root "/" and Windows drive root "C:/".
  if p == "/" or (win and p:match("^%a:/$")) then
    return p
  end
  p = p:gsub("/+$", "")
  if win and p:match("^%a:$") then
    p = p .. "/"
  end
  return p
end

--- Canonical comparison key (lowercased on Windows NTFS).
---@param path string|nil
---@param force_win boolean|nil
---@return string
function M.path_key(path, force_win)
  local p = M.normalize(path, force_win)
  if M.is_win or force_win == true then
    return p:lower()
  end
  return p
end

--- Parent of an absolute directory, stopping at filesystem and UNC share roots.
function M.parent_dir(dir, force_win)
  local path = M.normalize(dir, force_win)
  if path == "" or path == "/" then return nil end
  if (M.is_win or force_win) and (path:match("^%a:/$") or path:match("^//[^/]+/[^/]+$")) then
    return nil
  end
  local parent = M.normalize(vim.fs.dirname(path), force_win)
  if parent ~= "" and parent ~= path then return parent end
end

--- Join path segments cleanly using forward slashes without duplicate separators.
---@param ... string
---@return string
function M.join(...)
  if vim.fs.joinpath then
    return vim.fs.joinpath(...)
  end
  local parts = { ... }
  local out = {}
  for i, part in ipairs(parts) do
    if part and part ~= "" then
      local s = part:gsub("\\", "/")
      if i > 1 then
        s = s:gsub("^/+", "")
      end
      if i < #parts then
        s = s:gsub("/+$", "")
      end
      if s ~= "" then
        out[#out + 1] = s
      end
    end
  end
  return table.concat(out, "/")
end

--- Return POSIX forward-slash relative path from root, or nil if outside root.
---@param path string
---@param root string
---@param force_win boolean|nil
---@return string|nil
function M.relative_to(path, root, force_win)
  local norm_path = M.normalize(path, force_win)
  local norm_root = M.normalize(root, force_win)
  if norm_path == "" or norm_root == "" then
    return nil
  end
  local key_path = (M.is_win or force_win == true) and norm_path:lower() or norm_path
  local key_root = (M.is_win or force_win == true) and norm_root:lower() or norm_root

  if key_path == key_root then
    return ""
  end
  local prefix = key_root:sub(-1) == "/" and key_root or (key_root .. "/")
  if key_path:sub(1, #prefix) ~= prefix then
    return nil
  end
  return norm_path:sub(#prefix + 1)
end

--- Resolve command array on Windows so .cmd/.bat shims run via cmd.exe /c.
---@param cmd string[]
---@param force_win boolean|nil
---@param exepath_override string|nil
---@return string[]
function M.resolve_cmd(cmd, force_win, exepath_override)
  if type(cmd) ~= "table" or #cmd == 0 then
    return cmd
  end
  local win = M.is_win or force_win == true
  if not win then
    return cmd
  end
  local exe = exepath_override
  if exe == nil then
    exe = vim.fn.exepath(cmd[1])
  end
  if exe == nil or exe == "" then
    return cmd
  end
  local low = exe:lower()
  if low:match("%.cmd$") or low:match("%.bat$") then
    local wrapped = { "cmd.exe", "/c", exe }
    for i = 2, #cmd do
      wrapped[#wrapped + 1] = cmd[i]
    end
    return wrapped
  end
  local resolved = { exe }
  for i = 2, #cmd do
    resolved[#resolved + 1] = cmd[i]
  end
  return resolved
end

local truecolor_term_programs = {
  ["iTerm.app"] = true,
  ["WezTerm"] = true,
  ["ghostty"] = true,
  ["WarpTerminal"] = true,
  ["vscode"] = true,
  ["Alacritty"] = true,
  ["Hyper"] = true,
  ["Tabby"] = true,
  ["Rio"] = true,
}

--- Adaptive TrueColor capability detection across Linux, macOS, and Windows.
---@return boolean
function M.supports_truecolor()
  if vim.fn.has("gui_running") == 1 then
    return true
  end
  local colorterm = (vim.env.COLORTERM or ""):lower()
  if colorterm == "truecolor" or colorterm == "24bit" then
    return true
  end
  -- macOS Terminal.app does not support 24-bit TrueColor unless explicitly overridden.
  local term_program = vim.env.TERM_PROGRAM or ""
  if term_program == "Apple_Terminal" then
    return false
  end
  if truecolor_term_programs[term_program] then
    return true
  end
  -- Windows Terminal sets WT_SESSION.
  if vim.env.WT_SESSION and vim.env.WT_SESSION ~= "" then
    return true
  end
  local term = vim.env.TERM or ""
  if term:match("kitty")
    or term:match("alacritty")
    or term:match("wezterm")
    or term:match("ghostty")
    or term:match("foot")
    or term:match("rio")
    or term:match("direct")
  then
    return true
  end
  return false
end

--- Italics support: safe on GUI, Unix, and modern Windows terminals.
---@return boolean
function M.supports_italics()
  if vim.fn.has("gui_running") == 1 then
    return true
  end
  if not M.is_win then
    return true
  end
  return M.supports_truecolor()
end

--- Detect whether dir is inside a Git repository (works for subdirs & worktrees).
---@param dir string|nil
---@return boolean
function M.is_git_repo(dir)
  dir = dir or vim.fn.getcwd()
  return vim.fs.find(".git", { path = dir, upward = true })[1] ~= nil
end

-- Porcelain v1 -z gives the destination first and a second field for renames.
function M.git_status_entries(data)
  local fields = data:gmatch("[^%z]+")
  return function()
    local field = fields()
    if not field then return end
    local code = field:sub(1, 2)
    if code:find("[RC]") then fields() end
    return code, field:sub(4)
  end
end

return M
