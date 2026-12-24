-- Embedded persistent agy CLI dev drawer (:InkstoneDev*) for editing & testing Inkstone
-- inside a single Neovim instance. Command-only (no global <leader> bindings).
local platform = require("inkstone.core.platform")
local M = {}

-- Keep live PTY handle across :InkstoneReload hot reloads.
_G._inkstone_agent_term_state = _G._inkstone_agent_term_state or {
  buf = nil,
  win = nil,
  job_id = nil,
  conv_id = nil,
  cwd = nil,
  follow = true,
  in_term_mode = false,
  anchor_offset = 0,
  anchor_col = 0,
  anchor_lnum = nil,
  last_topline = 1,
  unread_reply = false,
  hidden_sig = nil,
  notify_timer = nil,
  attach_gen = 0,
  busy = false,
  burst_ts_ms = 0,
  burst_count = 0,
}
local term_state = _G._inkstone_agent_term_state
if term_state.follow == nil then
  term_state.follow = true
end
term_state.in_term_mode = term_state.in_term_mode == true
term_state.anchor_offset = tonumber(term_state.anchor_offset) or 0
term_state.anchor_col = tonumber(term_state.anchor_col) or 0
term_state.last_topline = tonumber(term_state.last_topline) or 1
term_state.unread_reply = term_state.unread_reply == true
term_state.attach_gen = tonumber(term_state.attach_gen) or 0
term_state.busy = term_state.busy == true
term_state.burst_ts_ms = tonumber(term_state.burst_ts_ms) or 0
term_state.burst_count = tonumber(term_state.burst_count) or 0
local snap_pending = false
local internal_snap = false

local function resolve_realpath(p)
  if not p or p == "" then
    return nil
  end
  local rp = vim.uv.fs_realpath(p)
  if rp and rp ~= "" then
    return platform.normalize(rp)
  end
  local r2 = vim.fn.resolve(p)
  if r2 and r2 ~= "" then
    return platform.normalize(r2)
  end
  return platform.normalize(p)
end

local function inkstone_nvim_dir()
  local info = debug.getinfo(1, "S")
  local src = info and info.source or ""
  if src:sub(1, 1) == "@" then
    local real = resolve_realpath(src:sub(2))
    if real then
      -- agent_term.lua -> plugins -> inkstone -> lua -> nvim
      local dir = vim.fn.fnamemodify(real, ":h:h:h:h")
      if dir and dir ~= "" then
        return platform.normalize(dir)
      end
    end
  end
  return resolve_realpath(vim.fn.stdpath("config")) or platform.normalize(vim.fn.getcwd())
end

local function default_cwd()
  if type(vim.g.inkstone_dev_cwd) == "string" and vim.trim(vim.g.inkstone_dev_cwd) ~= "" then
    return resolve_realpath(vim.trim(vim.g.inkstone_dev_cwd)) or vim.trim(vim.g.inkstone_dev_cwd)
  end
  local nvim_dir = inkstone_nvim_dir()
  local root = vim.fs.root(nvim_dir, { ".git" })
  if root and root ~= "" then
    return platform.normalize(root)
  end
  return nvim_dir
end

local function get_base_cmd()
  local cfg = vim.g.inkstone_dev_cmd
  if type(cfg) == "table" and #cfg > 0 then
    return vim.deepcopy(cfg), true
  end
  if type(cfg) == "string" and vim.trim(cfg) ~= "" then
    return { vim.trim(cfg) }, true
  end
  return { "agy" }, false
end

local function is_agy_binary(bin)
  local base = vim.fn.fnamemodify(tostring(bin or ""), ":t"):lower()
  return base == "agy" or base == "agy.exe" or base == "agy.cmd"
end

