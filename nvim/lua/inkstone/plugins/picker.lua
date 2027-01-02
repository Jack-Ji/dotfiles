-- Floating fuzzy finder (replaces ctrlp.vim & CocList).
-- Zero external dependencies required; prefers fd/rg if installed.
local platform = require("inkstone.core.platform")
local M = {}

local ns = vim.api.nvim_create_namespace("InkstonePicker")
local preview_ns = vim.api.nvim_create_namespace("InkstonePickerPreview")
local active = nil

local ignore_dirs = {
  [".git"] = true,
  [".hg"] = true,
  [".svn"] = true,
  ["node_modules"] = true,
  ["zig-out"] = true,
  ["zig-cache"] = true,
  ["target"] = true,
}

local ignore_exts = {
  exe = true,
  pdb = true,
  so = true,
  dll = true,
  o = true,
  obj = true,
  dylib = true,
  a = true,
}

local function is_ignored_file(path)
  local ext = path:match("%.([^./\\]+)$")
  return ext ~= nil and ignore_exts[ext:lower()] == true
end

local function close_win(win)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.close_scrollbar(win)
  end
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function close_active()
  if not active then
    return
  end
  local s = active
  active = nil
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok and ui.pop_modal and s.modal_id then
    ui.pop_modal(s.modal_id)
  end
  local on_cancel = s.on_cancel
  s.on_cancel = nil
  if s.timer then
    s.timer:stop()
    s.timer:close()
    s.timer = nil
  end
  if s.job then
    pcall(function() s.job:kill(15) end)
    s.job = nil
  end
  close_win(s.prompt_win)
  close_win(s.results_win)
  close_win(s.preview_win)
  pcall(vim.cmd.stopinsert)
  if s.origin_win and vim.api.nvim_win_is_valid(s.origin_win) then
    pcall(vim.api.nvim_set_current_win, s.origin_win)
  end
  if on_cancel then
    pcall(on_cancel)
  end
end

local function default_format(item)
  if type(item) == "string" then
    return item
  end
  return item.display or item.text or item.path or tostring(item)
end

local function target_col(item)
  local col = math.max(0, (item.col or 1) - 1)
  if not item.encoding then return col end
  local line = vim.api.nvim_buf_get_lines(0, item.lnum - 1, item.lnum, false)[1] or ""
  return vim.str_byteindex(line, item.encoding, col, false)
end

local function open_target(item, split_cmd)
  if not item then
    return
  end
  if type(item) == "table" and item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
    if split_cmd then
      vim.cmd(split_cmd)
    end
    vim.cmd("normal! m'")
    if vim.api.nvim_get_current_buf() ~= item.bufnr then
      vim.api.nvim_set_current_buf(item.bufnr)
    end
    if item.lnum then
      pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, item.lnum), target_col(item) })
      vim.cmd("normal! zz")
    end
    return
  end
  local path = type(item) == "string" and item or item.path
  if not path or path == "" then
    return
  end
  local cur_name = vim.api.nvim_buf_get_name(0)
  local same_buf = (not split_cmd)
    and cur_name ~= ""
    and platform.path_key(path) == platform.path_key(cur_name)
  vim.cmd("normal! m'")
  if not same_buf then
    vim.cmd((split_cmd or "edit") .. " " .. vim.fn.fnameescape(path))
  end
  if type(item) == "table" and item.lnum then
    pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, item.lnum), target_col(item) })
    vim.cmd("normal! zz")
  end
end

