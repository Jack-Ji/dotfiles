-- Shared rounded floating window helpers, automatic right-border scrollbars,
-- styled vim.ui.input/select, and keymap cheat sheet.
local M = {}

--- Highlight a line range using extmarks (replaces deprecated nvim_buf_add_highlight).
---@param buf integer
---@param ns integer
---@param group string
---@param row integer 0-indexed line number
---@param col_s integer|nil 0-indexed start byte column
---@param col_e integer|nil 0-indexed exclusive end byte column (-1 or nil highlights to EOL)
---@param priority integer|nil optional extmark priority
function M.add_hl(buf, ns, group, row, col_s, col_e, priority)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  if not line then
    return
  end
  local sc = math.max(0, math.min(col_s or 0, #line))
  local to_eol = (col_e == nil or col_e < 0)
  local ec = to_eol and #line or math.max(sc, math.min(col_e, #line))
  local ext_opts = {
    end_row = row,
    end_col = ec,
    hl_group = group,
    hl_eol = to_eol,
    strict = false,
  }
  if priority ~= nil then
    ext_opts.priority = priority
  end
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, sc, ext_opts)
end

--- Build a horizontal divider matching target display width (min 16).
---@param width integer|nil
---@return string
function M.divider(width)
  return string.rep("─", math.max(16, math.floor(tonumber(width) or 60)))
end

local kv_default_ns = vim.api.nvim_create_namespace("InkstoneKvPanel")

--- Apply unified semantic highlights to read-only key-value / status info buffers.
---@param buf integer
---@param ns integer|nil
---@param opts table|nil { no_title = boolean|nil }
function M.style_kv_buf(buf, ns, opts)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  opts = opts or {}
  ns = ns or kv_default_ns
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for idx, line in ipairs(lines) do
    local r0 = idx - 1
    local trimmed = vim.trim(line)
    if trimmed == "" then
      -- skip blank line
    elseif r0 == 0 and not opts.no_title and not line:match("^%s*[%w%s%-/_]+:%s+%S") then
      M.add_hl(buf, ns, "Title", r0, 0, -1)
    elseif trimmed:gsub("─", "") == "" or trimmed:match("^%-+$") then
      M.add_hl(buf, ns, "FloatBorder", r0, 0, -1)
    elseif trimmed:match("^%(.*%)$") then
      M.add_hl(buf, ns, "InkstoneFeedbackMuted", r0, 0, -1)
    else
      local ks, ke = line:find("^%s*[%w][%w%s%-/_()]*:")
      if ks and ke then
        local rest = vim.trim(line:sub(ke + 1))
        if rest == "" then
          M.add_hl(buf, ns, "Title", r0, 0, -1)
        else
          M.add_hl(buf, ns, "InkstoneFeedbackMenuDesc", r0, 0, ke)
          local low = rest:lower()
          local vhl = nil
          if low == "true" or low == "ok" or low == "on" or low:match("^on%s")
            or low == "online" or low == "ready" or low == "idle" or low:match("^synced")
            or low:match("^up_to_date") or low:match("^pulled")
          then
            vhl = "DiagnosticOk"
          elseif low == "false" or low == "off" or low:match("^off%s")
            or low == "none" or low == "(none)" or low == "n/a" or low == "never"
            or low:match("^%(not ") or low == "missing"
          then
            vhl = "InkstoneFeedbackMuted"
          elseif low:match("^error") or low:match("^fetch_error") or low:match("^offline") or low:match("^conflict")
            or low:match("^failed") or low:match("^unavailable")
          then
            vhl = "DiagnosticError"
          elseif low:match("^paused") or low:match("^loading") or low:match("^syncing")
            or low:match("^cancelled") or low:match("^fetched_")
            or low:match("^switching") or low:match("^ai:switch") or low:match("^analyse")
            or low:match("^chat") or low:match("^feedback") or low:match("^checking")
          then
            vhl = "WarningMsg"
          elseif line:match("^%s*Commit:") or line:match("^%s*Branch:") or line:match("^%s*Date:")
            or line:match("^%s*Today total:") or line:match("^%s*Last 7 days:")
          then
            vhl = "InkstoneOrgDate"
          end
          if vhl then
            M.add_hl(buf, ns, vhl, r0, ke, -1)
          end
        end
      end

      -- Bracket status badges ([OK] / [missing]).
      local ok_s, ok_e = line:find("%[OK%s*%]")
      if ok_s then M.add_hl(buf, ns, "DiagnosticOk", r0, ok_s - 1, ok_e) end
      local ms_s, ms_e = line:find("%[missing%]")
      if ms_s then M.add_hl(buf, ns, "InkstoneFeedbackMuted", r0, ms_s - 1, ms_e) end

      -- Quota bar coloring (█░) based on remaining percentage.
      local bar_s, bar_e = line:find("[█░]+")
      if bar_s then
        local left_pct = tonumber(line:match("(%d+)%%%s*left"))
        local bhl = "DiagnosticInfo"
        if left_pct then
          if left_pct >= 70 then bhl = "DiagnosticOk"
          elseif left_pct >= 30 then bhl = "WarningMsg"
          else bhl = "DiagnosticError" end
        end
        M.add_hl(buf, ns, bhl, r0, bar_s - 1, bar_e)
      end

      -- Short commit SHA at start of indented commit log line.
      local sha_s, sha_e = line:find("^  %x%x%x%x%x%x%x+")
      if sha_s then
        M.add_hl(buf, ns, "InkstoneOrgDate", r0, 2, sha_e)
      end
    end
  end
end

local sbar_ns = vim.api.nvim_create_namespace("InkstoneFloatScrollbar")
local scrollbars = {} -- parent_win -> { win = sbar_win, buf = sbar_buf }
local checked_sig = {} -- parent_win -> layout signature string
local title_state = {} -- parent_win -> { base_title, base_pos, applied_text, decorated }
local sync_pending = false
local in_sweep = false
local active_confirm = nil
local modal_stack = {} -- list of { id = int, wins = { [win]=true }, primary_win = win, restore_insert = bool }

local function is_helper_buf(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  return vim.b[buf].inkstone_scrollbar == true
    or vim.b[buf].inkstone_no_scrollbar == true
    or vim.b[buf].inkstone_modal_backdrop == true
end
local modal_next_id = 0
local modal_bouncing = false
local modal_bounce_pending = false
local modal_backdrop = { buf = nil, win = nil }
local search_isolation = {
  active = false,
  saved_reg = nil,
  saved_regtype = nil,
  saved_hlsearch = 0,
  saved_winhl = {},
}

local function is_modal_win(win)
  if modal_backdrop.win == win then
    return true
  end
  for _, entry in ipairs(modal_stack) do
    if entry.wins and entry.wins[win] then
      return true
    end
  end
  return false
end

M.is_modal_win = is_modal_win

--- Return true when at least one active modal float is currently on the stack.
---@return boolean
function M.has_active_modal()
  for _, entry in ipairs(modal_stack) do
    if entry.wins then
      for w in pairs(entry.wins) do
        if vim.api.nvim_win_is_valid(w) then
          return true
        end
      end
    end
  end
  return false
end

--- Suppress Search/CurSearch/IncSearch on background windows while a modal float
--- is open, and restore the original `/` register & hlsearch state on close (`#99`).
local function begin_search_isolation()
  if not search_isolation.active then
    pcall(vim.api.nvim_set_hl, 0, "InkstoneNoSearch", {})
    search_isolation.saved_reg = vim.fn.getreg("/")
    search_isolation.saved_regtype = vim.fn.getregtype("/")
    search_isolation.saved_hlsearch = vim.v.hlsearch
    search_isolation.saved_winhl = {}
    search_isolation.active = true
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and not is_modal_win(w) then
      local b = vim.api.nvim_win_get_buf(w)
      if not is_helper_buf(b) and search_isolation.saved_winhl[w] == nil then
        local orig = vim.wo[w].winhighlight or ""
        search_isolation.saved_winhl[w] = orig
        local suppress = "Search:InkstoneNoSearch,CurSearch:InkstoneNoSearch,IncSearch:InkstoneNoSearch"
        local next_hl = orig ~= "" and (orig .. "," .. suppress) or suppress
        pcall(function() vim.wo[w].winhighlight = next_hl end)
      end
    end
  end
end

local function end_search_isolation()
  if not search_isolation.active then
    return
  end
  for w, orig in pairs(search_isolation.saved_winhl) do
    if vim.api.nvim_win_is_valid(w) then
      pcall(function() vim.wo[w].winhighlight = orig end)
    end
  end
  local reg = search_isolation.saved_reg
  local regtype = search_isolation.saved_regtype
  local hls = search_isolation.saved_hlsearch
  search_isolation.active = false
  search_isolation.saved_winhl = {}
  search_isolation.saved_reg = nil
  search_isolation.saved_regtype = nil
  search_isolation.saved_hlsearch = 0
  local function restore_search()
    if reg ~= nil then
      pcall(vim.fn.setreg, "/", reg, regtype or "v")
    end
    if (hls or 0) == 0 then
      pcall(vim.cmd, "nohlsearch")
    end
  end
  restore_search()
  vim.schedule(restore_search)
end

local function close_modal_backdrop()
  if modal_backdrop.win and vim.api.nvim_win_is_valid(modal_backdrop.win) then
    pcall(vim.api.nvim_win_close, modal_backdrop.win, true)
  end
  modal_backdrop.win = nil
end

local function ensure_modal_backdrop()
  if #modal_stack == 0 then
    close_modal_backdrop()
    return
  end
  local width = math.max(1, vim.o.columns)
  local height = math.max(1, vim.o.lines - 1)
  if not (modal_backdrop.buf and vim.api.nvim_buf_is_valid(modal_backdrop.buf)) then
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].swapfile = false
    vim.b[buf].inkstone_no_scrollbar = true
    vim.b[buf].inkstone_modal_backdrop = true
    local mopts = { buf = buf, silent = true, nowait = true }
    for _, key in ipairs({
      "<LeftMouse>", "<RightMouse>", "<MiddleMouse>",
      "<2-LeftMouse>", "<3-LeftMouse>", "<4-LeftMouse>",
      "<LeftDrag>", "<LeftRelease>", "<RightDrag>", "<RightRelease>",
      "<ScrollWheelUp>", "<ScrollWheelDown>", "<ScrollWheelLeft>", "<ScrollWheelRight>",
    }) do
      vim.keymap.set({ "n", "i", "v", "c", "t" }, key, "<Nop>", mopts)
    end
    modal_backdrop.buf = buf
  end
  local cfg = {
    relative = "editor",
    row = 0,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = "none",
    focusable = true,
    mouse = true,
    zindex = 40,
  }
  if modal_backdrop.win and vim.api.nvim_win_is_valid(modal_backdrop.win) then
    pcall(vim.api.nvim_win_set_config, modal_backdrop.win, cfg)
  else
    cfg.noautocmd = true
    local ok, w = pcall(vim.api.nvim_open_win, modal_backdrop.buf, false, cfg)
    if ok and w then
      modal_backdrop.win = w
      pcall(function()
        vim.wo[w].winhighlight = "Normal:InkstoneModalBackdrop,NormalFloat:InkstoneModalBackdrop"
        vim.wo[w].winblend = 78
        vim.wo[w].cursorline = false
        vim.wo[w].number = false
        vim.wo[w].relativenumber = false
        vim.wo[w].signcolumn = "no"
      end)
    end
  end
end

local function prune_modals()
  for i = #modal_stack, 1, -1 do
    local entry = modal_stack[i]
    local any_valid = false
    local fallback = nil
    for w in pairs(entry.wins) do
      if vim.api.nvim_win_is_valid(w) then
        any_valid = true
        if not fallback then
          fallback = w
        end
      else
        entry.wins[w] = nil
      end
    end
    if not any_valid then
      table.remove(modal_stack, i)
    elseif not entry.primary_win or not vim.api.nvim_win_is_valid(entry.primary_win) then
      entry.primary_win = fallback
    end
  end
  if #modal_stack == 0 then
    close_modal_backdrop()
    end_search_isolation()
  end
end

local function in_lower_modal(win)
  for i = 1, #modal_stack - 1 do
    if modal_stack[i].wins[win] then
      return true
    end
  end
  return false
end

--- Register a modal dialog window group so mouse clicks cannot leak focus to underlying buffers.
---@param spec table { wins = integer[], primary_win = integer|nil, restore_insert = boolean|nil }
---@return integer modal_id
function M.push_modal(spec)
  spec = spec or {}
  prune_modals()
  modal_next_id = modal_next_id + 1
  local wins_set = {}
  local primary = spec.primary_win
  for _, w in ipairs(spec.wins or {}) do
    if w and vim.api.nvim_win_is_valid(w) then
      wins_set[w] = true
      if not primary then
        primary = w
      end
    end
  end
  if primary and vim.api.nvim_win_is_valid(primary) then
    wins_set[primary] = true
  end
  local id = modal_next_id
  modal_stack[#modal_stack + 1] = {
    id = id,
    wins = wins_set,
    primary_win = primary,
    restore_insert = spec.restore_insert == true,
  }
  ensure_modal_backdrop()
  begin_search_isolation()
  return id
end

---@param id integer|nil
function M.pop_modal(id)
  if not id then
    return
  end
  for i = #modal_stack, 1, -1 do
    if modal_stack[i].id == id then
      table.remove(modal_stack, i)
      break
    end
  end
  if #modal_stack == 0 then
    close_modal_backdrop()
    end_search_isolation()
  end
end

---@return table|nil
function M.top_modal()
  prune_modals()
  return modal_stack[#modal_stack]
end

---@return boolean
function M.is_modal_active()
  return M.top_modal() ~= nil
end

M._backdrop_win = function()
  return (modal_backdrop.win and vim.api.nvim_win_is_valid(modal_backdrop.win)) and modal_backdrop.win or nil
end

local function bounce_to_modal()
  modal_bounce_pending = false
  if modal_bouncing then
    return
  end
  if vim.fn.getcmdwintype() ~= "" or vim.fn.mode(1):sub(1, 1) == "c" then
    return
  end
  local top = M.top_modal()
  if not top then
    return
  end
  local cur = vim.api.nvim_get_current_win()
  if top.wins[cur] then
    top.primary_win = cur
    return
  end
  if vim.api.nvim_win_is_valid(cur) then
    local buf = vim.api.nvim_win_get_buf(cur)
    if vim.b[buf].inkstone_modal_backdrop ~= true then
      local cfg = vim.api.nvim_win_get_config(cur)
      if cfg and cfg.relative ~= "" and cfg.focusable ~= false and not in_lower_modal(cur) then
        return
      end
    end
  end
  if top.primary_win and vim.api.nvim_win_is_valid(top.primary_win) then
    modal_bouncing = true
    pcall(vim.api.nvim_set_current_win, top.primary_win)
    if top.restore_insert and #vim.api.nvim_list_uis() > 0 and vim.fn.mode(1):sub(1, 1) ~= "i" then
      pcall(vim.cmd.startinsert, { bang = true })
    end
    modal_bouncing = false
  end
end

--- Compute a preview float row and clamped height directly adjacent to the cursor
--- row without overlapping it (`#92`).
---@param parent_win integer
---@param want_h integer
---@param opts table|nil { anchor_top = boolean|nil }
---@return integer row, integer height
function M.place_preview_avoiding_cursor(parent_win, want_h, opts)
  opts = opts or {}
  local ph = math.max(2, want_h or 2)
  if not parent_win or not vim.api.nvim_win_is_valid(parent_win) then
    return 1, ph
  end
  local ppos = vim.api.nvim_win_get_position(parent_win)
  local cur_row = vim.api.nvim_win_get_cursor(parent_win)[1]
  local top_row = vim.fn.line("w0", parent_win)
  local cur_screen_row = ppos[1] + math.max(0, cur_row - top_row)
  local ok_sp, sp = pcall(vim.fn.screenpos, parent_win, cur_row, 1)
  if ok_sp and type(sp) == "table" and (sp.row or 0) > 0 then
    cur_screen_row = sp.row - 1
  end
  local max_bottom = math.max(4, vim.o.lines - 2)

  if opts.anchor_top then
    local max_top_h = math.max(2, math.floor(vim.o.lines * 0.45) - 2)
    return 1, math.min(ph, max_top_h)
  end

  -- A bordered float of content height `ph` at `row` occupies screen rows [row .. row + ph + 1].
  -- 1) Prefer directly below the cursor row (adjacent).
  local after_cur = cur_screen_row + 1
  if after_cur + ph + 1 <= max_bottom then
    return after_cur, ph
  end
  -- 2) Otherwise prefer directly above the cursor row (adjacent).
  local above_cur = cur_screen_row - ph - 2
  if above_cur >= 0 then
    return above_cur, ph
  end
  -- 3) Neither fits unclipped: pick whichever side has more space and clamp height.
  local avail_below = math.max(0, max_bottom - (cur_screen_row + 1) - 1)
  local avail_above = math.max(0, cur_screen_row - 2)
  if avail_below >= avail_above then
    local clamped = math.max(2, math.min(ph, avail_below))
    return cur_screen_row + 1, clamped
  else
    local clamped = math.max(2, math.min(ph, avail_above))
    return math.max(0, cur_screen_row - clamped - 2), clamped
  end
