-- Cursor visibility: smooth breathing fade after 5s idle (OSC 12 + native blink)
-- + clean Insert cursor (no conflicting extmark overlay)
-- + Alucard-inspired multi-ghost afterimage trail on large Normal/Visual jumps.
-- Pure Lua, zero dependencies.
local M = {}

local ns = vim.api.nvim_create_namespace("InkstoneCursorAnim")

local BREATHE_PERIOD_MS = 3200
local BREATHE_TICK_MS = 80
local DEFAULT_IDLE_MS = 5000
local GHOST_COUNT = 4
local GHOST_BLENDS = { 15, 38, 60, 78 }
local GHOST_HLS = {
  "InkstoneCursorGhost1",
  "InkstoneCursorGhost2",
  "InkstoneCursorGhost3",
  "InkstoneCursorGhost4",
}

local BREATHE_DIM = { 0x2d, 0x33, 0x48 }
local BREATHE_PEAKS = {
  normal = { 0x7e, 0x92, 0xb8 }, -- soft slate-blue so the character underneath stays crisp
  insert = { 0xff, 0x6b, 0x3d }, -- vivid coral-orange for prominent Insert cursor
  term   = { 0x4f, 0xd6, 0xbe }, -- bright teal
}

local prev = _G._inkstone_cursor_anim
if prev then
  for _, t in ipairs({ prev.timer, prev.breathe_timer }) do
    if t and not t:is_closing() then
      t:stop()
      t:close()
    end
  end
  if prev.win and vim.api.nvim_win_is_valid(prev.win) then
    pcall(vim.api.nvim_win_close, prev.win, true)
  end
  if prev.ghosts then
    for _, g in ipairs(prev.ghosts) do
      if g.win and vim.api.nvim_win_is_valid(g.win) then
        pcall(vim.api.nvim_win_close, g.win, true)
      end
    end
  end
  if prev.tty_fd then
    pcall(vim.uv.fs_close, prev.tty_fd)
  end
end
local st = {
  timer = nil,
  breathe_timer = nil,
  buf = nil,
  ghosts = {}, -- list of { win = int }
  history = {}, -- recent { row, col } samples along jump curve
  last = nil,
  frame = 0,
  from = nil,
  to = nil,
  active_until = 0,
  tty_fd = nil,
  tty_tried = false,
  last_osc = nil,
  suspended = false,
}
_G._inkstone_cursor_anim = st

local BLINK_SPEC = "blinkwait5000-blinkoff900-blinkon1400"

local function idle_ms()
  return tonumber(vim.g.inkstone_cursor_breathe_idle_ms) or DEFAULT_IDLE_MS
end

local function can_osc12()
  if vim.g.inkstone_cursor_breathe == false or #vim.api.nvim_list_uis() == 0 then
    return false
  end
  if not vim.o.termguicolors then
    return false
  end
  if vim.env.TERM_PROGRAM == "Apple_Terminal" then
    return false
  end
  if vim.fn.has("win32") == 1 then
    return false
  end
  return true
end

local function write_osc(seq)
  if vim.env.TMUX then
    seq = "\x1bPtmux;\x1b" .. seq .. "\x1b\\"
  end
  if type(vim.api.nvim_ui_send) == "function" then
    local ok = pcall(vim.api.nvim_ui_send, seq)
    if ok then
      return true
    end
  end
  if not st.tty_tried then
    st.tty_tried = true
    local ok, fd = pcall(vim.uv.fs_open, "/dev/tty", "w", 0)
    if ok and fd then
      st.tty_fd = fd
    end
  end
  if st.tty_fd then
    local ok = pcall(vim.uv.fs_write, st.tty_fd, seq)
    return ok
  end
  return false
end

local function restore_osc()
  if st.last_osc then
    st.last_osc = nil
    pcall(write_osc, "\x1b]112\x07")
  end
end

local function mode_bucket(mode)
  local m = (mode or ""):sub(1, 1)
  if m == "i" or m == "R" then
    return "insert"
  elseif m == "t" then
    return "term"
  end
  return "normal"
end

local function lerp_hex(c0, c1, w)
  local r = math.floor(c0[1] + (c1[1] - c0[1]) * w + 0.5)
  local g = math.floor(c0[2] + (c1[2] - c0[2]) * w + 0.5)
  local b = math.floor(c0[3] + (c1[3] - c0[3]) * w + 0.5)
  return string.format("#%02x%02x%02x", r, g, b)
end

--- Compute sinusoidal breathing hex color for a mode at phase in [0, 1).
---@param mode string
---@param phase number
---@return string hex
function M._breathe_color(mode, phase)
  local bucket = mode_bucket(mode)
  local peak = BREATHE_PEAKS[bucket] or BREATHE_PEAKS.normal
  local w = 0.5 * (1 - math.cos(2 * math.pi * (phase % 1)))
  return lerp_hex(BREATHE_DIM, peak, w)
