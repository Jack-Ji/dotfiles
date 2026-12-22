-- Native zero-dependency Lua statusline (replaces vim-airline).
-- Never spawns subprocesses inside render(); git branch is cached asynchronously.
local M = {}

local branch_cache = {}
local pending_dirs = {}

local mode_map = {
  n = { "NORMAL", "InkstoneStatusNormal" },
  no = { "O-PEND", "InkstoneStatusNormal" },
  v = { "VISUAL", "InkstoneStatusVisual" },
  V = { "V-LINE", "InkstoneStatusVisual" },
  ["\22"] = { "V-BLOCK", "InkstoneStatusVisual" },
  s = { "SELECT", "InkstoneStatusVisual" },
  S = { "S-LINE", "InkstoneStatusVisual" },
  ["\19"] = { "S-BLOCK", "InkstoneStatusVisual" },
  i = { "INSERT", "InkstoneStatusInsert" },
  ic = { "INSERT", "InkstoneStatusInsert" },
  R = { "REPLACE", "InkstoneStatusReplace" },
  Rv = { "V-REPL", "InkstoneStatusReplace" },
  c = { "COMMAND", "InkstoneStatusCommand" },
  cv = { "EX", "InkstoneStatusCommand" },
  r = { "PROMPT", "InkstoneStatusCommand" },
  rm = { "MORE", "InkstoneStatusCommand" },
  t = { "TERM", "InkstoneStatusTerminal" },
}

