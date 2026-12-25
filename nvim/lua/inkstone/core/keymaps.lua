local map = vim.keymap.set
local M = {}

-- Preserved Vim muscle memory.
map("i", "jk", "<Esc>", { desc = "Exit insert mode" })

-- Avoid freezing Neovim on Windows terminal <C-z>.
if vim.fn.has("win32") == 1 then
  for _, mode in ipairs({ "n", "i", "v", "s", "x", "c", "o" }) do
    map(mode, "<C-z>", "<Nop>", { desc = "Disable suspend on Windows" })
  end
end

-- Clear search highlight with <Esc>.
map("n", "<Esc>", "<cmd>nohlsearch<CR>", { desc = "Clear search highlight" })

-- Window navigation & resize.
map("n", "<C-h>", "<C-w>h", { desc = "Focus left window" })
map("n", "<C-j>", "<C-w>j", { desc = "Focus lower window" })
map("n", "<C-k>", "<C-w>k", { desc = "Focus upper window" })
map("n", "<C-l>", "<C-w>l", { desc = "Focus right window" })

map("n", "<A-Up>", "<cmd>resize +2<CR>", { desc = "Increase window height" })
map("n", "<A-Down>", "<cmd>resize -2<CR>", { desc = "Decrease window height" })
-- Width resize: when a terminal split (e.g. :InkstoneDev agy TUI) is visible, every
-- `vertical resize` sends SIGWINCH and forces a full TUI re-render. Coalesce rapid
-- <A-Left>/<A-Right> presses behind a floating guide and apply ONE resize on idle.
local prev_rs = _G._inkstone_resize_state
if prev_rs then
  if prev_rs.timer and not prev_rs.timer:is_closing() then
    prev_rs.timer:stop()
    prev_rs.timer:close()
  end
  if prev_rs.guide_win and vim.api.nvim_win_is_valid(prev_rs.guide_win) then
    pcall(vim.api.nvim_win_close, prev_rs.guide_win, true)
  end
end
local rs = { win = nil, base_w = 0, delta = 0, timer = nil, guide_buf = nil, guide_win = nil }
_G._inkstone_resize_state = rs

local function has_visible_terminal_win()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local cfg = vim.api.nvim_win_get_config(w)
    if cfg.relative == "" and vim.bo[vim.api.nvim_win_get_buf(w)].buftype == "terminal" then
      return true
    end
  end
  return false
end

local function close_guide()
  if rs.guide_win and vim.api.nvim_win_is_valid(rs.guide_win) then
    pcall(vim.api.nvim_win_close, rs.guide_win, true)
  end
  rs.guide_win = nil
end

function M.flush_resize()
  if rs.timer then
    rs.timer:stop()
  end
  close_guide()
  local win, target, delta = rs.win, rs.base_w + rs.delta, rs.delta
  rs.win, rs.base_w, rs.delta = nil, 0, 0
  if win and delta ~= 0 and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_resize, win, target, -1)
    pcall(vim.api.nvim_echo, { { "" } }, false, {})
  end
end

local function draw_guide(win)
  local pos = vim.api.nvim_win_get_position(win)
  local h = vim.api.nvim_win_get_height(win)
  local cols = vim.o.columns
  local guide_col
  if pos[2] + rs.base_w < cols then
    guide_col = math.max(pos[2] + 1, math.min(cols - 2, pos[2] + rs.base_w + rs.delta))
  else
    guide_col = math.max(1, math.min(cols - 2, pos[2] - 1 - rs.delta))
  end
  if not (rs.guide_buf and vim.api.nvim_buf_is_valid(rs.guide_buf)) then
    rs.guide_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[rs.guide_buf].bufhidden = "hide"
    vim.b[rs.guide_buf].inkstone_no_scrollbar = true
  end
  local bar = {}
  for i = 1, h do
    bar[i] = "┃"
  end
  vim.api.nvim_buf_set_lines(rs.guide_buf, 0, -1, false, bar)
  local cfg = {
    relative = "editor",
    row = pos[1],
    col = guide_col,
    width = 1,
    height = h,
    style = "minimal",
    border = "none",
    focusable = false,
    zindex = 200,
  }
  if rs.guide_win and vim.api.nvim_win_is_valid(rs.guide_win) then
    pcall(vim.api.nvim_win_set_config, rs.guide_win, cfg)
  else
    cfg.noautocmd = true
    rs.guide_win = vim.api.nvim_open_win(rs.guide_buf, false, cfg)
    vim.wo[rs.guide_win].winhighlight = "NormalFloat:WarningMsg"
  end
end

