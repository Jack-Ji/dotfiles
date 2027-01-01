local group = vim.api.nvim_create_augroup("InkstoneCore", { clear = true })

-- Highlight on yank and put (Neovim 0.13 vim.hl.hl_op).
vim.api.nvim_create_autocmd({ "TextYankPost", "TextPutPost" }, {
  group = group,
  desc = "Briefly highlight yanked or pasted text",
  callback = function()
    if require("inkstone.core.platform").reduced_motion() then
      return
    end
    vim.hl.hl_op({ timeout = 150 })
  end,
})

-- Restore last cursor position when reopening files.
vim.api.nvim_create_autocmd("BufReadPost", {
  group = group,
  desc = "Restore last cursor position",
  callback = function(ev)
    local exclude = { gitcommit = true, gitrebase = true, help = true }
    if exclude[vim.bo[ev.buf].filetype] or vim.bo[ev.buf].buftype ~= "" then
      return
    end
    local mark = vim.api.nvim_buf_get_mark(ev.buf, '"')
    local lcount = vim.api.nvim_buf_line_count(ev.buf)
    if mark[1] > 0 and mark[1] <= lcount then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})

-- Keep splits balanced on terminal resize.
vim.api.nvim_create_autocmd("VimResized", {
  group = group,
  desc = "Equalize splits on resize",
  callback = function()
    local tab = vim.fn.tabpagenr()
    vim.cmd("tabdo wincmd =")
    vim.cmd("tabnext " .. tab)
  end,
})

-- Reload files changed externally (Neovim 0.13 autoread uses native fs watchers).
vim.api.nvim_create_autocmd({ "FocusGained", "TermLeave" }, {
  group = group,
  desc = "Auto-reload externally modified buffers",
  callback = function()
    if vim.fn.mode() ~= "c" then
      pcall(vim.cmd, "silent! checktime")
    end
  end,
})

-- Close utility buffers with q.
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = {
    "help",
    "qf",
    "man",
    "checkhealth",
    "lspinfo",
    "inkstone_git",
    "inkstone_blame",
    "inkstone_help",
  },
  desc = "Close utility buffers with q",
  callback = function(ev)
    vim.bo[ev.buf].buflisted = false
    vim.keymap.set("n", "q", "<cmd>close<CR>", { buf = ev.buf, silent = true, desc = "Close window" })
  end,
})

-- Auto-enable built-in Treesitter highlighting whenever a parser is installed.
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  desc = "Start Treesitter when parser is available",
  callback = function(ev)
    if vim.bo[ev.buf].buftype ~= "" then
      return
    end
    local ft = vim.bo[ev.buf].filetype
    if ft == "" then
      return
    end
    local lang = vim.treesitter.language.get_lang(ft) or ft
    if pcall(vim.treesitter.language.inspect, lang) then
      pcall(vim.treesitter.start, ev.buf, lang)
    end
  end,
})