end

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

local function line_rendered_width(buf, row0, text)
  local w = vim.fn.strdisplaywidth(text or "")
  if buf and vim.api.nvim_buf_is_valid(buf) then
    local ok, marks = pcall(vim.api.nvim_buf_get_extmarks, buf, -1, { row0, 0 }, { row0, -1 }, {
      details = true,
      type = "virt_text",
    })
    if ok and type(marks) == "table" then
      for _, m in ipairs(marks) do
        local det = m[4]
        if type(det) == "table" and det.virt_text_pos == "inline" and type(det.virt_text) == "table" then
          for _, chunk in ipairs(det.virt_text) do
            w = w + vim.fn.strdisplaywidth(tostring(chunk[1] or ""))
          end
        end
      end
    end
  end
  return w
end

local function is_prose_ft(ft)
  return ft == "" or ft == "text" or ft == "markdown" or ft == "inkstone_help" or ft == "inkstone_feedback"
end

local function has_structured_wide_line(buf, start_row, end_row, width)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  local ft = vim.bo[buf].filetype or ""
  local s_row = math.max(0, start_row or 0)
  local e_row = math.min(vim.api.nvim_buf_line_count(buf), end_row or 0)
  if e_row <= s_row then
    return false
  end
  local all_lines = vim.api.nvim_buf_get_lines(buf, 0, e_row, false)
  local in_fence = false
  for r = 1, e_row do
    local line = all_lines[r] or ""
    if line:match("^%s*```") or line:match("^%s*~~~") then
      in_fence = not in_fence
    elseif r - 1 >= s_row then
      local w = line_rendered_width(buf, r - 1, line)
      if w > width then
        if in_fence or line:match("^%s*|.*|%s*$") or not is_prose_ft(ft) then
          return true
        end
      end
    end
  end
  return false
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
    local focused = (win == vim.api.nvim_get_current_win())
    if focused then
      hint = "<C-f>/<C-b>"
    else
      local buf = vim.api.nvim_win_get_buf(win)
      local can_pan = (not vim.wo[win].wrap)
        or has_structured_wide_line(buf, 0, math.min(200, vim.api.nvim_buf_line_count(buf)), width)
      hint = can_pan and "<M-h/j/k/l>" or "<M-j>/<M-k>"
    end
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
    if base_text:find(hint, 1, true) then
      return
    end
    local new_title, new_pos, new_text
    if base_text == "" then
      local label = " " .. hint .. " "
      if vim.fn.strdisplaywidth(label) <= width - 2 then
        new_title = { { label, "FloatFooter" } }
        new_pos = "right"
        new_text = label
      end
    else
      local suffix = " | " .. hint .. " "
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
  if not win or not vim.api.nvim_win_is_valid(win) then
    return ""
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local wpos = vim.api.nvim_win_get_position(win)
  local w = vim.api.nvim_win_get_width(win)
  local h = vim.api.nvim_win_get_height(win)
  local w0 = vim.fn.line("w0", win)
  local tick = vim.b[buf].changedtick or 0
  local focused = (win == vim.api.nvim_get_current_win()) and 1 or 0
  local wrap = vim.wo[win].wrap and 1 or 0
  local winbar_h = (vim.wo[win].winbar or "") ~= "" and 1 or 0
  local skipcol = 0
  if vim.wo[win].wrap and vim.wo[win].smoothscroll then
    pcall(vim.api.nvim_win_call, win, function()
      skipcol = vim.fn.winsaveview().skipcol or 0
    end)
  end
  return string.format("%d:%d:%d:%d:%d:%d:%d:%d:%d:%d", wpos[1], wpos[2], w, h, w0, tick, focused, wrap, winbar_h, skipcol)
end

local function has_horizontal_overflow(win, buf, width)
  if not win or not vim.api.nvim_win_is_valid(win) or vim.wo[win].wrap then
    return false
  end
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  local line_count = vim.api.nvim_buf_line_count(buf)
  if line_count <= 0 then
    return false
  end
  local start_row = 0
  local end_row = line_count
  if line_count > 200 then
    local top_line = math.max(1, vim.fn.line("w0", win))
    start_row = math.max(0, top_line - 101)
    end_row = math.min(line_count, start_row + 200)
  end
  local lines = vim.api.nvim_buf_get_lines(buf, start_row, end_row, false)
  for idx, line in ipairs(lines) do
    if line_rendered_width(buf, start_row + idx - 1, line) > width then
      return true
    end
  end
  return false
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

local function close_scrollbar_overlay(parent_win)
  if not parent_win then
    return
  end
  local entry = scrollbars[parent_win]
  scrollbars[parent_win] = nil
  if entry and entry.win then
    M.close_win_safe(entry.win)
  end
end

---@param parent_win integer|nil
function M.close_scrollbar(parent_win)
  if not parent_win then
    return
  end
  checked_sig[parent_win] = nil
  title_state[parent_win] = nil
  close_scrollbar_overlay(parent_win)
end

