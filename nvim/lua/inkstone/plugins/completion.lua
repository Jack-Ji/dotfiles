-- Native vim.lsp.completion integration with path and buffer-word fallbacks (Neovim 0.13+).
-- Preserves kind labels, Insert key ergonomics (<Tab>/<S-Tab>/<CR>/<C-Space>/<C-f>/<C-b>), and doc float scrolling.
local platform = require("inkstone.core.platform")
local M = {}

local trigger_timer = nil
local doc_win = nil
local doc_buf = nil
local last_done_buf = nil
local last_done_tick = nil

local kind_labels = {
  [1] = "[Txt]",
  [2] = "[Mth]",
  [3] = "[Fn]",
  [4] = "[Ctor]",
  [5] = "[Fld]",
  [6] = "[Var]",
  [7] = "[Cls]",
  [8] = "[If]",
  [9] = "[Mod]",
  [10] = "[Prp]",
  [11] = "[Unit]",
  [12] = "[Val]",
  [13] = "[Enum]",
  [14] = "[Key]",
  [15] = "[Snip]",
  [16] = "[Clr]",
  [17] = "[File]",
  [18] = "[Ref]",
  [19] = "[Dir]",
  [20] = "[EMem]",
  [21] = "[Cst]",
  [22] = "[Strt]",
  [23] = "[Evt]",
  [24] = "[Op]",
  [25] = "[TPar]",
}

local function cancel_trigger()
  if trigger_timer then
    trigger_timer:stop()
    trigger_timer:close()
    trigger_timer = nil
  end
end