end

local function apply_cursor_color(bucket, hex)
  if bucket == "insert" then
    pcall(vim.api.nvim_set_hl, 0, "InkstoneCursorInsert", { fg = "#1c1e26", bg = hex, bold = true })
  elseif bucket == "term" then
    pcall(vim.api.nvim_set_hl, 0, "TermCursor", { fg = "#1c1e26", bg = hex, bold = true })
  else
    pcall(vim.api.nvim_set_hl, 0, "Cursor", { fg = "#1c1e26", bg = hex, bold = true })
  end
  if can_osc12() and not st.suspended and hex ~= st.last_osc then
    st.last_osc = hex
    write_osc("\x1b]12;" .. hex .. "\x07")
  end
end

local function breathe_tick()
  if vim.g.inkstone_cursor_breathe == false or st.suspended or #vim.api.nvim_list_uis() == 0 then
    return
  end
  local now = vim.uv.now()
  local mode = vim.api.nvim_get_mode().mode
  local bucket = mode_bucket(mode)
  local hex
  if now < st.active_until then
    hex = M._breathe_color(mode, 0.5)
  else
    local phase = ((now - st.active_until) % BREATHE_PERIOD_MS) / BREATHE_PERIOD_MS
    hex = M._breathe_color(mode, 0.5 + phase)
  end
  apply_cursor_color(bucket, hex)
end

local function bump_active()
  st.active_until = vim.uv.now() + idle_ms()
  local mode = vim.api.nvim_get_mode().mode
  apply_cursor_color(mode_bucket(mode), M._breathe_color(mode, 0.5))
end

local function start_breathe()
  if vim.g.inkstone_cursor_breathe == false or #vim.api.nvim_list_uis() == 0 then
    return
  end
  if not st.breathe_timer or st.breathe_timer:is_closing() then
    st.breathe_timer = vim.uv.new_timer()
  end
  st.breathe_timer:stop()
  st.breathe_timer:start(BREATHE_TICK_MS, BREATHE_TICK_MS, vim.schedule_wrap(breathe_tick))
end

