-- Leader keys must be set before any keymaps are registered.
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

-- Disable unused builtin plugins / providers for faster startup and cleaner UX.
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0

local opt = vim.opt

-- Adaptive TrueColor support across Linux, macOS, and Windows terminals.
if require("inkstone.core.platform").supports_truecolor() then
  opt.termguicolors = true
end

-- Display
opt.number = true
opt.relativenumber = false
opt.cursorline = true
opt.signcolumn = "yes"
opt.laststatus = 3
opt.showmode = false
opt.wrap = false
opt.scrolloff = 6
opt.scrolloffpad = 0
opt.sidescrolloff = 8
opt.winborder = "rounded"
opt.fillchars = {
  eob = " ",
  diff = "╱",
  foldopen = "▾",
  foldclose = "▸",
}
opt.diffopt:append({ "linematch:40", "indent-heuristic", "inline:char" })

-- Search & command preview
opt.incsearch = true
opt.hlsearch = true
opt.ignorecase = true
opt.smartcase = true
opt.inccommand = "split"

-- Splits
opt.splitright = true
opt.splitbelow = true

-- Indentation
opt.tabstop = 4
opt.shiftwidth = 4
opt.autoindent = true
opt.smartindent = true

-- Responsiveness & files
opt.hidden = true
opt.updatetime = 250
opt.timeoutlen = 650
opt.backup = false
opt.writebackup = false
opt.swapfile = false
opt.undofile = true
opt.confirm = true
opt.autoread = true

-- Completion menu
opt.completeopt = { "menu", "menuone", "noselect", "fuzzy", "popup" }
opt.pumheight = 12
opt.pummaxwidth = 60
opt.pumborder = "rounded"

-- Interaction
opt.mouse = "a"
opt.shortmess:append("c")

-- Native blinking cursor in insert/replace/terminal modes (#121 #F1),
-- or steady cursors when vim.g.inkstone_reduced_motion is enabled.
if require("inkstone.core.platform").reduced_motion() then
  opt.guicursor = "n-v-c-sm:block,i-ci-ve:ver25,r-cr-o:hor20,t:block"
else
  opt.guicursor = table.concat({
    "n-v-c-sm:block",
    "i-ci-ve:ver25-blinkwait300-blinkoff450-blinkon450",
    "r-cr-o:hor20-blinkwait300-blinkoff450-blinkon450",
    "t:block-blinkwait300-blinkoff450-blinkon450",
  }, ",")
end
