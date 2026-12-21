-- Shared rounded floating window helpers, styled vim.ui.input/select, and keymap cheat sheet.
local M = {}

---@param lines string[]
---@param opts table|nil
---@return integer buf, integer win
function M.float_win(lines, opts)
  opts = opts or {}
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  if opts.filetype then
    vim.bo[buf].filetype = opts.filetype
  end

  local max_line = 0
  for _, line in ipairs(lines) do
    max_line = math.max(max_line, vim.fn.strdisplaywidth(line))
  end

  local max_w = math.max(20, vim.o.columns - 6)
  local max_h = math.max(6, vim.o.lines - 6)
  local width = opts.width or math.min(max_w, math.max(36, max_line + 2))
  local height = opts.height or math.min(max_h, math.max(1, #lines))

  local win_opts = {
    relative = opts.relative or "editor",
    width = width,
    height = height,
    row = opts.row or math.floor((vim.o.lines - height) / 2) - 1,
    col = opts.col or math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = opts.border or "rounded",
    focusable = opts.focusable ~= false,
  }
  if opts.title then
    win_opts.title = " " .. opts.title .. " "
    win_opts.title_pos = opts.title_pos or "center"
  end

  local enter = opts.enter ~= false
  local win = vim.api.nvim_open_win(buf, enter, win_opts)
  vim.wo[win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"
  vim.wo[win].wrap = opts.wrap == true
  vim.wo[win].cursorline = opts.cursorline == true

  if enter and not opts.no_q_close then
    vim.keymap.set("n", "q", function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end, { buffer = buf, silent = true, nowait = true, desc = "Close floating window" })
    vim.keymap.set("n", "<Esc>", function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end, { buffer = buf, silent = true, nowait = true, desc = "Close floating window" })
  end

  return buf, win
end

local function install_ui_input()
  vim.ui.input = function(opts, on_confirm)
    opts = opts or {}
    local prompt = (opts.prompt or "Input: "):gsub("\n", " ")
    local default = opts.default or ""

    local width = math.min(math.max(40, #prompt + #default + 12), math.max(30, vim.o.columns - 6))
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "prompt"
    vim.bo[buf].bufhidden = "wipe"

    local win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      width = width,
      height = 1,
      row = math.floor(vim.o.lines / 2) - 2,
      col = math.floor((vim.o.columns - width) / 2),
      style = "minimal",
      border = "rounded",
      title = " " .. vim.trim(prompt:gsub(":%s*$", "")) .. " ",
      title_pos = "center",
    })
    vim.wo[win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"

    local finished = false
    local function finish(value)
      if finished then return end
      finished = true
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      vim.cmd.stopinsert()
      vim.schedule(function()
        on_confirm(value)
      end)
    end

    vim.fn.prompt_setprompt(buf, "> ")
    vim.fn.prompt_setcallback(buf, function(text)
      finish(text)
    end)
    vim.fn.prompt_setinterrupt(buf, function()
      finish(nil)
    end)

    vim.keymap.set({ "i", "n" }, "<Esc>", function()
      finish(nil)
    end, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set({ "i", "n" }, "<C-c>", function()
      finish(nil)
    end, { buffer = buf, silent = true, nowait = true })

    if default ~= "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "> " .. default })
    end
    vim.cmd.startinsert({ bang = true })
  end
end

local function install_ui_select()
  local fallback = vim.ui.select
  vim.ui.select = function(items, opts, on_choice)
    local is_headless = #vim.api.nvim_list_uis() == 0
    if is_headless then
      return fallback(items, opts, on_choice)
    end
    local ok, picker = pcall(require, "plugins.picker")
    if ok and type(picker.select) == "function" then
      return picker.select(items, opts, on_choice)
    end
    return fallback(items, opts, on_choice)
  end
end

function M.show_keymaps_help()
  local lines = {
    "Inkstone Neovim Keymaps  (Leader: <Space>)",
    "==========================================",
    "",
    "Basic & Windows",
    "  jk (insert)        Exit insert mode",
    "  <Esc> (normal)     Clear search highlight",
    "  <C-h/j/k/l>        Move between splits",
    "  <A-Arrows>         Resize splits",
    "  <leader>bn / bp    Next / previous buffer",
    "  <leader>bd         Delete buffer",
    "  <leader>q          Toggle quickfix list",
    "  gcc / gc           Toggle comment (Neovim built-in)",
    "",
    "Fuzzy Picker  (:Picker <subcommand>)",
    "  <C-p> / <leader>ff Find files",
    "  <leader>fg         Live grep",
    "  <leader>fb         Buffers",
    "  <leader>fr         Recent files",
    "  <leader>fd         Workspace diagnostics",
    "  <leader>fs / fS    Document / workspace LSP symbols",
    "  <leader>fc / fk    Commands / keymaps",
    "  <leader>fh / fp    Help tags / resume last picker",
    "  (In picker: <C-j/k> move, <C-d/u> preview, <CR> open, <C-s/v> split)",
    "",
    "Panels",
    "  <leader>e / E      Toggle Explorer / reveal current file",
    "  <leader>o          Toggle LSP Outline (ctags fallback)",
    "",
    "LSP & Completion",
    "  gd / gD            Definition / declaration",
    "  gy / gi / gr       Type def / implementation / references",
    "  K                  Hover documentation",
    "  [d / ]d  [g / ]g   Prev / next diagnostic",
    "  <leader>d          Line diagnostic float",
    "  <leader>rn         Rename symbol",
    "  <leader>ca (n/v)   Code action",
    "  <leader>lf (n/v)   Format buffer / selection",
    "  <leader>lo         Organize imports",
    "  <leader>cl         Run code lens",
    "  <leader>th         Toggle inlay hints",
    "  <C-k> (insert)     Signature help",
    "  <C-Space> (insert) Trigger completion",
    "  <Tab> / <S-Tab>    Next/prev completion or snippet jump",
    "  <C-f> / <C-b>      Scroll hover / LSP float",
    "  Commands:          :LspInfo  :LspRestart  :Format  :OR",
    "",
    "Git  (:Git [args])",
    "  ]h / [h            Next / previous hunk",
    "  <leader>gp / gb    Preview hunk / line blame",
    "  <leader>gs / gr    Stage / reset hunk",
    "  <leader>gd         Vertical diff against index",
    "  <leader>gg         Interactive Git status panel",
    "",
    "Sessions & Languages",
    "  <leader>ss / sl    Save / load session",
    "  <leader>sr / sd    Restore cwd session / delete session",
    "  <leader>r (Go)     Run current Go file in bottom terminal",
    "  Dart               Auto-format on save via LSP",
    "",
    "Press q or <Esc> to close.",
  }
  M.float_win(lines, {
    title = "Keymaps Cheat Sheet",
    filetype = "inkstone_help",
    width = math.min(76, vim.o.columns - 6),
    height = math.min(#lines, vim.o.lines - 4),
    cursorline = true,
  })
end

function M.setup()
  install_ui_input()
  install_ui_select()

  vim.api.nvim_create_user_command("KeymapsHelp", function()
    M.show_keymaps_help()
  end, { desc = "Show keymap cheat sheet" })

  vim.keymap.set("n", "<leader>?", M.show_keymaps_help, { desc = "Show keymap cheat sheet" })
end

return M
