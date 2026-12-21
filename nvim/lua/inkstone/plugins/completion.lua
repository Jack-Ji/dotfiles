-- Fast async native-PUM completion (LSP + path + buffer words) for Neovim 0.10+.
-- Includes debounced doc preview float, additionalTextEdits (auto-imports), and vim.snippet expansion.
local platform = require("inkstone.core.platform")
local M = {}

local req_id = 0
local doc_req_id = 0
local trigger_timer = nil
local doc_timer = nil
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
  req_id = req_id + 1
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
  doc_req_id = doc_req_id + 1
  if doc_timer then
    doc_timer:stop()
    doc_timer:close()
    doc_timer = nil
  end
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  local w = doc_win
  doc_win = nil
  doc_buf = nil
  if ui_ok then
    ui.close_scrollbar(w)
  end
  close_win_safe(w)
  -- Sweep any tagged completion doc floats so none can ever be orphaned.
  for _, win in ipairs(vim.api.nvim_list_wins()) do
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

local function show_doc(doc_text, expected_req_id)
  if expected_req_id and expected_req_id ~= doc_req_id then
    return
  end
  if vim.fn.pumvisible() == 0 or vim.fn.mode():sub(1, 1) ~= "i" then
    close_doc()
    return
  end
  if not doc_text or doc_text == "" or #vim.api.nvim_list_uis() == 0 then
    close_doc()
    return
  end
  local lines = vim.split(doc_text, "\n", { plain = true })
  if #lines == 0 then
    return
  end
  local max_w = 0
  for _, l in ipairs(lines) do
    max_w = math.max(max_w, vim.fn.strdisplaywidth(l))
  end
  local width = math.min(math.max(24, max_w + 2), 64)
  local height = math.min(#lines, 16, math.max(1, vim.o.lines - 4))

  if not doc_buf or not vim.api.nvim_buf_is_valid(doc_buf) then
    doc_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[doc_buf].bufhidden = "wipe"
    vim.bo[doc_buf].filetype = "markdown"
    vim.b[doc_buf].inkstone_completion_doc = true
  end
  vim.bo[doc_buf].modifiable = true
  vim.api.nvim_buf_set_lines(doc_buf, 0, -1, false, lines)
  vim.bo[doc_buf].modifiable = false

  local ok_pos, pum = pcall(vim.fn.pum_getpos)
  if ok_pos and type(pum) == "table" and pum.col and pum.width then
    local row_offset = math.max(0, math.min(pum.row or 1, math.max(0, vim.o.lines - height - 2)))
    local col_offset = (pum.col or 0) + (pum.width or 20) + 1
    if col_offset + width + 2 >= vim.o.columns then
      col_offset = math.max(0, (pum.col or 0) - width - 3)
    end
    local win_opts = {
      relative = "editor",
      row = row_offset,
      col = col_offset,
      width = width,
      height = height,
      style = "minimal",
      border = "rounded",
      focusable = false,
    }
    if doc_win and vim.api.nvim_win_is_valid(doc_win) then
      pcall(vim.api.nvim_win_set_config, doc_win, win_opts)
    else
      win_opts.noautocmd = true
      doc_win = vim.api.nvim_open_win(doc_buf, false, win_opts)
      vim.wo[doc_win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder"
      vim.wo[doc_win].wrap = true
    end
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(doc_win)
    end
  end
end

local function extract_doc(item)
  if not item then
    return ""
  end
  local parts = {}
  if item.detail and item.detail ~= "" then
    parts[#parts + 1] = "```" .. (vim.bo.filetype or "") .. "\n" .. item.detail .. "\n```"
  end
  local doc = item.documentation
  if type(doc) == "string" and doc ~= "" then
    parts[#parts + 1] = doc
  elseif type(doc) == "table" and doc.value and doc.value ~= "" then
    parts[#parts + 1] = doc.value
  end
  return table.concat(parts, "\n\n")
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

local function collect_path_items()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local before = vim.api.nvim_get_current_line():sub(1, col)
  local pat = platform.is_win and "([%a:%./\\~][%w_%-%./\\]*)$" or "([%./~][%w_%-%./]*)$"
  local path_frag = before:match(pat)
  if not path_frag then
    return nil, nil
  end
  if not path_frag:find("/", 1, true) and not (platform.is_win and path_frag:find("\\", 1, true)) then
    return nil, nil
  end
  local dir_part = (platform.is_win and path_frag:match("^(.*)[/\\]")) or path_frag:match("^(.*)/") or "."
  local base_part = (platform.is_win and path_frag:match("[^/\\]*$")) or path_frag:match("[^/]*$") or ""
  local expanded_dir = vim.fn.expand(dir_part)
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

local function format_lsp_item(item, client_id)
  local word = item.insertText or item.label
  -- Strip snippet placeholders from display word when building PUM entry; CompleteDone expands real snippet.
  if item.insertTextFormat == 2 then
    word = word:gsub("%${%d+:([^}]*)}", "%1"):gsub("%${%d+}", ""):gsub("%$%d+", "")
  end
  local detail = (item.detail or ""):gsub("\n", " ")
  if #detail > 28 then
    detail = detail:sub(1, 25) .. "..."
  end
  return {
    word = word,
    abbr = item.label,
    kind = kind_labels[item.kind] or "[LSP]",
    menu = detail,
    icase = 1,
    dup = 1,
    user_data = vim.fn.json_encode({
      lsp_item = item,
      client_id = client_id,
    }),
  }
end

local function lsp_trigger_chars(bufnr)
  local chars = {}
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    local cap = c.server_capabilities and c.server_capabilities.completionProvider
    if cap and cap.triggerCharacters then
      for _, ch in ipairs(cap.triggerCharacters) do
        chars[ch] = true
      end
    end
  end
  return chars
end

--- Trigger async completion (LSP first, with path & buffer-word fallbacks).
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

  local path_col, path_items = collect_path_items()
  if path_items and #path_items > 0 then
    if not manual and #path_items == 1 and path_items[1].word == "" then
      return
    end
    pcall(vim.fn.complete, path_col, path_items)
    return
  end

  local start_col, prefix = word_prefix()
  local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/completion" })

  if #clients == 0 then
    if manual or #prefix >= 2 then
      local b_items = collect_buffer_words(prefix, bufnr)
      if not manual and #b_items == 1 and b_items[1].word == prefix then
        return
      end
      if #b_items > 0 then
        pcall(vim.fn.complete, start_col, b_items)
      end
    end
    return
  end

  if not manual and #prefix < 2 then
    local col = vim.api.nvim_win_get_cursor(0)[2]
    local line = vim.api.nvim_get_current_line()
    local prev_ch = col > 0 and line:sub(col, col) or ""
    if not lsp_trigger_chars(bufnr)[prev_ch] then
      return
    end
  end

  req_id = req_id + 1
  local my_id = req_id
  local params = vim.lsp.util.make_position_params(0, clients[1].offset_encoding or "utf-16")
  vim.lsp.buf_request(bufnr, "textDocument/completion", params, function(err, result, ctx)
    if my_id ~= req_id or not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    if not manual and (vim.fn.pumvisible() == 1 or vim.fn.mode(1) ~= "i") then
      return
    elseif manual and vim.fn.mode():sub(1, 1) ~= "i" then
      return
    end
    if err or not result then
      local fallback = collect_buffer_words(prefix, bufnr)
      if not manual and #fallback == 1 and fallback[1].word == prefix then
        return
      end
      if #fallback > 0 then
        pcall(vim.fn.complete, start_col, fallback)
      end
      return
    end
    local raw_items = result.items or result
    local items = {}
    for _, it in ipairs(raw_items) do
      items[#items + 1] = format_lsp_item(it, ctx.client_id)
      if #items >= 80 then
        break
      end
    end
    if #items == 0 then
      items = collect_buffer_words(prefix, bufnr)
    end
    if not manual and #items == 1 and items[1].word == prefix then
      return
    end
    if #items > 0 then
      local col_now = word_prefix()
      pcall(vim.fn.complete, col_now, items)
    end
  end)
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
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.update_scrollbar(doc_win)
  end
  return doc_win
end

local function on_complete_changed()
  cancel_trigger()
  close_doc()
  local info = vim.v.event and vim.v.event.completed_item
  if not info or not info.user_data or info.user_data == "" then
    return
  end
  local ok, data = pcall(vim.fn.json_decode, info.user_data)
  if not ok or type(data) ~= "table" or not data.lsp_item then
    return
  end
  local my_doc_id = doc_req_id
  doc_timer = vim.uv.new_timer()
  doc_timer:start(120, 0, vim.schedule_wrap(function()
    if doc_timer then
      doc_timer:stop()
      doc_timer:close()
      doc_timer = nil
    end
    if my_doc_id ~= doc_req_id or vim.fn.pumvisible() == 0 then
      return
    end
    local item = data.lsp_item
    local doc = extract_doc(item)
    if doc ~= "" then
      show_doc(doc, my_doc_id)
      return
    end
    local client = vim.lsp.get_client_by_id(data.client_id)
    if client and client.supports_method("completionItem/resolve") then
      client.request("completionItem/resolve", item, function(err, resolved)
        if not err and resolved and my_doc_id == doc_req_id then
          vim.schedule(function()
            if my_doc_id == doc_req_id and vim.fn.pumvisible() == 1 then
              show_doc(extract_doc(resolved), my_doc_id)
            end
          end)
        end
      end, 0)
    end
  end))
end

local function on_complete_done()
  cancel_trigger()
  close_doc()
  local info = vim.v.completed_item
  if info and info.user_data and info.user_data ~= "" then
    local ok, data = pcall(vim.fn.json_decode, info.user_data)
    if ok and type(data) == "table" and data.lsp_item then
      local item = data.lsp_item
      local client = vim.lsp.get_client_by_id(data.client_id)
      local enc = (client and client.offset_encoding) or "utf-16"

      if item.additionalTextEdits and #item.additionalTextEdits > 0 then
        pcall(vim.lsp.util.apply_text_edits, item.additionalTextEdits, 0, enc)
      end

      if item.insertTextFormat == 2 and vim.snippet and vim.snippet.expand then
        local snippet_text = item.insertText or (item.textEdit and item.textEdit.newText)
        if snippet_text and snippet_text ~= "" then
          local word_inserted = info.word or ""
          if #word_inserted > 0 then
            local pos = vim.api.nvim_win_get_cursor(0)
            local row, col = pos[1] - 1, pos[2]
            local s_col = math.max(0, col - #word_inserted)
            pcall(vim.api.nvim_buf_set_text, 0, row, s_col, row, col, { "" })
            pcall(vim.api.nvim_win_set_cursor, 0, { row + 1, s_col })
          end
          pcall(vim.snippet.expand, snippet_text)
        end
      end
    end
  end
  local bufnr = vim.api.nvim_get_current_buf()
  last_done_buf = bufnr
  last_done_tick = vim.b[bufnr].changedtick
end

function M.setup()
  local group = vim.api.nvim_create_augroup("InkstoneCompletion", { clear = true })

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
      trigger_timer = vim.uv.new_timer()
      trigger_timer:start(80, 0, vim.schedule_wrap(function()
        if trigger_timer then
          trigger_timer:stop()
          trigger_timer:close()
          trigger_timer = nil
        end
        M.trigger(false)
      end))
    end,
  })

  vim.api.nvim_create_autocmd("CompleteChanged", {
    group = group,
    callback = on_complete_changed,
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
    callback = on_complete_done,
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
    callback = function()
      close_doc()
    end,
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

  local function scroll_doc(direction)
    if doc_win and vim.api.nvim_win_is_valid(doc_win) then
      local h = vim.api.nvim_win_get_height(doc_win)
      local total = vim.api.nvim_win_text_height and vim.api.nvim_win_text_height(doc_win, {}).all
        or vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(doc_win))
      if total > h then
        vim.api.nvim_win_call(doc_win, function()
          local key = direction > 0 and "<C-d>" or "<C-u>"
          vim.cmd("normal! " .. vim.api.nvim_replace_termcodes(key, true, false, true))
        end)
        local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
        if ui_ok then
          ui.update_scrollbar(doc_win)
        end
      end
      -- Consume <C-f>/<C-b> whenever doc float is visible so buffer cursor never shifts.
      return true
    end
    if vim.fn.pumvisible() == 1 then
      return true
    end
    return false
  end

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
