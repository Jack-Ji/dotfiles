-- Modern zero-download pure-Lua Neovim configuration (0.10+ / 0.11+ ready).

if vim.fn.has("nvim-0.10") == 0 then
  vim.api.nvim_echo({
    { "This config requires Neovim >= 0.10.0. Detected older version.", "WarningMsg" },
  }, true, {})
end

require("core.options")
require("core.filetypes")
require("core.keymaps")
require("core.autocmds")

pcall(vim.cmd.colorscheme, "inkstone")

require("plugins").setup()
