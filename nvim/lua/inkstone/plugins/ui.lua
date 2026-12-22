-- Shared rounded floating window helpers, automatic right-border scrollbars,
-- styled vim.ui.input/select, and keymap cheat sheet.
local M = {}

local sbar_ns = vim.api.nvim_create_namespace("InkstoneFloatScrollbar")
local scrollbars = {} -- parent_win -> { win = sbar_win, buf = sbar_buf }
local checked_sig = {} -- parent_win -> layout signature string
local title_state = {} -- parent_win -> { base_title, base_pos, applied_text, decorated }
local sync_pending = false

local function title_to_text(title)
  if type(title) == "string" then
    return title
  end
  if type(title) == "table" then
    local parts = {}
    for _, chunk in ipairs(title) do
      if type(chunk) == "table" and type(chunk[1]) == "string" then
        parts[#parts + 1] = chunk[1]
      elseif type(chunk) == "string" then
        parts[#parts + 1] = chunk
      end
    end
    return table.concat(parts, "")
  end
  return ""
end

local function update_scroll_hint(win, cfg, width, top, show)
  if top ~= 1 then
    return
  end
  local hint = vim.w[win].inkstone_scroll_hint
  if hint == false then
    return
  end
  if hint == nil then
    hint = "<C-f>/<C-b>"
  end

  local cur_text = title_to_text(cfg.title)
  local state = title_state[win]
  if not state or cur_text ~= state.applied_text then
    state = {
      base_title = cfg.title,
      base_pos = cfg.title_pos or (cur_text ~= "" and "center" or "right"),
      applied_text = cur_text,
      decorated = false,
    }
    title_state[win] = state
  end

  if show then
    local base_text = title_to_text(state.base_title)
    local new_title, new_pos, new_text
    if base_text == "" then
      local label = " " .. hint .. " "
      if vim.fn.strdisplaywidth(label) <= width - 2 then
        new_title = { { label, "FloatFooter" } }
        new_pos = "right"
        new_text = label
      end
    else
      local suffix = "· " .. hint .. " "
      local combined_text = base_text .. suffix
      if vim.fn.strdisplaywidth(combined_text) <= width - 2 then
        local chunks = {}
        if type(state.base_title) == "table" then
          for _, c in ipairs(state.base_title) do
            chunks[#chunks + 1] = c
          end
        else
          chunks[#chunks + 1] = { base_text, "FloatTitle" }
        end
        chunks[#chunks + 1] = { suffix, "FloatFooter" }
        new_title = chunks
        new_pos = state.base_pos
        new_text = combined_text
      end
    end

    if new_title and state.applied_text ~= new_text then
      if pcall(vim.api.nvim_win_set_config, win, { title = new_title, title_pos = new_pos }) then
        state.applied_text = new_text
        state.decorated = true
      end
    end
  elseif state.decorated then
    local restore = state.base_title
    local restore_opts
    if restore == nil or restore == "" or (type(restore) == "table" and #restore == 0) then
      restore_opts = { title = "" }
    else
      restore_opts = { title = restore, title_pos = state.base_pos or "center" }
    end
    if pcall(vim.api.nvim_win_set_config, win, restore_opts) then
      state.applied_text = title_to_text(restore)
      state.decorated = false
    end
  end
end

local function float_sig(win)
  local buf = vim.api.nvim_win_get_buf(win)
  local wpos = vim.api.nvim_win_get_position(win)
  local w = vim.api.nvim_win_get_width(win)
  local h = vim.api.nvim_win_get_height(win)
  local w0 = vim.fn.line("w0", win)
  local tick = vim.b[buf].changedtick or 0
  return string.format("%d:%d:%d:%d:%d:%d", wpos[1], wpos[2], w, h, w0, tick)
end

--- Close a window safely even when invoked under textlock (CompleteChanged / CompleteDonePre).
---@param win integer|nil
function M.close_win_safe(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  if pcall(vim.api.nvim_win_close, win, true) then
    return
  end
  vim.schedule(function()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end)
end

---@param parent_win integer|nil
function M.close_scrollbar(parent_win)
  if not parent_win then
    return
  end
  checked_sig[parent_win] = nil
  title_state[parent_win] = nil
  local entry = scrollbars[parent_win]
  scrollbars[parent_win] = nil
  if entry and entry.win then
    M.close_win_safe(entry.win)
  end
end

local function sweep_orphaned_scrollbars()
  for pwin in pairs(checked_sig) do
    if not vim.api.nvim_win_is_valid(pwin) then
      checked_sig[pwin] = nil
    end
  end
  for pwin in pairs(title_state) do
    if not vim.api.nvim_win_is_valid(pwin) then
      title_state[pwin] = nil
    end
  end
  for pwin, entry in pairs(scrollbars) do
    if not vim.api.nvim_win_is_valid(pwin) then
      scrollbars[pwin] = nil
      checked_sig[pwin] = nil
      title_state[pwin] = nil
      if entry and entry.win then
        M.close_win_safe(entry.win)
      end
    end
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.b[buf].inkstone_scrollbar == true then
      local pwin = vim.b[buf].inkstone_scrollbar_parent
      if not pwin or not vim.api.nvim_win_is_valid(pwin) then
        M.close_win_safe(win)
      end
    end
  end
end

local function border_offsets(border)
  if type(border) == "table" then
    local top = (border[2] and border[2] ~= "") and 1 or 0
    local right = (border[4] and border[4] ~= "") and 1 or 0
    local bottom = (border[6] and border[6] ~= "") and 1 or 0
    local left = (border[8] and border[8] ~= "") and 1 or 0
    return top, right, left, bottom
  elseif border and border ~= "none" and border ~= "" then
    return 1, 1, 1, 1
  end
  return 0, 0, 0, 0
end

local function visual_line_metrics(win, buf)
  local top_line = vim.fn.line("w0", win)
  if vim.wo[win].wrap and vim.api.nvim_win_text_height then
    local ok_all, all_info = pcall(vim.api.nvim_win_text_height, win, {})
    if ok_all and all_info and all_info.all then
      local scrolled = 0
      if top_line > 1 then
        local ok_top, top_info = pcall(vim.api.nvim_win_text_height, win, {
          start_row = 0,
          end_row = top_line - 2,
        })
        if ok_top and top_info and top_info.all then
          scrolled = top_info.all
        end
      end
      return all_info.all, scrolled
    end
  end
  return vim.api.nvim_buf_line_count(buf), math.max(0, top_line - 1)
end

--- Render or hide a 1-column scrollbar overlay along a floating window's right border.
---@param win integer|nil
---@return integer|nil scrollbar_win
function M.update_scrollbar(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    M.close_scrollbar(win)
    return nil
  end
  local cfg = vim.api.nvim_win_get_config(win)
  if not cfg or cfg.relative == "" then
    return nil
  end
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.b[buf].inkstone_scrollbar == true then
    return nil
  end
  local height = vim.api.nvim_win_get_height(win)
  local width = vim.api.nvim_win_get_width(win)
  if height < 2 or width < 2 then
    M.close_scrollbar(win)
    return nil
  end

  local total, scrolled = visual_line_metrics(win, buf)
  local top, right, left = border_offsets(cfg.border)
  if total <= height then
    update_scroll_hint(win, cfg, width, top, false)
    M.close_scrollbar(win)
    checked_sig[win] = float_sig(win)
    return nil
  end

  -- Use relative = "editor" with actual rendered win position/dimensions.
  -- Neovim resolves NE/SW/SE anchor flips on the second update_screen pass;
  -- the decoration provider below re-syncs automatically when wpos changes.
  local wpos = vim.api.nvim_win_get_position(win)
  local sbar_row = math.max(0, math.min(wpos[1] + top, math.max(0, vim.o.lines - 1)))
  local sbar_col = right == 1 and (wpos[2] + left + width) or (wpos[2] + left + width - 1)
  sbar_col = math.max(0, math.min(sbar_col, math.max(0, vim.o.columns - 1)))
  local sbar_height = math.min(height, math.max(1, vim.o.lines - sbar_row))
  if sbar_height < 2 then
    update_scroll_hint(win, cfg, width, top, false)
    M.close_scrollbar(win)
    checked_sig[win] = float_sig(win)
    return nil
  end

  local thumb_h = math.max(1, math.min(sbar_height - 1, math.floor(sbar_height * sbar_height / total + 0.5)))
  local max_scroll = math.max(1, total - height)
  local ratio = math.max(0, math.min(1, scrolled / max_scroll))
  local thumb_start = math.floor(ratio * (sbar_height - thumb_h) + 0.5)
  local zindex = (cfg.zindex or 50) + 1

  local lines = {}
  for i = 1, sbar_height do
    local is_thumb = (i - 1) >= thumb_start and (i - 1) < (thumb_start + thumb_h)
    lines[i] = is_thumb and "┃" or "│"
  end

  local entry = scrollbars[win]
  local sbuf, swin
  if entry and entry.buf and vim.api.nvim_buf_is_valid(entry.buf) then
    sbuf = entry.buf
  else
    sbuf = vim.api.nvim_create_buf(false, true)
    vim.bo[sbuf].bufhidden = "wipe"
    vim.bo[sbuf].buftype = "nofile"
    vim.bo[sbuf].swapfile = false
    vim.b[sbuf].inkstone_scrollbar = true
    vim.b[sbuf].inkstone_scrollbar_parent = win
  end

  vim.bo[sbuf].modifiable = true
  vim.api.nvim_buf_set_lines(sbuf, 0, -1, false, lines)
  vim.bo[sbuf].modifiable = false

  vim.api.nvim_buf_clear_namespace(sbuf, sbar_ns, 0, -1)
  for i = 1, sbar_height do
    local is_thumb = (i - 1) >= thumb_start and (i - 1) < (thumb_start + thumb_h)
    local hl = is_thumb and "InkstoneFloatThumb" or "InkstoneFloatSbar"
    vim.api.nvim_buf_add_highlight(sbuf, sbar_ns, hl, i - 1, 0, -1)
  end

  local win_opts = {
    relative = "editor",
    row = sbar_row,
    col = sbar_col,
    width = 1,
    height = sbar_height,
    style = "minimal",
    border = "none",
    focusable = false,
    zindex = zindex,
  }

  if entry and entry.win and vim.api.nvim_win_is_valid(entry.win) then
    swin = entry.win
    pcall(vim.api.nvim_win_set_config, swin, win_opts)
  else
    win_opts.noautocmd = true
    local ok, opened = pcall(vim.api.nvim_open_win, sbuf, false, win_opts)
    if not ok then
      return nil
    end
    swin = opened
    pcall(function()
      vim.wo[swin].winhighlight = "NormalFloat:InkstoneFloatSbar"
      vim.wo[swin].wrap = false
      vim.wo[swin].number = false
      vim.wo[swin].relativenumber = false
      vim.wo[swin].signcolumn = "no"
    end)
  end

  scrollbars[win] = { win = swin, buf = sbuf }
  update_scroll_hint(win, cfg, width, top, true)
  checked_sig[win] = float_sig(win)
  return swin
end

--- Exposed helper for testing scrollbar state directly.
function M._scrollbar_for(win)
  local entry = scrollbars[win]
  if entry and entry.win and vim.api.nvim_win_is_valid(entry.win) then
    return entry.win
  end
  return nil
end

--- Shield an interactive floating window buffer in Normal mode so stray keys
--- never escape to the editing buffer or trigger global leader/LSP/edit commands.
---@param buf integer
---@param opts table|nil  { mode = "readonly" | "strict", on_fallback = function|nil }
function M.lock_float_keys(buf, opts)
  opts = opts or {}
  local mode = opts.mode or "readonly"
  local fallback = opts.on_fallback or "<Nop>"
  local map_opts = { buffer = buf, silent = true, nowait = true }

  local function block(lhs)
    vim.keymap.set("n", lhs, fallback, map_opts)
  end

  if mode == "strict" then
    for code = 33, 126 do
      local ch = string.char(code)
      if ch == "<" then
        block("<lt>")
      elseif ch == "|" then
        block("<Bar>")
      else
        block(ch)
      end
    end
    for _, key in ipairs({
      "<Space>", "<Tab>", "<S-Tab>", "<BS>", "<Del>", "<CR>",
      "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<C-w>", "<C-o>", "<C-i>", "<C-t>", "<C-^>",
      "<C-a>", "<C-x>", "<C-r>", "<C-d>", "<C-u>", "<C-f>", "<C-b>", "<C-e>", "<C-y>",
      "<C-v>", "<C-n>", "<C-p>", "<C-g>",
    }) do
      block(key)
    end
    return
  end

  -- Readonly mode: preserve j/k/h/l/g/G/0/$/^/w/b/e/?/n/N/y/v/V/<C-d/u/f/b/e/y>
  -- while blocking window-escape, leader/LSP leaks, and buffer-mutating keys.
  for _, key in ipairs({
    "<Space>", "<BS>", "<Del>",
    "<C-w>", "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<C-o>", "<C-i>", "<C-t>", "<C-^>",
    "<C-a>", "<C-x>", "<C-r>",
    "K", "[", "]", "gd", "gD", "gy", "gi", "gr",
    "i", "I", "a", "A", "o", "O", "s", "S", "c", "C",
    "d", "D", "x", "X", "r", "R", "p", "P", "u", "U",
    "J", "~", ".", "=", "<lt>", ">", "&", "@", "Q", "Z", ":",
  }) do
    block(key)
  end
end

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

  if enter then
    M.lock_float_keys(buf, { mode = "readonly" })
    if not opts.no_q_close then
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
  end

  M.update_scrollbar(win)
  return buf, win
end

local readline_kill_ring = ""

local function rl_char_to_byte(line, cidx)
  local total = vim.fn.strchars(line)
  if cidx <= 0 then
    return 0
  end
  if cidx >= total then
    return #line
  end
  local b = vim.fn.byteidx(line, cidx)
  return b >= 0 and b or #line
end

local function rl_byte_to_char(line, bidx)
  if bidx <= 0 then
    return 0
  end
  if bidx >= #line then
    return vim.fn.strchars(line)
  end
  local c = vim.fn.charidx(line, bidx)
  return c >= 0 and c or vim.fn.strchars(line)
end

local function rl_is_space(ch)
  return ch == " " or ch == "\t" or ch == "\r" or ch == "\n"
end

local function rl_is_word(ch)
  if ch == "" or rl_is_space(ch) then
    return false
  end
  return #ch > 1 or ch:match("^[%w_]$") ~= nil
end

--- Attach UTF-8-safe Bash/Readline editing keymaps to a single-line prompt buffer.
--- Also disables auto-pairs (via inkstone_prompt) and removes global `jk` delay.
---@param buf integer
---@param opts table|nil  { min_col = integer, skip = table<string, boolean> }
function M.attach_readline(buf, opts)
  opts = opts or {}
  local min_col = math.max(0, opts.min_col or 0)
  local skip = opts.skip or {}
  vim.b[buf].inkstone_prompt = true

  -- Eliminate the global `jk -> <Esc>` timeoutlen lag while typing in prompts.
  vim.keymap.set("i", "jk", "jk", { buffer = buf, nowait = true, silent = true })

  local function read_state()
    local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
    local cur = vim.api.nvim_win_get_cursor(0)
    local bcol = cur[2]
    local total = vim.fn.strchars(line)
    local min_char = rl_byte_to_char(line, math.min(min_col, #line))
    local ccol = math.max(min_char, math.min(total, rl_byte_to_char(line, bcol)))
    return line, ccol, total, min_char
  end

  local on_change = opts.on_change

  local function apply_state(old_line, new_line, new_char)
    local total = vim.fn.strchars(new_line)
    local min_char = rl_byte_to_char(new_line, math.min(min_col, #new_line))
    local clamped = math.max(min_char, math.min(total, new_char))
    local changed = new_line ~= old_line
    if changed then
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { new_line })
    end
    local new_byte = rl_char_to_byte(new_line, clamped)
    pcall(vim.api.nvim_win_set_cursor, 0, { 1, new_byte })
    if changed and type(on_change) == "function" then
      pcall(on_change, new_line)
    end
  end

  local function char_at(line, idx)
    return vim.fn.strcharpart(line, idx, 1)
  end

  local function slice(line, s, len)
    if len <= 0 then
      return ""
    end
    return vim.fn.strcharpart(line, s, len)
  end

  local function prev_word_pos(line, ccol, min_char, space_delim)
    local i = ccol
    if space_delim then
      while i > min_char and rl_is_space(char_at(line, i - 1)) do
        i = i - 1
      end
      while i > min_char and not rl_is_space(char_at(line, i - 1)) do
        i = i - 1
      end
    else
      while i > min_char and not rl_is_word(char_at(line, i - 1)) do
        i = i - 1
      end
      while i > min_char and rl_is_word(char_at(line, i - 1)) do
        i = i - 1
      end
    end
    return i
  end

  local function next_word_pos(line, ccol, total)
    local i = ccol
    while i < total and not rl_is_word(char_at(line, i)) do
      i = i + 1
    end
    while i < total and rl_is_word(char_at(line, i)) do
      i = i + 1
    end
    return i
  end

  local function bind(lhs, fn)
    if skip[lhs] then
      return
    end
    vim.keymap.set("i", lhs, fn, { buffer = buf, silent = true, nowait = true })
  end

  local function move_bol()
    local line, _, _, min_char = read_state()
    apply_state(line, line, min_char)
  end
  local function move_eol()
    local line, _, total = read_state()
    apply_state(line, line, total)
  end
  local function move_left()
    local line, ccol, _, min_char = read_state()
    apply_state(line, line, math.max(min_char, ccol - 1))
  end
  local function move_right()
    local line, ccol, total = read_state()
    apply_state(line, line, math.min(total, ccol + 1))
  end
  local function move_prev_word()
    local line, ccol, _, min_char = read_state()
    apply_state(line, line, prev_word_pos(line, ccol, min_char, false))
  end
  local function move_next_word()
    local line, ccol, total = read_state()
    apply_state(line, line, next_word_pos(line, ccol, total))
  end
  local function delete_prev_char()
    local line, ccol, total, min_char = read_state()
    if ccol <= min_char then
      return
    end
    local new_line = slice(line, 0, ccol - 1) .. slice(line, ccol, total - ccol)
    apply_state(line, new_line, ccol - 1)
  end
  local function delete_next_char()
    local line, ccol, total = read_state()
    if ccol >= total then
      return
    end
    local new_line = slice(line, 0, ccol) .. slice(line, ccol + 1, total - ccol - 1)
    apply_state(line, new_line, ccol)
  end
  local function kill_range(from_c, to_c, move_to)
    local line, _, total = read_state()
    if to_c <= from_c then
      return
    end
    readline_kill_ring = slice(line, from_c, to_c - from_c)
    local new_line = slice(line, 0, from_c) .. slice(line, to_c, total - to_c)
    apply_state(line, new_line, move_to)
  end
  local function kill_unix_word()
    local line, ccol, _, min_char = read_state()
    local target = prev_word_pos(line, ccol, min_char, true)
    kill_range(target, ccol, target)
  end
  local function kill_prev_word()
    local line, ccol, _, min_char = read_state()
    local target = prev_word_pos(line, ccol, min_char, false)
    kill_range(target, ccol, target)
  end
  local function kill_next_word()
    local line, ccol, total = read_state()
    local target = next_word_pos(line, ccol, total)
    kill_range(ccol, target, ccol)
  end
  local function kill_to_bol()
    local _, ccol, _, min_char = read_state()
    kill_range(min_char, ccol, min_char)
  end
  local function kill_to_eol()
    local _, ccol, total = read_state()
    kill_range(ccol, total, ccol)
  end
  local function yank()
    if readline_kill_ring == "" then
      return
    end
    local line, ccol, total = read_state()
    local new_line = slice(line, 0, ccol) .. readline_kill_ring .. slice(line, ccol, total - ccol)
    apply_state(line, new_line, ccol + vim.fn.strchars(readline_kill_ring))
  end
  local function transpose()
    local line, ccol, total, min_char = read_state()
    if total - min_char < 2 or ccol <= min_char then
      return
    end
    local pos = ccol
    if pos == total then
      pos = pos - 1
    end
    if pos - 1 < min_char then
      return
    end
    local a = char_at(line, pos - 1)
    local b = char_at(line, pos)
    local new_line = slice(line, 0, pos - 1) .. b .. a .. slice(line, pos + 1, total - pos - 1)
    apply_state(line, new_line, math.min(total, pos + 1))
  end
  local function clear_line()
    local _, _, total, min_char = read_state()
    kill_range(min_char, total, min_char)
  end

  bind("<C-a>", move_bol)
  bind("<Home>", move_bol)
  bind("<C-e>", move_eol)
  bind("<End>", move_eol)
  bind("<C-b>", move_left)
  bind("<Left>", move_left)
  bind("<C-f>", move_right)
  bind("<Right>", move_right)
  bind("<M-b>", move_prev_word)
  bind("<A-b>", move_prev_word)
  bind("<C-Left>", move_prev_word)
  bind("<M-f>", move_next_word)
  bind("<A-f>", move_next_word)
  bind("<C-Right>", move_next_word)
  bind("<C-h>", delete_prev_char)
  bind("<BS>", delete_prev_char)
  bind("<C-d>", delete_next_char)
  bind("<Del>", delete_next_char)
  bind("<C-w>", kill_unix_word)
  bind("<M-BS>", kill_prev_word)
  bind("<A-BS>", kill_prev_word)
  bind("<M-d>", kill_next_word)
  bind("<A-d>", kill_next_word)
  bind("<C-u>", kill_to_bol)
  bind("<C-k>", kill_to_eol)
  bind("<C-y>", yank)
  bind("<C-t>", transpose)
  bind("<C-l>", clear_line)
end

local function install_ui_input()
  vim.ui.input = function(opts, on_confirm)
    opts = opts or {}
    local prompt = vim.trim((opts.prompt or "Input"):gsub("\n", " "):gsub(":%s*$", ""))
    local default = opts.default or ""
    local want_height = math.max(1, tonumber(opts.height) or 1)
    local want_wrap = opts.wrap == true or want_height > 1
    local auto_w = math.max(40, vim.fn.strdisplaywidth(prompt) + vim.fn.strdisplaywidth(default) + 14)
    local req_w = tonumber(opts.width) or (want_wrap and 84 or auto_w)
    local width = math.min(req_w, math.max(30, vim.o.columns - 8))
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"

    local win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      width = width,
      height = want_height,
      row = math.max(1, math.floor((vim.o.lines - want_height) / 2) - 1),
      col = math.max(0, math.floor((vim.o.columns - width) / 2)),
      style = "minimal",
      border = "rounded",
      title = " > " .. (prompt ~= "" and prompt or "Input") .. " ",
      title_pos = "left",
    })
    vim.wo[win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:InkstonePickerPrompt"
    if want_wrap then
      vim.wo[win].wrap = true
      vim.wo[win].linebreak = true
      vim.wo[win].breakindent = true
    end

    local finished = false
    local function finish(value)
      if finished then return end
      finished = true
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      pcall(vim.cmd.stopinsert)
      vim.schedule(function()
        on_confirm(value)
      end)
    end

    if default ~= "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { default })
      pcall(vim.api.nvim_win_set_cursor, win, { 1, #default })
    end

    M.lock_float_keys(buf, { mode = "strict" })
    M.attach_readline(buf)

    local o = { buffer = buf, silent = true, nowait = true }
    vim.keymap.set("n", "i", function() vim.cmd.startinsert({ bang = true }) end, o)
    vim.keymap.set("n", "a", function() vim.cmd.startinsert({ bang = true }) end, o)
    vim.keymap.set({ "i", "n" }, "<CR>", function()
      local raw_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      local text = want_wrap and vim.trim(table.concat(raw_lines, " ")) or (raw_lines[1] or "")
      finish(text)
    end, o)
    vim.keymap.set({ "i", "n" }, "<Esc>", function()
      finish(nil)
    end, o)
    vim.keymap.set({ "i", "n" }, "<C-c>", function()
      finish(nil)
    end, o)

    vim.api.nvim_create_autocmd("BufLeave", {
      buffer = buf,
      once = true,
      callback = function()
        if not finished then
          vim.schedule(function()
            finish(nil)
          end)
        end
      end,
    })

    if #vim.api.nvim_list_uis() > 0 then
      vim.cmd.startinsert({ bang = true })
    end
  end
end

local function install_ui_select()
  local fallback = vim.ui.select
  vim.ui.select = function(items, opts, on_choice)
    local is_headless = #vim.api.nvim_list_uis() == 0
    if is_headless then
      return fallback(items, opts, on_choice)
    end
    local ok, picker = pcall(require, "inkstone.plugins.picker")
    if ok and type(picker.select) == "function" then
      return picker.select(items, opts, on_choice)
    end
    return fallback(items, opts, on_choice)
  end
end

local help_ns = vim.api.nvim_create_namespace("InkstoneKeymapsHelp")

local function fit_help_width(str, max_w)
  if max_w <= 1 then
    return ""
  end
  if vim.fn.strdisplaywidth(str) <= max_w then
    return str
  end
  local total = vim.fn.strchars(str)
  local target = max_w - 1
  local lo, hi = 0, total
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if vim.fn.strdisplaywidth(vim.fn.strcharpart(str, 0, mid)) <= target then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return vim.fn.strcharpart(str, 0, lo) .. "…"
end

local function pad_help_right(str, width)
  local clipped = fit_help_width(str, width)
  local dw = vim.fn.strdisplaywidth(clipped)
  if dw < width then
    return clipped .. string.rep(" ", width - dw)
  end
  return clipped
end

local function keymap_sections()
  local left = {
    {
      title = "Basic & Windows",
      rows = {
        { "jk (insert)", "Exit insert mode" },
        { "<Esc> (normal)", "Clear search highlight" },
        { "<C-h/j/k/l>", "Move between splits" },
        { "<A-Arrows>", "Resize splits" },
        { "<leader>bn / bp", "Next / previous buffer" },
        { "<leader>bd", "Delete buffer" },
        { "<leader>q", "Toggle quickfix list" },
        { "gcc / gc", "Toggle comment (built-in)" },
      },
    },
    {
      title = "Fuzzy Picker  (:Picker <subcommand>)",
      rows = {
        { "<C-p> / <leader>ff", "Find files" },
        { "<leader>fg", "Live grep" },
        { "<leader>fb", "Buffers" },
        { "<leader>fr", "Recent files" },
        { "<leader>fd", "Workspace diagnostics" },
        { "<leader>fn", "Org notes & headings" },
        { "<leader>fs / fS", "Doc / workspace symbols" },
        { "<leader>fc / fk", "Commands / keymaps" },
        { "<leader>fh / fp", "Help / resume picker" },
        { note = "  <C-n/p> move · <M-j/k> preview · Bash RL · <CR> open" },
      },
    },
    {
      title = "Git  (:Git [args])",
      rows = {
        { "]h / [h", "Next / previous hunk" },
        { "<leader>gp / gb", "Preview hunk / line blame" },
        { "<leader>gs / gr", "Stage / reset hunk" },
        { "<leader>gd", "Vertical diff vs index" },
        { "<leader>gg", "Interactive Git status" },
      },
    },
    {
      title = "Panels",
      rows = {
        { "<leader>e / E", "Toggle / reveal Explorer" },
        { "<leader>o", "Toggle Outline (ctags)" },
      },
    },
    {
      title = "Sessions & Languages",
      rows = {
        { "<leader>ss / sl", "Save / load session" },
        { "<leader>sr / sd", "Restore cwd / delete" },
        { "<leader>r (Go)", "Run file in terminal" },
        { "Dart", "Auto-format on save" },
      },
    },
  }

  local right = {
    {
      title = "AI (ACP)",
      rows = {
        { "<leader>ac (n/v)", "Multi-session AI Chat" },
        { note = "    (S: sessions · N: new · F: files · C: tray · M: model)" },
        { note = "    (<C-x>: multi @file · f: fork · L: import remote)" },
        { "<leader>aa (n/v)", "Analyze buffer / sel (L1)" },
        { "<leader>aA", "Deep repo review (read)" },
        { "<leader>aD", "Review uncommitted diff" },
        { "<leader>af", "Preview Diff & apply fix" },
        { "<leader>al", "Suggestions (Y/U/D/S, /)" },
        { "<leader>ar (n/v)", "Refactor block / sel" },
        { "<leader>am", "Switch model (Helium)" },
        { "<leader>at / ax", "Toggle auto / clear diag" },
        { "<leader>as", "ACP status, tokens, quota" },
        { note = "  :AiAnalyze :AiReview :AiReviewDiff :AiContext :AiChat" },
        { note = "  :InkstoneFeedback :InkstoneNote :InkstoneDev :InkstoneReload" },
      },
    },
    {
      title = "LSP & Completion",
      rows = {
        { "gd / gD", "Definition / declaration" },
        { "gy / gi / gr", "Type def / impl / refs" },
        { "K", "Hover documentation" },
        { "[d / ]d  [g / ]g", "Prev / next diagnostic" },
        { "<leader>d", "Line diagnostic float" },
        { "<leader>rn", "Rename symbol" },
        { "<leader>ca (n/v)", "Code action" },
        { "<leader>lf (n/v)", "Format buffer / selection" },
        { "<leader>lo", "Organize imports" },
        { "<leader>cl", "Run code lens" },
        { "<leader>th", "Toggle inlay hints" },
        { "<C-k> (insert)", "Signature help" },
        { "<C-Space> (ins)", "Trigger completion" },
        { "<Tab> / <S-Tab>", "Next/prev or snippet jump" },
        { "<C-f> / <C-b>", "Scroll hover / LSP float" },
        { "<C-o> / <C-i>", "Jump back / fwd (center)" },
        { note = "  :LspInfo :LspRestart :Format :OR" },
      },
    },
    {
      title = "Org & Notes  (:Org*)",
      rows = {
        { "<leader>na / nc", "Agenda / quick capture" },
        { "<leader>nj / n?", "Today journal / Org help" },
        { "<leader>ns / nw", "Git sync / AI weekly report" },
        { "<leader>ni / no", "Clock in / clock out" },
        { note = "  md: <Tab> fold · <M-h/l/j/k> tree · gd link · nt/np/nd/n=/nU" },
      },
    },
  }

  return left, right
end

local function flatten_sections(sections, col_w)
  local out = {}
  local key_w = math.min(20, math.max(15, math.floor(col_w * 0.36)))
  for si, sec in ipairs(sections) do
    if si > 1 then
      out[#out + 1] = { text = "", kind = "blank" }
    end
    out[#out + 1] = { text = sec.title, kind = "header" }
    for _, row in ipairs(sec.rows) do
      if row.note then
        out[#out + 1] = { text = row.note, kind = "note" }
      else
        local key_part = "  " .. pad_help_right(row[1], key_w)
        local line = key_part .. " " .. row[2]
        out[#out + 1] = { text = line, kind = "item", key_end = #key_part }
      end
    end
  end
  return out
end

--- Build a responsive 2-column (or narrow single-column) keymap cheat sheet.
---@param max_width integer
---@return table { lines, highlights, two_col, width }
function M._build_keymaps_help(max_width)
  local left_secs, right_secs = keymap_sections()
  local sep = " │ "
  local sep_w = 3
  local lines = {}
  local hls = {}

  local function push_hl(row, col_s, col_e, group)
    hls[#hls + 1] = { row = row, col_s = col_s, col_e = col_e, group = group }
  end

  local two_col = max_width >= 104
  if two_col then
    local col_w = math.min(60, math.floor((max_width - sep_w) / 2))
    local total_w = col_w * 2 + sep_w
    local left_rows = flatten_sections(left_secs, col_w)
    local right_rows = flatten_sections(right_secs, col_w)
    local n = math.max(#left_rows, #right_rows)

    lines[1] = "Inkstone Neovim Keymaps  (Leader: <Space>)"
    push_hl(0, 0, -1, "Title")
    lines[2] = string.rep("─", total_w)
    push_hl(1, 0, -1, "FloatBorder")

    for i = 1, n do
      local lrow = left_rows[i] or { text = "", kind = "blank" }
      local rrow = right_rows[i] or { text = "", kind = "blank" }
      local ltext = pad_help_right(lrow.text, col_w)
      local rtext = fit_help_width(rrow.text, col_w)
      local full = ltext .. sep .. rtext
      local r_idx = #lines
      lines[#lines + 1] = full

      local sep_start = #ltext
      local right_start = sep_start + #sep
      push_hl(r_idx, sep_start, right_start, "FloatBorder")

      if lrow.kind == "header" then
        push_hl(r_idx, 0, sep_start, "Title")
      elseif lrow.kind == "item" then
        push_hl(r_idx, 0, math.min(lrow.key_end, sep_start), "Special")
      elseif lrow.kind == "note" then
        push_hl(r_idx, 0, sep_start, "Comment")
      end

      if rrow.kind == "header" then
        push_hl(r_idx, right_start, -1, "Title")
      elseif rrow.kind == "item" then
        push_hl(r_idx, right_start, right_start + math.min(rrow.key_end, #rtext), "Special")
      elseif rrow.kind == "note" then
        push_hl(r_idx, right_start, -1, "Comment")
      end
    end

    lines[#lines + 1] = string.rep("─", total_w)
    push_hl(#lines - 1, 0, -1, "FloatBorder")
    lines[#lines + 1] = "Press q or <Esc> to close."
    push_hl(#lines - 1, 0, -1, "FloatFooter")
    return { lines = lines, highlights = hls, two_col = true, width = total_w }
  end

  -- Single-column fallback for narrow terminals (keep AI (ACP) near the top).
  local ordered = { right_secs[1] }
  for _, s in ipairs(left_secs) do ordered[#ordered + 1] = s end
  for i = 2, #right_secs do ordered[#ordered + 1] = right_secs[i] end

  local total_w = math.min(72, max_width)
  local rows = flatten_sections(ordered, total_w)
  lines[1] = "Inkstone Neovim Keymaps  (Leader: <Space>)"
  push_hl(0, 0, -1, "Title")
  lines[2] = string.rep("─", total_w)
  push_hl(1, 0, -1, "FloatBorder")
  for _, row in ipairs(rows) do
    local r_idx = #lines
    lines[#lines + 1] = fit_help_width(row.text, total_w)
    if row.kind == "header" then
      push_hl(r_idx, 0, -1, "Title")
    elseif row.kind == "item" then
      push_hl(r_idx, 0, row.key_end, "Special")
    elseif row.kind == "note" then
      push_hl(r_idx, 0, -1, "Comment")
    end
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Press q or <Esc> to close."
  push_hl(#lines - 1, 0, -1, "FloatFooter")
  return { lines = lines, highlights = hls, two_col = false, width = total_w }
end

function M.show_keymaps_help()
  local built = M._build_keymaps_help(math.max(40, vim.o.columns - 6))
  local buf = M.float_win(built.lines, {
    title = "Keymaps Cheat Sheet",
    filetype = "inkstone_help",
    width = built.width,
    height = math.min(#built.lines, math.max(8, vim.o.lines - 4)),
    cursorline = true,
  })
  vim.api.nvim_buf_clear_namespace(buf, help_ns, 0, -1)
  for _, h in ipairs(built.highlights) do
    pcall(vim.api.nvim_buf_add_highlight, buf, help_ns, h.group, h.row, h.col_s, h.col_e)
  end
end

function M.setup()
  install_ui_input()
  install_ui_select()

  local group = vim.api.nvim_create_augroup("InkstoneFloatScrollbar", { clear = true })

  local function sync_all_scrollbars()
    sweep_orphaned_scrollbars()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) then
        local cfg = vim.api.nvim_win_get_config(win)
        if cfg and cfg.relative ~= "" then
          M.update_scrollbar(win)
        end
      end
    end
  end

  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      vim.schedule(sync_all_scrollbars)
      -- Follow-up sync after Neovim finishes NE/SW/SE anchor layout & clamping.
      vim.defer_fn(sync_all_scrollbars, 30)
    end,
  })

  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      sweep_orphaned_scrollbars()
      local seen = {}
      if type(vim.v.event) == "table" then
        for key in pairs(vim.v.event) do
          local w = tonumber(key)
          if w and not seen[w] then
            seen[w] = true
            M.update_scrollbar(w)
          end
        end
      end
      local cur = vim.api.nvim_get_current_win()
      if not seen[cur] then
        M.update_scrollbar(cur)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    group = group,
    callback = sync_all_scrollbars,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed then
        M.close_scrollbar(closed)
      end
      sweep_orphaned_scrollbars()
    end,
  })

  -- Catch Neovim's second-pass layout update for NE/SW/SE anchored & clamped floats.
  vim.api.nvim_set_decoration_provider(sbar_ns, {
    on_end = function()
      if sync_pending then
        return
      end
      local dirty = false
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(win) then
          local cfg = vim.api.nvim_win_get_config(win)
          if cfg and cfg.relative ~= "" and not cfg.hide then
            local buf = vim.api.nvim_win_get_buf(win)
            if vim.b[buf].inkstone_scrollbar ~= true then
              if checked_sig[win] ~= float_sig(win) then
                dirty = true
                break
              end
            end
          end
        end
      end
      if dirty then
        sync_pending = true
        vim.schedule(function()
          sync_pending = false
          sync_all_scrollbars()
        end)
      end
    end,
  })

  vim.api.nvim_create_user_command("KeymapsHelp", function()
    M.show_keymaps_help()
  end, { desc = "Show keymap cheat sheet" })

  vim.keymap.set("n", "<leader>?", M.show_keymaps_help, { desc = "Show keymap cheat sheet" })
  vim.keymap.set("n", "<leader>？", M.show_keymaps_help, { desc = "Show keymap cheat sheet (fullwidth ?)" })
end

return M
