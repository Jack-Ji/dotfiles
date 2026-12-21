-- Lightweight smart auto-pairs cooperating cleanly with completion.lua.
local M = {}

local pairs_map = {
  ["("] = ")",
  ["["] = "]",
  ["{"] = "}",
  ['"'] = '"',
  ["'"] = "'",
}

local closing_set = {
  [")"] = true,
  ["]"] = true,
  ["}"] = true,
  ['"'] = true,
  ["'"] = true,
}

local function around_cursor()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local line = vim.api.nvim_get_current_line()
  local prev = col > 0 and line:sub(col, col) or ""
  local next_ch = col < #line and line:sub(col + 1, col + 1) or ""
  return prev, next_ch
end

--- Smart <CR> that expands empty {}, (), [] with indentation.
---@return string
function M.smart_cr()
  local prev, next_ch = around_cursor()
  if (prev == "{" and next_ch == "}") or (prev == "(" and next_ch == ")") or (prev == "[" and next_ch == "]") then
    return "<CR><Esc>O"
  end
  return "<CR>"
end

local function is_disabled()
  local bt = vim.bo.buftype
  return bt == "prompt" or bt == "terminal"
end

function M.setup()
  for open, close in pairs(pairs_map) do
    vim.keymap.set("i", open, function()
      if is_disabled() then
        return open
      end
      local prev, next_ch = around_cursor()
      -- Quote skipping & avoiding pairing inside words (e.g. don't -> don't).
      if open == close then
        if next_ch == close then
          return "<Right>"
        end
        if open == "'" and prev:match("[%w_]") then
          return open
        end
        return open .. close .. "<Left>"
      end
      -- Only auto-pair brackets when next char is whitespace, end of line, or closing delim.
      if next_ch == "" or next_ch:match("[%s%)%]%},;:]") then
        return open .. close .. "<Left>"
      end
      return open
    end, { expr = true, silent = true, desc = "Auto-pair " .. open .. close })
  end

  for close in pairs(closing_set) do
    if not pairs_map[close] then
      vim.keymap.set("i", close, function()
        if is_disabled() then
          return close
        end
        local _, next_ch = around_cursor()
        if next_ch == close then
          return "<Right>"
        end
        return close
      end, { expr = true, silent = true, desc = "Skip closing " .. close })
    end
  end

  vim.keymap.set("i", "<BS>", function()
    if is_disabled() then
      return "<BS>"
    end
    local prev, next_ch = around_cursor()
    if pairs_map[prev] and pairs_map[prev] == next_ch then
      return "<BS><Del>"
    end
    return "<BS>"
  end, { expr = true, silent = true, desc = "Delete matching empty pair" })
end

return M