function M.guicursor()
  -- Always include native slow blink so blinking stays consistent on MatchParen & all terminals (#18).
  local tail = "-" .. BLINK_SPEC
  local parts = {
    "n-v-c-sm:block" .. tail .. "-Cursor",
    "i-ci-ve:ver35" .. tail .. "-InkstoneCursorInsert",
    "r-cr-o:hor35" .. tail .. "-InkstoneCursorInsert",
  }
  if vim.fn.has("nvim-0.11") == 1 then
    parts[#parts + 1] = "t:block" .. tail .. "-TermCursor"
  end
  return table.concat(parts, ",")
end

local function enabled()
  return vim.g.inkstone_cursor_anim ~= false
    and vim.g.inkstone_cursor_trail ~= false
    and #vim.api.nvim_list_uis() > 0
end

local function ease_out_cubic(t)
  local p = 1 - t
  return 1 - p * p * p
end

local function hide()
  for _, g in ipairs(st.ghosts) do
    if g.win and vim.api.nvim_win_is_valid(g.win) then
      pcall(vim.api.nvim_win_set_config, g.win, { hide = true })
    end
  end
  st.history = {}
end

local function stop()
  if st.timer then
    st.timer:stop()
  end
  hide()
end

local function ensure_ghost_buf()
  if not (st.buf and vim.api.nvim_buf_is_valid(st.buf)) then
    st.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[st.buf].bufhidden = "hide"
    vim.b[st.buf].inkstone_scrollbar = true
    vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, { " " })
  end
  return st.buf
end

local function ensure_ghost(idx, row, col)
  local buf = ensure_ghost_buf()
  local g = st.ghosts[idx]
  local cfg = {
    relative = "editor",
    row = math.max(0, row),
    col = math.max(0, col),
    width = 1,
    height = 1,
    style = "minimal",
    focusable = false,
    zindex = 250 - idx,
    hide = false,
  }
  if g and g.win and vim.api.nvim_win_is_valid(g.win) then
    pcall(vim.api.nvim_win_set_config, g.win, cfg)
  else
    cfg.noautocmd = true
    local ok, w = pcall(vim.api.nvim_open_win, buf, false, cfg)
    if ok and w then
      local hl = GHOST_HLS[idx] or GHOST_HLS[#GHOST_HLS]
      pcall(function()
        vim.wo[w].winhighlight = "Normal:" .. hl .. ",NormalFloat:" .. hl
        vim.wo[w].winblend = GHOST_BLENDS[idx] or 60
      end)
      st.ghosts[idx] = { win = w }
    end
  end
end

local function render_ghosts()
  for idx = 1, GHOST_COUNT do
    local sample = st.history[idx]
    if sample then
      ensure_ghost(idx, sample[1], sample[2])
    elseif st.ghosts[idx] and st.ghosts[idx].win and vim.api.nvim_win_is_valid(st.ghosts[idx].win) then
      pcall(vim.api.nvim_win_set_config, st.ghosts[idx].win, { hide = true })
    end
  end
end

local function cursor_screen_pos()
  local win = vim.api.nvim_get_current_win()
  local pos = vim.api.nvim_win_get_cursor(win)
  local sp = vim.fn.screenpos(win, pos[1], pos[2] + 1)
  if not sp or sp.row == 0 then
    return nil
  end
  return { sp.row - 1, sp.col - 1 }
end

local FRAMES = 10
local FRAME_MS = 14

local function step()
  st.frame = st.frame + 1
  local t = math.min(1, st.frame / FRAMES)
  local e = ease_out_cubic(t)
  local row = math.floor(st.from[1] + (st.to[1] - st.from[1]) * e + 0.5)
  local col = math.floor(st.from[2] + (st.to[2] - st.from[2]) * e + 0.5)
  table.insert(st.history, 1, { row, col })
  while #st.history > GHOST_COUNT do
    table.remove(st.history)
  end
  if t >= 1 then
    stop()
    return
  end
  render_ghosts()
end

function M._should_animate(from, to, mode, buftype)
  if not from or not to then
    return false
  end
  if buftype == "terminal" or buftype == "prompt" then
    return false
  end
  local m = (mode or ""):sub(1, 1)
  if m ~= "n" and m ~= "v" and m ~= "V" and m ~= "\22" then
    return false
  end
  local dr, dc = math.abs(to[1] - from[1]), math.abs(to[2] - from[2])
  return dr >= 3 or dc >= 12
end

function M._compute_ghost_positions(from, to, t)
  local positions = {}
  for idx = 1, GHOST_COUNT do
    local lt = math.max(0, math.min(1, t - (idx - 1) * 0.14))
    local e = ease_out_cubic(lt)
    positions[idx] = {
      math.floor(from[1] + (to[1] - from[1]) * e + 0.5),
      math.floor(from[2] + (to[2] - from[2]) * e + 0.5),
    }
  end
  return positions
end

local function on_moved()
  bump_active()
  local to = cursor_screen_pos()
  local from = st.last
  st.last = to
  if not enabled() then
    return
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return
  end
  if vim.fn.reg_executing() ~= "" or vim.fn.pumvisible() == 1 then
    return
  end
  local buftype = vim.bo[vim.api.nvim_get_current_buf()].buftype
  if not M._should_animate(from, to, vim.api.nvim_get_mode().mode, buftype) then
    return
  end
  st.from, st.to, st.frame = from, to, 0
  st.history = { { from[1], from[2] } }
  if not st.timer or st.timer:is_closing() then
    st.timer = vim.uv.new_timer()
  end
  st.timer:stop()
  render_ghosts()
  st.timer:start(0, FRAME_MS, vim.schedule_wrap(function()
    if st.from then
      step()
    end
  end))
end

local function cleanup_handles()
  stop()
  if st.breathe_timer and not st.breathe_timer:is_closing() then
    st.breathe_timer:stop()
    st.breathe_timer:close()
  end
  st.breathe_timer = nil
  restore_osc()
  if st.tty_fd then
    pcall(vim.uv.fs_close, st.tty_fd)
    st.tty_fd = nil
  end
  st.tty_tried = false
end

function M.setup()
  vim.o.guicursor = M.guicursor()
  st.suspended = false
  st.active_until = vim.uv.now() + idle_ms()

  local group = vim.api.nvim_create_augroup("InkstoneCursorAnim", { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "WinEnter", "BufEnter" }, {
    group = group,
    callback = on_moved,
  })
  vim.api.nvim_create_autocmd({ "CursorMovedI", "InsertCharPre", "ModeChanged" }, {
    group = group,
    callback = bump_active,
  })
  vim.api.nvim_create_autocmd({ "InsertEnter", "VimResized" }, {
    group = group,
    callback = function()
      stop()
      st.last = nil
      bump_active()
    end,
  })
  vim.api.nvim_create_autocmd({ "CmdlineEnter", "BufLeave", "WinLeave" }, {
    group = group,
    callback = function()
      stop()
      st.last = nil
    end,
  })
  vim.api.nvim_create_autocmd("VimSuspend", {
    group = group,
    callback = function()
      st.suspended = true
      restore_osc()
    end,
  })
  vim.api.nvim_create_autocmd("VimResume", {
    group = group,
    callback = function()
      st.suspended = false
      bump_active()
      start_breathe()
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = cleanup_handles,
  })

  start_breathe()
end

M._ns = ns
M._ghost_count = function() return GHOST_COUNT end
M._state = function()
  return st
end

return M