local function sweep_orphaned_scrollbars()
  if in_sweep then
    return
  end
  in_sweep = true
  pcall(function()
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
    local to_close = {}
    for pwin, entry in pairs(scrollbars) do
      if not vim.api.nvim_win_is_valid(pwin) then
        scrollbars[pwin] = nil
        checked_sig[pwin] = nil
        title_state[pwin] = nil
        if entry and entry.win and vim.api.nvim_win_is_valid(entry.win) then
          to_close[#to_close + 1] = entry.win
        end
      end
    end
    -- Snapshot orphan scrollbar windows BEFORE closing so WinClosed re-entrancy cannot invalidate IDs.
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) then
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.b[buf].inkstone_scrollbar == true
          and vim.b[buf].inkstone_modal_backdrop ~= true
          and vim.b[buf].inkstone_no_scrollbar ~= true
        then
          local pwin = vim.b[buf].inkstone_scrollbar_parent
          if not pwin or not vim.api.nvim_win_is_valid(pwin) then
            to_close[#to_close + 1] = win
          end
        end
      end
    end
    local seen = {}
    for _, w in ipairs(to_close) do
      if not seen[w] and vim.api.nvim_win_is_valid(w) then
        seen[w] = true
        M.close_win_safe(w)
      end
    end
  end)
  in_sweep = false
end

M._sweep_orphaned_scrollbars = sweep_orphaned_scrollbars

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
  if not win or not vim.api.nvim_win_is_valid(win) then
    return 0, 0
  end
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return 0, 0
  end
  local line_count = vim.api.nvim_buf_line_count(buf)
  if line_count <= 0 then
    return 0, 0
  end
  local top_line = math.max(1, math.min(vim.fn.line("w0", win), line_count))
  if vim.wo[win].wrap and vim.api.nvim_win_text_height then
    local ok_all, all_info = pcall(vim.api.nvim_win_text_height, win, {})
    if ok_all and all_info and all_info.all then
      local scrolled = 0
      local end_row = math.min(top_line - 2, line_count - 1)
      if end_row >= 0 then
        local ok_top, top_info = pcall(vim.api.nvim_win_text_height, win, {
          start_row = 0,
          end_row = end_row,
        })
        if ok_top and top_info and top_info.all then
          scrolled = top_info.all
        end
      end
      if vim.wo[win].smoothscroll then
        local skipcol = 0
        pcall(vim.api.nvim_win_call, win, function()
          skipcol = vim.fn.winsaveview().skipcol or 0
        end)
        if skipcol > 0 then
          local w = math.max(1, vim.api.nvim_win_get_width(win))
          scrolled = math.min(all_info.all, scrolled + math.ceil(skipcol / w))
        end
      end
      return all_info.all, scrolled
    end
  end
  return line_count, math.max(0, top_line - 1)
end

local function resolve_scrollbar_hls(win)
  local ok_wh, wh = pcall(function() return vim.wo[win].winhighlight or "" end)
  wh = ok_wh and wh or ""
  if wh:find("NormalFloat:InkstoneFloatLayer3", 1, true) then
    return "InkstoneFloatSbar3", "InkstoneFloatThumb3"
  elseif wh:find("NormalFloat:InkstoneFloatLayer2", 1, true) then
    return "InkstoneFloatSbar2", "InkstoneFloatThumb2"
  elseif wh:find("NormalFloat:InkstoneFeedbackPreview", 1, true) then
    return "InkstoneFeedbackPreviewSbar", "InkstoneFeedbackPreviewThumb"
  end
  return "InkstoneFloatSbar", "InkstoneFloatThumb"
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
  if is_helper_buf(buf) then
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
  local winbar_h = (vim.wo[win].winbar or "") ~= "" and 1 or 0
  local text_h = math.max(1, height - winbar_h)
  if total <= text_h then
    local h_overflow = has_horizontal_overflow(win, buf, width)
    update_scroll_hint(win, cfg, width, top, h_overflow)
    if h_overflow then
      close_scrollbar_overlay(win)
    else
      M.close_scrollbar(win)
    end
    checked_sig[win] = float_sig(win)
    return nil
  end

  -- Use relative = "editor" with actual rendered win position/dimensions.
  -- Neovim resolves NE/SW/SE anchor flips on the second update_screen pass;
  -- the decoration provider below re-syncs automatically when wpos changes.
  local wpos = vim.api.nvim_win_get_position(win)
  local sbar_row = math.max(0, math.min(wpos[1] + top + winbar_h, math.max(0, vim.o.lines - 1)))
  local sbar_col = right == 1 and (wpos[2] + left + width) or (wpos[2] + left + width - 1)
  sbar_col = math.max(0, math.min(sbar_col, math.max(0, vim.o.columns - 1)))
  local sbar_height = math.min(text_h, math.max(1, vim.o.lines - sbar_row))
  if sbar_height < 2 then
    update_scroll_hint(win, cfg, width, top, false)
    M.close_scrollbar(win)
    checked_sig[win] = float_sig(win)
    return nil
  end

  local thumb_h = math.max(1, math.min(sbar_height - 1, math.floor(sbar_height * sbar_height / total + 0.5)))
  local max_scroll = math.max(1, total - text_h)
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

  local sbar_hl, thumb_hl = resolve_scrollbar_hls(win)
  vim.api.nvim_buf_clear_namespace(sbuf, sbar_ns, 0, -1)
  for i = 1, sbar_height do
    local is_thumb = (i - 1) >= thumb_start and (i - 1) < (thumb_start + thumb_h)
    local hl = is_thumb and thumb_hl or sbar_hl
    M.add_hl(sbuf, sbar_ns, hl, i - 1, 0, -1)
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
    pcall(function()
      vim.wo[swin].winhighlight = "NormalFloat:" .. sbar_hl
    end)
  else
    win_opts.noautocmd = true
    local ok, opened = pcall(vim.api.nvim_open_win, sbuf, false, win_opts)
    if not ok then
      return nil
    end
    swin = opened
    pcall(function()
      vim.wo[swin].winhighlight = "NormalFloat:" .. sbar_hl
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

--- Shield an interactive floating window buffer in Normal/Visual/Select modes so
--- stray keys never escape to the editing buffer or trigger global leader/LSP/picker commands (#57).
---@param buf integer
---@param opts table|nil  { mode = "readonly" | "strict", on_fallback = function|nil, allow = table<string,boolean>|nil }
function M.lock_float_keys(buf, opts)
  opts = opts or {}
  local mode = opts.mode or "readonly"
  local fallback = opts.on_fallback or "<Nop>"
  local allow = opts.allow
  local map_opts = { buf = buf, silent = true, nowait = true }

  local function block(lhs, modes)
    if allow and allow[lhs] then
      return
    end
    vim.keymap.set(modes or "n", lhs, fallback, map_opts)
  end

  local shared_nav_and_global_blocks = {
    "<Space>", "<BS>", "<Del>", "<Insert>",
    "<C-w>", "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<C-o>", "<C-i>", "<C-t>", "<C-^>",
    "<C-a>", "<C-x>", "<C-r>", "<C-n>", "<C-p>", "<C-S-p>",
    "<A-Up>", "<A-Down>", "<A-Left>", "<A-Right>",
    "<M-Up>", "<M-Down>", "<M-Left>", "<M-Right>",
  }

  local visual_global_blocks = {
    "<Space>", "<Insert>",
    "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<C-w>",
    "<C-p>", "<C-S-p>",
    "<A-Up>", "<A-Down>", "<A-Left>", "<A-Right>",
    "<M-Up>", "<M-Down>", "<M-Left>", "<M-Right>",
  }

  -- Block unmapped Alt+letter/digit chords in all modes so Neovim never splits
  -- terminal ESC+key into <Esc> (closing the popup) + stray command (#130).
  local alt_modes = { "n", "v", "x", "s", "i" }
  for c = string.byte("a"), string.byte("z") do
    local ch = string.char(c)
    block("<M-" .. ch .. ">", alt_modes)
    block("<M-" .. ch:upper() .. ">", alt_modes)
  end
  for c = string.byte("0"), string.byte("9") do
    block("<M-" .. string.char(c) .. ">", alt_modes)
  end

  if mode == "strict" then
    for code = 33, 126 do
      local ch = string.char(code)
      if ch == "g" or ch == "G" then
        -- Preserve native gg and G.
      elseif ch == "<" then
        block("<lt>", { "n", "v", "x", "s" })
      elseif ch == "|" then
        block("<Bar>", { "n", "v", "x", "s" })
      else
        block(ch, { "n", "v", "x", "s" })
      end
    end
    for _, key in ipairs(shared_nav_and_global_blocks) do
      block(key, { "n", "v", "x", "s" })
    end
    for _, key in ipairs({
      "<Tab>", "<S-Tab>", "<CR>",
      "<C-d>", "<C-u>", "<C-f>", "<C-b>", "<C-e>", "<C-y>",
      "<C-v>", "<C-g>",
    }) do
      block(key, { "n", "v", "x", "s" })
    end
    return
  end

  -- Readonly mode: preserve j/k/h/l/g/G/0/$/^/w/b/e/?/n/N/y/v/V/<C-d/u/f/b/e/y>
  -- while blocking window-escape, picker/leader/LSP leaks, and buffer-mutating keys.
  for _, key in ipairs(shared_nav_and_global_blocks) do
    block(key, "n")
  end
  for _, key in ipairs({
    "K", "[", "]", "gd", "gD", "gy", "gi", "gr",
    "i", "I", "a", "A", "o", "O", "s", "S", "c", "C",
    "d", "D", "x", "X", "r", "R", "p", "P", "u", "U",
    "J", "~", ".", "=", "<lt>", ">", "&", "@", "Q", "Z", ":",
  }) do
    block(key, "n")
  end
  for _, key in ipairs(visual_global_blocks) do
    block(key, { "v", "x", "s" })
  end
end

--- Count currently visible non-helper floating windows (for stacked elevation styling).
---@param exclude_wins table<integer, boolean>|nil
---@return integer
function M.float_depth(exclude_wins)
  local n = 0
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and not (exclude_wins and exclude_wins[w]) then
      local cfg = vim.api.nvim_win_get_config(w)
      if cfg and cfg.relative ~= "" and not cfg.hide and cfg.focusable ~= false then
        local b = vim.api.nvim_win_get_buf(w)
        if not is_helper_buf(b) then
          n = n + 1
        end
      end
    end
  end
  return n
end

--- Build a `winhighlight` string matching a floating window's elevation layer (1, 2, 3+).
---@param layer integer|nil
---@param title_hl string|nil
---@param opts table|nil  { focused = boolean|nil, danger = boolean|nil, keep_comment = boolean|nil, theme = string|nil }
---@return string
function M.float_winhighlight(layer, title_hl, opts)
  opts = opts or {}
  if opts.theme == "feedback_preview" then
    local title = title_hl or "InkstoneFeedbackPreviewTitle"
    local spec = "NormalFloat:InkstoneFeedbackPreview,NormalNC:InkstoneFeedbackPreview,"
      .. "FloatBorder:InkstoneFeedbackPreviewBorder,FloatTitle:" .. title
      .. ",FloatFooter:InkstoneFeedbackPreviewFooter,CursorLine:InkstoneFeedbackPreviewCursorLine"
    if not opts.keep_comment then
      spec = spec .. ",Comment:InkstoneFeedbackPreviewMuted"
    end
    return spec
  end
  local lv = math.max(1, tonumber(layer) or 1)
  if lv == 1 then
    local border = opts.danger and "InkstoneFloatBorderDanger1" or (opts.focused and "InkstoneFloatBorderFocus" or "FloatBorder")
    local title = title_hl or (opts.danger and "InkstoneFloatTitleDanger" or "FloatTitle")
    local spec = "NormalFloat:NormalFloat,FloatBorder:" .. border .. ",FloatTitle:" .. title
      .. ",FloatFooter:FloatFooter,CursorLine:InkstoneFloatCursorLine1"
    if not opts.keep_comment then
      spec = spec .. ",Comment:InkstoneFloatMuted1"
    end
    return spec
  elseif lv == 2 then
    local border = opts.danger and "InkstoneFloatBorderDanger2" or "InkstoneFloatBorder2"
    local title = title_hl or (opts.danger and "InkstoneFloatTitleDanger" or "InkstoneFloatTitle2")
    local spec = "NormalFloat:InkstoneFloatLayer2,FloatBorder:" .. border .. ",FloatTitle:" .. title
      .. ",FloatFooter:InkstoneFloatFooter2,CursorLine:InkstoneFloatCursorLine2"
    if not opts.keep_comment then
      spec = spec .. ",Comment:InkstoneFloatMuted2"
    end
    return spec
  end
  local border = opts.danger and "InkstoneFloatBorderDanger3" or "InkstoneFloatBorder3"
  local title = title_hl or (opts.danger and "InkstoneFloatTitleDanger" or "InkstoneFloatTitle3")
  local spec = "NormalFloat:InkstoneFloatLayer3,FloatBorder:" .. border .. ",FloatTitle:" .. title
    .. ",FloatFooter:InkstoneFloatFooter3,CursorLine:InkstoneFloatCursorLine3"
    .. ",ErrorMsg:InkstoneFloatError3,Title:InkstoneFloatInfo3,DiagnosticInfo:InkstoneFloatInfo3,Special:InkstoneFloatSpecial3"
  if not opts.keep_comment then
    spec = spec .. ",Comment:InkstoneFloatMuted3"
  end
  return spec
end

---@param lines string[]
---@param opts table|nil
---@return integer buf, integer win
function M.float_win(lines, opts)
  opts = opts or {}
  local layer = opts.layer or (M.float_depth() + 1)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  if opts.filetype then
    vim.bo[buf].filetype = opts.filetype
  end
  if opts.status_hints ~= nil then
    vim.b[buf].inkstone_status_hints = opts.status_hints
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
    zindex = opts.zindex or (50 + layer * 10),
  }
  if opts.title then
    win_opts.title = " " .. opts.title .. " "
    win_opts.title_pos = opts.title_pos or "center"
  end

  local enter = opts.enter ~= false
  local win = vim.api.nvim_open_win(buf, enter, win_opts)
  local focused = opts.focused
  if focused == nil then
    focused = enter
  end
  vim.wo[win].winhighlight = M.float_winhighlight(layer, opts.title_hl, {
    focused = focused,
    danger = opts.danger,
    keep_comment = opts.keep_comment,
    theme = opts.theme,
  })
  if opts.wrap == true then
    M.apply_prose_wrap(win, buf)
  else
    vim.wo[win].wrap = false
  end
  vim.wo[win].cursorline = opts.cursorline == true

  if enter then
    local modal_id = nil
    if opts.focusable ~= false and opts.modal ~= false then
      modal_id = M.push_modal({ wins = { win }, primary_win = win })
      vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(win),
        once = true,
        callback = function()
          M.pop_modal(modal_id)
        end,
      })
    end
    M.lock_float_keys(buf, { mode = "readonly" })
    M.attach_panel_scroll(buf)
    if not opts.no_q_close then
      vim.keymap.set("n", "q", function()
        M.pop_modal(modal_id)
        if vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_close(win, true)
        end
      end, { buf = buf, silent = true, nowait = true, desc = "Close floating window" })
      vim.keymap.set("n", "<Esc>", function()
        M.pop_modal(modal_id)
        if vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_close(win, true)
        end
      end, { buf = buf, silent = true, nowait = true, desc = "Close floating window" })
    end
  end

  M.update_scrollbar(win)
  return buf, win
end

--- Compute the largest valid topline that keeps the bottom of the buffer anchored
--- at the bottom edge of the window (no trailing blank lines past EOF).
local function compute_max_top(win, buf, line_count, win_h)
  if line_count <= 0 or win_h <= 0 then
    return 1
  end
  local wrap = vim.wo[win].wrap
  local fold = vim.wo[win].foldenable
  if not wrap and not fold then
    return math.max(1, line_count - win_h + 1)
  end
  if type(vim.api.nvim_win_text_height) ~= "function" then
    return math.max(1, line_count - win_h + 1)
  end
  local ok_all, all_res = pcall(vim.api.nvim_win_text_height, win, { start_row = 0, end_row = line_count - 1 })
  if not ok_all or type(all_res) ~= "table" then
    return math.max(1, line_count - win_h + 1)
  end
  if (all_res.all or 0) <= win_h then
    return 1
  end
  local lo, hi = 1, line_count
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    local ok_m, res_m = pcall(vim.api.nvim_win_text_height, win, { start_row = mid - 1, end_row = line_count - 1 })
    if ok_m and type(res_m) == "table" and (res_m.all or 0) >= win_h then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return math.max(1, lo)
end

--- Scroll a panel/float window by page or half-page while clamping topline so
--- blank lines never appear below EOF (`#89`).
---@param win integer|nil  0 or nil for current window
---@param dir integer      >0 down, <0 up
---@param half boolean|nil true for half-page (<C-d>/<C-u>), false/nil for full-page (<C-f>/<C-b>)
---@param count integer|nil
function M.page_scroll(win, dir, half, count)
  if not win or win == 0 then
    win = vim.api.nvim_get_current_win()
  end
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local mult = math.max(1, tonumber(count) or 1)
  local ok = pcall(vim.api.nvim_win_call, win, function()
    local buf = vim.api.nvim_win_get_buf(win)
    local line_count = math.max(1, vim.api.nvim_buf_line_count(buf))
    local win_h = math.max(1, vim.api.nvim_win_get_height(win))
    local view = vim.fn.winsaveview()
    local cur_top = view.topline or 1
    local cur_lnum = view.lnum or 1
    local max_top = compute_max_top(win, buf, line_count, win_h)
    local step = (half and math.max(1, math.floor(win_h / 2)) or math.max(1, win_h - 2)) * mult
    local wrap = vim.wo[win].wrap
    local fold = vim.wo[win].foldenable

    if not wrap and not fold then
      local new_top, new_lnum
      if dir > 0 then
        if cur_top >= max_top then
          new_top = max_top
          new_lnum = half and math.min(line_count, cur_lnum + step) or line_count
        else
          new_top = math.min(max_top, cur_top + step)
          new_lnum = math.min(line_count, math.max(new_top, cur_lnum + (new_top - cur_top)))
        end
      else
        if cur_top <= 1 then
          new_top = 1
          new_lnum = half and math.max(1, cur_lnum - step) or 1
        else
          new_top = math.max(1, cur_top - step)
          new_lnum = math.max(1, math.min(new_top + win_h - 1, cur_lnum - (cur_top - new_top)))
        end
      end
      view.topline = new_top
      view.lnum = new_lnum
      view.skipcol = 0
      vim.fn.winrestview(view)
    elseif wrap and vim.wo[win].smoothscroll and type(vim.api.nvim_win_text_height) == "function" then
      local winbar_h = (vim.wo[win].winbar or "") ~= "" and 1 or 0
      local text_wh = math.max(1, win_h - winbar_h)
      local info = vim.fn.getwininfo(win)[1]
      local text_w = math.max(1, (info and (info.width - info.textoff)) or vim.api.nvim_win_get_width(win))
      local ok_all, all_info = pcall(vim.api.nvim_win_text_height, win, { start_row = 0, end_row = line_count - 1 })
      local total_vis = (ok_all and type(all_info) == "table" and all_info.all) or line_count
      local max_scrolled = math.max(0, total_vis - text_wh)
      local top_rows = 0
      if cur_top > 1 then
        local ok_t, t_info = pcall(vim.api.nvim_win_text_height, win, { start_row = 0, end_row = cur_top - 2 })
        top_rows = (ok_t and type(t_info) == "table" and t_info.all) or (cur_top - 1)
      end
      local cur_scrolled = top_rows + math.floor((view.skipcol or 0) / text_w)
      local vstep = (half and math.max(1, math.floor(text_wh / 2)) or math.max(1, text_wh - 2)) * mult
      if dir > 0 then
        if cur_scrolled > max_scrolled then
          local cy = vim.api.nvim_replace_termcodes("<C-y>", true, false, true)
          vim.cmd("normal! " .. tostring(cur_scrolled - max_scrolled) .. cy)
        else
          local actual = math.min(vstep, math.max(0, max_scrolled - cur_scrolled))
          if actual > 0 then
            local ce = vim.api.nvim_replace_termcodes("<C-e>", true, false, true)
            vim.cmd("normal! " .. tostring(actual) .. ce)
          end
        end
      else
        local actual = math.min(vstep, math.max(0, cur_scrolled))
        if actual > 0 then
          local cy = vim.api.nvim_replace_termcodes("<C-y>", true, false, true)
          vim.cmd("normal! " .. tostring(actual) .. cy)
        end
      end
    else
      if dir > 0 and cur_top >= max_top then
        view.topline = max_top
        view.skipcol = 0
        view.lnum = half and math.min(line_count, cur_lnum + step) or line_count
        vim.fn.winrestview(view)
      elseif dir < 0 and cur_top <= 1 then
        view.topline = 1
        view.skipcol = 0
        view.lnum = half and math.max(1, cur_lnum - step) or 1
        vim.fn.winrestview(view)
      else
        local key = dir > 0 and (half and "<C-d>" or "<C-f>") or (half and "<C-u>" or "<C-b>")
        local tc = vim.api.nvim_replace_termcodes(key, true, false, true)
        vim.cmd("normal! " .. tostring(mult) .. tc)
        local v = vim.fn.winsaveview()
        if (v.topline or 1) > max_top then
          v.topline = max_top
          v.skipcol = 0
          v.lnum = math.min(line_count, math.max(max_top, v.lnum or line_count))
          vim.fn.winrestview(v)
        end
      end
    end
  end)
  if ok then
    M.update_scrollbar(win)
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      M.pan_float(win, 0)
    end
  end
end

--- Pan a floating preview/help window horizontally by display columns and draw a bottom scrollbar footer.
--- When delta ~= 0 on a wrapped float whose visible line overflows, unwrap it so horizontal pan works on K hover docs too.
---@param win integer|nil
---@param delta integer|nil
---@return integer leftcol
function M.pan_float(win, delta)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return 0
  end
  local buf = vim.api.nvim_win_get_buf(win)
  if not vim.api.nvim_buf_is_valid(buf) then
    return 0
  end
  local result_left = 0
  local unwrapped = false
  pcall(vim.api.nvim_win_call, win, function()
    local info = vim.fn.getwininfo(win)[1]
    if not info then return end
    local width = math.max(1, info.width - info.textoff)
    local longest = width
    local end_line = math.min(
      vim.api.nvim_buf_line_count(buf),
      info.topline - 1 + math.max(vim.api.nvim_win_get_height(win), info.botline - info.topline + 1)
    )
    local vis_lines = vim.api.nvim_buf_get_lines(buf, info.topline - 1, end_line, false)
    for idx, line in ipairs(vis_lines) do
      longest = math.max(longest, line_rendered_width(buf, info.topline - 1 + idx - 1, line))
    end
    local limit = longest - width
    if vim.wo[win].wrap then
      local can_unwrap = delta and delta ~= 0 and limit > 0
        and has_structured_wide_line(buf, info.topline - 1, end_line, width)
      if can_unwrap then
        vim.wo[win].wrap = false
        vim.w[win].inkstone_auto_unwrapped = true
        unwrapped = true
      else
        if vim.w[win].inkstone_pan_bar then
          pcall(vim.api.nvim_win_set_config, win, { footer = "" })
          vim.w[win].inkstone_pan_bar = nil
        end
        return
      end
    end
    if delta and delta ~= 0 then
      vim.wo[win].sidescrolloff = 0
      vim.wo[win].virtualedit = "all"
    end
    local left = vim.fn.winsaveview().leftcol
    local step = math.max(0, math.min(limit, left + (delta or 0))) - left
    if step ~= 0 then
      vim.cmd("normal! " .. math.abs(step) .. (step > 0 and "zl" or "zh"))
      left = vim.fn.winsaveview().leftcol
    end
    if vim.w[win].inkstone_auto_unwrapped == true and delta and delta < 0 and left == 0 then
      vim.wo[win].wrap = true
      vim.w[win].inkstone_auto_unwrapped = nil
      if vim.w[win].inkstone_pan_bar then
        pcall(vim.api.nvim_win_set_config, win, { footer = "" })
        vim.w[win].inkstone_pan_bar = nil
      end
      unwrapped = true
      result_left = 0
      return
    end
    result_left = left
    if limit == 0 then
      if vim.w[win].inkstone_pan_bar then
        pcall(vim.api.nvim_win_set_config, win, { footer = "" })
        vim.w[win].inkstone_pan_bar = nil
      end
      return
    end
    local track = math.max(2, info.width - 2)
    local thumb = math.max(1, math.floor(track * width / longest))
    local start = math.floor((track - thumb) * math.min(left, limit) / limit + 0.5)
    local sig = string.format("%d:%d:%d", track, thumb, start)
    if vim.w[win].inkstone_pan_bar == sig then
      return
    end
    local sbar_hl, thumb_hl = resolve_scrollbar_hls(win)
    local footer = {}
    local function segment(char, count, hl)
      if count > 0 then footer[#footer + 1] = { char:rep(count), hl } end
    end
    segment("-", start, sbar_hl)
    segment("=", thumb, thumb_hl)
    segment("-", track - start - thumb, sbar_hl)
    pcall(vim.api.nvim_win_set_config, win, { footer = footer, footer_pos = "center" })
    vim.w[win].inkstone_pan_bar = sig
  end)
  if unwrapped then
    M.update_scrollbar(win)
  end
  return result_left
end

--- Scroll a float/panel window cleanly to its last line with zero blank tail (`#95` #F3).
---@param win integer|nil
function M.scroll_to_bottom(win)
  if not win or win == 0 then
    win = vim.api.nvim_get_current_win()
  end
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local ok = pcall(vim.api.nvim_win_call, win, function()
    local buf = vim.api.nvim_win_get_buf(win)
    local line_count = math.max(1, vim.api.nvim_buf_line_count(buf))
    local win_h = math.max(1, vim.api.nvim_win_get_height(win))
    local winbar_h = (vim.wo[win].winbar or "") ~= "" and 1 or 0
    local text_wh = math.max(1, win_h - winbar_h)
    local max_top = compute_max_top(win, buf, line_count, text_wh)
    local skipcol = 0
    local col = 0
    if vim.wo[win].wrap and type(vim.api.nvim_win_text_height) == "function" then
      local ok_tail, tail_res = pcall(vim.api.nvim_win_text_height, win, {
        start_row = max_top - 1,
        end_row = line_count - 1,
      })
      local tail_h = (ok_tail and type(tail_res) == "table" and tail_res.all) or 0
      local excess = math.max(0, tail_h - text_wh)
      if excess > 0 then
        vim.wo[win].smoothscroll = true
        vim.wo[win].scrolloff = 0
        local info = vim.fn.getwininfo(win)[1]
        local text_w = math.max(1, (info and (info.width - info.textoff)) or vim.api.nvim_win_get_width(win))
        skipcol = excess * text_w
        if max_top == line_count then
          local last_line = vim.api.nvim_buf_get_lines(buf, line_count - 1, line_count, false)[1] or ""
          col = math.max(0, #last_line - 1)
        end
      end
    end
    local view = vim.fn.winsaveview()
    view.topline = max_top
    view.lnum = line_count
    view.col = col
    view.skipcol = skipcol
    vim.fn.winrestview(view)
  end)
  if ok then
    M.update_scrollbar(win)
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      M.pan_float(win, 0)
    end
  end
end

--- Attach clamped Normal-mode paging keys (<C-f>/<C-b>/<C-d>/<C-u>) to a panel buffer.
---@param buf integer
function M.attach_panel_scroll(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.b[buf].inkstone_panel_scroll = true
  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<C-f>", function() M.page_scroll(0, 1, false, vim.v.count1) end, o)
  vim.keymap.set("n", "<C-b>", function() M.page_scroll(0, -1, false, vim.v.count1) end, o)
  vim.keymap.set("n", "<C-d>", function() M.page_scroll(0, 1, true, vim.v.count1) end, o)
  vim.keymap.set("n", "<C-u>", function() M.page_scroll(0, -1, true, vim.v.count1) end, o)
end

-- Passive panes have mouse=false. Route wheel input by screen position while
-- keeping both the current window and its Insert/Normal mappings intact.
function M.attach_pane_mouse(buf, panes)
  for _, key in ipairs({ "<LeftMouse>", "<2-LeftMouse>", "<LeftDrag>", "<LeftRelease>",
    "<RightMouse>", "<MiddleMouse>", "<ScrollWheelUp>", "<ScrollWheelDown>" }) do
    local dir = key == "<ScrollWheelUp>" and -1 or key == "<ScrollWheelDown>" and 1 or 0
    vim.keymap.set({ "i", "n" }, key, function()
      local mouse = vim.fn.getmousepos()
      for win, scroll in pairs(panes) do
        if vim.api.nvim_win_is_valid(win) then
          local pos = vim.api.nvim_win_get_position(win)
          local y, x = mouse.screenrow - pos[1], mouse.screencol - pos[2]
          if y >= 1 and y <= vim.api.nvim_win_get_height(win) + 2
            and x >= 1 and x <= vim.api.nvim_win_get_width(win) + 2 then
            if dir ~= 0 then vim.schedule(function()
              if vim.api.nvim_win_is_valid(win) then scroll(dir) end
            end) end
            return ""
          end
        end
      end
      return key
    end, { buf = buf, silent = true, nowait = true, expr = true })
  end
end

--- Attach unified Normal-mode <M-h/j/k/l> scrolling/panning (and optional <Esc> dismiss-first)
--- for an associated preview/detail float (`#93`, `#95` #F1, `#151`).
---@param buf integer
---@param get_preview_win fun(): integer|nil
---@param close_preview_fn fun()|nil
function M.attach_preview_scroll(buf, get_preview_win, close_preview_fn)
  if not buf or not vim.api.nvim_buf_is_valid(buf) or type(get_preview_win) ~= "function" then
    return
  end
  local o = { buf = buf, silent = true, nowait = true }
  for _, sk in ipairs({ { "<M-j>", 1 }, { "<A-j>", 1 }, { "<M-k>", -1 }, { "<A-k>", -1 } }) do
    vim.keymap.set("n", sk[1], function()
      local pwin = get_preview_win()
      if pwin and vim.api.nvim_win_is_valid(pwin) then
        M.page_scroll(pwin, sk[2], true)
      end
    end, o)
  end
  for _, pk in ipairs({ { "<M-h>", -8 }, { "<A-h>", -8 }, { "<M-l>", 8 }, { "<A-l>", 8 } }) do
    vim.keymap.set("n", pk[1], function()
      local pwin = get_preview_win()
      if pwin and vim.api.nvim_win_is_valid(pwin) then
        M.pan_float(pwin, pk[2])
      end
    end, o)
  end
  if type(close_preview_fn) == "function" then
    for _, key in ipairs({ "<Esc>", "q" }) do
      local prev = vim.api.nvim_buf_call(buf, function()
        return vim.fn.maparg(key, "n", false, true)
      end)
      local fallback = (type(prev) == "table" and prev.buffer == 1 and type(prev.callback) == "function")
        and prev.callback or nil
      vim.keymap.set("n", key, function()
        local pwin = get_preview_win()
        if pwin and vim.api.nvim_win_is_valid(pwin) then
          pcall(close_preview_fn)
          return
        end
        if fallback then
          pcall(fallback)
        end
      end, o)
    end
  end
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
  vim.keymap.set("i", "jk", "jk", { buf = buf, nowait = true, silent = true })

  local function read_state()
    local cur = vim.api.nvim_win_get_cursor(0)
    local row = math.max(1, cur[1])
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
    local bcol = cur[2]
    local total = vim.fn.strchars(line)
    local eff_min = (row == 1) and min_col or 0
    local min_char = rl_byte_to_char(line, math.min(eff_min, #line))
    local ccol = math.max(min_char, math.min(total, rl_byte_to_char(line, bcol)))
    return line, ccol, total, min_char, row
  end

  -- Lightweight buffer-local undo snapshot stack for <C-/> / <C-_> (#48).
  local rl_undo_stack = {}
  local rl_restoring = false
  local MAX_RL_UNDO = 100

  local function capture_rl_snap()
    if not vim.api.nvim_buf_is_valid(buf) then
      return nil
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local cur = { 1, min_col }
    local win = vim.api.nvim_get_current_win()
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
      cur = vim.api.nvim_win_get_cursor(win)
    end
    return { lines = lines, cursor = { cur[1], cur[2] } }
  end

  local function snaps_equal(a, b)
    if not a or not b or #a.lines ~= #b.lines then
      return false
    end
    for i = 1, #a.lines do
      if a.lines[i] ~= b.lines[i] then
        return false
      end
    end
    return true
  end

  local function push_rl_snap(snap)
    if not snap then
      return
    end
    local top = rl_undo_stack[#rl_undo_stack]
    if top and snaps_equal(top, snap) then
      return
    end
    rl_undo_stack[#rl_undo_stack + 1] = snap
    if #rl_undo_stack > MAX_RL_UNDO then
      table.remove(rl_undo_stack, 1)
    end
  end

  local rl_last_snap = capture_rl_snap()
  local rl_last_edit_kind = nil

  local function classify_rl_edit(prev, cur)
    if not prev or not cur then
      return "other"
    end
    local pl = prev.lines[prev.cursor[1]] or ""
    local cl = cur.lines[cur.cursor[1]] or ""
    if #cur.lines ~= #prev.lines then
      return "newline"
    end
    local diff = #cl - #pl
    if diff == 1 then
      local ch = cl:sub(cur.cursor[2], cur.cursor[2])
      if ch:match("%s") then
        return "space"
      end
      return "insert"
    elseif diff > 1 then
      return "paste"
    elseif diff < 0 then
      return "delete"
    end
    return "other"
  end

  local rl_augroup = vim.api.nvim_create_augroup("InkstoneReadlineUndo_" .. tostring(buf), { clear = true })
  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
    group = rl_augroup,
    buf = buf,
    callback = function()
      if rl_restoring then
        return
      end
      local cur = capture_rl_snap()
      if not cur or snaps_equal(rl_last_snap, cur) then
        return
      end
      local kind = classify_rl_edit(rl_last_snap, cur)
      if not rl_last_edit_kind or kind ~= rl_last_edit_kind or kind == "space" or kind == "paste" or kind == "newline" then
        push_rl_snap(rl_last_snap)
      end
      rl_last_edit_kind = kind
      rl_last_snap = cur
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = rl_augroup,
    buf = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, rl_augroup)
    end,
  })

  local on_change = opts.on_change

  local function apply_state(old_line, new_line, new_char, row)
    row = math.max(1, row or 1)
    local total = vim.fn.strchars(new_line)
    local eff_min = (row == 1) and min_col or 0
    local min_char = rl_byte_to_char(new_line, math.min(eff_min, #new_line))
    local clamped = math.max(min_char, math.min(total, new_char))
    local changed = new_line ~= old_line
    if changed then
      push_rl_snap(capture_rl_snap())
      rl_restoring = true
      vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { new_line })
      rl_restoring = false
      rl_last_edit_kind = "readline"
    end
    local new_byte = rl_char_to_byte(new_line, clamped)
    pcall(vim.api.nvim_win_set_cursor, 0, { row, new_byte })
    if changed then
      rl_last_snap = capture_rl_snap()
      if type(on_change) == "function" then
        pcall(on_change, new_line)
      end
    end
  end

  local function undo_readline()
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local cur = capture_rl_snap()
    local target = table.remove(rl_undo_stack)
    while target and snaps_equal(target, cur) do
      target = table.remove(rl_undo_stack)
    end
    if not target then
      return
    end
    rl_restoring = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, target.lines)
    rl_restoring = false
    local row = math.max(1, math.min(#target.lines, target.cursor[1] or 1))
    local line = target.lines[row] or ""
    local eff_min = (row == 1) and min_col or 0
    local col = math.max(math.min(eff_min, #line), math.min(#line, target.cursor[2] or 0))
    pcall(vim.api.nvim_win_set_cursor, 0, { row, col })
    rl_last_snap = capture_rl_snap()
    rl_last_edit_kind = nil
    if type(on_change) == "function" then
      pcall(on_change, target.lines[1] or "")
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
    vim.keymap.set("i", lhs, fn, { buf = buf, silent = true, nowait = true })
  end

  local function move_bol()
    local line, _, _, min_char, row = read_state()
    apply_state(line, line, min_char, row)
  end
  local function move_eol()
    local line, _, total, _, row = read_state()
    apply_state(line, line, total, row)
  end
  local function move_left()
    local line, ccol, _, min_char, row = read_state()
    if ccol > min_char then
      apply_state(line, line, ccol - 1, row)
    elseif row > 1 then
      local prev = vim.api.nvim_buf_get_lines(buf, row - 2, row - 1, false)[1] or ""
      apply_state(prev, prev, vim.fn.strchars(prev), row - 1)
    end
  end
  local function move_right()
    local line, ccol, total, _, row = read_state()
    if ccol < total then
      apply_state(line, line, ccol + 1, row)
    else
      local lcount = vim.api.nvim_buf_line_count(buf)
      if row < lcount then
        local nxt = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
        apply_state(nxt, nxt, 0, row + 1)
      end
    end
  end
  local function move_prev_word()
    local line, ccol, _, min_char, row = read_state()
    apply_state(line, line, prev_word_pos(line, ccol, min_char, false), row)
  end
  local function move_next_word()
    local line, ccol, total, _, row = read_state()
    apply_state(line, line, next_word_pos(line, ccol, total), row)
  end
  local function delete_prev_char()
    local line, ccol, total, min_char, row = read_state()
    if ccol <= min_char then
      if row > 1 then
        local prev = vim.api.nvim_buf_get_lines(buf, row - 2, row - 1, false)[1] or ""
        local joined = prev .. line
        push_rl_snap(capture_rl_snap())
        rl_restoring = true
        vim.api.nvim_buf_set_lines(buf, row - 2, row, false, { joined })
        rl_restoring = false
        rl_last_edit_kind = "readline"
        pcall(vim.api.nvim_win_set_cursor, 0, { row - 1, #prev })
        rl_last_snap = capture_rl_snap()
        if type(on_change) == "function" then
          pcall(on_change, joined)
        end
      end
      return
    end
    local new_line = slice(line, 0, ccol - 1) .. slice(line, ccol, total - ccol)
    apply_state(line, new_line, ccol - 1, row)
  end
  local function delete_next_char()
    local line, ccol, total, _, row = read_state()
    if ccol >= total then
      local lcount = vim.api.nvim_buf_line_count(buf)
      if row < lcount then
        local nxt = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
        local joined = line .. nxt
        push_rl_snap(capture_rl_snap())
        rl_restoring = true
        vim.api.nvim_buf_set_lines(buf, row - 1, row + 1, false, { joined })
        rl_restoring = false
        rl_last_edit_kind = "readline"
        pcall(vim.api.nvim_win_set_cursor, 0, { row, #line })
        rl_last_snap = capture_rl_snap()
        if type(on_change) == "function" then
          pcall(on_change, joined)
        end
      end
      return
    end
    local new_line = slice(line, 0, ccol) .. slice(line, ccol + 1, total - ccol - 1)
    apply_state(line, new_line, ccol, row)
  end
  local function kill_range(from_c, to_c, move_to)
    local line, _, total, _, row = read_state()
    if to_c <= from_c then
      return
    end
    readline_kill_ring = slice(line, from_c, to_c - from_c)
    local new_line = slice(line, 0, from_c) .. slice(line, to_c, total - to_c)
    apply_state(line, new_line, move_to, row)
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
    local line, ccol, _, min_char, row = read_state()
    if ccol > min_char then
      kill_range(min_char, ccol, min_char)
      return
    end
    -- On an empty line in a multiline input, delete the empty line (mirroring <C-k>; #168 #F2).
    if line == "" and min_char == 0 then
      local lcount = vim.api.nvim_buf_line_count(buf)
      if lcount > 1 then
        local target_row, target_col, target_line
        if row > 1 then
          target_row = row - 1
          target_line = vim.api.nvim_buf_get_lines(buf, row - 2, row - 1, false)[1] or ""
          target_col = #target_line
        else
          target_row = 1
          target_line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
          target_col = 0
        end
        readline_kill_ring = "\n"
        push_rl_snap(capture_rl_snap())
        rl_restoring = true
        vim.api.nvim_buf_set_lines(buf, row - 1, row, false, {})
        rl_restoring = false
        rl_last_edit_kind = "readline"
        pcall(vim.api.nvim_win_set_cursor, 0, { target_row, target_col })
        rl_last_snap = capture_rl_snap()
        if type(on_change) == "function" then
          pcall(on_change, target_line)
        end
      end
    end
  end
  local function kill_to_eol()
    local line, ccol, total, _, row = read_state()
    if ccol < total then
      kill_range(ccol, total, ccol)
      return
    end
    -- At EOL (including empty lines), join next line or remove trailing empty last line (#48 #F3 / #126 #F2).
    local lcount = vim.api.nvim_buf_line_count(buf)
    if row < lcount then
      local nxt = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
      local joined = line .. nxt
      readline_kill_ring = "\n"
      push_rl_snap(capture_rl_snap())
      rl_restoring = true
      vim.api.nvim_buf_set_lines(buf, row - 1, row + 1, false, { joined })
      rl_restoring = false
      rl_last_edit_kind = "readline"
      pcall(vim.api.nvim_win_set_cursor, 0, { row, #line })
      rl_last_snap = capture_rl_snap()
      if type(on_change) == "function" then
        pcall(on_change, joined)
      end
    elseif row > 1 and line == "" then
      local prev = vim.api.nvim_buf_get_lines(buf, row - 2, row - 1, false)[1] or ""
      readline_kill_ring = "\n"
      push_rl_snap(capture_rl_snap())
      rl_restoring = true
      vim.api.nvim_buf_set_lines(buf, row - 1, row, false, {})
      rl_restoring = false
      rl_last_edit_kind = "readline"
      pcall(vim.api.nvim_win_set_cursor, 0, { row - 1, #prev })
      rl_last_snap = capture_rl_snap()
      if type(on_change) == "function" then
        pcall(on_change, prev)
      end
    end
  end
  local function yank()
    if readline_kill_ring == "" then
      return
    end
    local line, ccol, total, _, row = read_state()
    local before = slice(line, 0, ccol)
    local after = slice(line, ccol, total - ccol)
    if readline_kill_ring:find("\n", 1, true) then
      local inserted = before .. readline_kill_ring .. after
      local new_lines = vim.split(inserted:gsub("\r\n", "\n"), "\n", { plain = true })
      local prefix_lines = vim.split((before .. readline_kill_ring):gsub("\r\n", "\n"), "\n", { plain = true })
      local end_row = row - 1 + #prefix_lines
      local end_col = #(prefix_lines[#prefix_lines] or "")
      push_rl_snap(capture_rl_snap())
      rl_restoring = true
      vim.api.nvim_buf_set_lines(buf, row - 1, row, false, new_lines)
      rl_restoring = false
      rl_last_edit_kind = "readline"
      pcall(vim.api.nvim_win_set_cursor, 0, { end_row, end_col })
      rl_last_snap = capture_rl_snap()
      if type(on_change) == "function" then
        pcall(on_change, new_lines[1] or "")
      end
      return
    end
    local new_line = before .. readline_kill_ring .. after
    apply_state(line, new_line, ccol + vim.fn.strchars(readline_kill_ring), row)
  end
  local function transpose()
    local line, ccol, total, min_char, row = read_state()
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
    apply_state(line, new_line, math.min(total, pos + 1), row)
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
  -- Undo via <C-/> / <C-_> in both Insert and Normal modes (blocks Neovim reverse-input, #48).
  for _, ukey in ipairs({ "<C-/>", "<C-_>" }) do
    if not skip[ukey] then
      vim.keymap.set({ "i", "n" }, ukey, undo_readline, { buf = buf, silent = true, nowait = true })
    end
  end
end

--- Detect whether a buffer or line list contains double-width characters (CJK, fullwidth).
---@param buf_or_lines integer|string[]|nil
---@return boolean
function M.has_wide_chars(buf_or_lines)
  local lines
  if type(buf_or_lines) == "number" then
    if not vim.api.nvim_buf_is_valid(buf_or_lines) then
      return false
    end
    lines = vim.api.nvim_buf_get_lines(buf_or_lines, 0, 200, false)
  elseif type(buf_or_lines) == "table" then
    lines = buf_or_lines
  else
    return false
  end
  for _, line in ipairs(lines) do
    if type(line) == "string" and vim.fn.strdisplaywidth(line) > vim.fn.strchars(line) then
      return true
    end
  end
  return false
end

--- Apply CJK-safe prose wrapping to a floating window (#169).
--- Neovim's `linebreak = true` only breaks on ASCII `breakat` characters and causes severe
--- premature wrapping on mixed Chinese+code text. Disable `linebreak` whenever `buf` is omitted
--- (Chinese-first prose panes) or contains wide characters; keep it for pure-ASCII English text.
---@param win integer
---@param buf integer|string[]|nil
---@param opts table|nil { breakindent = boolean|nil }
function M.apply_prose_wrap(win, buf, opts)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  opts = opts or {}
  local use_linebreak = buf ~= nil and not M.has_wide_chars(buf)
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = use_linebreak
  if opts.breakindent ~= nil then
    vim.wo[win].breakindent = opts.breakindent
  else
    vim.wo[win].breakindent = use_linebreak
  end
end

--- Non-conflicting Vim Normal-mode editing & motion keys for floating input buffers (#168 #F1).
---@return table<string, boolean>
function M.input_edit_allow()
  return {
    h = true, j = true, l = true, ["0"] = true, ["$"] = true, ["^"] = true,
    w = true, b = true, e = true, W = true, B = true, E = true,
    f = true, t = true, T = true, [";"] = true, [","] = true, ["%"] = true,
    i = true, I = true, a = true, A = true, o = true, O = true,
    x = true, X = true, d = true, D = true, c = true, s = true,
    p = true, P = true, y = true, Y = true, r = true, ["~"] = true,
    v = true, V = true,
    ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, ["5"] = true,
    ["6"] = true, ["7"] = true, ["8"] = true, ["9"] = true,
    ['"'] = true, ["'"] = true, ["("] = true, [")"] = true,
    ["["] = true, ["]"] = true, ["{"] = true, ["}"] = true, ["`"] = true,
  }
end

--- Allowlist for Normal/Visual-only review & deletion popups (blocks Insert/Replace entry) (#180 #F1).
---@return table<string, boolean>
local function review_normal_visual_allow()
  return {
    h = true, j = true, k = true, l = true, ["0"] = true, ["$"] = true, ["^"] = true,
    w = true, b = true, e = true, W = true, B = true, E = true,
    f = true, t = true, F = true, T = true, [";"] = true, [","] = true, ["%"] = true,
    ["/"] = true, ["?"] = true, n = true, N = true,
    v = true, V = true, ["<C-v>"] = true,
    d = true, D = true, x = true, X = true, u = true, ["<C-r>"] = true,
    ["<C-f>"] = true, ["<C-b>"] = true, ["<C-d>"] = true, ["<C-u>"] = true,
    ["<C-e>"] = true, ["<C-y>"] = true,
    ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, ["5"] = true,
    ["6"] = true, ["7"] = true, ["8"] = true, ["9"] = true,
    ['"'] = true, ["'"] = true, ["("] = true, [")"] = true,
    ["["] = true, ["]"] = true, ["{"] = true, ["}"] = true, ["`"] = true,
  }
end

local function install_ui_input()
  vim.ui.input = function(opts, on_confirm)
    opts = opts or {}
    local prompt = vim.trim((opts.prompt or "Input"):gsub("\n", " "):gsub(":%s*$", ""))
    local default = opts.default or ""
    local want_height = math.max(1, tonumber(opts.height) or 1)
    local want_multiline = opts.multiline == true
    local allow_insert = opts.allow_insert ~= false
    local start_insert = allow_insert and (opts.start_insert ~= false)
    local want_wrap = opts.wrap == true or want_height > 1 or want_multiline
    local auto_w = math.max(40, vim.fn.strdisplaywidth(prompt) + vim.fn.strdisplaywidth(default:match("^[^\n]*") or default) + 14)
    local req_w = tonumber(opts.width) or (want_wrap and 84 or auto_w)
    local width = math.min(req_w, math.max(30, vim.o.columns - 8))
    local buf = vim.api.nvim_create_buf(false, true)
    local function extract_text()
      local raw_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      if want_multiline then
        while #raw_lines > 0 and vim.trim(raw_lines[1]) == "" do table.remove(raw_lines, 1) end
        while #raw_lines > 0 and vim.trim(raw_lines[#raw_lines]) == "" do table.remove(raw_lines) end
        return table.concat(raw_lines, "\n")
      end
      return want_wrap and vim.trim(table.concat(raw_lines, " ")) or (raw_lines[1] or "")
    end
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    if opts.status_hints ~= nil then
      vim.b[buf].inkstone_status_hints = opts.status_hints
    end

    local layer = M.float_depth() + 1
    local row = tonumber(opts.row) or (math.max(1, math.floor((vim.o.lines - want_height) / 2) - 1))
    local zindex = tonumber(opts.zindex) or (50 + layer * 10)
    local win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      width = width,
      height = want_height,
      row = row,
      col = math.max(0, math.floor((vim.o.columns - width) / 2)),
      style = "minimal",
      border = "rounded",
      zindex = zindex,
      title = " > " .. (prompt ~= "" and prompt or "Input") .. " ",
      title_pos = "left",
    })
    vim.wo[win].winhighlight = M.float_winhighlight(layer, layer <= 1 and "InkstonePickerPrompt" or nil, { focused = true })
    if want_wrap then
      vim.wo[win].wrap = true
      vim.wo[win].linebreak = false
      vim.wo[win].breakindent = false
      vim.wo[win].smoothscroll = true
    end

    local modal_id = M.push_modal({ wins = { win }, primary_win = win, restore_insert = allow_insert })
    local finished = false
    local function finish(value)
      if finished then return end
      finished = true
      local draft_text = (value == nil and vim.api.nvim_buf_is_valid(buf)) and extract_text() or nil
      M.pop_modal(modal_id)
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      pcall(vim.cmd.stopinsert)
      vim.schedule(function()
        if value == nil and type(opts.on_cancel) == "function" then
          pcall(opts.on_cancel, draft_text or "")
        end
        on_confirm(value)
      end)
    end

    if default ~= "" then
      local init_lines = want_multiline and vim.split(default:gsub("\r\n", "\n"), "\n", { plain = true }) or { default }
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, init_lines)
      if (not start_insert) and want_multiline then
        pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })
      else
        local last_l = init_lines[#init_lines] or ""
        pcall(vim.api.nvim_win_set_cursor, win, { #init_lines, #last_l })
      end
    end

    if allow_insert then
      M.lock_float_keys(buf, { mode = "strict", allow = M.input_edit_allow() })
      M.attach_readline(buf, {
        on_change = type(opts.on_change) == "function" and function(line)
          if not finished and vim.api.nvim_buf_is_valid(buf) then
            pcall(opts.on_change, buf, win, line)
          end
        end or nil,
      })
      if want_height > 1 or want_multiline then
        M.attach_panel_scroll(buf)
      end
    else
      M.lock_float_keys(buf, { mode = "strict", allow = review_normal_visual_allow() })
      M.attach_panel_scroll(buf)
      local no_ins_grp = vim.api.nvim_create_augroup("InkstoneUiInputNoInsert_" .. buf, { clear = true })
      vim.api.nvim_create_autocmd("InsertEnter", {
        group = no_ins_grp,
        buf = buf,
        callback = function()
          if vim.api.nvim_buf_is_valid(buf) then
            pcall(vim.cmd.stopinsert)
          end
        end,
      })
      vim.api.nvim_create_autocmd("BufWipeout", {
        group = no_ins_grp,
        buf = buf,
        once = true,
        callback = function()
          pcall(vim.api.nvim_del_augroup_by_id, no_ins_grp)
        end,
      })
    end

    local o = { buf = buf, silent = true, nowait = true }
    if not allow_insert then
      for _, gkey in ipairs({ "gi", "gI", "gr", "gR", "go" }) do
        vim.keymap.set("n", gkey, "<Nop>", o)
      end
      vim.keymap.set("n", "q", function() finish(nil) end, o)
      if type(opts.on_scroll_ref) ~= "function" then
        vim.keymap.set("n", "<PageDown>", function() M.page_scroll(0, 1, false, vim.v.count1) end, o)
        vim.keymap.set("n", "<PageUp>", function() M.page_scroll(0, -1, false, vim.v.count1) end, o)
      end
    end
    for _, mkey in ipairs({ "<RightMouse>", "<MiddleMouse>", "<ScrollWheelUp>", "<ScrollWheelDown>" }) do
      vim.keymap.set({ "i", "n" }, mkey, "<Nop>", o)
    end
    if type(opts.on_tab) == "function" then
      vim.keymap.set({ "i", "n" }, "<Tab>", function()
        if vim.fn.pumvisible() == 1 then
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-n>", true, false, true), "n", false)
          return
        end
        local cur = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
        pcall(opts.on_tab, buf, win, cur)
      end, o)
      vim.keymap.set("i", "<S-Tab>", function()
        if vim.fn.pumvisible() == 1 then
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-p>", true, false, true), "n", false)
        end
      end, o)
    end
    if type(opts.on_scroll_ref) == "function" then
      -- `#90`: Never bind <C-f>/<C-b> here so Readline horizontal cursor movement stays intact.
      for _, key in ipairs({ "<M-j>", "<A-j>", "<PageDown>" }) do
        vim.keymap.set({ "i", "n" }, key, function()
          pcall(opts.on_scroll_ref, 1)
        end, o)
      end
      for _, key in ipairs({ "<M-k>", "<A-k>", "<PageUp>" }) do
        vim.keymap.set({ "i", "n" }, key, function()
          pcall(opts.on_scroll_ref, -1)
        end, o)
      end
    end
    if type(opts.on_pan_ref) == "function" then
      for _, key in ipairs({ "<M-h>", "<A-h>" }) do
        vim.keymap.set({ "i", "n" }, key, function()
          pcall(opts.on_pan_ref, -8)
        end, o)
      end
      for _, key in ipairs({ "<M-l>", "<A-l>" }) do
        vim.keymap.set({ "i", "n" }, key, function()
          pcall(opts.on_pan_ref, 8)
        end, o)
      end
    end
    if want_wrap then
      if allow_insert then
        vim.keymap.set("i", "<C-n>", "<C-o>gj", o)
        vim.keymap.set("i", "<C-p>", "<C-o>gk", o)
        vim.keymap.set("i", "<Down>", "<C-o>gj", o)
        vim.keymap.set("i", "<Up>", "<C-o>gk", o)
        vim.keymap.set("n", "<C-n>", "gj", o)
        vim.keymap.set("n", "<C-p>", "gk", o)
      end
      vim.keymap.set("n", "j", "gj", o)
      vim.keymap.set("n", "k", "gk", o)
    end
    if type(opts.on_change) == "function" then
      local last_done_tick = -1
      local ch_grp = vim.api.nvim_create_augroup("InkstoneUiInputChange_" .. buf, { clear = true })
      vim.api.nvim_create_autocmd("CompleteDone", {
        group = ch_grp,
        buf = buf,
        callback = function()
          if vim.api.nvim_buf_is_valid(buf) then
            last_done_tick = vim.b[buf].changedtick or -1
          end
        end,
      })
      vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
        group = ch_grp,
        buf = buf,
        callback = function()
          if finished or not vim.api.nvim_buf_is_valid(buf) then return end
          local tick = vim.b[buf].changedtick or 0
          if tick == last_done_tick then return end
          local cur = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
          pcall(opts.on_change, buf, win, cur)
        end,
      })
    end
    if want_multiline then
      local function insert_newline()
        local pos = vim.api.nvim_win_get_cursor(win)
        local row_i, col_i = pos[1], pos[2]
        local cur = vim.api.nvim_buf_get_lines(buf, row_i - 1, row_i, false)[1] or ""
        local before = cur:sub(1, col_i)
        local after = cur:sub(col_i + 1)
        vim.api.nvim_buf_set_lines(buf, row_i - 1, row_i, false, { before, after })
        pcall(vim.api.nvim_win_set_cursor, win, { row_i + 1, 0 })
      end
      vim.keymap.set("i", "<M-CR>", insert_newline, o)
      vim.keymap.set("i", "<A-CR>", insert_newline, o)
    end
    local act_modes = allow_insert and { "i", "n" } or "n"
    vim.keymap.set(act_modes, "<CR>", function()
      if vim.fn.pumvisible() == 1 then
        local ci = vim.fn.complete_info({ "selected" })
        if type(ci) == "table" and (ci.selected or -1) >= 0 then
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-y>", true, false, true), "n", false)
          return
        end
      end
      finish(extract_text())
    end, o)
    vim.keymap.set(act_modes, "<Esc>", function()
      finish(nil)
    end, o)
    vim.keymap.set(act_modes, "<C-c>", function()
      finish(nil)
    end, o)

    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(win),
      once = true,
      callback = function()
        if not finished then
          finished = true
          local draft_text = vim.api.nvim_buf_is_valid(buf) and extract_text() or ""
          M.pop_modal(modal_id)
          vim.schedule(function()
            if type(opts.on_cancel) == "function" then
              pcall(opts.on_cancel, draft_text)
            end
            on_confirm(nil)
          end)
        else
          M.pop_modal(modal_id)
        end
      end,
    })

    if not start_insert then
      pcall(vim.cmd.stopinsert)
    elseif #vim.api.nvim_list_uis() > 0 then
      vim.cmd.startinsert({ bang = true })
      -- Guard against delayed stopinsert() from Command Palette / Ex closing (#61).
      vim.schedule(function()
        if not finished and vim.api.nvim_win_is_valid(win) and vim.api.nvim_get_current_win() == win then
          if vim.fn.mode(1):sub(1, 1) ~= "i" then
            pcall(vim.cmd.startinsert, { bang = true })
          end
        end
      end)
    end
  end
end

--- Unified compact confirmation modal defaulting to Cancel (row 1).
--- Does NOT close any parent fuzzy picker behind it.
---@param prompt string
---@param opts table|nil { cancel_label?, confirm_label?, confirm_msg?, cancel_msg?, silent_cancel?, zindex? }
---@param on_decision fun(confirmed: boolean)
function M.confirm(prompt, opts, on_decision)
  opts = opts or {}
  local origin_win = vim.api.nvim_get_current_win()
  local was_insert = vim.fn.mode(1):sub(1, 1) == "i"
  local cancel_label = opts.cancel_label or "取消"
  local confirm_label = opts.confirm_label or "确认"
  local title = vim.trim(tostring(prompt or "确认操作？"):gsub("\n", " "):gsub(":%s*$", ""))
  local lines = {
    " 1. " .. cancel_label,
    " 2. " .. confirm_label,
  }
  local max_w = vim.fn.strdisplaywidth(title) + 4
  for _, l in ipairs(lines) do
    local dw = vim.fn.strdisplaywidth(l) + 2
    if dw > max_w then
      max_w = dw
    end
  end
  local width = math.max(36, math.min(math.floor(vim.o.columns * 0.65), max_w + 4))
  local buf, win = M.float_win(lines, {
    title = title,
    width = width,
    height = 2,
    cursorline = true,
    no_q_close = true,
    danger = opts.danger == true,
    zindex = opts.zindex,
    status_hints = {
      label = "Confirm",
      normal = {
        { "1", "取消" },
        { "2", "确认" },
        { "<CR>", "执行" },
        { "q/<Esc>", "取消" },
      },
    },
  })
  local c_ns = vim.api.nvim_create_namespace("InkstoneConfirm")
  M.add_hl(buf, c_ns, "Comment", 0, 0, 4)
  M.add_hl(buf, c_ns, opts.danger and "ErrorMsg" or "Title", 1, 0, 4)
  pcall(vim.cmd.stopinsert)
  pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })

  local state = { win = win, buf = buf }
  active_confirm = state
  local finished = false

  local function finish(confirmed)
    if finished then
      return
    end
    finished = true
    if active_confirm == state then
      active_confirm = nil
    end
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    if origin_win and vim.api.nvim_win_is_valid(origin_win) then
      pcall(vim.api.nvim_set_current_win, origin_win)
      if was_insert and not confirmed then
        vim.schedule(function()
          if vim.api.nvim_win_is_valid(origin_win) and vim.api.nvim_get_current_win() == origin_win then
            pcall(vim.cmd.startinsert, { bang = true })
          end
        end)
      end
    end
    if confirmed then
      if opts.confirm_msg and opts.confirm_msg ~= "" then
        pcall(vim.api.nvim_echo, { { opts.confirm_msg, "DiagnosticOk" } }, false, {})
      end
    elseif not opts.silent_cancel then
      local cmsg = opts.cancel_msg or "[Inkstone] 已取消操作"
      pcall(vim.api.nvim_echo, { { cmsg, "Comment" } }, false, {})
    end
    if type(on_decision) == "function" then
      on_decision(confirmed == true)
    end
  end

  M.lock_float_keys(buf, { mode = "strict" })
  local o = { buf = buf, silent = true, nowait = true }
  local function move_row(delta)
    if not vim.api.nvim_win_is_valid(win) then return end
    local r = vim.api.nvim_win_get_cursor(win)[1]
    local nxt = ((r - 1 + delta) % 2) + 1
    pcall(vim.api.nvim_win_set_cursor, win, { nxt, 0 })
  end
  for _, k in ipairs({ "j", "<Down>", "<C-n>" }) do
    vim.keymap.set("n", k, function() move_row(1) end, o)
  end
  for _, k in ipairs({ "k", "<Up>", "<C-p>" }) do
    vim.keymap.set("n", k, function() move_row(-1) end, o)
  end
  vim.keymap.set("n", "1", function() finish(false) end, o)
  vim.keymap.set("n", "2", function() finish(true) end, o)
  for _, k in ipairs({ "<CR>", "<Space>" }) do
    vim.keymap.set("n", k, function()
      local r = vim.api.nvim_win_get_cursor(win)[1]
      finish(r == 2)
    end, o)
  end
  for _, k in ipairs({ "q", "<Esc>", "<C-c>" }) do
    vim.keymap.set("n", k, function() finish(false) end, o)
  end
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if active_confirm == state then
        active_confirm = nil
      end
      vim.schedule(function()
        if not finished then
          finish(false)
        end
      end)
    end,
  })
  return state
end

local active_choose = nil

function M._active_choose()
  if active_choose and active_choose.win and vim.api.nvim_win_is_valid(active_choose.win) then
    return active_choose
  end
  return nil
end

local function wrap_detail_line(text, max_w)
  local out = {}
  local raw = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  for _, line in ipairs(vim.split(raw, "\n", { plain = true })) do
    if line == "" then
      out[#out + 1] = ""
    elseif vim.fn.strdisplaywidth(line) <= max_w then
      out[#out + 1] = line
    else
      local nchars = vim.fn.strchars(line)
      local seg = ""
      local seg_w = 0
      for idx = 0, nchars - 1 do
        local ch = vim.fn.strcharpart(line, idx, 1)
        local cw = vim.fn.strdisplaywidth(ch)
        if seg ~= "" and seg_w + cw > max_w then
          out[#out + 1] = seg
          seg = ch
          seg_w = cw
        else
          seg = seg .. ch
          seg_w = seg_w + cw
        end
      end
      if seg ~= "" then
        out[#out + 1] = seg
      end
    end
  end
  if #out == 0 then
    out[1] = ""
  end
  return out
end

--- Open a compact modal selector popup with optional read-only detail lines.
---@param prompt string
---@param choices table[] list of { id = any, label = string }
---@param opts table|nil { details = string[]|nil, zindex = integer|nil, cancel_id = any|nil }
---@param on_choice fun(id: any)
---@return fun() close_fn
function M.choose(prompt, choices, opts, on_choice)
  opts = opts or {}
  choices = choices or {}
  local origin_win = vim.api.nvim_get_current_win()
  local was_insert = vim.fn.mode(1):sub(1, 1) == "i"
  local title = vim.trim(tostring(prompt or "选择操作"):gsub("[\r\n]+", " "):gsub(":%s*$", ""))
  local lines = {}
  local hls = {}
  local max_detail_w = math.max(36, math.min(math.floor(vim.o.columns * 0.72), 92))
  for di, d in ipairs(opts.details or {}) do
    local s = tostring(d or "")
    local hl_group = "Comment"
    if s:find("[!]", 1, true) then
      hl_group = "WarningMsg"
    elseif di == 1 then
      hl_group = "NormalFloat"
    end
    for _, seg in ipairs(wrap_detail_line(s, max_detail_w)) do
      local r0 = #lines
      lines[#lines + 1] = " " .. seg
      hls[#hls + 1] = { r0, 0, -1, hl_group }
    end
  end
  if #lines > 0 then
    lines[#lines + 1] = ""
  end
  local first_choice_row = #lines + 1
  for i, c in ipairs(choices) do
    local r0 = #lines
    local label = tostring(c.label or c.id or ""):gsub("[\r\n]+", " ")
    lines[#lines + 1] = string.format(" %d. %s", i, label)
    hls[#hls + 1] = { r0, 0, 4, i == 1 and "Comment" or (i == 2 and "DiagnosticInfo" or "WarningMsg") }
  end
  local last_choice_row = #lines
  local max_w = vim.fn.strdisplaywidth(title) + 4
  for _, l in ipairs(lines) do
    local dw = vim.fn.strdisplaywidth(l) + 2
    if dw > max_w then
      max_w = dw
    end
  end
  local width = math.max(40, math.min(math.floor(vim.o.columns * 0.78), max_w + 4))
  local max_h = math.max(4, math.floor(vim.o.lines * 0.6))
  local height = math.min(max_h, math.max(1, #lines))
  local buf, win = M.float_win(lines, {
    title = title,
    width = width,
    height = height,
    cursorline = true,
    no_q_close = true,
    zindex = opts.zindex or 160,
    status_hints = {
      label = "Choose",
      normal = {
        { "1-" .. tostring(math.min(9, #choices)), "选择" },
        { "<CR>", "执行" },
        { "q/<Esc>", "拒绝" },
      },
    },
  })
  local c_ns = vim.api.nvim_create_namespace("InkstoneChoose")
  for _, h in ipairs(hls) do
    M.add_hl(buf, c_ns, h[4], h[1], h[2], h[3])
  end
  pcall(vim.cmd.stopinsert)
  pcall(vim.api.nvim_win_set_cursor, win, { first_choice_row, 0 })

  local state = { win = win, buf = buf, choices = choices, first_choice_row = first_choice_row }
  active_choose = state
  local finished = false

  local function finish(chosen_id)
    if finished then
      return
    end
    finished = true
    if active_choose == state then
      active_choose = nil
    end
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    if origin_win and vim.api.nvim_win_is_valid(origin_win) then
      pcall(vim.api.nvim_set_current_win, origin_win)
      if was_insert then
        vim.schedule(function()
          if vim.api.nvim_win_is_valid(origin_win) and vim.api.nvim_get_current_win() == origin_win then
            pcall(vim.cmd.startinsert, { bang = true })
          end
        end)
      end
    end
    if type(on_choice) == "function" then
      pcall(on_choice, chosen_id)
    end
  end

  M.lock_float_keys(buf, { mode = "strict" })
  local o = { buf = buf, silent = true, nowait = true }
  local function move_row(delta)
    if not vim.api.nvim_win_is_valid(win) or #choices == 0 then return end
    local r = vim.api.nvim_win_get_cursor(win)[1]
    local idx = r - first_choice_row
    if idx < 0 or idx >= #choices then idx = 0 end
    local nxt = first_choice_row + ((idx + delta) % #choices)
    pcall(vim.api.nvim_win_set_cursor, win, { math.max(first_choice_row, math.min(last_choice_row, nxt)), 0 })
  end
  for _, k in ipairs({ "j", "<Down>", "<C-n>" }) do
    vim.keymap.set("n", k, function() move_row(1) end, o)
  end
  for _, k in ipairs({ "k", "<Up>", "<C-p>" }) do
    vim.keymap.set("n", k, function() move_row(-1) end, o)
  end
  for i = 1, math.min(9, #choices) do
    local cid = choices[i].id
    vim.keymap.set("n", tostring(i), function() finish(cid) end, o)
  end
  for _, k in ipairs({ "<CR>", "<Space>" }) do
    vim.keymap.set("n", k, function()
      local r = vim.api.nvim_win_get_cursor(win)[1]
      local idx = r - first_choice_row + 1
      local picked = choices[idx]
      finish(picked and picked.id or opts.cancel_id)
    end, o)
  end
  for _, k in ipairs({ "q", "<Esc>", "<C-c>" }) do
    vim.keymap.set("n", k, function() finish(opts.cancel_id) end, o)
  end
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if active_choose == state then
        active_choose = nil
      end
      vim.schedule(function()
        if not finished then
          finish(opts.cancel_id)
        end
      end)
    end,
  })
  return function()
    finish(opts.cancel_id)
  end
end

M._active_confirm = function()
  if active_confirm and active_confirm.win and vim.api.nvim_win_is_valid(active_confirm.win) then
    return active_confirm
  end
  return nil
end

local function install_ui_select()
  _G._inkstone_original_select = _G._inkstone_original_select or vim.ui.select
  local fallback = _G._inkstone_original_select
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
  local ellipsis = max_w >= 4 and "..." or ""
  local target = max_w - #ellipsis
  local lo, hi = 0, total
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if vim.fn.strdisplaywidth(vim.fn.strcharpart(str, 0, mid)) <= target then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return vim.fn.strcharpart(str, 0, lo) .. ellipsis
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
        { "]b / [b", "Next / previous buffer" },
        { "<leader>bd", "Delete buffer" },
        { "<leader>q", "Toggle quickfix list" },
        { "gcc / gc", "Toggle comment (built-in)" },
      },
    },
    {
      title = "Fuzzy Picker",
      rows = {
        { "<leader>:", "Inkstone command palette" },
        { note = "  (CSI-u / tmux extended-keys: <C-S-p>)" },
        { "<C-p> / <leader>ff", "Find files (+abs/curdir)" },
        { "<leader>fg", "Live grep" },
        { "<leader>fb", "Buffers" },
        { "<leader>fr", "Recent files" },
        { "<leader>fd", "Non-AI diagnostics" },
        { "<leader>fn", "Org notes & headings" },
        { "<leader>fs / fS", "Doc / workspace symbols" },
        { note = "  <C-n/p> move · <M-h/j/k/l> scroll preview · <CR> open" },
      },
    },
    {
      title = "Git",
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
        { "<leader>al", "Suggestions (y/u/d/S, /)" },
        { "<leader>ar (n/v)", "Refactor block / sel" },
        { "<leader>am", "Switch AI model" },
        { "<leader>aX", "Clear all AI suggestions" },
        { "<leader>at / ax", "Toggle auto / clear diag" },
        { "<leader>as", "ACP status, tokens, quota" },
      },
    },
    {
      title = "LSP & Completion",
      rows = {
        { "gd / gD", "Definition / declaration" },
        { "grt / gri / grr", "Type def / impl / refs" },
        { "K", "Hover documentation" },
        { "[d / ]d", "Prev / next diagnostic" },
        { "<leader>d", "Line diagnostics (all)" },
        { "grn", "Rename symbol" },
        { "gra (n/x)", "Code action" },
        { "<leader>lf (n/x)", "Format buffer / selection" },
        { "<leader>lo", "Organize imports" },
        { "grx", "Run code lens" },
        { "<leader>th", "Toggle inlay hints" },
        { "<C-s> (insert)", "Signature help" },
        { "<C-Space> (ins)", "Trigger completion" },
        { "<Tab> / <S-Tab>", "Next/prev or snippet jump" },
        { "<C-f> / <C-b>", "Scroll hover / LSP float" },
        { "<C-o> / <C-i>", "Jump back / fwd (center)" },
      },
    },
    {
      title = "Org & Notes",
      rows = {
        { "<leader>na / nc", "Agenda / quick capture" },
        { "<leader>nj / n?", "Today journal / Org help" },
        { "<leader>nS / nw", "Git sync / AI weekly report" },
        { "<leader>no", "Clock out (global)" },
        { note = "  md: za/zA/<Right> fold · tbl <Tab> · <M-h/l/j/k> · gd · ni/nt/np/nd/ns/nU" },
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
    lines[#lines + 1] = "Press <Tab> / c for Commands · q or <Esc> to close."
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
  lines[#lines + 1] = "Press <Tab> / c for Commands · q or <Esc> to close."
  push_hl(#lines - 1, 0, -1, "FloatFooter")
  return { lines = lines, highlights = hls, two_col = false, width = total_w }
end

--- Build the Commands Cheat Sheet directly from statusline.get_command_hints() (SSOT).
---@param max_width integer
---@return table { lines, highlights, width }
function M._build_commands_help(max_width)
  local statusline = require("inkstone.plugins.statusline")
  local meta = statusline.get_command_hints()
  local total_w = math.min(104, math.max(40, max_width))
  local lines = {}
  local hls = {}

  local function push_hl(row, col_s, col_e, group)
    if col_e == -1 or col_e > col_s then
      hls[#hls + 1] = { row = row, col_s = col_s, col_e = col_e, group = group }
    end
  end

  local function highlight_default_tags(row_idx, text)
    local pos = 1
    while true do
      local s, e = text:find("(默认)", pos, true)
      if not s then
        break
      end
      push_hl(row_idx, s - 1, e, "DiagnosticOk")
      pos = e + 1
    end
  end

  lines[1] = fit_help_width("Inkstone Neovim Commands  ((默认) = 无参默认行为 · <leader>xx = 配套快捷键)", total_w)
  push_hl(0, 0, -1, "Title")
  lines[2] = string.rep("─", total_w)
  push_hl(1, 0, -1, "FloatBorder")

  -- Group commands by category preserving registry order.
  local cat_order = {}
  local cat_map = {}
  for _, name in ipairs(meta.order or {}) do
    local spec = meta.commands[name]
    if spec then
      local cat = spec.category or "Other"
      if not cat_map[cat] then
        cat_map[cat] = {}
        cat_order[#cat_order + 1] = cat
      end
      cat_map[cat][#cat_map[cat] + 1] = { name = name, spec = spec }
    end
  end

  local cmd_w = math.min(30, math.max(20, math.floor(total_w * 0.31)))
  local sub_w = math.min(28, math.max(18, math.floor(total_w * 0.28)))
  local key_w = 11

  for ci, cat in ipairs(cat_order) do
    if ci > 1 then
      lines[#lines + 1] = ""
    end
    local hdr = fit_help_width(cat, total_w)
    lines[#lines + 1] = hdr
    push_hl(#lines - 1, 0, -1, "Title")

    for _, entry in ipairs(cat_map[cat]) do
      local spec = entry.spec
      local sig = spec.sig or (":" .. entry.name)
      local desc = spec.desc or ""
      local prefix = "  " .. pad_help_right(sig, cmd_w)
      local cmd_line = fit_help_width(desc ~= "" and (prefix .. " " .. desc) or prefix, total_w)
      local cmd_row = #lines
      lines[#lines + 1] = cmd_line
      push_hl(cmd_row, 0, math.min(#prefix, #cmd_line), "Special")
      if desc ~= "" and #cmd_line > #prefix then
        push_hl(cmd_row, #prefix, #cmd_line, "NormalFloat")
      end

      for _, sub in ipairs(spec.subcommands or {}) do
        local label = sub.usage or tostring(sub[1] or "")
        if sub.default == true then
          label = (label == "(空)") and "(默认)" or (label .. " (默认)")
        end
        local s_desc = tostring(sub[2] or "")
        local s_prefix = "    " .. pad_help_right(label, sub_w)
        local key_txt = pad_help_right(sub.key or "", key_w)
        local key_start = #s_prefix + 1
        local sub_line = fit_help_width(s_prefix .. " " .. key_txt .. " " .. s_desc, total_w)
        local sub_row = #lines
        lines[#lines + 1] = sub_line
        push_hl(sub_row, 0, math.min(#s_prefix, #sub_line), "Identifier")
        if sub.key then
          push_hl(sub_row, math.min(key_start, #sub_line), math.min(key_start + #sub.key, #sub_line), "Special")
        end
        highlight_default_tags(sub_row, sub_line)

        if type(sub.sub) == "table" and #sub.sub > 0 then
          local parts = {}
          for _, l2 in ipairs(sub.sub) do
            local l2_label = tostring(l2[1] or "")
            if l2.default == true then
              l2_label = (l2_label == "(空)") and "(默认)" or (l2_label .. "(默认)")
            end
            parts[#parts + 1] = l2_label .. " " .. tostring(l2[2] or "") .. (l2.key and (" " .. l2.key) or "")
          end
          local l2_prefix = "      ↳ "
          local l2_cont = "        "
          local max_body_w = math.max(20, total_w - vim.fn.strdisplaywidth(l2_prefix))
          local chunks = {}
          local cur = ""
          for _, p in ipairs(parts) do
            local sep = cur == "" and "" or " · "
            if cur ~= "" and vim.fn.strdisplaywidth(cur .. sep .. p) > max_body_w then
              chunks[#chunks + 1] = cur
              cur = p
            else
              cur = cur .. sep .. p
            end
          end
          if cur ~= "" then chunks[#chunks + 1] = cur end
          for ci2, chunk in ipairs(chunks) do
            local pfx = ci2 == 1 and l2_prefix or l2_cont
            local l2_line = fit_help_width(pfx .. chunk, total_w)
            local l2_row = #lines
            lines[#lines + 1] = l2_line
            push_hl(l2_row, 0, math.min(#pfx, #l2_line), "FloatBorder")
            if #l2_line > #pfx then
              push_hl(l2_row, #pfx, #l2_line, "Comment")
            end
            for _, l2 in ipairs(sub.sub) do
              if l2.key then
                local ks, ke = l2_line:find(l2.key, 1, true)
                if ks then
                  push_hl(l2_row, ks - 1, ke, "Special")
                end
              end
            end
            highlight_default_tags(l2_row, l2_line)
          end
        end
      end
    end
  end

  lines[#lines + 1] = string.rep("─", total_w)
  push_hl(#lines - 1, 0, -1, "FloatBorder")
  lines[#lines + 1] = "Press <Tab> / 1 for Keymaps · q or <Esc> to close."
  push_hl(#lines - 1, 0, -1, "FloatFooter")
  return { lines = lines, highlights = hls, width = total_w }
end

function M.show_keymaps_help(opts)
  opts = opts or {}
  local initial_tab = opts.tab == "commands" and "commands" or "keymaps"
  local cur_tab = initial_tab
  local view_state = {}
  local has_rendered = false

  local function build_tab(tab)
    local max_w = math.max(40, vim.o.columns - 6)
    if tab == "commands" then
      return M._build_commands_help(max_w)
    end
    return M._build_keymaps_help(max_w)
  end

  local first = build_tab(initial_tab)
  local init_h = math.min(#first.lines, math.max(8, vim.o.lines - 4))
  local buf, win = M.float_win(first.lines, {
    title = initial_tab == "commands" and "Commands Cheat Sheet [1/<Tab>: Keymaps]" or "Keymaps Cheat Sheet [c/<Tab>: Commands]",
    filetype = "inkstone_help",
    width = first.width,
    height = init_h,
    cursorline = true,
  })

  local function apply_tab(tab)
    if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then
      return
    end
    if has_rendered then
      local saved_cur = nil
      pcall(vim.api.nvim_win_call, win, function()
        saved_cur = vim.fn.winsaveview()
      end)
      if saved_cur then
        view_state[cur_tab] = saved_cur
      end
    end
    cur_tab = tab
    has_rendered = true
    local built = build_tab(tab)
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, built.lines)
    vim.bo[buf].modifiable = false

    vim.api.nvim_buf_clear_namespace(buf, help_ns, 0, -1)
    for _, h in ipairs(built.highlights) do
      M.add_hl(buf, help_ns, h.group, h.row, h.col_s, h.col_e)
    end

    local width = built.width
    local height = math.min(#built.lines, math.max(8, vim.o.lines - 4))
    local title = tab == "commands"
      and " Commands Cheat Sheet [1/<Tab>: Keymaps] "
      or " Keymaps Cheat Sheet [c/<Tab>: Commands] "
    pcall(vim.api.nvim_win_set_config, win, {
      relative = "editor",
      width = width,
      height = height,
      row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
      col = math.max(0, math.floor((vim.o.columns - width) / 2)),
      title = title,
      title_pos = "center",
    })
    local saved = view_state[tab]
    if saved then
      local total_lines = math.max(1, #built.lines)
      local lnum = math.max(1, math.min(total_lines, saved.lnum or 1))
      local max_top = math.max(1, total_lines - height + 1)
      local topline = math.max(1, math.min(max_top, saved.topline or 1))
      local line = built.lines[lnum] or ""
      local col = math.max(0, math.min(#line, saved.col or 0))
      pcall(vim.api.nvim_win_call, win, function()
        vim.fn.winrestview({ lnum = lnum, col = col, topline = topline })
      end)
    else
      pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })
    end

    vim.b[buf].inkstone_status_hints = tab == "commands"
      and {
        label = "Commands",
        hints = {
          { "<Tab>/1", "快捷键" },
          { "<C-f>/<C-b>", "翻页" },
          { "q", "关闭" },
        },
      }
      or {
        label = "Keymaps",
        hints = {
          { "<Tab>/c", "命令表" },
          { "<C-f>/<C-b>", "翻页" },
          { "q", "关闭" },
        },
      }
    M.update_scrollbar(win)
    pcall(vim.cmd, "redrawstatus")
  end

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<Tab>", function()
    apply_tab(cur_tab == "keymaps" and "commands" or "keymaps")
  end, o)
  vim.keymap.set("n", "1", function()
    apply_tab("keymaps")
  end, o)
  vim.keymap.set("n", "2", function()
    apply_tab("commands")
  end, o)
  vim.keymap.set("n", "c", function()
    apply_tab("commands")
  end, o)

  apply_tab(initial_tab)
end

function M.show_commands_help()
  M.show_keymaps_help({ tab = "commands" })
end

_G._inkstone_sidebar_layouts = _G._inkstone_sidebar_layouts or {}
local sidebar_layouts = _G._inkstone_sidebar_layouts

local function tab_normal_wins()
  local wins = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      wins[#wins + 1] = w
    end
  end
  return wins
end

local SIDEBAR_FTS = {
  inkstone_agent_term = true,
  inkstone_explorer = true,
  inkstone_outline = true,
}

function M.snapshot_fixed_widths(exclude_win)
  local snap = {}
  for _, w in ipairs(tab_normal_wins()) do
    if w ~= exclude_win then
      local ft = vim.bo[vim.api.nvim_win_get_buf(w)].filetype
      if vim.wo[w].winfixwidth or (SIDEBAR_FTS[ft] and vim.api.nvim_win_get_width(w) < vim.o.columns) then
        snap[w] = vim.api.nvim_win_get_width(w)
      end
    end
  end
  return snap
end

function M.restore_fixed_widths(targets)
  if type(targets) ~= "table" or next(targets) == nil then
    return
  end
  local wins = tab_normal_wins()
  local flex_min_col = nil
  for _, w in ipairs(wins) do
    local ft = vim.bo[vim.api.nvim_win_get_buf(w)].filetype
    if not vim.wo[w].winfixwidth and not targets[w] and not SIDEBAR_FTS[ft] then
      local col = vim.api.nvim_win_get_position(w)[2]
      if not flex_min_col or col < flex_min_col then
        flex_min_col = col
      end
    end
  end
  if not flex_min_col then
    return
  end
  local left_wins, right_wins = {}, {}
  local total_fixed = 0
  for w, target in pairs(targets) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local col = vim.api.nvim_win_get_position(w)[2]
      local item = { win = w, col = col, target = target }
      total_fixed = total_fixed + target + 1
      if col < flex_min_col then
        left_wins[#left_wins + 1] = item
      else
        right_wins[#right_wins + 1] = item
      end
    end
  end
  if total_fixed > vim.o.columns - 12 then
    return
  end
  table.sort(left_wins, function(a, b) return a.col < b.col end)
  table.sort(right_wins, function(a, b) return a.col > b.col end)
  for _, item in ipairs(right_wins) do
    if vim.api.nvim_win_is_valid(item.win) and vim.api.nvim_win_get_width(item.win) ~= item.target then
      pcall(vim.api.nvim_win_resize, item.win, item.target, -1, { anchor = "right" })
    end
  end
  for _, item in ipairs(left_wins) do
    if vim.api.nvim_win_is_valid(item.win) and vim.api.nvim_win_get_width(item.win) ~= item.target then
      pcall(vim.api.nvim_win_resize, item.win, item.target, -1, { anchor = "left" })
    end
  end
end

local function compute_close_targets(closed_win, entry)
  local cur_snap = M.snapshot_fixed_widths(closed_win)
  local targets = {}
  for w, cur_w in pairs(cur_snap) do
    if entry
      and entry.pre_open and entry.pre_open[w]
      and entry.after_open and entry.after_open[w]
      and cur_w == entry.after_open[w]
    then
      targets[w] = entry.pre_open[w]
    else
      targets[w] = cur_w
    end
  end
  return targets
end

function M.register_sidebar_win(win, pre_open_snap, desired_width)
  for k in pairs(sidebar_layouts) do
    if not vim.api.nvim_win_is_valid(k) then
      sidebar_layouts[k] = nil
    end
  end
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  local open_targets = {}
  local sum, count = 0, 0
  for w, width in pairs(pre_open_snap or {}) do
    if w ~= win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      open_targets[w] = width
      sum = sum + width
      count = count + 1
    end
  end
  if desired_width and desired_width > 0 then
    open_targets[win] = desired_width
    sum = sum + desired_width
    count = count + 1
  end
  if sum + count <= vim.o.columns - math.max(16, vim.o.winwidth) then
    M.restore_fixed_widths(open_targets)
  end
  sidebar_layouts[win] = {
    pre_open = vim.deepcopy(pre_open_snap or {}),
    after_open = M.snapshot_fixed_widths(win),
  }
end

function M.close_sidebar_win(win)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  local entry = sidebar_layouts[win]
  sidebar_layouts[win] = nil
  local targets = compute_close_targets(win, entry)
  pcall(vim.api.nvim_win_close, win, true)
  M.restore_fixed_widths(targets)
end

-- Keep native G unbound. Follow its physical jump with a buffer-local action
-- before the next typed key (e.g. G<CR>), including on single-line prompts.
function M.attach_item_edges(buf, jump)
  local opts = { buf = buf, silent = true, nowait = true }
  local tail = "<Plug>(InkstoneLastItem)"
  local keys = vim.keycode(tail)
  vim.keymap.set("n", "gg", function() jump(false) end, opts)
  vim.keymap.set("n", tail, function() jump(true) end, opts)
  local ns = vim.on_key(function(key)
    if key == "G" and vim.api.nvim_get_current_buf() == buf and vim.fn.mode(1) == "n" and vim.v.count == 0 then
      vim.api.nvim_feedkeys(keys, "mi", false)
    end
  end)
  vim.api.nvim_create_autocmd("BufWipeout", {
    buf = buf, once = true, callback = function() vim.on_key(nil, ns) end,
  })
end

-- Rows may include detail lines. Keep their owner for movement after a mouse click or search.
function M.attach_item_navigation(buf, win, key, on_move)
  local starts, by_row, by_key = {}, {}, {}
  local nav = {}
  function nav.selected()
    if not vim.api.nvim_win_is_valid(win) then return end
    local index = by_row[vim.api.nvim_win_get_cursor(win)[1]]
    return index and starts[index].id
  end
  function nav.refresh(rows, preferred, empty_sections)
    starts, by_row, by_key = {}, {}, {}
    local current = vim.api.nvim_win_get_cursor(win)[1]
    local nearest = 1
    for row = 1, vim.api.nvim_buf_line_count(buf) do
      local entry = rows[row]
      local id = entry and key(entry) or (empty_sections and empty_sections[row])
      if id then
        if not by_key[id] then
          starts[#starts + 1] = { row = row, id = id }
          by_key[id] = #starts
          if math.abs(row - current) < math.abs(starts[nearest].row - current) then nearest = #starts end
        end
        by_row[row] = by_key[id]
      end
    end
    local target = starts[by_key[preferred] or by_row[current] or nearest]
    vim.api.nvim_win_set_cursor(win, { target and target.row or 1, 0 })
  end
  local function select_item(index)
    local target = starts[index]
    if not target then return end
    vim.api.nvim_win_set_cursor(win, { target.row, 0 })
    if on_move then on_move(target.id) end
  end
  M.attach_item_edges(buf, function(last) select_item(last and #starts or 1) end)
  local function move(delta)
    if #starts == 0 then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local index = by_row[row]
    if not index then
      index = 0
      while starts[index + 1] and starts[index + 1].row < row do index = index + 1 end
      if delta < 0 then index = index + 1 end
    end
    select_item(math.max(1, math.min(#starts, index + delta * vim.v.count1)))
  end
  local opts = { buf = buf, silent = true, nowait = true }
  for _, lhs in ipairs({ "j", "<Down>" }) do vim.keymap.set("n", lhs, function() move(1) end, opts) end
  for _, lhs in ipairs({ "k", "<Up>" }) do vim.keymap.set("n", lhs, function() move(-1) end, opts) end
  nav.move = move
  return nav
end

function M.teardown()
  while #modal_stack > 0 do M.pop_modal(modal_stack[#modal_stack].id) end
  close_modal_backdrop()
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

  local function update_scrolled(win)
    if not vim.api.nvim_win_is_valid(win) then return end
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.b[buf].inkstone_panel_scroll then
      local n, h = vim.api.nvim_buf_line_count(buf), vim.api.nvim_win_get_height(win)
      local top = vim.fn.line("w0", win)
      if top > math.max(1, n - h + 1) then
        local last = compute_max_top(win, buf, n, h)
        if top > last then
          vim.api.nvim_win_call(win, function() vim.fn.winrestview({ topline = last, skipcol = 0 }) end)
        end
      end
    end
    M.update_scrollbar(win)
  end

  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      sweep_orphaned_scrollbars()
      local cur = vim.api.nvim_get_current_win()
      for key in pairs(vim.v.event) do
        local win = tonumber(key)
        if win and win ~= cur then update_scrolled(win) end
      end
      update_scrolled(cur)
    end,
  })

  vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    group = group,
    callback = function()
      if #modal_stack > 0 then
        ensure_modal_backdrop()
      end
      sync_all_scrollbars()
    end,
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
            if not is_helper_buf(buf) then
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

  local mgrp = vim.api.nvim_create_augroup("InkstoneModalGuard", { clear = true })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = mgrp,
    callback = function()
      prune_modals()
    end,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = mgrp,
    callback = function()
      if modal_bouncing then
        return
      end
      local top = M.top_modal()
      if not top then
        return
      end
      local cur = vim.api.nvim_get_current_win()
      if top.wins[cur] then
        top.primary_win = cur
        return
      end
      if not modal_bounce_pending then
        modal_bounce_pending = true
        vim.schedule(bounce_to_modal)
      end
    end,
  })

  local sgrp = vim.api.nvim_create_augroup("InkstoneSidebarLayout", { clear = true })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = sgrp,
    callback = function(ev)
      local closed = tonumber(ev.match)
      local entry = closed and sidebar_layouts[closed]
      if not entry then
        return
      end
      sidebar_layouts[closed] = nil
      local targets = compute_close_targets(closed, entry)
      vim.schedule(function()
        M.restore_fixed_widths(targets)
      end)
    end,
  })

  vim.keymap.set("n", "<leader>?", M.show_keymaps_help, { desc = "Show keymap cheat sheet" })
  vim.keymap.set("n", "<leader>？", M.show_keymaps_help, { desc = "Show keymap cheat sheet (fullwidth ?)" })
end

return M