---@param step integer  negative shrinks, positive grows (columns)
function M.resize_width(step)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return
  end
  if not has_visible_terminal_win() then
    M.flush_resize()
    vim.cmd("vertical resize " .. (step > 0 and ("+" .. step) or tostring(step)))
    return
  end
  local pos = vim.api.nvim_win_get_position(win)
  local cur_w = vim.api.nvim_win_get_width(win)
  if pos[2] == 0 and pos[2] + cur_w >= vim.o.columns then
    return
  end
  if rs.win ~= win then
    M.flush_resize()
    rs.win, rs.base_w, rs.delta = win, cur_w, 0
  end
  local min_w = math.max(10, vim.o.winminwidth)
  local max_w = math.max(min_w, vim.o.columns - min_w - 1)
  local target = math.max(min_w, math.min(max_w, rs.base_w + rs.delta + step))
  rs.delta = target - rs.base_w
  draw_guide(win)
  pcall(vim.api.nvim_echo, {
    { string.format("[Resize] 宽度 %d -> %d (%+d)", rs.base_w, target, rs.delta), "WarningMsg" },
  }, false, {})
  if not rs.timer or rs.timer:is_closing() then
    rs.timer = vim.uv.new_timer()
  end
  rs.timer:stop()
  rs.timer:start(tonumber(vim.g.inkstone_resize_debounce_ms) or 160, 0, vim.schedule_wrap(M.flush_resize))
end

local rgrp = vim.api.nvim_create_augroup("InkstoneResize", { clear = true })
vim.api.nvim_create_autocmd({ "WinLeave", "TabLeave" }, {
  group = rgrp,
  callback = function()
    if rs.win then
      M.flush_resize()
    end
  end,
})
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = rgrp,
  callback = function()
    close_guide()
    if rs.timer and not rs.timer:is_closing() then
      rs.timer:stop()
      rs.timer:close()
    end
  end,
})

map("n", "<A-Left>", function() M.resize_width(-2) end, { desc = "Decrease window width" })
map("n", "<A-Right>", function() M.resize_width(2) end, { desc = "Increase window width" })

-- Buffers.
map("n", "<leader>bn", "<cmd>bnext<CR>", { desc = "Next buffer" })
map("n", "<leader>bp", "<cmd>bprevious<CR>", { desc = "Previous buffer" })
map("n", "<leader>bd", "<cmd>bdelete<CR>", { desc = "Delete buffer" })

-- Toggle quickfix window.
map("n", "<leader>q", function()
  for _, win in ipairs(vim.fn.getwininfo()) do
    if win.quickfix == 1 then
      vim.cmd.cclose()
      return
    end
  end
  vim.cmd.copen()
end, { desc = "Toggle quickfix list" })

