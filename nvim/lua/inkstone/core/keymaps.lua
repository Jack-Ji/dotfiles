local map = vim.keymap.set

-- Preserved Vim muscle memory.
map("i", "jk", "<Esc>", { desc = "Exit insert mode" })

-- Avoid freezing Neovim on Windows terminal <C-z>.
if vim.fn.has("win32") == 1 then
  for _, mode in ipairs({ "n", "i", "v", "s", "x", "c", "o" }) do
    map(mode, "<C-z>", "<Nop>", { desc = "Disable suspend on Windows" })
  end
end

-- Clear search highlight with <Esc>.
map("n", "<Esc>", "<cmd>nohlsearch<CR>", { desc = "Clear search highlight" })

-- Window navigation & resize.
map("n", "<C-h>", "<C-w>h", { desc = "Focus left window" })
map("n", "<C-j>", "<C-w>j", { desc = "Focus lower window" })
map("n", "<C-k>", "<C-w>k", { desc = "Focus upper window" })
map("n", "<C-l>", "<C-w>l", { desc = "Focus right window" })

map("n", "<A-Up>", "<cmd>resize +2<CR>", { desc = "Increase window height" })
map("n", "<A-Down>", "<cmd>resize -2<CR>", { desc = "Decrease window height" })
map("n", "<A-Left>", "<cmd>vertical resize -2<CR>", { desc = "Decrease window width" })
map("n", "<A-Right>", "<cmd>vertical resize +2<CR>", { desc = "Increase window width" })

-- Buffers.
map("n", "<leader>bn", "<cmd>bnext<CR>", { desc = "Next buffer" })
map("n", "<leader>bp", "<cmd>bprevious<CR>", { desc = "Previous buffer" })
map("n", "<leader>bd", "<cmd>bdelete<CR>", { desc = "Delete buffer" })

-- Toggle quickfix window.
map("n", "<leader>q", function()
  for _, win in ipairs(vim.fn.getwininfo()) do
    if win.quickfix == 1 then
      vim.cmd.cclose()
      return
    end
  end
  vim.cmd.copen()
end, { desc = "Toggle quickfix list" })

-- Quality of life.
map("v", "<", "<gv", { desc = "Indent left and keep selection" })
map("v", ">", ">gv", { desc = "Indent right and keep selection" })
map("n", "J", "mzJ`z", { desc = "Join lines keeping cursor position" })
map("n", "n", "nzzzv", { desc = "Next search result centered" })
map("n", "N", "Nzzzv", { desc = "Previous search result centered" })
map("n", "<C-o>", "<C-o>zz", { desc = "Jump back and center" })
map("n", "<C-i>", "<C-i>zz", { desc = "Jump forward and center" })
map("n", "<C-t>", "<C-t>zz", { desc = "Pop tag stack and center" })

-- Swallow unmatched rapid <leader> (<Space>) chords so typos never fall through
-- into destructive Normal/Insert commands (valid mappings still match natively).
local function on_leader_unmatched()
  local function is_ignored_key(ch)
    if ch == "" or ch == "\27" or ch == "\3" then
      return true
    end
    local kt = vim.fn.keytrans(ch)
    return kt:match("^<Focus") ~= nil or kt == "<Ignore>"
  end

  local parts = {}
  for _ = 1, 16 do
    local peek = vim.fn.getchar(1)
    if peek == 0 or peek == false or peek == "" then
      break
    end
    local ch = vim.fn.getcharstr(0)
    if is_ignored_key(ch) then
      break
    end
    parts[#parts + 1] = vim.fn.keytrans(ch)
  end

  -- When the 1st trailing key wasn't a mapping prefix, briefly absorb one rapid
  -- follow-up key in interactive sessions (e.g. fast `<Space>za` / `<Space>ki`).
  if #vim.api.nvim_list_uis() > 0 and #parts == 1 then
    local got_more = vim.wait(120, function()
      local peek = vim.fn.getchar(1)
      return peek ~= 0 and peek ~= false and peek ~= ""
    end, 10)
    if got_more then
      local ch = vim.fn.getcharstr(0)
      if not is_ignored_key(ch) then
        parts[#parts + 1] = vim.fn.keytrans(ch)
      end
    end
  end

  if #parts > 0 then
    local chord = "<Space>" .. table.concat(parts, "")
    pcall(function()
      require("inkstone.plugins.telemetry").record_unmatched_leader(chord)
    end)
    pcall(vim.api.nvim_echo, {
      { "[Leader] 未匹配的快捷键: " .. chord, "WarningMsg" },
    }, false, {})
  end
end

map("n", "<Space>", on_leader_unmatched, { silent = true, desc = "Leader safe guard (swallow unmatched chords)" })