local function buf_dir(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name ~= "" then
    return vim.fn.fnamemodify(name, ":p:h")
  end
  return vim.fn.getcwd()
end

local function refresh_branch(bufnr)
  if vim.fn.executable("git") == 0 then
    return
  end
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local dir = buf_dir(bufnr)
  if dir == "" or pending_dirs[dir] then
    return
  end
  pending_dirs[dir] = true
  vim.system(
    { "git", "-C", dir, "symbolic-ref", "--short", "HEAD" },
    { text = true },
    function(res)
      if res.code == 0 then
        local b = vim.trim(res.stdout or "")
        branch_cache[dir] = b ~= "" and b or nil
        pending_dirs[dir] = nil
        vim.schedule(function()
          vim.cmd("redrawstatus")
        end)
        return
      end
      -- Detached HEAD fallback
      vim.system(
        { "git", "-C", dir, "rev-parse", "--short", "HEAD" },
        { text = true },
        function(res2)
          pending_dirs[dir] = nil
          if res2.code == 0 then
            local sha = vim.trim(res2.stdout or "")
            branch_cache[dir] = sha ~= "" and ("@" .. sha) or nil
          else
            branch_cache[dir] = false
          end
          vim.schedule(function()
            vim.cmd("redrawstatus")
          end)
        end
      )
    end
  )
end

local function git_segment(bufnr)
  local dir = buf_dir(bufnr)
  local branch = branch_cache[dir]
  if not branch then
    return ""
  end
  local parts = { " git:" .. branch }
  local ok, git_mod = pcall(require, "inkstone.plugins.git")
  if ok and type(git_mod.status_summary) == "function" then
    local sum = git_mod.status_summary(bufnr)
    if sum then
      local diff = {}
      if sum.added > 0 then diff[#diff + 1] = "+" .. sum.added end
      if sum.changed > 0 then diff[#diff + 1] = "~" .. sum.changed end
      if sum.removed > 0 then diff[#diff + 1] = "-" .. sum.removed end
      if #diff > 0 then
        parts[#parts + 1] = " " .. table.concat(diff, " ")
      end
    end
  end
  return "%#InkstoneStatusSection#" .. table.concat(parts) .. " %#StatusLine#"
end

local function file_segment(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local display
  if name == "" then
    display = "[No Name]"
  else
    display = vim.fn.fnamemodify(name, ":.")
    if display == "" then
      display = name
    end
  end
  -- Escape statusline '%' characters in paths.
  display = display:gsub("%%", "%%%%")
  local flags = {}
  if vim.bo[bufnr].modified then
    flags[#flags + 1] = "[+]"
  end
  if vim.bo[bufnr].readonly or not vim.bo[bufnr].modifiable then
    flags[#flags + 1] = "[RO]"
  end
  local flag_str = #flags > 0 and (" " .. table.concat(flags, "")) or ""
  return "%#StatusLine# " .. display .. flag_str .. " "
end

local function diagnostics_segment(bufnr)
  local counts = vim.diagnostic.count(bufnr)
  local items = {}
  local e = counts[vim.diagnostic.severity.ERROR] or 0
  local w = counts[vim.diagnostic.severity.WARN] or 0
  local i = counts[vim.diagnostic.severity.INFO] or 0
  local h = counts[vim.diagnostic.severity.HINT] or 0
  if e > 0 then items[#items + 1] = "%#DiagnosticError#E:" .. e end
  if w > 0 then items[#items + 1] = "%#DiagnosticWarn#W:" .. w end
  if i > 0 then items[#items + 1] = "%#DiagnosticInfo#I:" .. i end
  if h > 0 then items[#items + 1] = "%#DiagnosticHint#H:" .. h end
  if #items == 0 then
    return ""
  end
  return " " .. table.concat(items, " ") .. "%#StatusLine# "
end

local function lsp_segment(bufnr)
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  if #clients == 0 then
    return ""
  end
  local names = {}
  for _, c in ipairs(clients) do
    names[#names + 1] = c.name
  end
  return "%#InkstoneStatusMuted# LSP:" .. table.concat(names, ",") .. " %#StatusLine#"
end

local function org_segment(bufnr)
  local ok, org = pcall(require, "inkstone.plugins.org")
  if not ok or type(org.status_badge) ~= "function" then
    return ""
  end
  local badge = org.status_badge(bufnr)
  if not badge then
    return ""
  end
  return "%#" .. badge.hl .. "# " .. badge.text .. " %#StatusLine#"
end

local function ai_segment(bufnr)
  local ok, ai = pcall(require, "inkstone.plugins.ai")
  if not ok or type(ai.status_badge) ~= "function" then
    return ""
  end
  local badge = ai.status_badge(bufnr)
  if not badge then
    return ""
  end
  return "%#" .. badge.hl .. "# " .. badge.text .. " %#StatusLine#"
end

function M.render()
  local bufnr = vim.api.nvim_get_current_buf()
  local m = vim.api.nvim_get_mode().mode
  local info = mode_map[m] or mode_map[m:sub(1, 1)] or { m:upper(), "InkstoneStatusNormal" }

  local left = table.concat({
    "%#" .. info[2] .. "# " .. info[1] .. " ",
    git_segment(bufnr),
    file_segment(bufnr),
  })

  local ft = vim.bo[bufnr].filetype
  ft = ft ~= "" and ft or "text"
  local enc = (vim.bo[bufnr].fileencoding ~= "" and vim.bo[bufnr].fileencoding) or vim.o.encoding
  local ff = vim.bo[bufnr].fileformat

  local right = table.concat({
    diagnostics_segment(bufnr),
    org_segment(bufnr),
    ai_segment(bufnr),
    lsp_segment(bufnr),
    "%#InkstoneStatusMuted# " .. ft .. " | " .. enc .. "[" .. ff .. "] ",
    "%#InkstoneStatusSection# %l:%c ",
    "%#" .. info[2] .. "# %p%% ",
  })

  return left .. "%=" .. right
end

function M.setup()
  vim.o.statusline = "%!v:lua.require('inkstone.plugins.statusline').render()"

  local group = vim.api.nvim_create_augroup("InkstoneStatusline", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained", "DirChanged" }, {
    group = group,
    callback = function(ev)
      refresh_branch(ev.buf)
    end,
  })
  refresh_branch(vim.api.nvim_get_current_buf())
end

return M