-- Quality of life.
map("v", "<", "<gv", { desc = "Indent left and keep selection" })
map("v", ">", ">gv", { desc = "Indent right and keep selection" })
map("n", "J", "mzJ`z", { desc = "Join lines keeping cursor position" })
map("n", "n", "nzzzv", { desc = "Next search result centered" })
map("n", "N", "Nzzzv", { desc = "Previous search result centered" })
-- Jump navigation: pure Lua callback avoids compound <Cmd> E1255 errors (#64),
-- prefixing count1 prevents Ex from stripping <C-i> ASCII 9 whitespace (#125),
-- and skipping `zz` in terminal buffers keeps full-screen :InkstoneDev bottom-anchored (#54).
local function jump_and_center(key)
  local term = vim.api.nvim_replace_termcodes(key, true, false, true)
  pcall(vim.cmd.normal, { args = { tostring(vim.v.count1) .. term }, bang = true })
  if vim.bo.buftype ~= "terminal" then
    pcall(vim.cmd.normal, { args = { "zz" }, bang = true })
  end
end
map("n", "<C-o>", function() jump_and_center("<C-o>") end, { silent = true, desc = "Jump back and center (skip terminal)" })
map("n", "<C-i>", function() jump_and_center("<C-i>") end, { silent = true, desc = "Jump forward and center (skip terminal)" })
map("n", "<C-t>", function() jump_and_center("<C-t>") end, { silent = true, desc = "Pop tag stack and center (skip terminal)" })

-- Swallow unmatched rapid <leader> (<Space>) chords so typos never fall through
-- into destructive Normal/Insert commands (valid mappings still match natively).
local VALID_LEADER_PREFIXES = {
  a = true, b = true, c = true, d = true, f = true,
  g = true, l = true, n = true, r = true, s = true, t = true,
}

local UNMATCHED_LEADER_HINTS = {
  ["<Space>ng"] = "<leader>fn 搜笔记 / <leader>fg 全文搜索 / <leader>nS Org同步 / <leader>gg Git状态",
  ["<Space>ns"] = "<leader>ns 仅在 Markdown/Org 文档内设置 @sched（全局同步请用 <leader>nS）",
  ["<Space>nr"] = "<leader>nw 生成 AI 周报 (:Org report)",
  ["<Space>ad"] = "<leader>aD 审查 Git Diff / <leader>d 查看行诊断",
  ["<Space>n|"] = "表格内直接按 <Tab> 格式化并跳格",
  ["<Space>ag"] = ":InkstoneDev 打开开发抽屉 / <leader>ac AI对话 / <leader>gg Git状态",
  ["<Space>ao"] = "<leader>al AI建议列表 / <leader>o 符号大纲",
  ["<Space>ni"] = "<leader>ni 仅在 Markdown/Org 文档内有效（退出计时用全局 <leader>no）",
  ["<Space>nU"] = "<leader>nU 仅在 Markdown/Org 文档内有效",
  ["<Space>nu"] = "<leader>nU 撤销最近归档（区分大小写，仅 Markdown/Org 内有效）",
  ["<Space>？"] = "检测到全角问号，请切换英文输入法后按 <leader>? 查看帮助",
  ["<Space>："] = "检测到全角冒号，请切换英文输入法后按 <leader>: 打开命令面板",
}

function M._leader_hint(chord)
  if type(chord) ~= "string" then
    return nil
  end
  local exact = UNMATCHED_LEADER_HINTS[chord]
  if exact then
    return exact
  end
  -- Dynamic case-flip fallback for mistyped uppercase/lowercase leader chords (#63).
  local suffix = chord:match("^<Space>(.+)$")
  if suffix and #suffix >= 1 then
    local last = suffix:sub(-1)
    if last:match("%a") then
      local flipped_last = last == last:lower() and last:upper() or last:lower()
      local flipped_suffix = suffix:sub(1, -2) .. flipped_last
      local leader = vim.g.mapleader or "\\"
      local raw_flipped = leader .. flipped_suffix
      local info = vim.fn.maparg(raw_flipped, "n", false, true)
      if type(info) ~= "table" or info.lhs == nil or info.lhs == "" then
        info = vim.fn.maparg("<Space>" .. flipped_suffix, "n", false, true)
      end
      if type(info) == "table" and info.lhs and info.lhs ~= "" then
        local desc = (info.desc and info.desc ~= "") and ("（" .. info.desc .. "，区分大小写）") or "（区分大小写）"
        return "<leader>" .. flipped_suffix .. desc
      end
    end
  end
  for _, fw in ipairs({ "？", "：", "｜", "，", "。", "；" }) do
    if chord:find(fw, 1, true) then
      return "检测到中文全角标点，请切换英文输入法后重试"
    end
  end
  return nil
end

local function is_leader_chord_mapped(chord)
  if vim.fn.maparg(chord, "n") ~= "" then
    return true
  end
  local leader = vim.g.mapleader or "\\"
  local raw = chord:gsub("^<Space>", leader)
  if raw ~= chord and vim.fn.maparg(raw, "n") ~= "" then
    return true
  end
  return false
end

function M._classify_leader_chord(parts)
  if type(parts) ~= "table" or #parts == 0 then
    return "empty", ""
  end
  local chord = "<Space>" .. table.concat(parts, "")
  if is_leader_chord_mapped(chord) then
    return "mapped", chord
  end
  if #parts == 1 and (VALID_LEADER_PREFIXES[parts[1]] or parts[1] == "<Space>") then
    return "prefix", chord
  end
  return "unmatched", chord
end

local function on_leader_unmatched()
  local function is_ignored_key(ch)
    if ch == "" or ch == "\27" or ch == "\3" then
      return true
    end
    local kt = vim.fn.keytrans(ch)
    return kt:match("^<Focus") ~= nil or kt == "<Ignore>"
  end

  local parts = {}
  for _ = 1, 16 do
    local peek = vim.fn.getchar(1)
    if peek == 0 or peek == false or peek == "" then
      break
    end
    local ch = vim.fn.getcharstr(0)
    if is_ignored_key(ch) then
      break
    end
    parts[#parts + 1] = vim.fn.keytrans(ch)
  end

  -- When the 1st trailing key wasn't a mapping prefix, briefly absorb one rapid
  -- follow-up key in interactive sessions (e.g. fast `<Space>za` / `<Space>ki`).
  if #vim.api.nvim_list_uis() > 0 and #parts == 1 then
    local got_more = vim.wait(120, function()
      local peek = vim.fn.getchar(1)
      return peek ~= 0 and peek ~= false and peek ~= ""
    end, 10)
    if got_more then
      local ch = vim.fn.getcharstr(0)
      if not is_ignored_key(ch) then
        parts[#parts + 1] = vim.fn.keytrans(ch)
      end
    end
  end

  if #parts > 0 then
    local kind, chord = M._classify_leader_chord(parts)
    if kind == "mapped" then
      local keys = vim.api.nvim_replace_termcodes(chord, true, false, true)
      vim.api.nvim_feedkeys(keys, "m", false)
      return
    end
    if kind == "prefix" then
      pcall(vim.api.nvim_echo, {
        { "[Leader] 前缀超时: " .. chord .. "（请连续按键）", "Comment" },
      }, false, {})
      return
    end
    pcall(function()
      require("inkstone.plugins.telemetry").record_unmatched_leader(chord)
    end)
    local hint = M._leader_hint(chord)
    if hint then
      pcall(vim.api.nvim_echo, {
        { "[Leader] 未匹配的快捷键: " .. chord .. "  → 试试: ", "WarningMsg" },
        { hint, "Comment" },
      }, false, {})
    else
      pcall(vim.api.nvim_echo, {
        { "[Leader] 未匹配的快捷键: " .. chord, "WarningMsg" },
      }, false, {})
    end
  end
end

map("n", "<Space>", on_leader_unmatched, { silent = true, desc = "Leader safe guard (swallow unmatched chords)" })

M._resize_state = function()
  return rs
end

return M