local function build_launch_cmd(opts)
  opts = opts or {}
  local raw, is_custom = get_base_cmd()
  local should_pass_flags = opts.pass_flags == true or (not is_custom) or is_agy_binary(raw[1])
  if should_pass_flags then
    if opts.conv_id and opts.conv_id ~= "" then
      raw[#raw + 1] = "-r"
      raw[#raw + 1] = opts.conv_id
    elseif opts.mode == "new" then
      -- no resume flag
    elseif opts.mode == "continue" or opts.mode == nil then
      raw[#raw + 1] = "-c"
    end
  end
  return platform.resolve_cmd(raw)
end

local function drawer_width()
  local cfg = tonumber(vim.g.inkstone_dev_width)
  if cfg then
    if cfg > 0 and cfg < 1 then
      return math.max(36, math.floor(vim.o.columns * cfg))
    elseif cfg >= 20 then
      return math.min(math.max(20, math.floor(cfg)), math.max(20, vim.o.columns - 12))
    end
  end
  return math.max(48, math.min(96, math.floor(vim.o.columns * 0.42)))
end

local function is_job_alive()
  if not term_state.job_id or term_state.job_id <= 0 then
    return false
  end
  local ok, res = pcall(vim.fn.jobwait, { term_state.job_id }, 0)
  return ok and type(res) == "table" and res[1] == -1
end

local function is_win_open()
  return term_state.win ~= nil and vim.api.nvim_win_is_valid(term_state.win)
end

local function is_buf_valid()
  return term_state.buf ~= nil and vim.api.nvim_buf_is_valid(term_state.buf)
end

local function resolve_term_win()
  if term_state.win ~= nil and vim.api.nvim_win_is_valid(term_state.win) then
    return term_state.win
  end
  if is_buf_valid() then
    local bw = vim.fn.bufwinid(term_state.buf)
    if bw and bw ~= -1 and vim.api.nvim_win_is_valid(bw) then
      term_state.win = bw
      return bw
    end
  end
  return nil
end

local function buf_content_sig(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return ""
  end
  local total = vim.api.nvim_buf_line_count(buf)
  local start = math.max(0, total - 80)
  local lines = vim.api.nvim_buf_get_lines(buf, start, total, false)
  local out = {}
  for _, l in ipairs(lines) do
    local t = vim.trim(l)
    if t ~= "" then
      out[#out + 1] = t
    end
  end
  return table.concat(out, "\n")
end

local function notify_statusline()
  local stl = package.loaded["inkstone.plugins.statusline"]
  if type(stl) == "table" and type(stl.notify_activity_change) == "function" then
    pcall(stl.notify_activity_change)
  end
end

local function set_busy(flag)
  local want = flag == true
  if term_state.busy == want then
    return
  end
  term_state.busy = want
  notify_statusline()
end

local function stop_notify_timer()
  local t = term_state.notify_timer
  if t and not t:is_closing() then
    pcall(function() t:stop(); t:close() end)
  end
  term_state.notify_timer = nil
end

local function stop_activity_timers()
  stop_notify_timer()
  set_busy(false)
end

local function clear_unread_reply()
  if not term_state.busy then
    stop_notify_timer()
  end
  term_state.hidden_sig = nil
  if term_state.unread_reply then
    term_state.unread_reply = false
    notify_statusline()
  end
end

local function schedule_activity_idle(buf)
  if not is_job_alive() or buf ~= term_state.buf then
    return
  end
  local t = term_state.notify_timer
  if not t or t:is_closing() then
    t = vim.uv.new_timer()
    term_state.notify_timer = t
  end
  local delay_ms = math.max(20, tonumber(vim.g.inkstone_dev_notify_idle_ms) or 1200)
  t:stop()
  t:start(delay_ms, 0, vim.schedule_wrap(function()
    if buf ~= term_state.buf then
      return
    end
    set_busy(false)
    if not is_win_open() and is_buf_valid() then
      local sig = buf_content_sig(term_state.buf)
      if sig ~= "" and sig ~= term_state.hidden_sig then
        term_state.unread_reply = true
        notify_statusline()
      end
    end
  end))
end

local function snap_to_bottom()
  if not is_buf_valid() or not is_win_open() then
    return
  end
  local last = math.max(1, vim.api.nvim_buf_line_count(term_state.buf))
  local offset = tonumber(term_state.anchor_offset) or 0
  local target_lnum = math.max(1, last - offset)
  local line = vim.api.nvim_buf_get_lines(term_state.buf, target_lnum - 1, target_lnum, false)[1] or ""
  local target_col = math.min(tonumber(term_state.anchor_col) or 0, math.max(0, #line - 1))

  internal_snap = true
  pcall(function()
    term_state.anchor_lnum = target_lnum
    vim.api.nvim_win_call(term_state.win, function()
      local win_h = vim.api.nvim_win_get_height(0)
      local next_top = math.max(1, last - win_h + 1)
      vim.fn.winrestview({
        lnum = target_lnum,
        col = target_col,
        topline = next_top,
      })
      term_state.last_topline = vim.fn.line("w0")
    end)
  end)
  internal_snap = false
end

local function can_auto_snap()
  if not term_state.follow or not is_win_open() or not is_buf_valid() then
    return false
  end
  if vim.api.nvim_get_current_win() ~= term_state.win then
    return true
  end
  return (not term_state.in_term_mode) and vim.fn.mode(1):sub(1, 1) == "n"
end

local function schedule_snap_to_bottom()
  if snap_pending then
    return
  end
  snap_pending = true
  -- Throttle: collapse SIGWINCH / TUI redraw bursts into a single snap.
  local t = term_state.snap_timer
  if not t or t:is_closing() then
    t = vim.uv.new_timer()
    term_state.snap_timer = t
  end
  t:stop()
  t:start(35, 0, vim.schedule_wrap(function()
    snap_pending = false
    if can_auto_snap() then
      snap_to_bottom()
    end
  end))
end

local function is_viewport_at_bottom(win, buf)
  local at_bottom = true
  pcall(vim.api.nvim_win_call, win, function()
    local last = math.max(1, vim.api.nvim_buf_line_count(buf))
    local win_h = vim.api.nvim_win_get_height(0)
    local top = vim.fn.line("w0")
    local max_top = math.max(1, last - win_h + 1)
    at_bottom = top >= (max_top - 1)
  end)
  return at_bottom
end

local function record_input_anchor(buf)
  if not is_win_open() or vim.api.nvim_get_current_win() ~= term_state.win then
    return
  end
  local last = math.max(1, vim.api.nvim_buf_line_count(buf))
  local pos = vim.api.nvim_win_get_cursor(term_state.win)
  if is_viewport_at_bottom(term_state.win, buf) then
    term_state.anchor_offset = math.max(0, last - pos[1])
    term_state.anchor_col = pos[2]
    term_state.anchor_lnum = pos[1]
    pcall(vim.api.nvim_win_call, term_state.win, function()
      term_state.last_topline = vim.fn.line("w0")
    end)
    term_state.follow = true
  end
end

local function setup_term_buf(buf)
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "inkstone_agent_term"
  local o = { buffer = buf, silent = true, nowait = true }
  -- Explicitly preserve native terminal escapes so t-mode <C-n> never intercepts <C-\><C-n>.
  vim.keymap.set("t", "<C-\\><C-n>", "<C-\\><C-n>", o)
  vim.keymap.set("t", "<C-\\><C-o>", "<C-\\><C-o>", o)
  vim.keymap.set("t", "<C-h>", "<C-\\><C-n><Cmd>lua require('inkstone.plugins.agent_term')._leave_to_left()<CR>", o)
  vim.keymap.set("t", "<M-q>", "<C-\\><C-n><Cmd>lua require('inkstone.plugins.agent_term').hide()<CR>", o)
  -- `#100`: Bash-style <C-p>/<C-n> via native arrow keys so libvterm translates DECCKM/Kitty modes.
  vim.keymap.set("t", "<C-p>", "<Up>", o)
  vim.keymap.set("t", "<C-n>", "<Down>", o)
  vim.keymap.set("n", "q", M.hide, o)
  vim.keymap.set("n", "<M-q>", M.hide, o)
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui and type(ui.attach_panel_scroll) == "function" then
    ui.attach_panel_scroll(buf)
  end

  local fgrp = vim.api.nvim_create_augroup("InkstoneAgentTermFollow", { clear = true })
  vim.api.nvim_create_autocmd("TermEnter", {
    group = fgrp,
    buffer = buf,
    callback = function()
      term_state.in_term_mode = true
      term_state.follow = true
    end,
  })
  vim.api.nvim_create_autocmd("TermLeave", {
    group = fgrp,
    buffer = buf,
    callback = function()
      term_state.in_term_mode = false
      record_input_anchor(buf)
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = fgrp,
    buffer = buf,
    callback = function()
      if internal_snap or term_state.in_term_mode then
        return
      end
      if not is_win_open() or vim.api.nvim_get_current_win() ~= term_state.win then
        return
      end
      local last = math.max(1, vim.api.nvim_buf_line_count(buf))
      local pos = vim.api.nvim_win_get_cursor(term_state.win)
      local cur_top = 1
      pcall(vim.api.nvim_win_call, term_state.win, function()
        cur_top = vim.fn.line("w0")
      end)
      local anchor_row = math.max(1, last - (tonumber(term_state.anchor_offset) or 0))
      local prev_lnum = term_state.anchor_lnum or anchor_row
      local prev_top = term_state.last_topline or cur_top
      local shrank = last < (term_state.last_line_count or last)
      term_state.last_line_count = last
      if shrank and is_viewport_at_bottom(term_state.win, buf) then
        -- Buffer reflowed shorter (e.g. widened drawer): keep following.
        term_state.follow = true
        term_state.anchor_lnum = pos[1]
        term_state.last_topline = cur_top
      elseif pos[1] < prev_lnum or cur_top < prev_top then
        term_state.follow = false
      elseif pos[1] >= anchor_row or is_viewport_at_bottom(term_state.win, buf) then
        term_state.follow = true
        term_state.anchor_lnum = pos[1]
        term_state.anchor_col = pos[2]
        term_state.last_topline = cur_top
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinLeave", {
    group = fgrp,
    buffer = buf,
    callback = function()
      if is_win_open() and vim.api.nvim_get_current_win() == term_state.win then
        if term_state.in_term_mode or (term_state.follow and is_viewport_at_bottom(term_state.win, buf)) then
          term_state.follow = true
          snap_to_bottom()
        elseif not is_viewport_at_bottom(term_state.win, buf) then
          term_state.follow = false
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinEnter", {
    group = fgrp,
    buffer = buf,
    callback = function()
      clear_unread_reply()
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = fgrp,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed and term_state.win == closed then
        if is_buf_valid() then
          term_state.hidden_sig = buf_content_sig(term_state.buf)
        end
        if not term_state.busy then
          stop_notify_timer()
        end
        term_state.win = nil
      end
    end,
  })

  term_state.attach_gen = (tonumber(term_state.attach_gen) or 0) + 1
  local gen = term_state.attach_gen
  vim.b[buf].inkstone_follow_attached = true
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function(_, _, _, first, last, new_last)
      if buf ~= term_state.buf or term_state.attach_gen ~= gen then
        return true
      end
      if is_job_alive() then
        local hidden_or_unfocused = (not is_win_open())
          or vim.api.nvim_get_current_win() ~= term_state.win
          or not term_state.in_term_mode
        if hidden_or_unfocused then
          term_state.unread_reply = false
          set_busy(true)
          schedule_activity_idle(buf)
        else
          local multiline = (math.abs((new_last or 0) - (first or 0)) >= 2)
            or (math.abs((last or 0) - (first or 0)) >= 2)
          local now = vim.uv.now()
          if now - term_state.burst_ts_ms <= 450 then
            term_state.burst_count = term_state.burst_count + 1
          else
            term_state.burst_count = 1
          end
          term_state.burst_ts_ms = now
          if term_state.busy or multiline or term_state.burst_count >= 3 then
            set_busy(true)
            schedule_activity_idle(buf)
          end
        end
      end
      if not is_win_open() then
        return
      end
      if snap_pending or not term_state.follow then
        return
      end
      if can_auto_snap() then
        schedule_snap_to_bottom()
      end
    end,
  })
end

local function apply_win_opts(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].winfixwidth = true
  pcall(vim.api.nvim_win_resize, win, drawer_width(), -1, { anchor = "right" })
end

local function open_right_split(buf, enter)
  local prev_win = vim.api.nvim_get_current_win()
  vim.cmd("botright vsplit")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  apply_win_opts(win)
  term_state.win = win
  if enter == false and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
  return win
end

local function start_term_in_buf(buf, cmd, cwd)
  local job_opts = {
    cwd = cwd,
    on_exit = function(ev_id)
      if ev_id == term_state.job_id then
        term_state.job_id = nil
        vim.schedule(function()
          stop_activity_timers()
          if not is_win_open() and is_buf_valid() and buf == term_state.buf then
            local sig = buf_content_sig(term_state.buf)
            if sig ~= "" and sig ~= term_state.hidden_sig then
              term_state.unread_reply = true
              notify_statusline()
            end
          end
        end)
      end
    end,
  }
  job_opts.term = true
  return vim.fn.jobstart(cmd, job_opts)
end

function M._leave_to_left()
  term_state.in_term_mode = false
  if is_buf_valid() then
    record_input_anchor(term_state.buf)
  end
  term_state.follow = true
  snap_to_bottom()
  pcall(vim.cmd, "wincmd h")
end

function M.hide()
  if is_buf_valid() then
    term_state.hidden_sig = buf_content_sig(term_state.buf)
  end
  if not term_state.busy then
    stop_notify_timer()
  end
  local win = resolve_term_win()
  if win then
    pcall(vim.api.nvim_win_close, win, true)
  end
  term_state.win = nil
end

function M.stop(opts)
  opts = opts or {}
  local jid = term_state.job_id
  term_state.job_id = nil
  stop_activity_timers()
  clear_unread_reply()
  if term_state.snap_timer and not term_state.snap_timer:is_closing() then
    term_state.snap_timer:stop()
    term_state.snap_timer:close()
  end
  term_state.snap_timer = nil
  snap_pending = false
  if jid and jid > 0 then
    if opts.force then
      local ok, pid = pcall(vim.fn.jobpid, jid)
      if ok and pid and pid > 0 then
        if not platform.is_win then
          pcall(vim.uv.kill, -pid, "sigkill")
        end
        pcall(vim.uv.kill, pid, "sigkill")
      end
      pcall(vim.fn.jobstop, jid)
    else
      pcall(vim.fn.jobstop, jid)
      pcall(vim.fn.jobwait, { jid }, 250)
    end
  end
  M.hide()
  if is_buf_valid() then
    pcall(vim.api.nvim_buf_delete, term_state.buf, { force = true })
  end
  term_state.buf = nil
  term_state.conv_id = nil
  term_state.cwd = nil
end

function M.open(opts)
  opts = opts or {}
  local enter = opts.enter ~= false
  local want_conv = (type(opts.conv_id) == "string" and vim.trim(opts.conv_id) ~= "") and vim.trim(opts.conv_id) or nil
  local need_restart = opts.force_restart == true
    or (want_conv ~= nil and want_conv ~= term_state.conv_id)
    or not is_job_alive()
    or not is_buf_valid()

  if not need_restart then
    clear_unread_reply()
    local cur_win = resolve_term_win()
    if cur_win then
      if enter then
        vim.api.nvim_set_current_win(cur_win)
        if #vim.api.nvim_list_uis() > 0 then
          pcall(vim.cmd, "startinsert")
        end
      end
    else
      open_right_split(term_state.buf, enter)
      if term_state.follow ~= false then
        snap_to_bottom()
      end
      if enter and #vim.api.nvim_list_uis() > 0 then
        pcall(vim.cmd, "startinsert")
      end
    end
    return term_state.buf, term_state.win
  end

  clear_unread_reply()

  local raw_base = get_base_cmd()
  if vim.fn.executable(raw_base[1]) == 0 then
    vim.notify("[InkstoneDev] Executable not found: " .. tostring(raw_base[1]), vim.log.levels.WARN)
    return nil, nil
  end

  if is_job_alive() then
    pcall(vim.fn.jobstop, term_state.job_id)
    pcall(vim.fn.jobwait, { term_state.job_id }, 200)
    term_state.job_id = nil
  end
  local old_buf = term_state.buf

  local cwd = opts.cwd or default_cwd()
  local cmd = build_launch_cmd({
    conv_id = want_conv,
    mode = opts.mode,
    pass_flags = opts.pass_flags,
  })
  local buf = vim.api.nvim_create_buf(false, true)
  term_state.follow = true
  term_state.in_term_mode = false
  term_state.anchor_offset = 0
  term_state.anchor_col = 0
  term_state.anchor_lnum = nil
  term_state.last_topline = 1

  local prev_win = vim.api.nvim_get_current_win()
  local win
  if is_win_open() then
    win = term_state.win
    vim.api.nvim_win_set_buf(win, buf)
    apply_win_opts(win)
    if enter then
      vim.api.nvim_set_current_win(win)
    end
  else
    win = open_right_split(buf, true)
  end

  local jid = start_term_in_buf(buf, cmd, cwd)
  if not jid or jid <= 0 then
    vim.notify("[InkstoneDev] Failed to start command: " .. table.concat(cmd, " "), vim.log.levels.ERROR)
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    return nil, nil
  end

  term_state.buf = buf
  term_state.win = win
  term_state.job_id = jid
  term_state.conv_id = want_conv
  term_state.cwd = cwd
  setup_term_buf(buf)

  if old_buf and old_buf ~= buf and vim.api.nvim_buf_is_valid(old_buf) then
    pcall(vim.api.nvim_buf_delete, old_buf, { force = true })
  end

  if enter then
    if #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
  elseif vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
  return buf, win
end

function M.toggle(opts)
  if is_win_open() and vim.api.nvim_get_current_win() == term_state.win then
    M.hide()
    return
  end
  M.open(opts)
end

function M.send_text(text, opts)
  opts = opts or {}
  if type(text) ~= "string" or text == "" then
    return false
  end
  if not is_job_alive() or not is_win_open() then
    M.open({ enter = opts.enter ~= false })
  end
  if not is_job_alive() then
    return false
  end
  local payload = opts.no_newline and text or (text .. "\n")
  local ok, sent = pcall(vim.fn.chansend, term_state.job_id, payload)
  if ok and sent and sent > 0 then
    if not opts.no_newline then
      set_busy(true)
      schedule_activity_idle(term_state.buf)
    end
    if opts.enter ~= false and is_win_open() then
      vim.api.nvim_set_current_win(term_state.win)
      if #vim.api.nvim_list_uis() > 0 then
        pcall(vim.cmd, "startinsert")
      end
    end
    return true
  end
  return false
end

function M.send_selection(use_visual, extra_text)
  local bufnr = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  local cwd = term_state.cwd or default_cwd()
  local ref = ""
  if path ~= "" then
    local rel = platform.relative_to(path, cwd) or vim.fn.fnamemodify(path, ":t")
    local s, e
    if use_visual then
      local l1 = vim.fn.line("'<")
      local l2 = vim.fn.line("'>")
      s, e = math.min(l1, l2), math.max(l1, l2)
    else
      local cur = vim.api.nvim_win_get_cursor(0)[1]
      s, e = cur, cur
    end
    ref = string.format("@%s:L%d-L%d ", rel, s, e)
  end
  local msg = ref .. (extra_text or "")
  if vim.trim(msg) == "" then
    return false
  end
  return M.send_text(msg, { no_newline = extra_text == nil or extra_text == "" })
end

function M.send_feedback_item(entry)
  if type(entry) ~= "table" or type(entry.item) ~= "table" then
    return false
  end
  local it = entry.item
  local parts = {}
  if entry.kind == "insight" then
    parts[#parts + 1] = string.format(
      "请处理 nvim/FEEDBACK.md 中的 %s #%s [%s] `%s`: %s",
      it.kind or "item", tostring(it.id or "?"), it.priority or "P1", it.module or "core", it.title or ""
    )
    if it.detail and it.detail ~= "" then
      parts[#parts + 1] = "原因分析: " .. it.detail
    end
    if it.suggestion and it.suggestion ~= "" then
      parts[#parts + 1] = "建议方案: " .. it.suggestion
    end
  else
    parts[#parts + 1] = string.format(
      "请处理 nvim/FEEDBACK.md 中的体验笔记 #%s: %s",
      tostring(it.id or "?"), it.text or ""
    )
  end
  parts[#parts + 1] = "完成后请直接更新 nvim/FEEDBACK.md 中对应条目的状态为 [x]，并提醒我执行 :InkstoneReload。"
  return M.send_text(table.concat(parts, "\n"))
end

local UUID_PAT = "(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x)"

function M._parse_conversations_output(output)
  local items = {}
  local seen = {}
  for raw in tostring(output or ""):gmatch("[^\r\n]+") do
    local line = vim.trim(raw)
    local id = line:match(UUID_PAT)
    if id and not seen[id] then
      seen[id] = true
      local label = vim.trim(line:gsub(id:gsub("%-", "%%-"), "", 1))
      items[#items + 1] = {
        id = id,
        label = label ~= "" and label or id,
        display = string.format("%s  %s", id:sub(1, 8), label ~= "" and label or id),
      }
    end
  end
  return items
end

function M.pick_session()
  local ok_picker, picker = pcall(require, "inkstone.plugins.picker")
  if not ok_picker then
    return
  end

  local function show(found)
    local items = {
      { display = "[Continue] Resume latest conversation (-c)", mode = "continue", conv_id = nil },
      { display = "[New] Start a fresh agy conversation", mode = "new", conv_id = nil },
    }
    for _, c in ipairs(found or {}) do
      items[#items + 1] = {
        display = "[Resume] " .. c.display,
        mode = "resume",
        conv_id = c.id,
      }
    end
    picker.open({
      title = "Inkstone Dev Sessions (agy)",
      items = items,
      on_choice = function(choice)
        if not choice then
          return
        end
        M.open({
          mode = choice.mode,
          conv_id = choice.conv_id,
          force_restart = true,
          enter = true,
        })
      end,
    })
  end

  local raw_base = get_base_cmd()
  if vim.fn.executable(raw_base[1]) == 0 or not is_agy_binary(raw_base[1]) then
    show({})
    return
  end
  vim.system(
    platform.resolve_cmd({ raw_base[1], "conversations", "list", "--sort", "age", "--limit", "30" }),
    { text = true },
    function(res)
      local parsed = (res.code == 0 and res.stdout) and M._parse_conversations_output(res.stdout) or {}
      vim.schedule(function()
        show(parsed)
      end)
    end
  )
end

function M.statusline_hints(mode)
  local label = "InkstoneDev"
  if term_state.conv_id and term_state.conv_id ~= "" then
    label = label .. "(" .. term_state.conv_id:sub(1, 8) .. ")"
  end
  local is_term = type(mode) == "string" and mode:sub(1, 1) == "t"
  local hints
  if is_term then
    hints = {
      { "<C-p>/<C-n>", "历史" },
      { "<C-h>", "回代码" },
      { "<M-q>", "隐藏" },
      { "<C-\\><C-n>", "滚屏" },
    }
  else
    hints = {
      { "i", "输入" },
      { "<C-h>", "回代码" },
      { "q/<M-q>", "隐藏" },
    }
  end
  if vim.o.columns >= 90 then
    hints[#hints + 1] = { ":InkstoneReload", "热重载" }
  end
  return { label = label, hints = hints }
end

function M.setup()
  -- Re-attach buffer keymaps and follow hooks when hot-reloading over a live drawer.
  if is_buf_valid() then
    resolve_term_win()
    setup_term_buf(term_state.buf)
  end

  local group = vim.api.nvim_create_augroup("InkstoneAgentTerm", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      M.stop({ force = true })
    end,
  })

  -- Command-only interface (no global <leader> bindings per user preference).
  vim.api.nvim_create_user_command("InkstoneDev", function(args)
    local raw = vim.trim(args.args or "")
    if raw == "" then
      if args.bang then
        M.open({ force_restart = true })
      else
        M.toggle()
      end
      return
    end
    local sub, rest = raw:match("^(%S+)%s*(.*)$")
    rest = vim.trim(rest or "")
    if sub == "new" then
      M.open({ mode = "new", force_restart = true })
    elseif sub == "sessions" then
      M.pick_session()
    elseif sub == "send" then
      if rest ~= "" then
        if args.range > 0 then
          local ref = string.format(
            "@%s:L%d-L%d ",
            platform.relative_to(vim.api.nvim_buf_get_name(0), term_state.cwd or default_cwd())
              or vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t"),
            args.line1,
            args.line2
          )
          M.send_text(ref .. rest)
        else
          M.send_text(rest)
        end
      else
        M.send_selection(args.range > 0)
      end
    else
      M.open({ conv_id = sub, mode = "resume", force_restart = args.bang or (sub ~= term_state.conv_id) })
    end
  end, {
    bang = true,
    range = true,
    nargs = "*",
    complete = function(arg_lead, cmd_line)
      local words = vim.split(vim.trim(cmd_line), "%s+", { trimempty = true })
      if #words <= 1 or (#words == 2 and arg_lead ~= "") then
        return vim.tbl_filter(function(s)
          return s:sub(1, #arg_lead) == arg_lead
        end, { "new", "sessions", "send" })
      end
      return {}
    end,
    desc = "Embedded agy dev drawer (:InkstoneDev [new|sessions|send|<conv-id>])",
  })
end

function M.is_busy()
  return term_state.busy == true and is_job_alive()
end

function M.has_unread_reply()
  return term_state.unread_reply == true and not is_win_open()
end

function M.clear_unread_reply()
  clear_unread_reply()
end

M._state = function()
  return {
    buf = is_buf_valid() and term_state.buf or nil,
    win = is_win_open() and term_state.win or nil,
    job_id = is_job_alive() and term_state.job_id or nil,
    conv_id = term_state.conv_id,
    cwd = term_state.cwd,
    follow = term_state.follow,
    busy = M.is_busy(),
    unread_reply = M.has_unread_reply(),
  }
end
M._build_launch_cmd = build_launch_cmd

return M