local function read_preview(item)
  local lnum = type(item) == "table" and tonumber(item.lnum) or nil
  if type(item) == "table" then
    if item.preview_lines then
      return item.preview_lines, lnum, item.preview_ft
    end
    local buf = item.bufnr
    if not buf and item.path and item.path ~= "" then
      local path = vim.fn.fnamemodify(item.path, ":p")
      local candidate = vim.fn.bufnr(path)
      if candidate > 0 and platform.path_key(vim.api.nvim_buf_get_name(candidate)) == platform.path_key(path) then
        buf = candidate
      end
    end
    if buf and buf > 0 and vim.api.nvim_buf_is_loaded(buf) then
      local total = vim.api.nvim_buf_line_count(buf)
      if lnum and total > 5000 and lnum > 4800 then
        local start_l = math.max(1, lnum - 200)
        local end_l = math.min(total, start_l + 400)
        local lines = vim.api.nvim_buf_get_lines(buf, start_l - 1, end_l, false)
        return lines, lnum - start_l + 1, vim.bo[buf].filetype
      end
      local end_l = math.min(total, 5000)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, end_l, false)
      return lines, lnum, vim.bo[buf].filetype
    end
  end
  local path = type(item) == "string" and item or (item and item.path)
  if not path or path == "" or vim.fn.filereadable(path) == 0 then
    return { "(no preview)" }, nil, nil
  end
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" or stat.size > 8 * 1024 * 1024 then
    return { "(preview unavailable or over 8 MiB)" }
  end
  local ft = vim.filetype.match({ filename = path }) or nil
  if lnum and lnum > 350 then
    local ok, all = pcall(vim.fn.readfile, path, "", lnum + 200)
    if not ok or type(all) ~= "table" then
      return { "(unreadable file)" }, nil, nil
    end
    local start_l = math.max(1, lnum - 200)
    local end_l = math.min(#all, lnum + 200)
    local slice = {}
    for i = start_l, end_l do
      slice[#slice + 1] = all[i]
    end
    local disp_lnum = (lnum >= start_l and lnum <= end_l) and (lnum - start_l + 1) or nil
    return slice, disp_lnum, ft
  end
  local ok, lines = pcall(vim.fn.readfile, path, "", 400)
  if not ok or type(lines) ~= "table" then
    return { "(unreadable file)" }, nil, nil
  end
  return lines, lnum, ft
end

local function safe_preview(lines, lnum, ft)
  for _, line in ipairs(lines or {}) do
    if line:find("\n", 1, true) or line:find("\0", 1, true) then return { "(binary file)" } end
  end
  return lines, lnum, ft
end

local function mark_target(buf, item, row, line)
  vim.api.nvim_buf_set_extmark(buf, preview_ns, row, 0, {
    line_hl_group = "InkstonePickerTarget", priority = 150,
  })
  if not item.col or not item.end_col or (item.end_lnum and item.end_lnum ~= item.lnum) then return end
  -- Picker ranges are one-based and end-exclusive. LSP symbols retain their
  -- client's encoding, while quickfix, diagnostics and grep use byte columns.
  local first, last = item.col - 1, item.end_col - 1
  if first < 0 or last <= first then return end
  if item.encoding then
    first = vim.str_byteindex(line, item.encoding, first, false)
    last = vim.str_byteindex(line, item.encoding, last, false)
  end
  if first < last and last <= #line then
    vim.api.nvim_buf_set_extmark(buf, preview_ns, row, first, {
      end_col = last, hl_group = "InkstonePickerTargetRange", priority = 200,
    })
  end
end

-- Pan and draw the footer from the same visible lines and display columns.
local function pan_preview(s, delta)
  local win = s.preview_win
  if not win or not vim.api.nvim_win_is_valid(win) then return end
  require("inkstone.plugins.ui").pan_float(win, delta)
end

local function update_preview(s)
  if not s.preview_win or not vim.api.nvim_win_is_valid(s.preview_win) then return end
  local item = s.filtered[s.cursor]
  if item and s.last_preview_item == item then return end
  s.last_preview_item = item
  local buf = s.preview_buf
  vim.api.nvim_buf_clear_namespace(buf, preview_ns, 0, -1)
  local lines, lnum, ft = { "" }, nil, nil
  if item then
    local read = s.spec.preview_fn or read_preview
    local ok
    ok, lines, lnum, ft = pcall(function() return safe_preview(read(item)) end)
    if not ok then lines, lnum, ft = { "(preview unavailable)" }, nil, nil end
    lines = lines or { "(no preview)" }
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  -- Reusing a preview must not install and undo editing mappings on each result.
  if vim.bo[buf].syntax ~= (ft or "") then vim.bo[buf].syntax = ft or "" end
  if lnum and lnum >= 1 and lnum <= #lines then
    if type(item) == "table" and item.lnum then mark_target(buf, item, lnum - 1, lines[lnum]) end
  else
    lnum = 1
  end
  vim.api.nvim_win_call(s.preview_win, function()
    vim.fn.winrestview({ lnum = lnum, col = 0, coladd = 0, leftcol = 0 })
    vim.cmd("normal! zz")
  end)
  pan_preview(s)
  require("inkstone.plugins.ui").update_scrollbar(s.preview_win)
end

local function render_results(s)
  if not s.results_buf or not vim.api.nvim_buf_is_valid(s.results_buf) then
    return
  end
  local max_render = math.min(#s.filtered, 200)
  local lines = {}
  local selected_rows = {}
  for i = 1, max_render do
    local item = s.filtered[i]
    local text = s.format(item)
    if s.multi then
      local is_sel = s.selected_set[text] == true
      if is_sel then
        selected_rows[i] = true
      end
      lines[i] = (is_sel and "● " or "  ") .. text
    else
      lines[i] = text
    end
  end
  if #lines == 0 then
    lines = { s.loading and "  Loading..." or "  (no matches)" }
  end

  vim.bo[s.results_buf].modifiable = true
  vim.api.nvim_buf_set_lines(s.results_buf, 0, -1, false, lines)
  vim.bo[s.results_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(s.results_buf, ns, 0, -1)

  if #s.filtered > 0 then
    local ui = require("inkstone.plugins.ui")
    s.cursor = math.max(1, math.min(s.cursor, max_render))
    ui.add_hl(s.results_buf, ns, "InkstonePickerCursor", s.cursor - 1, 0, -1, 100)
    local col_off = s.multi and 2 or 0
    for i = 1, max_render do
      if s.multi and selected_rows[i] then
        ui.add_hl(s.results_buf, ns, "InkstoneGitAdd", i - 1, 0, #"●", 150)
        col_off = #"● "
      elseif s.multi then
        col_off = 2
      end
      local pos = s.match_pos[i]
      if pos then
        local match_hl = (i == s.cursor) and "InkstonePickerMatchSel" or "InkstonePickerMatch"
        for _, col in ipairs(pos) do
          local start = col + col_off
          local char = vim.fn.strcharpart(lines[i]:sub(start + 1), 0, 1)
          ui.add_hl(s.results_buf, ns, match_hl, i - 1, start, start + #char, 150)
        end
      end
    end
    if s.results_win and vim.api.nvim_win_is_valid(s.results_win) then
      pcall(vim.api.nvim_win_set_cursor, s.results_win, { s.cursor, 0 })
    end
  else
    s.cursor = 1
    local ui = require("inkstone.plugins.ui")
    ui.add_hl(s.results_buf, ns, "InkstoneFeedbackMuted", 0, 0, -1)
  end

  local title
  if s.multi and #s.selected > 0 then
    title = string.format(" %s (%d/%d | %d selected) ", s.title, #s.filtered, #s.items, #s.selected)
  else
    title = string.format(" %s (%d/%d) ", s.title, #s.filtered, #s.items)
  end
  if s.results_win and vim.api.nvim_win_is_valid(s.results_win) then
    pcall(vim.api.nvim_win_set_config, s.results_win, { title = title, title_pos = "center" })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(s.results_win)
    end
  end

  update_preview(s)
end

local function filter_items(s, items, query)
  s.match_pos = {}
  local list = items or {}
  if not query or query == "" then
    s.filtered = list
  else
    local texts = {}
    for i, item in ipairs(list) do
      texts[i] = s.format(item)
    end
    local ok, res = pcall(vim.fn.matchfuzzypos, texts, query, { limit = 200 })
    if ok and type(res) == "table" and type(res[1]) == "table" then
      local matched_texts = res[1]
      local positions = res[2] or {}
      local lookup = {}
      for idx, item in ipairs(list) do
        local t = texts[idx]
        if not lookup[t] then
          lookup[t] = {}
        end
        lookup[t][#lookup[t] + 1] = item
      end
      local used = {}
      local filtered = {}
      for i, t in ipairs(matched_texts) do
        local u = (used[t] or 0) + 1
        used[t] = u
        local bucket = lookup[t]
        if bucket and bucket[u] then
          filtered[#filtered + 1] = bucket[u]
          local bytes = {}
          for _, col in ipairs(positions[i] or {}) do
            bytes[#bytes + 1] = vim.str_byteindex(t, "utf-32", col, false)
          end
          s.match_pos[#filtered] = bytes
        end
      end
      s.filtered = filtered
    else
      local q = query:lower()
      local filtered = {}
      for _, item in ipairs(list) do
        if s.format(item):lower():find(q, 1, true) then
          filtered[#filtered + 1] = item
        end
      end
      s.filtered = filtered
    end
  end
  s.cursor = 1
  render_results(s)
end

local function apply_filter(s, query)
  s.query = query or ""
  s.match_pos = {}

  if s.dynamic_query then
    s.dynamic_query(s, s.query)
    return
  end

  filter_items(s, s.items, s.query)
end

local function move_cursor(s, delta)
  local max_render = math.min(#s.filtered, 200)
  if max_render == 0 then
    return
  end
  s.cursor = s.cursor + delta
  if s.cursor < 1 then
    s.cursor = max_render
  elseif s.cursor > max_render then
    s.cursor = 1
  end
  render_results(s)
end

local function scroll_preview(s, delta)
  if not s.preview_win or not vim.api.nvim_win_is_valid(s.preview_win) then
    return
  end
  vim.api.nvim_win_call(s.preview_win, function()
    local view = vim.fn.winsaveview()
    view.topline = math.max(1, view.topline + delta)
    view.lnum = math.max(1, math.min(vim.api.nvim_buf_line_count(s.preview_buf), view.lnum + delta))
    vim.fn.winrestview(view)
  end)
  pan_preview(s)
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    ui.update_scrollbar(s.preview_win)
  end
end

local function toggle_select(s, move_delta)
  local item = s.filtered[s.cursor]
  if not item then
    return
  end
  local key = s.format(item)
  if s.selected_set[key] then
    s.selected_set[key] = nil
    for i, it in ipairs(s.selected) do
      if s.format(it) == key then
        table.remove(s.selected, i)
        break
      end
    end
  else
    s.selected_set[key] = true
    s.selected[#s.selected + 1] = item
  end
  local max_render = math.min(#s.filtered, 200)
  if move_delta and move_delta ~= 0 and max_render > 0 then
    s.cursor = s.cursor + move_delta
    if s.cursor < 1 then
      s.cursor = max_render
    elseif s.cursor > max_render then
      s.cursor = 1
    end
  end
  render_results(s)
end

local function set_prompt(s, text)
  if not s.prompt_buf or not vim.api.nvim_buf_is_valid(s.prompt_buf) then
    return
  end
  vim.api.nvim_buf_set_lines(s.prompt_buf, 0, -1, false, { text })
  if s.prompt_win and vim.api.nvim_win_is_valid(s.prompt_win) then
    pcall(vim.api.nvim_win_set_cursor, s.prompt_win, { 1, #text })
  end
  apply_filter(s, text)
end

local function confirm(s, split_cmd)
  local choice = s.filtered[s.cursor]
  if type(choice) == "table" and choice.is_dir and s.on_dir then
    s.on_dir(s, choice)
    return
  end
  local on_choice = s.on_choice
  local on_choices = s.on_choices
  local is_multi = s.multi
  local chosen_multi = nil
  if is_multi then
    if #s.selected > 0 then
      chosen_multi = vim.deepcopy(s.selected)
    elseif choice ~= nil then
      chosen_multi = { choice }
    else
      chosen_multi = {}
    end
  end
  s.on_cancel = nil
  close_active()
  if is_multi then
    if #chosen_multi > 0 then
      if on_choices then
        on_choices(chosen_multi)
      elseif on_choice then
        on_choice(chosen_multi)
      end
    end
    return
  end
  if choice ~= nil then
    if on_choice then
      on_choice(choice, split_cmd)
    else
      open_target(choice, split_cmd)
    end
  end
end

--- Open a floating fuzzy picker.
---@param spec table
---@return table state
function M.open(spec)
  close_active()

  local origin_win = vim.api.nvim_get_current_win()
  local ui_ok_l, ui_l = pcall(require, "inkstone.plugins.ui")
  local layer = (ui_ok_l and ui_l.float_depth) and (ui_l.float_depth() + 1) or 1
  local zindex = tonumber(spec.zindex) or (50 + layer * 10)
  local wh_normal = (ui_ok_l and ui_l.float_winhighlight)
    and ui_l.float_winhighlight(layer)
    or "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"
  local wh_preview = (ui_ok_l and ui_l.float_winhighlight)
    and ui_l.float_winhighlight(layer, nil, { keep_comment = true })
    or wh_normal
  local wh_prompt = (ui_ok_l and ui_l.float_winhighlight)
    and ui_l.float_winhighlight(layer, layer <= 1 and "InkstonePickerPrompt" or nil, { focused = true })
    or "NormalFloat:NormalFloat,FloatBorder:InkstoneFloatBorderFocus,FloatTitle:InkstonePickerPrompt"
  local show_preview = spec.preview ~= false and vim.o.columns >= 80
  local total_w, total_h
  if spec.compact then
    local fmt = spec.format or default_format
    local max_w = vim.fn.strdisplaywidth(spec.title or "Select") + 4
    for _, it in ipairs(spec.items or {}) do
      local dw = vim.fn.strdisplaywidth(fmt(it)) + 4
      if dw > max_w then max_w = dw end
    end
    total_w = math.max(38, math.min(math.floor(vim.o.columns * 0.65), max_w + 8))
    local list_h = math.max(2, math.min(math.max(2, #(spec.items or {})), math.floor(vim.o.lines * 0.45)))
    total_h = list_h + 4
    show_preview = false
  else
    total_w = math.min(math.floor(vim.o.columns * 0.88), 140)
    total_h = math.min(math.floor(vim.o.lines * 0.78), 38)
  end
  local start_col = math.floor((vim.o.columns - total_w) / 2)
  local start_row = math.max(1, math.floor((vim.o.lines - total_h) / 2) - 1)

  local left_w = show_preview and math.floor(total_w * 0.48) or total_w
  local right_w = total_w - left_w - 2
  local results_h = spec.compact and math.max(2, total_h - 4) or math.max(5, total_h - 4)

  local prompt_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[prompt_buf].bufhidden = "wipe"
  local preview_keys = "<M-h/j/k/l>"
  local can_split = not spec.multi and not spec.on_choice and not spec.on_choices
  local picker_ins = { { "<C-n>/<C-p>", "选" } }
  local picker_norm = {}
  if spec.multi then
    picker_ins[#picker_ins + 1] = { "<Tab>", "多选" }
    picker_norm[#picker_norm + 1] = { "<Space>", "多选" }
  end
  for _, hints in ipairs({ picker_ins, picker_norm }) do
    hints[#hints + 1] = { "<CR>", "确认" }
    vim.list_extend(hints, spec.extra_hints or {})
    if hints == picker_norm then hints[#hints + 1] = { "i", "输入" } end
    if can_split then hints[#hints + 1] = { "<C-v>/<C-x>", "分屏" } end
    if show_preview then
      hints[#hints + 1] = { preview_keys, "滚动预览" }
    end
    hints[#hints + 1] = { hints == picker_ins and "<Esc>" or "q/<Esc>", "关闭" }
  end
  vim.b[prompt_buf].inkstone_status_hints = {
    label = "Picker",
    insert = picker_ins,
    normal = picker_norm,
  }

  local results_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[results_buf].bufhidden = "wipe"
  vim.bo[results_buf].modifiable = false

  local results_win = vim.api.nvim_open_win(results_buf, false, {
    focusable = false, mouse = false,
    relative = "editor",
    row = start_row + 3,
    col = start_col,
    width = left_w,
    height = results_h,
    style = "minimal",
    border = "rounded",
    zindex = zindex,
    title = " " .. (spec.title or "Picker") .. " ",
    title_pos = "center",
  })
  vim.wo[results_win].winhighlight = wh_normal
  vim.w[results_win].inkstone_scroll_hint = "<C-n>/<C-p>"

  local preview_buf, preview_win
  if show_preview then
    preview_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[preview_buf].bufhidden = "wipe"
    vim.bo[preview_buf].modifiable = false
    preview_win = vim.api.nvim_open_win(preview_buf, false, {
      focusable = false, mouse = false,
      relative = "editor",
      row = start_row,
      col = start_col + left_w + 2,
      width = right_w,
      height = results_h + 3,
      style = "minimal",
      border = "rounded",
      zindex = zindex,
      title = { { " Preview ", "FloatTitle" }, { preview_keys .. " ", "FloatFooter" } },
      title_pos = "center",
    })
    vim.wo[preview_win].winhighlight = wh_preview
    vim.wo[preview_win].number = true
    vim.wo[preview_win].wrap = false
    vim.wo[preview_win].sidescrolloff = 0
    -- Allow zl even when the cursor line is shorter than its neighbours.
    vim.wo[preview_win].virtualedit = "all"
    -- The title also covers horizontal scrolling without a vertical scrollbar.
    vim.w[preview_win].inkstone_scroll_hint = false
  end

  local prompt_win = vim.api.nvim_open_win(prompt_buf, true, {
    relative = "editor",
    row = start_row,
    col = start_col,
    width = left_w,
    height = 1,
    style = "minimal",
    border = "rounded",
    zindex = zindex,
    title = " > " .. (spec.prompt_title or spec.title or "Filter") .. " ",
    title_pos = "left",
  })
  vim.wo[prompt_win].winhighlight = wh_prompt

  local s = {
    spec = spec,
    title = spec.title or "Picker",
    origin_win = origin_win,
    prompt_buf = prompt_buf,
    prompt_win = prompt_win,
    results_buf = results_buf,
    results_win = results_win,
    preview_buf = preview_buf,
    preview_win = preview_win,
    items = spec.items or {},
    filtered = spec.items or {},
    match_pos = {},
    cursor = 1,
    query = "",
    format = spec.format or default_format,
    multi = spec.multi == true,
    selected = {},
    selected_set = {},
    on_choice = spec.on_choice,
    on_choices = spec.on_choices,
    on_cancel = spec.on_cancel,
    on_dir = spec.on_dir,
    dynamic_query = spec.dynamic_query,
    loading = spec.loading == true,
  }
  active = s

  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    if type(ui.push_modal) == "function" then
      s.modal_id = ui.push_modal({
        wins = { prompt_win },
        primary_win = prompt_win,
        restore_insert = spec.start_insert ~= false,
      })
    end
    if type(ui.lock_float_keys) == "function" then
      ui.lock_float_keys(prompt_buf, { mode = "strict" })
    end
    if type(ui.attach_readline) == "function" then
      ui.attach_readline(prompt_buf, {
        on_change = function(line)
          if active == s then
            apply_filter(s, line)
          end
        end,
      })
    end
  end

  local panes = { [results_win] = function(dir)
    local n = math.min(200, #s.filtered)
    if n > 0 then move_cursor(s, math.max(1, math.min(n, s.cursor + dir * 3)) - s.cursor) end
  end }
  if preview_win then panes[preview_win] = function(dir) scroll_preview(s, dir * 3) end end
  ui.attach_pane_mouse(prompt_buf, panes)
  local map_opts = { buf = prompt_buf, silent = true, nowait = true }
  vim.keymap.set("n", "i", function() vim.cmd.startinsert({ bang = true }) end, map_opts)
  vim.keymap.set("n", "a", function() vim.cmd.startinsert({ bang = true }) end, map_opts)
  vim.keymap.set("n", "/", function() vim.cmd.startinsert({ bang = true }) end, map_opts)
  vim.keymap.set({ "i", "n" }, "<Esc>", close_active, map_opts)
  vim.keymap.set({ "i", "n" }, "<C-c>", close_active, map_opts)
  vim.keymap.set("n", "q", close_active, map_opts)
  vim.keymap.set({ "i", "n" }, "<C-n>", function() move_cursor(s, 1) end, map_opts)
  vim.keymap.set({ "i", "n" }, "<Down>", function() move_cursor(s, 1) end, map_opts)
  vim.keymap.set("n", "j", function() move_cursor(s, 1) end, map_opts)
  vim.keymap.set("n", "<C-j>", function() move_cursor(s, 1) end, map_opts)
  vim.keymap.set({ "i", "n" }, "<C-p>", function() move_cursor(s, -1) end, map_opts)
  vim.keymap.set({ "i", "n" }, "<Up>", function() move_cursor(s, -1) end, map_opts)
  vim.keymap.set("n", "k", function() move_cursor(s, -1) end, map_opts)
  vim.keymap.set("n", "<C-k>", function() move_cursor(s, -1) end, map_opts)
  if s.multi then
    vim.keymap.set({ "i", "n" }, "<Tab>", function() toggle_select(s, 1) end, map_opts)
    vim.keymap.set({ "i", "n" }, "<S-Tab>", function() toggle_select(s, -1) end, map_opts)
    vim.keymap.set("n", "<Space>", function() toggle_select(s, 0) end, map_opts)
  else
    vim.keymap.set({ "i", "n" }, "<Tab>", function()
      local item = s.filtered[s.cursor]
      if type(item) == "table" and item.is_dir and s.on_dir then
        s.on_dir(s, item)
      else
        move_cursor(s, 1)
      end
    end, map_opts)
    vim.keymap.set({ "i", "n" }, "<S-Tab>", function() move_cursor(s, -1) end, map_opts)
  end
  if show_preview then
    vim.keymap.set({ "i", "n" }, "<M-h>", function() pan_preview(s, -8) end, map_opts)
    vim.keymap.set({ "i", "n" }, "<M-l>", function() pan_preview(s, 8) end, map_opts)
    for _, lhs in ipairs({ "<M-j>", "<PageDown>", "<C-Down>" }) do
      vim.keymap.set({ "i", "n" }, lhs, function() scroll_preview(s, 8) end, map_opts)
    end
    for _, lhs in ipairs({ "<M-k>", "<PageUp>", "<C-Up>" }) do
      vim.keymap.set({ "i", "n" }, lhs, function() scroll_preview(s, -8) end, map_opts)
    end
    vim.keymap.set("n", "<C-d>", function() scroll_preview(s, 8) end, map_opts)
    vim.keymap.set("n", "<C-u>", function() scroll_preview(s, -8) end, map_opts)
  end
  vim.keymap.set({ "i", "n" }, "<CR>", function() confirm(s, nil) end, map_opts)
  for lhs, cmd in pairs({ ["<C-s>"] = "split", ["<C-x>"] = "split", ["<C-v>"] = "vsplit" }) do
    vim.keymap.set({ "i", "n" }, lhs, can_split and function() confirm(s, cmd) end or "<Nop>", map_opts)
  end

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
    buf = prompt_buf,
    callback = function()
      if active ~= s then
        return
      end
      local line = vim.api.nvim_buf_get_lines(prompt_buf, 0, 1, false)[1] or ""
      apply_filter(s, line)
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(prompt_win),
    once = true,
    callback = function()
      if active == s then
        vim.schedule(function()
          if active == s then
            close_active()
          end
        end)
      end
    end,
  })

  apply_filter(s, s.query)
  s.start_insert = spec.start_insert ~= false
  if s.start_insert and (#vim.api.nvim_list_uis() > 0 or spec.force_insert) then
    vim.cmd.startinsert({ bang = true })
    vim.schedule(function()
      if active == s and s.prompt_win and vim.api.nvim_win_is_valid(s.prompt_win)
        and vim.api.nvim_get_current_win() == s.prompt_win
        and vim.fn.mode(1):sub(1, 1) ~= "i" then
        vim.cmd.startinsert({ bang = true })
      end
    end)
  end
  return s
end

function M.set_items(s, items)
  if active ~= s then
    return
  end
  s.items = items or {}
  s.loading = false
  apply_filter(s, s.query)
end

--- Close active picker (public helper for tests & commands).
function M.close()
  close_active()
end

--- Exposed helper for testing fuzzy filtering logic directly.
function M._active()
  return active
end

-- ---------------------------------------------------------------------------
-- Pure-Lua recursive directory walk fallback (capped at 20,000 entries)
-- ---------------------------------------------------------------------------
local function lua_walk_files(root, limit)
  limit = limit or 20000
  local results = {}
  local stack = { "" }
  while #stack > 0 and #results < limit do
    local rel_dir = table.remove(stack)
    local abs_dir = rel_dir == "" and root or platform.join(root, rel_dir)
    local iter = vim.fs.dir(abs_dir)
    if iter then
      for name, ftype in iter do
        if ftype == "directory" then
          if not ignore_dirs[name] then
            local sub = rel_dir == "" and name or (rel_dir .. "/" .. name)
            stack[#stack + 1] = sub
          end
        elseif ftype == "file" or ftype == "link" then
          local rel = rel_dir == "" and name or (rel_dir .. "/" .. name)
          if not is_ignored_file(rel) then
            results[#results + 1] = rel
            if #results >= limit then
              break
            end
          end
        end
      end
    end
  end
  table.sort(results)
  return results
end

local function shorten_home(abs_path)
  local home = vim.uv.os_homedir() or vim.fn.expand("~")
  if home and home ~= "" then
    local nh = platform.normalize(home):gsub("/+$", "")
    local np = platform.normalize(abs_path)
    if np == nh then
      return "~"
    end
    if np:sub(1, #nh + 1) == nh .. "/" then
      return "~" .. np:sub(#nh + 1)
    end
  end
  return platform.normalize(abs_path)
end

--- Parse an absolute/home/relative path query (~/..., /..., C:/..., ./..., ../...) into { dir, filter, exists }.
---@param query string
---@param base_dir string|nil
---@return table|nil
function M._parse_path_query(query, base_dir)
  if type(query) ~= "string" then
    return nil
  end
  local q = query:gsub("\\", "/")
  local is_abs = q:sub(1, 1) == "/"
    or q:sub(1, 2) == "~/"
    or q:match("^%a:/") ~= nil
  local is_rel_dot = q:sub(1, 2) == "./" or q:sub(1, 3) == "../"
  if not is_abs and not is_rel_dot then
    return nil
  end
  local expanded = q
  if q:sub(1, 1) == "~" then
    local home = platform.normalize(vim.uv.os_homedir() or vim.fn.expand("~")):gsub("/+$", "")
    expanded = home .. q:sub(2)
  elseif is_rel_dot then
    local base = platform.normalize(base_dir or vim.fn.getcwd()):gsub("/+$", "")
    expanded = vim.fs.normalize(base .. "/" .. q)
    if q:sub(-1) == "/" and expanded:sub(-1) ~= "/" then
      expanded = expanded .. "/"
    end
  end
  local slash_pos = expanded:match("^.*()/")
  local dir, filter
  if not slash_pos then
    dir = expanded
    filter = ""
  elseif slash_pos == 1 then
    dir = "/"
    filter = expanded:sub(2)
  elseif expanded:match("^%a:/$") or (slash_pos == 3 and expanded:match("^%a:/")) then
    dir = expanded:sub(1, 3)
    filter = expanded:sub(4)
  else
    dir = expanded:sub(1, slash_pos - 1)
    filter = expanded:sub(slash_pos + 1)
  end
  return {
    dir = dir,
    filter = filter,
    exists = vim.fn.isdirectory(dir) == 1,
  }
end

--- List immediate children of `dir` (directories first with trailing '/'), capped at 2000.
---@param dir string
---@return table[]
function M._list_dir_entries(dir)
  local norm_dir = platform.normalize(dir)
  local dirs, files = {}, {}
  local iter = vim.fs.dir(norm_dir)
  if iter then
    local count = 0
    for name, ftype in iter do
      local abs = platform.join(norm_dir, name)
      if ftype == "directory" then
        dirs[#dirs + 1] = {
          path = abs,
          display = shorten_home(abs):gsub("/+$", "") .. "/",
          is_dir = true,
        }
      elseif ftype == "file" or ftype == "link" then
        if not is_ignored_file(name) then
          files[#files + 1] = {
            path = abs,
            display = shorten_home(abs),
            is_dir = false,
          }
        end
      end
      count = count + 1
      if count >= 2000 then
        break
      end
    end
  end
  table.sort(dirs, function(a, b) return a.display:lower() < b.display:lower() end)
  table.sort(files, function(a, b) return a.display:lower() < b.display:lower() end)
  for _, f in ipairs(files) do
    dirs[#dirs + 1] = f
  end
  return dirs
end

-- ---------------------------------------------------------------------------
-- Built-in Pickers
-- ---------------------------------------------------------------------------
function M.files(opts)
  opts = opts or {}
  local cwd = platform.normalize(opts.cwd or vim.fn.getcwd())
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_file = (vim.bo[cur_buf].buftype == "" and vim.api.nvim_buf_get_name(cur_buf)) or ""
  local cur_dir = (cur_file ~= "" and vim.fn.fnamemodify(cur_file, ":h")) or nil
  if cur_dir and cur_dir ~= "" and vim.fn.isdirectory(cur_dir) == 1 then
    cur_dir = platform.normalize(cur_dir)
    local rel = platform.relative_to(cur_dir, cwd)
    if platform.path_key(cur_dir) == platform.path_key(cwd) or (rel ~= nil and rel ~= "") then
      cur_dir = nil
    end
  else
    cur_dir = nil
  end

  local dir_cache = {}
  local base_items = {}
  local seen = {}

  local function append_item(abs_path, display)
    local k = platform.path_key(abs_path)
    if seen[k] then
      return
    end
    seen[k] = true
    base_items[#base_items + 1] = { path = abs_path, display = display }
  end

  local function merge_cur_dir()
    if not cur_dir then
      return
    end
    for _, rel in ipairs(lua_walk_files(cur_dir, 2000)) do
      local abs = platform.join(cur_dir, rel)
      append_item(abs, shorten_home(abs))
    end
  end

  local s = M.open({
    title = opts.title or "Files",
    items = {},
    loading = true,
    multi = opts.multi,
    on_choice = opts.on_choice,
    on_choices = opts.on_choices,
    on_cancel = opts.on_cancel,
    start_insert = opts.start_insert,
    on_dir = function(st, entry)
      set_prompt(st, entry.display)
    end,
    dynamic_query = function(st, query)
      local pq = M._parse_path_query(query, cwd)
      if pq then
        if not pq.exists then
          st.items = {}
          st.filtered = {}
          st.cursor = 1
          render_results(st)
          return
        end
        local ck = platform.path_key(pq.dir)
        local entries = dir_cache[ck]
        if not entries then
          entries = M._list_dir_entries(pq.dir)
          dir_cache[ck] = entries
        end
        st.items = entries
        filter_items(st, entries, pq.filter)
        return
      end
      st.items = base_items
      filter_items(st, base_items, query)
    end,
  })

  local cmd
  if vim.fn.executable("fd") == 1 then
    cmd = { "fd", "--type", "f", "--hidden", "--exclude", ".git", "--exclude", "node_modules", "--exclude", "zig-out", "--exclude", "zig-cache" }
  elseif vim.fn.executable("rg") == 1 then
    cmd = { "rg", "--files", "--hidden", "--glob", "!.git", "--glob", "!node_modules", "--glob", "!zig-out", "--glob", "!zig-cache" }
  elseif vim.fn.executable("git") == 1 and platform.is_git_repo(cwd) then
    cmd = { "git", "ls-files", "--cached", "--others", "--exclude-standard" }
  end

  if cmd then
    vim.system(cmd, { cwd = cwd, text = true }, function(res)
      vim.schedule(function()
        if active ~= s then return end
        if res.code == 0 and res.stdout then
          for line in res.stdout:gmatch("[^\r\n]+") do
            if line ~= "" and not is_ignored_file(line) then
              append_item(platform.join(cwd, line), line)
            end
          end
        else
          for _, rel in ipairs(lua_walk_files(cwd)) do
            append_item(platform.join(cwd, rel), rel)
          end
        end
        merge_cur_dir()
        s.loading = false
        apply_filter(s, s.query)
      end)
    end)
  else
    for _, rel in ipairs(lua_walk_files(cwd)) do
      append_item(platform.join(cwd, rel), rel)
    end
    merge_cur_dir()
    s.loading = false
    apply_filter(s, s.query)
  end
end

local function parse_grep_lines(stdout, query)
  local out = {}
  for line in (stdout or ""):gmatch("[^\r\n]+") do
    -- Handle Windows drive-letter paths (e.g. C:\dir\file.c:12:4:text) before POSIX paths.
    local path, lnum, col, text = line:match("^(%a:[^:]+):(%d+):(%d+):(.*)$")
    if not path then
      path, lnum, text = line:match("^(%a:[^:]+):(%d+):(.*)$")
      col = "1"
    end
    if not path then
      path, lnum, col, text = line:match("^([^:]+):(%d+):(%d+):(.*)$")
    end
    if not path then
      path, lnum, text = line:match("^([^:]+):(%d+):(.*)$")
      col = "1"
    end
    if path and lnum then
      local start = tonumber(col) or 1
      local first, last
      if query then first, last = text:lower():find(query:lower(), start, true) end
      if first and (first == start or start == 1) then start = first else last = nil end
      out[#out + 1] = {
        path = path,
        lnum = tonumber(lnum) or 1,
        col = start, end_col = last and last + 1,
        display = string.format("%s:%s  %s", path, lnum, vim.trim(text or "")),
      }
      if #out >= 400 then
        break
      end
    end
  end
  return out
end

-- Pure-Lua literal case-insensitive grep fallback (works on stock Windows without rg/git/grep).
local function lua_live_grep(cwd, query, limit)
  limit = limit or 400
  local max_file_bytes = 512 * 1024
  local needle = query:lower()
  local out = {}
  local files = lua_walk_files(cwd, 5000)

  for _, rel in ipairs(files) do
    local abs = platform.join(cwd, rel)
    local stat = vim.uv.fs_stat(abs)
    if stat and stat.type == "file" and stat.size <= max_file_bytes then
      local fh = io.open(abs, "rb")
      if fh then
        local content = fh:read("*a")
        fh:close()
        -- Skip likely binary files containing NUL bytes.
        if content and not content:find("\0", 1, true) then
          local lnum = 0
          for line in (content .. "\n"):gmatch("([^\n]*)\n") do
            lnum = lnum + 1
            local clean = line:gsub("\r$", "")
            local col = clean:lower():find(needle, 1, true)
            if col then
              out[#out + 1] = {
                path = abs,
                lnum = lnum,
                col = col, end_col = col + #needle,
                display = string.format("%s:%d  %s", rel, lnum, vim.trim(clean)),
              }
              if #out >= limit then
                return out
              end
            end
          end
        end
      end
    end
  end
  return out
end

-- rg reports byte offsets for each match, including variable-length regexes.
local function parse_rg_matches(stdout)
  local items = {}
  for line in (stdout or ""):gmatch("[^\r\n]+") do
    local ok, event = pcall(vim.json.decode, line)
    if ok and event.type == "match" then
      local data = event.data
      local path, text = data.path.text, data.lines.text
      if path and text and not path:find("[\r\n]") then
        local label = string.format("%s:%d  %s", path, data.line_number, vim.trim(text))
        for _, match in ipairs(data.submatches) do
          items[#items + 1] = {
            path = path, lnum = data.line_number, display = label,
            col = match.start + 1, end_col = match["end"] + 1,
          }
          if #items >= 400 then return items end
        end
      end
    end
  end
  return items
end

M._parse_grep_lines = parse_grep_lines
M._lua_live_grep = lua_live_grep

function M.live_grep()
  local cwd = vim.fn.getcwd()
  local req_id = 0

  M.open({
    title = "Live Grep",
    items = {},
    dynamic_query = function(s, query)
      if s.timer then
        s.timer:stop()
        s.timer:close()
        s.timer = nil
      end
      if s.job then
        pcall(function() s.job:kill(15) end)
        s.job = nil
      end
      req_id = req_id + 1
      if #query < 2 then
        s.items = {}
        s.filtered = {}
        s.loading = false
        render_results(s)
        return
      end

      s.loading = true
      render_results(s)
      local my_id = req_id

      s.timer = vim.uv.new_timer()
      s.timer:start(120, 0, vim.schedule_wrap(function()
        if s.timer then
          s.timer:stop()
          s.timer:close()
          s.timer = nil
        end
        if active ~= s or my_id ~= req_id then
          return
        end
        local cmd
        if vim.fn.executable("rg") == 1 then
          cmd = { "rg", "--json", "--smart-case", "--max-count", "50", "--glob", "!.git", "--", query }
        elseif vim.fn.executable("git") == 1 and platform.is_git_repo(cwd) then
          cmd = { "git", "grep", "-n", "--column", "-i", "-I", "-F", "--", query }
        elseif vim.fn.executable("grep") == 1 then
          cmd = { "grep", "-rnI", "-i", "-F", "--exclude-dir=.git", "--exclude-dir=node_modules", "--", query, "." }
        end

        if not cmd then
          s.loading = false
          local items = lua_live_grep(cwd, query)
          s.items = items
          s.filtered = items
          s.cursor = 1
          render_results(s)
          return
        end

        s.job = vim.system(cmd, { cwd = cwd, text = true }, function(res)
          vim.schedule(function()
            if active ~= s or my_id ~= req_id then
              return
            end
            s.job = nil
            s.loading = false
            local items = cmd[1] == "rg" and parse_rg_matches(res.stdout) or parse_grep_lines(res.stdout, query)
            s.items = items
            s.filtered = items
            s.cursor = 1
            render_results(s)
          end)
        end)
      end))
    end,
  })
end

function M.buffers()
  local cur = vim.api.nvim_get_current_buf()
  local items = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[bufnr].buflisted then
      local name = vim.api.nvim_buf_get_name(bufnr)
      local rel = name ~= "" and vim.fn.fnamemodify(name, ":.") or "[No Name]"
      local mod = vim.bo[bufnr].modified and " [+]" or ""
      local mark = bufnr == cur and "*" or " "
      items[#items + 1] = {
        bufnr = bufnr,
        path = name,
        display = string.format("%s %3d  %s%s", mark, bufnr, rel, mod),
      }
    end
  end
  M.open({
    title = "Buffers",
    items = items,
  })
end

function M.recent()
  local items = {}
  for _, path in ipairs(vim.v.oldfiles or {}) do
    if vim.fn.filereadable(path) == 1 then
      items[#items + 1] = {
        path = path,
        display = vim.fn.fnamemodify(path, ":~"),
      }
    end
  end
  M.open({
    title = "Recent Files",
    items = items,
  })
end

function M.diagnostics()
  local sev_labels = {
    [vim.diagnostic.severity.ERROR] = "E",
    [vim.diagnostic.severity.WARN] = "W",
    [vim.diagnostic.severity.INFO] = "I",
    [vim.diagnostic.severity.HINT] = "H",
  }
  local items = {}
  local ai_ns = vim.api.nvim_get_namespaces().InkstoneAi
  for _, d in ipairs(vim.diagnostic.get(nil)) do
    if not ai_ns or d.namespace ~= ai_ns then
      local name = vim.api.nvim_buf_get_name(d.bufnr)
      local rel = name ~= "" and vim.fn.fnamemodify(name, ":.") or "[No Name]"
      local sev = sev_labels[d.severity] or "?"
      local msg = (d.message or ""):gsub("\n", " ")
      items[#items + 1] = {
        bufnr = d.bufnr,
        path = name,
        lnum = (d.lnum or 0) + 1,
        col = (d.col or 0) + 1,
        end_lnum = d.end_lnum and d.end_lnum + 1,
        end_col = d.end_col and d.end_col + 1,
        display = string.format("[%s] %s:%d  %s", sev, rel, (d.lnum or 0) + 1, msg),
      }
    end
  end
  M.open({
    title = "Diagnostics (non-AI)",
    items = items,
  })
end

local function flatten_symbols(symbols, bufnr, out, prefix, encoding)
  out = out or {}
  prefix = prefix or ""
  for _, sym in ipairs(symbols or {}) do
    local range = sym.selectionRange or sym.range or (sym.location and sym.location.range)
    local uri = sym.location and sym.location.uri
    local path = uri and vim.uri.to_fname(uri) or vim.api.nvim_buf_get_name(bufnr)
    local kind = vim.lsp.protocol.SymbolKind[sym.kind] or "Sym"
    local name = (prefix ~= "" and (prefix .. ".") or "") .. (sym.name or "?")
    local lnum = range and (range.start.line + 1) or 1
    local col = range and (range.start.character + 1) or 1
    out[#out + 1] = {
      path = path,
      lnum = range and lnum or nil,
      end_lnum = range and range["end"] and range["end"].line + 1,
      end_col = range and range["end"] and range["end"].character + 1,
      col = col, encoding = encoding,
      display = string.format("[%-8s] %s  (%s:%d)", kind, name, vim.fn.fnamemodify(path, ":t"), lnum),
    }
    if sym.children then
      flatten_symbols(sym.children, bufnr, out, name, encoding)
    end
  end
  return out
end

function M.lsp_symbols()
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/documentSymbol" })
  if #clients == 0 then
    vim.notify("No attached LSP supports documentSymbol.", vim.log.levels.INFO)
    return
  end
  local s = M.open({ title = "Document Symbols", items = {}, loading = true })
  local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
  vim.lsp.buf_request(bufnr, "textDocument/documentSymbol", params, function(err, result, ctx)
      local client = ctx and vim.lsp.get_client_by_id(ctx.client_id)
      local encoding = client and client.offset_encoding or "utf-16"
    vim.schedule(function()
      if active ~= s then return end
      if err or not result then
        M.set_items(s, {})
        return
      end
      M.set_items(s, flatten_symbols(result, bufnr, nil, nil, encoding))
    end)
  end)
end

function M.lsp_workspace_symbols()
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "workspace/symbol" })
  if #clients == 0 then
    vim.notify("No attached LSP supports workspace/symbol.", vim.log.levels.INFO)
    return
  end
  local query_seq = 0
  M.open({
    title = "Workspace Symbols",
    items = {},
    dynamic_query = function(s, query)
      query_seq = query_seq + 1
      local my_seq = query_seq
      s.loading = true
      render_results(s)
      vim.lsp.buf_request(bufnr, "workspace/symbol", { query = query }, function(err, result, ctx)
      local client = ctx and vim.lsp.get_client_by_id(ctx.client_id)
      local encoding = client and client.offset_encoding or "utf-16"
        vim.schedule(function()
          if active ~= s or my_seq ~= query_seq then return end
          s.loading = false
          local items = (not err and result) and flatten_symbols(result, bufnr, nil, nil, encoding) or {}
          s.items = items
          s.filtered = items
          s.cursor = 1
          render_results(s)
        end)
      end)
    end,
  })
end

--- Recursive directory picker supporting ./, ../, ~/, /, C:/ dynamic completion (#39).
---@param opts table|nil
function M.directories(opts)
  opts = opts or {}
  local cwd = platform.normalize(opts.cwd or vim.fn.getcwd())
  local base_dirs = { { path = cwd, display = "./", is_dir = true } }
  local stack = { "" }
  local limit = 2000
  while #stack > 0 and #base_dirs < limit do
    local rel_dir = table.remove(stack)
    local abs_dir = rel_dir == "" and cwd or platform.join(cwd, rel_dir)
    local iter = vim.fs.dir(abs_dir)
    if iter then
      for name, ftype in iter do
        if ftype == "directory" and not ignore_dirs[name] then
          local sub = rel_dir == "" and name or (rel_dir .. "/" .. name)
          local abs = platform.join(cwd, sub)
          base_dirs[#base_dirs + 1] = { path = abs, display = sub .. "/", is_dir = true }
          stack[#stack + 1] = sub
          if #base_dirs >= limit then
            break
          end
        end
      end
    end
  end
  table.sort(base_dirs, function(a, b) return a.display:lower() < b.display:lower() end)

  local dir_cache = {}
  local pv_cache = {}
  local s = M.open({
    title = opts.title or "Directories (<CR>: 附加, <Tab>: 进入子目录)",
    prompt_title = opts.prompt_title or "Directory",
    items = base_dirs,
    preview = true,
    preview_fn = function(item)
      if not item or not item.path then
        return { "(no directory selected)" }, 1, nil
      end
      local pk = platform.path_key(item.path)
      local info = pv_cache[pk]
      if not info then
        local ok_ctx, ai_ctx = pcall(require, "inkstone.plugins.ai_context")
        if ok_ctx and type(ai_ctx.preview_dir_files) == "function" then
          info = ai_ctx.preview_dir_files(item.path, 50)
          pv_cache[pk] = info
        end
      end
      if not info then
        return { item.path, "(preview unavailable)" }, 1, nil
      end
      local lines = {
        string.format("目录: %s", item.display or item.path),
        string.format("待附加文件: %d 个%s | 预估 ~%d tokens",
          #info.files, info.truncated and " (已达上限 50)" or "", info.total_tokens),
        string.rep("─", 48),
      }
      if #info.files == 0 then
        lines[#lines + 1] = "  (无匹配的文本文件)"
      else
        for _, f in ipairs(info.files) do
          lines[#lines + 1] = string.format("  %-34s ~%d tok", f.rel, f.tokens)
        end
      end
      return lines, 1, nil
    end,
    start_insert = opts.start_insert ~= false,
    on_choice = opts.on_choice,
    on_cancel = opts.on_cancel,
    dynamic_query = function(st, query)
      local pq = M._parse_path_query(query, cwd)
      if pq then
        if not pq.exists then
          st.items = {}
          st.filtered = {}
          st.cursor = 1
          render_results(st)
          return
        end
        local ck = platform.path_key(pq.dir)
        local entries = dir_cache[ck]
        if not entries then
          local all = M._list_dir_entries(pq.dir)
          entries = {}
          for _, e in ipairs(all) do
            if e.is_dir then
              entries[#entries + 1] = e
            end
          end
          dir_cache[ck] = entries
        end
        st.items = entries
        filter_items(st, entries, pq.filter)
        return
      end
      st.items = base_dirs
      filter_items(st, base_dirs, query)
    end,
  })
  -- Override <Tab> to drill into highlighted directory without losing <CR> confirm.
  if s and s.prompt_buf and vim.api.nvim_buf_is_valid(s.prompt_buf) then
    vim.keymap.set({ "i", "n" }, "<Tab>", function()
      local item = s.filtered[s.cursor]
      if type(item) == "table" and item.path then
        local target = item.display
        if not target:match("^[/~]") and not target:match("^%a:/") and not target:match("^%.%.?/") then
          target = "./" .. target
        end
        set_prompt(s, target)
      end
    end, { buf = s.prompt_buf, silent = true, nowait = true })
  end
  return s
end

--- Build Sublime-style command palette items (Inkstone SSOT commands only, #19 / #32 / #60 / #171).
---@return table[]
function M._build_command_palette_items()
  local items = {}

  local function pad_label(s, min_w)
    local dw = vim.fn.strdisplaywidth(s)
    if dw < min_w then
      return s .. string.rep(" ", min_w - dw)
    end
    return s
  end

  local function make_item(exec, desc, key, needs_arg, parts, opts)
    opts = opts or {}
    local key_suffix = key and ("  (" .. key .. ")") or ""
    local default_suffix = opts.default and " (默认)" or ""
    local label = opts.label or (exec .. (needs_arg and " ..." or ""))
    label = label .. default_suffix
    local prefix = "[Inkstone] "
    local display = prefix .. pad_label(label, 28) .. " " .. tostring(desc or "") .. key_suffix
    local cmd_col = #prefix
    local part_cols = {}
    local search_pos = cmd_col + 1
    for i, part in ipairs(parts) do
      local s = display:lower():find(part, search_pos, true)
      if s then
        part_cols[i] = s - 1
        search_pos = s + #part
      else
        part_cols[i] = cmd_col
      end
    end
    return {
      cmd = exec,
      exec = exec,
      needs_arg = needs_arg == true,
      default = opts.default == true,
      key = key,
      sub_raw = opts.sub_raw,
      parts = parts,
      depth = #parts,
      cmd_col = cmd_col,
      part_cols = part_cols,
      desc = tostring(desc or ""),
      display = display,
    }
  end

  local ok_sl, statusline = pcall(require, "inkstone.plugins.statusline")
  if ok_sl and type(statusline.get_command_hints) == "function" then
    local meta = statusline.get_command_hints()
    for _, name in ipairs(meta.order or {}) do
      local spec = meta.commands[name]
      if spec then
        local root_key = spec.key
        for _, sub in ipairs(spec.subcommands or {}) do
          if tostring(sub[1] or "") == "(空)" and sub.key and not root_key then
            root_key = sub.key
          end
        end
        -- Every command has exactly one depth-1 root entry using canonical spec.desc.
        items[#items + 1] = make_item(name, spec.desc or "", root_key, false, { name:lower() })

        for _, sub in ipairs(spec.subcommands or {}) do
          local sname = tostring(sub[1] or "")
          if sname ~= "!" then
            local is_empty = (sname == "(空)")
            local is_arg = sname:sub(1, 1) == "<" or sname:sub(1, 1) == "["
            local exec = (is_empty or is_arg) and name or (name .. " " .. sname)
            local needs_arg = is_arg or (sub.usage and sub.usage:find("[", 1, true) ~= nil and sname == "send")
            local parts = { name:lower(), is_empty and "(默认)" or sname:lower() }
            local label = is_empty and name
              or (is_arg and (name .. " " .. sname))
              or (exec .. (needs_arg and " ..." or ""))
            items[#items + 1] = make_item(exec, sub[2] or spec.desc or "", sub.key, needs_arg, parts, {
              default = sub.default == true,
              label = label,
              sub_raw = sname,
            })
            if type(sub.sub) == "table" then
              for _, l2 in ipairs(sub.sub) do
                local l2name = tostring(l2[1] or "")
                local l2_empty = (l2name == "(空)")
                if not l2_empty then
                  local l2_exec = name .. " " .. sname .. " " .. l2name
                  local l2_arg = l2name == "init" or l2name == "send"
                  local l2_parts = { name:lower(), sname:lower(), l2name:lower() }
                  items[#items + 1] = make_item(l2_exec, l2[2] or "", l2.key, l2_arg, l2_parts, {
                    default = l2.default == true,
                    sub_raw = l2name,
                  })
                end
              end
            end
          end
        end
      end
    end
  end
  return items
end

--- Staged fuzzy filter for Command Palette (#60):
--- - Without spaces: prioritize top-level commands (depth == 1).
--- - With spaces (incl. trailing space): expand subcommands and fuzzy-match each segment independently.
---@param all_items table[]
---@param raw_query string|nil
---@return table[], table<integer, integer[]>
function M._filter_command_palette(all_items, raw_query)
  local clean = (raw_query or ""):gsub("^%s*:+", "")
  local has_space = clean:find("%s") ~= nil
  local trailing_space = clean:match("%s$") ~= nil
  local segs = {}
  for tok in clean:gmatch("%S+") do
    segs[#segs + 1] = tok:lower()
  end

  local function fuzzy_segment(text, seg)
    if not text or seg == "" then
      return nil, nil
    end
    local ok, res = pcall(vim.fn.matchfuzzypos, { text }, seg)
    if ok and type(res) == "table" and type(res[1]) == "table" and #res[1] > 0 then
      local positions = res[2] and res[2][1] or {}
      for i, c in ipairs(positions) do positions[i] = vim.str_byteindex(text, "utf-32", c, false) end
      local score = (res[3] and res[3][1]) or 0
      if text:sub(1, #seg):lower() == seg then
        score = score + 200
      end
      return score, positions
    end
    local s, e = text:lower():find(seg, 1, true)
    if s then
      local positions = {}
      for p = s - 1, e - 1 do
        positions[#positions + 1] = p
      end
      return (s == 1 and 180 or 80), positions
    end
    return nil, nil
  end

  if not has_space then
    if #segs == 0 then
      local filtered, pos = {}, {}
      for _, it in ipairs(all_items) do
        if it.depth == 1 then
          filtered[#filtered + 1] = it
        end
      end
      return filtered, pos
    end
    local q = segs[1]
    local function match_pool(pool)
      local scored = {}
      for idx, it in ipairs(pool) do
        local sc, p = fuzzy_segment(it.parts[1], q)
        if sc then
          local mapped = {}
          local col0 = (it.part_cols and it.part_cols[1]) or it.cmd_col or 0
          for _, c in ipairs(p or {}) do
            mapped[#mapped + 1] = col0 + c
          end
          scored[#scored + 1] = { item = it, score = sc - (it.depth - 1) * 10, pos = mapped, idx = idx }
        elseif it.desc and it.desc:lower():find(q, 1, true) then
          local s, e = it.display:lower():find(q, (it.cmd_col or 0) + 1, true)
          local mapped = {}
          if s then
            for c = s - 1, e - 1 do
              mapped[#mapped + 1] = c
            end
          end
          scored[#scored + 1] = { item = it, score = 10 - (it.depth - 1) * 5, pos = mapped, idx = idx }
        end
      end
      table.sort(scored, function(a, b)
        if a.score ~= b.score then
          return a.score > b.score
        end
        if a.item.depth ~= b.item.depth then
          return a.item.depth < b.item.depth
        end
        return a.idx < b.idx
      end)
      local filtered, pos = {}, {}
      for i, e in ipairs(scored) do
        filtered[i] = e.item
        pos[i] = e.pos
      end
      return filtered, pos
    end

    local roots = {}
    for _, it in ipairs(all_items) do
      if it.depth == 1 then
        -- An exact command name wins over fuzzy matches (e.g. AI vs Kaiju).
        if it.parts[1] == q then return match_pool({ it }) end
        roots[#roots + 1] = it
      end
    end
    local f, p = match_pool(roots)
    if #f > 0 then
      return f, p
    end
    local subs = {}
    for _, it in ipairs(all_items) do
      if it.depth > 1 then
        subs[#subs + 1] = it
      end
    end
    return match_pool(subs)
  end

  local min_depth = trailing_space and (#segs + 1) or math.max(2, #segs)
  local scored = {}
  for idx, it in ipairs(all_items) do
    if it.depth >= min_depth then
      local total_score = 0
      local all_ok = true
      local mapped_pos = {}
      for i = 1, #segs do
        local part = it.parts[i]
        local sc, p = fuzzy_segment(part, segs[i])
        if not sc then
          all_ok = false
          break
        end
        total_score = total_score + sc
        local col0 = (it.part_cols and it.part_cols[i]) or it.cmd_col or 0
        for _, c in ipairs(p or {}) do
          mapped_pos[#mapped_pos + 1] = col0 + c
        end
      end
      if all_ok then
        scored[#scored + 1] = {
          item = it,
          score = total_score - (it.depth - #segs) * 5,
          pos = mapped_pos,
          idx = idx,
        }
      end
    end
  end
  table.sort(scored, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    if a.item.depth ~= b.item.depth then
      return a.item.depth < b.item.depth
    end
    return a.idx < b.idx
  end)
  local filtered, pos = {}, {}
  for i, e in ipairs(scored) do
    filtered[i] = e.item
    pos[i] = e.pos
  end
  return filtered, pos
end

function M.command_palette()
  local all_items = M._build_command_palette_items()
  M.open({
    title = "Command Palette",
    prompt_title = "Command Palette",
    items = all_items,
    preview = false,
    dynamic_query = function(st, query)
      local filtered, positions = M._filter_command_palette(all_items, query)
      st.filtered = filtered
      st.match_pos = positions
      st.cursor = 1
      render_results(st)
    end,
    on_choice = function(choice)
      if not choice or not choice.exec then
        return
      end
      if choice.needs_arg then
        vim.api.nvim_feedkeys(":" .. choice.exec .. " ", "n", false)
      else
        local ok, err = pcall(vim.cmd, choice.exec)
        if not ok then
          vim.notify("[Command Palette] " .. tostring(err), vim.log.levels.ERROR)
        end
      end
    end,
  })
end

--- vim.ui.select compatible backend.
function M.select(items, opts, on_choice)
  opts = opts or {}
  local format_item = opts.format_item or tostring
  local wrapped = {}
  for i, item in ipairs(items) do
    wrapped[i] = {
      idx = i,
      raw = item,
      display = format_item(item),
    }
  end
  local title = vim.trim((opts.prompt or "Select"):gsub(":%s*$", ""))

  -- Choice-only single-window Normal-mode menu for compact selections (no editable input box).
  if opts.filterable ~= true and (opts.no_prompt == true or #wrapped <= 12) then
    close_active()
    local origin_win = vim.api.nvim_get_current_win()
    local lines = {}
    local selected = opts.active_index
    local cursor = selected
    local function prefix(i)
      local marks = selected and ((i == cursor and "▸" or " ") .. " " .. (i == selected and "●" or " ") .. " ") or ""
      return marks .. string.format(" %d. ", i)
    end
    local max_w = vim.fn.strdisplaywidth(title) + 4
    for i, entry in ipairs(wrapped) do
      local line = prefix(i) .. entry.display
      lines[i] = line
      local dw = vim.fn.strdisplaywidth(line) + 2
      if dw > max_w then
        max_w = dw
      end
    end
    if #lines == 0 then
      lines = { " (empty)" }
    end
    local width = math.max(36, math.min(math.floor(vim.o.columns * 0.65), max_w + 4))
    local height = math.max(1, math.min(#lines, math.floor(vim.o.lines * 0.5)))

    local ui = require("inkstone.plugins.ui")
    local buf, win = ui.float_win(lines, {
      title = title,
      title_hl = opts.title_hl,
      width = width,
      height = height,
      cursorline = true,
      no_q_close = true,
      zindex = opts.zindex,
      status_hints = {
        label = "Select",
        normal = {
          { "1-9", "快选" },
          { "<CR>", "确认" },
          { "q/<Esc>", "取消" },
        },
      },
    })
    local function highlight_item(i)
      local start = #prefix(i)
      ui.add_hl(buf, ns, "Special", i - 1, 0, start)
      if opts.item_highlights then
        for _, span in ipairs(opts.item_highlights(wrapped[i].raw, wrapped[i].display)) do
          ui.add_hl(buf, ns, span[1], i - 1, start + span[2], start + span[3])
        end
      end
    end
    for i = 1, #wrapped do highlight_item(i) end
    pcall(vim.cmd.stopinsert)

    local s = {
      origin_win = origin_win,
      results_buf = buf,
      results_win = win,
      prompt_buf = nil,
      prompt_win = nil,
      is_select_menu = true,
    }
    active = s

    function s.refresh_item(i)
      if active ~= s or not wrapped[i] or not vim.api.nvim_buf_is_valid(buf) then return end
      local pfx = prefix(i)
      wrapped[i].display = format_item(wrapped[i].raw)
      local line = pfx .. wrapped[i].display
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, i - 1, i, false, { line })
      vim.bo[buf].modifiable = false
      vim.api.nvim_buf_clear_namespace(buf, ns, i - 1, i)
      highlight_item(i)
      if vim.api.nvim_win_is_valid(win) then
        local cur_w = vim.api.nvim_win_get_width(win)
        local max_col_w = math.max(cur_w, math.floor(vim.o.columns * 0.8))
        local need_w = math.min(max_col_w, vim.fn.strdisplaywidth(line) + 6)
        if need_w > cur_w then
          local cfg = vim.api.nvim_win_get_config(win)
          cfg.width = need_w
          cfg.col = math.max(0, math.floor((vim.o.columns - need_w) / 2))
          pcall(vim.api.nvim_win_set_config, win, cfg)
        end
      end
    end

    if selected then
      vim.api.nvim_win_set_cursor(win, { selected, 0 })
      vim.api.nvim_create_autocmd("CursorMoved", {
        buf = buf,
        callback = function()
          if active ~= s then return end
          local row = vim.api.nvim_win_get_cursor(win)[1]
          if row == cursor then return end
          local previous = cursor
          cursor = row
          s.refresh_item(previous)
          s.refresh_item(row)
        end,
      })
    end

    local chosen = false
    local function finish(entry)
      if chosen then
        return
      end
      chosen = true
      if active == s then
        active = nil
      end
      close_win(win)
      if origin_win and vim.api.nvim_win_is_valid(origin_win) then
        pcall(vim.api.nvim_set_current_win, origin_win)
      end
      if entry then
        on_choice(entry.raw, entry.idx)
      else
        on_choice(nil, nil)
      end
    end

    local o = { buf = buf, silent = true, nowait = true }
    local function move(delta)
      if #wrapped == 0 or not vim.api.nvim_win_is_valid(win) then
        return
      end
      local row = vim.api.nvim_win_get_cursor(win)[1]
      local next_row = ((row - 1 + delta) % #wrapped) + 1
      pcall(vim.api.nvim_win_set_cursor, win, { next_row, 0 })
    end
    vim.keymap.set("n", "j", function() move(1) end, o)
    vim.keymap.set("n", "<Down>", function() move(1) end, o)
    vim.keymap.set("n", "<C-n>", function() move(1) end, o)
    vim.keymap.set("n", "k", function() move(-1) end, o)
    vim.keymap.set("n", "<Up>", function() move(-1) end, o)
    vim.keymap.set("n", "<C-p>", function() move(-1) end, o)
    for i = 1, math.min(9, #wrapped) do
      vim.keymap.set("n", tostring(i), function()
        finish(wrapped[i])
      end, o)
    end
    vim.keymap.set("n", "<CR>", function()
      local row = vim.api.nvim_win_get_cursor(win)[1]
      if wrapped[row] then
        finish(wrapped[row])
      end
    end, o)
    vim.keymap.set("n", "<Space>", function()
      local row = vim.api.nvim_win_get_cursor(win)[1]
      if wrapped[row] then
        finish(wrapped[row])
      end
    end, o)
    for _, key in ipairs({ "q", "<Esc>", "<C-c>" }) do
      vim.keymap.set("n", key, function()
        finish(nil)
      end, o)
    end

    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(win),
      once = true,
      callback = function()
        if active == s then
          active = nil
        end
        vim.schedule(function()
          if not chosen then
            chosen = true
            on_choice(nil, nil)
          end
        end)
      end,
    })
    return s
  end

  local chosen = false
  local s = M.open({
    title = title,
    items = wrapped,
    preview = false,
    compact = opts.compact ~= false,
    zindex = opts.zindex,
    start_insert = opts.start_insert,
    on_choice = function(entry)
      chosen = true
      on_choice(entry.raw, entry.idx)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(s.prompt_win),
    once = true,
    callback = function()
      vim.schedule(function()
        if not chosen then
          on_choice(nil, nil)
        end
      end)
    end,
  })
  return s
end

--- Helper used by lsp.lua to pick among multiple locations cleanly.
function M.locations(title, locations, encoding)
  local items = {}
  for _, loc in ipairs(locations) do
    local uri = loc.targetUri or loc.uri
    local range = loc.targetSelectionRange or loc.targetRange or loc.range
    local path = uri and vim.uri.to_fname(uri) or ""
    local rel = path ~= "" and vim.fn.fnamemodify(path, ":.") or ""
    local lnum = range and (range.start.line + 1) or 1
    local col = range and (range.start.character + 1) or 1
    items[#items + 1] = {
      path = path,
      lnum = range and lnum or nil,
      end_lnum = range and range["end"] and range["end"].line + 1,
      end_col = range and range["end"] and range["end"].character + 1,
      col = col, encoding = encoding or "utf-16",
      display = string.format("%s:%d:%d", rel, lnum, col),
    }
  end
  M.open({
    title = title,
    items = items,
  })
end

function M.setup()
  vim.api.nvim_create_autocmd("WinResized", {
    group = vim.api.nvim_create_augroup("InkstonePickerPreview", { clear = true }),
    callback = function()
      if active and active.preview_win then pan_preview(active) end
    end,
  })
  local function guarded(fn)
    return function()
      local cur_win = vim.api.nvim_get_current_win()
      local cfg = vim.api.nvim_win_get_config(cur_win)
      local ok_ui, ui_mod = pcall(require, "inkstone.plugins.ui")
      if (cfg and cfg.relative ~= "") or (ok_ui and type(ui_mod.is_modal_win) == "function" and ui_mod.is_modal_win(cur_win)) then
        return
      end
      return fn()
    end
  end
  local map = vim.keymap.set
  map("n", "<C-p>", guarded(M.files), { desc = "Picker: find files" })
  map("n", "<C-S-p>", guarded(M.command_palette), { desc = "Picker: command palette" })
  map("n", "<leader>:", guarded(M.command_palette), { desc = "Picker: command palette" })
  map("n", "<leader>ff", guarded(M.files), { desc = "Picker: find files" })
  map("n", "<leader>fg", guarded(M.live_grep), { desc = "Picker: live grep" })
  map("n", "<leader>fb", guarded(M.buffers), { desc = "Picker: buffers" })
  map("n", "<leader>fr", guarded(M.recent), { desc = "Picker: recent files" })
  map("n", "<leader>fd", guarded(M.diagnostics), { desc = "Picker: non-AI diagnostics" })
  map("n", "<leader>fs", guarded(M.lsp_symbols), { desc = "Picker: document symbols" })
  map("n", "<leader>fS", guarded(M.lsp_workspace_symbols), { desc = "Picker: workspace symbols" })
end

M._read_preview = read_preview

return M