local function close_win_safe(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  if pcall(vim.api.nvim_win_close, win, true) then
    return
  end
  -- Under textlock (CompleteChanged / CompleteDonePre), close on next main-loop tick.
  vim.schedule(function()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end)
end

local function close_doc()
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  local w = doc_win
  doc_win = nil
  doc_buf = nil
  if ui_ok then
    ui.close_scrollbar(w)
  end
  close_win_safe(w)
  -- Sweep any tagged completion doc floats so none can ever be orphaned.
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local cfg = vim.api.nvim_win_get_config(win)
    if cfg.relative ~= "" then
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.b[buf].inkstone_completion_doc == true then
        if ui_ok then
          ui.close_scrollbar(win)
        end
        close_win_safe(win)
      end
    end
  end
end

local function word_prefix()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local line = vim.api.nvim_get_current_line()
  local before = line:sub(1, col)
  local prefix = before:match("[%w_]+$") or ""
  return col - #prefix + 1, prefix
end

local function collect_buffer_words(prefix, bufnr)
  local seen = {}
  local items = {}
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local low = prefix:lower()
  for _, line in ipairs(lines) do
    for word in line:gmatch("[%a_][%w_]+") do
      if #word >= 2 and word ~= prefix and not seen[word] then
        if prefix == "" or word:lower():sub(1, #low) == low then
          seen[word] = true
          items[#items + 1] = {
            word = word,
            kind = "[Buf]",
            menu = "buffer",
          }
          if #items >= 40 then
            return items
          end
        end
      end
    end
  end
  return items
end

local function collect_path_items(manual)
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local before = vim.api.nvim_get_current_line():sub(1, col)
  local path_frag = before:match("([^%s\"'<>%(%)%[%]{}]+)$")
  if not path_frag or (not manual and path_frag:match("^%w+[/\\]%w+$")) then
    return nil, nil
  end
  if not path_frag:find("/", 1, true) and not (platform.is_win and path_frag:find("\\", 1, true)) then
    return nil, nil
  end
  local dir_part = (platform.is_win and path_frag:match("^(.*)[/\\]")) or path_frag:match("^(.*)/") or "."
  local base_part = (platform.is_win and path_frag:match("[^/\\]*$")) or path_frag:match("[^/]*$") or ""
  if dir_part == "" then dir_part = "/" end
  if platform.is_win and dir_part:match("^%a:$") then dir_part = dir_part .. "/" end
  local expanded_dir = platform.normalize(dir_part)
  if vim.fn.isdirectory(expanded_dir) == 0 then
    return nil, nil
  end
  local items = {}
  local iter = vim.fs.dir(expanded_dir)
  if iter then
    for name, ftype in iter do
      if base_part == "" or name:lower():sub(1, #base_part) == base_part:lower() then
        items[#items + 1] = {
          word = name .. (ftype == "directory" and "/" or ""),
          kind = ftype == "directory" and "[Dir]" or "[Path]",
          menu = "path",
        }
        if #items >= 40 then
          break
        end
      end
    end
  end
  local start_col = col - #base_part + 1
  return start_col, items
end

local function enable_lsp_completion(client, bufnr)
  if not client or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  if not client:supports_method("textDocument/completion") then
    return
  end
  pcall(vim.lsp.completion.enable, true, client.id, bufnr, {
    autotrigger = true,
    convert = function(item)
      return {
        kind = kind_labels[item.kind] or "",
      }
    end,
  })
end

--- Trigger completion (path first, then native vim.lsp.completion, then buffer-word fallback).
function M.trigger(manual)
  if not manual then
    if vim.fn.pumvisible() == 1 or vim.fn.mode(1) ~= "i" then
      return
    end
  elseif vim.fn.mode():sub(1, 1) ~= "i" then
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].buftype ~= "" then
    return
  end

  local path_col, path_items = collect_path_items(manual)
  if path_items and #path_items > 0 then
    if not manual and #path_items == 1 and path_items[1].word == "" then
      return
    end
    pcall(vim.fn.complete, path_col, path_items)
    return
  end

  local start_col, prefix = word_prefix()
  local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/completion" })
  if #clients > 0 then
    if manual or #prefix >= 2 then
      pcall(vim.lsp.completion.get)
    end
    return
  end

  if manual or #prefix >= 2 then
    local b_items = collect_buffer_words(prefix, bufnr)
    if not manual and #b_items == 1 and b_items[1].word == prefix then
      return
    end
    if #b_items > 0 then
      pcall(vim.fn.complete, start_col, b_items)
    end
  end
end

--- Exposed helpers for testing completion internals directly.
M._collect_buffer_words = collect_buffer_words
M._doc_win = function()
  return (doc_win and vim.api.nvim_win_is_valid(doc_win)) and doc_win or nil
end
M._open_doc_for_test = function(doc_text)
  if not doc_buf or not vim.api.nvim_buf_is_valid(doc_buf) then
    doc_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[doc_buf].bufhidden = "wipe"
    vim.bo[doc_buf].filetype = "markdown"
    vim.b[doc_buf].inkstone_completion_doc = true
  end
  vim.bo[doc_buf].modifiable = true
  vim.api.nvim_buf_set_lines(doc_buf, 0, -1, false, vim.split(doc_text or "doc", "\n", { plain = true }))
  vim.bo[doc_buf].modifiable = false
  local win_opts = {
    relative = "editor",
    row = 1,
    col = 1,
    width = 24,
    height = 2,
    style = "minimal",
    border = "rounded",
    focusable = false,
  }
  if doc_win and vim.api.nvim_win_is_valid(doc_win) then
    pcall(vim.api.nvim_win_set_config, doc_win, win_opts)
  else
    win_opts.noautocmd = true
    doc_win = vim.api.nvim_open_win(doc_buf, false, win_opts)
  end
  vim.wo[doc_win].wrap = true
  vim.w[doc_win].inkstone_scroll_hint = "<C-f>/<C-b>"
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.update_scrollbar(doc_win)
  end
  return doc_win
end

local function scroll_float_win(win, direction)
  local h = vim.api.nvim_win_get_height(win)
  local total = vim.api.nvim_win_text_height and vim.api.nvim_win_text_height(win, {}).all
    or vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
  if total > h then
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok and type(ui.page_scroll) == "function" then
      ui.page_scroll(win, direction, true)
    else
      vim.api.nvim_win_call(win, function()
        local key = direction > 0 and "<C-d>" or "<C-u>"
        vim.cmd("normal! " .. vim.api.nvim_replace_termcodes(key, true, false, true))
      end)
      if ui_ok then
        ui.update_scrollbar(win)
      end
    end
  end
end

local function scroll_doc(direction)
  if doc_win and vim.api.nvim_win_is_valid(doc_win) then
    scroll_float_win(doc_win, direction)
    -- Consume <C-f>/<C-b> whenever doc float is visible so buffer cursor never shifts.
    return true
  end
  if vim.fn.pumvisible() == 1 then
    -- Scroll native vim.lsp.completion popup preview float if present.
    local cur_win = vim.api.nvim_get_current_win()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if win ~= cur_win and vim.api.nvim_win_is_valid(win) then
        local cfg = vim.api.nvim_win_get_config(win)
        if cfg.relative ~= "" and not cfg.hide then
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.b[buf].inkstone_scrollbar ~= true
            and vim.b[buf].inkstone_no_scrollbar ~= true
            and vim.b[buf].inkstone_modal_backdrop ~= true
          then
            if vim.wo[win].previewwindow or vim.b[buf].inkstone_completion_doc then
              scroll_float_win(win, direction)
              return true
            end
          end
        end
      end
    end
    return true
  end
  return false
end

function M.teardown()
  cancel_trigger()
  close_doc()
end

function M.setup()
  local group = vim.api.nvim_create_augroup("InkstoneCompletion", { clear = true })

  vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    callback = function(ev)
      local client = ev.data and vim.lsp.get_client_by_id(ev.data.client_id)
      enable_lsp_completion(client, ev.buf)
    end,
  })

  -- Enable for any already-attached LSP clients on startup/reload.
  for _, client in ipairs(vim.lsp.get_clients()) do
    for bufnr in pairs(client.attached_buffers or {}) do
      enable_lsp_completion(client, bufnr)
    end
  end

  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group,
    callback = function(ev)
      if vim.fn.pumvisible() == 1 then
        return
      end
      local tick = vim.b[ev.buf].changedtick
      if ev.buf == last_done_buf and tick == last_done_tick then
        return
      end
      last_done_buf = nil
      last_done_tick = nil
      if vim.bo[ev.buf].buftype ~= "" then
        return
      end
      cancel_trigger()
      local timer = vim.uv.new_timer()
      trigger_timer = timer
      timer:start(80, 0, vim.schedule_wrap(function()
        if trigger_timer ~= timer then return end
        cancel_trigger()
        M.trigger(false)
      end))
    end,
  })

  vim.api.nvim_create_autocmd("CompleteDonePre", {
    group = group,
    callback = function()
      cancel_trigger()
      close_doc()
    end,
  })

  vim.api.nvim_create_autocmd("CompleteDone", {
    group = group,
    callback = function()
      cancel_trigger()
      close_doc()
      local bufnr = vim.api.nvim_get_current_buf()
      last_done_buf = bufnr
      last_done_tick = vim.b[bufnr].changedtick
    end,
  })

  vim.api.nvim_create_autocmd("InsertLeave", {
    group = group,
    callback = function()
      cancel_trigger()
      close_doc()
      last_done_buf = nil
      last_done_tick = nil
    end,
  })

  vim.api.nvim_create_autocmd({ "BufLeave", "CursorMoved" }, {
    group = group,
    callback = close_doc,
  })

  vim.api.nvim_create_autocmd("CursorMovedI", {
    group = group,
    callback = function()
      if vim.fn.pumvisible() == 0 then
        close_doc()
      end
    end,
  })

  -- Insert mode keymaps integrating PUM, vim.snippet, and editing.smart_cr().
  vim.keymap.set("i", "<Tab>", function()
    if vim.fn.pumvisible() == 1 then
      return "<C-n>"
    end
    if vim.snippet and vim.snippet.active and vim.snippet.active({ direction = 1 }) then
      return "<Cmd>lua vim.snippet.jump(1)<CR>"
    end
    return "<Tab>"
  end, { expr = true, silent = true, desc = "Next completion or snippet placeholder" })

  vim.keymap.set("i", "<S-Tab>", function()
    if vim.fn.pumvisible() == 1 then
      return "<C-p>"
    end
    if vim.snippet and vim.snippet.active and vim.snippet.active({ direction = -1 }) then
      return "<Cmd>lua vim.snippet.jump(-1)<CR>"
    end
    return "<S-Tab>"
  end, { expr = true, silent = true, desc = "Previous completion or snippet placeholder" })

  vim.keymap.set("i", "<CR>", function()
    if vim.fn.pumvisible() == 1 and vim.fn.complete_info({ "selected" }).selected ~= -1 then
      return "<C-y>"
    end
    local ok, editing = pcall(require, "inkstone.plugins.editing")
    if ok and type(editing.smart_cr) == "function" then
      return editing.smart_cr()
    end
    return "<CR>"
  end, { expr = true, silent = true, desc = "Confirm completion or smart newline" })

  vim.keymap.set("i", "<C-Space>", function()
    M.trigger(true)
  end, { silent = true, desc = "Trigger completion" })

  vim.keymap.set("i", "<C-e>", function()
    if vim.fn.pumvisible() == 1 then
      return "<C-e>"
    end
    return "<End>"
  end, { expr = true, silent = true, desc = "Dismiss completion menu" })

  vim.keymap.set("i", "<C-f>", function()
    if not scroll_doc(1) then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Right>", true, false, true), "n", false)
    end
  end, { silent = true, desc = "Scroll completion doc down or move right" })

  vim.keymap.set("i", "<C-b>", function()
    if not scroll_doc(-1) then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Left>", true, false, true), "n", false)
    end
  end, { silent = true, desc = "Scroll completion doc up or move left" })
end

return M
