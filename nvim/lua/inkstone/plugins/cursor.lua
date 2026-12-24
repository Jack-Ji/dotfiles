-- Cursor visibility: smooth breathing fade after 5s idle (extmark glow + HL + OSC 12)
-- + thick prominent Insert cursor + eased "glide" animation on large Normal/Visual jumps.
-- Pure Lua, zero dependencies.
local M = {}

local ns = vim.api.nvim_create_namespace("InkstoneCursorAnim")
local glow_ns = vim.api.nvim_create_namespace("InkstoneCursorGlow")

local BREATHE_PERIOD_MS = 3200
local BREATHE_TICK_MS = 80
local DEFAULT_IDLE_MS = 5000

local BREATHE_DIM = { 0x2d, 0x33, 0x48 }
local BREATHE_PEAKS = {
  normal = { 0x7e, 0x92, 0xb8 }, -- soft slate-blue so the character underneath stays crisp
  insert = { 0xff, 0x6b, 0x3d }, -- vivid coral-orange for prominent Insert cursor
  term   = { 0x4f, 0xd6, 0xbe }, -- bright teal
}
local GLOW_DIM = { 0x23, 0x27, 0x36 }
local GLOW_PEAKS = {
  normal = { 0x48, 0x54, 0x78 },
  insert = { 0xc4, 0x4d, 0x2d },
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
  if prev.glow_buf and vim.api.nvim_buf_is_valid(prev.glow_buf) then
    pcall(vim.api.nvim_buf_clear_namespace, prev.glow_buf, glow_ns, 0, -1)
  end
  if prev.tty_fd then
    pcall(vim.uv.fs_close, prev.tty_fd)
  end
end
local st = {
  timer = nil,
  breathe_timer = nil,
  buf = nil,
  win = nil,
  glow_buf = nil,
  glow_id = nil,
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

local BLINK_FALLBACK = "blinkwait1000-blinkoff1000-blinkon1400"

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

local function clear_glow()
  if st.glow_buf and vim.api.nvim_buf_is_valid(st.glow_buf) then
    pcall(vim.api.nvim_buf_clear_namespace, st.glow_buf, glow_ns, 0, -1)
  end
  st.glow_buf = nil
  st.glow_id = nil
end

local function update_glow(bucket, wave)
  if bucket == "term" or vim.fn.mode(1):sub(1, 1) == "c" then
    clear_glow()
    return
  end
  local win = vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    clear_glow()
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype == "terminal" then
    clear_glow()
    return
  end
  if st.glow_buf and st.glow_buf ~= buf then
    clear_glow()
  end
  local pos = vim.api.nvim_win_get_cursor(win)
  local row0 = math.max(0, pos[1] - 1)
  local line = vim.api.nvim_buf_get_lines(buf, row0, row0 + 1, false)[1] or ""
  local col = math.min(pos[2], #line)
  local hl_name = bucket == "insert" and "InkstoneCursorGlowInsert" or "InkstoneCursorGlowNormal"
  local gpeak = GLOW_PEAKS[bucket] or GLOW_PEAKS.normal
  local gbg = lerp_hex(GLOW_DIM, gpeak, wave)
  if bucket == "insert" then
    pcall(vim.api.nvim_set_hl, 0, hl_name, { fg = "#ffffff", bg = gbg, bold = true })
  else
    pcall(vim.api.nvim_set_hl, 0, hl_name, { bg = gbg })
  end
  local end_col = nil
  local opts = { hl_group = hl_name, priority = 200 }
  if col < #line then
    local ch_idx = vim.fn.charidx(line, col)
    local next_byte = vim.fn.byteidx(line, ch_idx + 1)
    if next_byte > col then
      end_col = next_byte
      opts.end_col = end_col
    end
  elseif bucket == "insert" then
    -- At EOL in Insert mode, draw a bright block cell right at the cursor!
    opts.virt_text = { { "▌", "InkstoneCursorInsert" } }
    opts.virt_text_pos = "overlay"
  else
    clear_glow()
    return
  end
  local ok, id = pcall(vim.api.nvim_buf_set_extmark, buf, glow_ns, row0, col, opts)
  if ok then
    if st.glow_id and st.glow_id ~= id then
      pcall(vim.api.nvim_buf_del_extmark, buf, glow_ns, st.glow_id)
    end
    st.glow_buf = buf
    st.glow_id = id
  end
end

local function apply_cursor_color(bucket, hex, wave)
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
  if #vim.api.nvim_list_uis() > 0 and not st.suspended then
    update_glow(bucket, wave)
  end
end

local function breathe_tick()
  if vim.g.inkstone_cursor_breathe == false or st.suspended or #vim.api.nvim_list_uis() == 0 then
    return
  end
  local now = vim.uv.now()
  local mode = vim.api.nvim_get_mode().mode
  local bucket = mode_bucket(mode)
  local wave, hex
  if now < st.active_until then
    wave = 1.0
    hex = M._breathe_color(mode, 0.5)
  else
    local phase = ((now - st.active_until) % BREATHE_PERIOD_MS) / BREATHE_PERIOD_MS
    wave = 0.5 * (1 + math.cos(2 * math.pi * phase)) -- starts at peak and breathes smoothly down & up
    hex = M._breathe_color(mode, 0.5 + phase)
  end
  apply_cursor_color(bucket, hex, wave)
end

local function bump_active()
  st.active_until = vim.uv.now() + idle_ms()
  local mode = vim.api.nvim_get_mode().mode
  apply_cursor_color(mode_bucket(mode), M._breathe_color(mode, 0.5), 1.0)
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
  local tail = can_osc12() and "" or ("-" .. BLINK_FALLBACK)
  local parts = {
    "n-v-c-sm:block" .. tail .. "-Cursor",
    "i-ci-ve:ver75" .. tail .. "-InkstoneCursorInsert",
    "r-cr-o:hor35" .. tail .. "-InkstoneCursorInsert",
  }
  if vim.fn.has("nvim-0.11") == 1 then
    parts[#parts + 1] = "t:block" .. tail .. "-TermCursor"
  end
  return table.concat(parts, ",")
end

local function enabled()
  return vim.g.inkstone_cursor_anim ~= false and #vim.api.nvim_list_uis() > 0
end

local function ease_out_cubic(t)
  local p = 1 - t
  return 1 - p * p * p
end

local function hide()
  if st.win and vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_set_config, st.win, { hide = true })
  end
end

local function stop()
  if st.timer then
    st.timer:stop()
  end
  hide()
end

local function ensure_float(row, col)
  if not (st.buf and vim.api.nvim_buf_is_valid(st.buf)) then
    st.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[st.buf].bufhidden = "hide"
    vim.b[st.buf].inkstone_scrollbar = true
    vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, { " " })
  end
  local cfg = {
    relative = "editor",
    row = row,
    col = col,
    width = 1,
    height = 1,
    style = "minimal",
    focusable = false,
    zindex = 250,
    hide = false,
  }
  if st.win and vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_set_config, st.win, cfg)
  else
    cfg.noautocmd = true
    st.win = vim.api.nvim_open_win(st.buf, false, cfg)
    vim.wo[st.win].winhighlight = "Normal:InkstoneCursorTrail,NormalFloat:InkstoneCursorTrail"
    vim.wo[st.win].winblend = 20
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

local FRAMES = 8
local FRAME_MS = 14

local function step()
  st.frame = st.frame + 1
  local t = math.min(1, st.frame / FRAMES)
  local e = ease_out_cubic(t)
  local row = math.floor(st.from[1] + (st.to[1] - st.from[1]) * e + 0.5)
  local col = math.floor(st.from[2] + (st.to[2] - st.from[2]) * e + 0.5)
  if t >= 1 then
    stop()
    return
  end
  ensure_float(row, col)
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
  if not st.timer or st.timer:is_closing() then
    st.timer = vim.uv.new_timer()
  end
  st.timer:stop()
  ensure_float(from[1], from[2])
  st.timer:start(0, FRAME_MS, vim.schedule_wrap(function()
    if st.from then
      step()
    end
  end))
end

local function cleanup_handles()
  stop()
  clear_glow()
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
      clear_glow()
      st.last = nil
    end,
  })
  vim.api.nvim_create_autocmd("VimSuspend", {
    group = group,
    callback = function()
      st.suspended = true
      clear_glow()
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
M._state = function()
  return st
end

return M
