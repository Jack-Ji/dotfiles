local function escape_stl(s)
  return (tostring(s or ""):gsub("%%", "%%%%"))
end
-- Native zero-dependency Lua statusline (replaces vim-airline).
-- Never spawns subprocesses inside render(); git branch is cached asynchronously.
local M = {}

local branch_cache = {}
local pending_dirs = {}

local mode_map = {
  n = { "NORMAL", "InkstoneStatusNormal" },
  no = { "O-PEND", "InkstoneStatusNormal" },
  v = { "VISUAL", "InkstoneStatusVisual" },
  V = { "V-LINE", "InkstoneStatusVisual" },
  ["\22"] = { "V-BLOCK", "InkstoneStatusVisual" },
  s = { "SELECT", "InkstoneStatusVisual" },
  S = { "S-LINE", "InkstoneStatusVisual" },
  ["\19"] = { "S-BLOCK", "InkstoneStatusVisual" },
  i = { "INSERT", "InkstoneStatusInsert" },
  ic = { "INSERT", "InkstoneStatusInsert" },
  R = { "REPLACE", "InkstoneStatusReplace" },
  Rv = { "V-REPL", "InkstoneStatusReplace" },
  c = { "COMMAND", "InkstoneStatusCommand" },
  cv = { "EX", "InkstoneStatusCommand" },
  r = { "PROMPT", "InkstoneStatusCommand" },
  rm = { "MORE", "InkstoneStatusCommand" },
  t = { "TERM", "InkstoneStatusTerminal" },
}

local function buf_dir(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name ~= "" then
    return vim.fn.fnamemodify(name, ":p:h")
  end
  return vim.fn.getcwd()
end

local function refresh_branch(bufnr)
  if vim.fn.executable("git") == 0 then
    return
  end
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local dir = buf_dir(bufnr)
  if dir == "" or pending_dirs[dir] then
    return
  end
  pending_dirs[dir] = true
  vim.system(
    { "git", "-C", dir, "symbolic-ref", "--short", "HEAD" },
    { text = true },
    function(res)
      if res.code == 0 then
        local b = vim.trim(res.stdout or "")
        branch_cache[dir] = b ~= "" and b or nil
        pending_dirs[dir] = nil
        vim.schedule(function()
          vim.cmd("redrawstatus")
        end)
        return
      end
      -- Detached HEAD fallback
      vim.system(
        { "git", "-C", dir, "rev-parse", "--short", "HEAD" },
        { text = true },
        function(res2)
          pending_dirs[dir] = nil
          if res2.code == 0 then
            local sha = vim.trim(res2.stdout or "")
            branch_cache[dir] = sha ~= "" and ("@" .. sha) or nil
          else
            branch_cache[dir] = false
          end
          vim.schedule(function()
            vim.cmd("redrawstatus")
          end)
        end
      )
    end
  )
end

local function git_segment(bufnr)
  local dir = buf_dir(bufnr)
  local branch = branch_cache[dir]
  if not branch then
    return ""
  end
  local parts = { " git:" .. escape_stl(branch) }
  local ok, git_mod = pcall(require, "inkstone.plugins.git")
  if ok and type(git_mod.status_summary) == "function" then
    local sum = git_mod.status_summary(bufnr)
    if sum then
      local diff = {}
      if sum.added > 0 then diff[#diff + 1] = "+" .. sum.added end
      if sum.changed > 0 then diff[#diff + 1] = "~" .. sum.changed end
      if sum.removed > 0 then diff[#diff + 1] = "-" .. sum.removed end
      if #diff > 0 then
        parts[#parts + 1] = " " .. table.concat(diff, " ")
      end
    end
  end
  return "%#InkstoneStatusSection#" .. table.concat(parts) .. " %#StatusLine#"
end

local function file_segment(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local display
  if name == "" then
    display = "[No Name]"
  else
    display = vim.fn.fnamemodify(name, ":.")
    if display == "" then
      display = name
    end
  end
  -- Escape statusline '%' characters in paths.
  display = display:gsub("%%", "%%%%")
  local flags = {}
  if vim.bo[bufnr].modified then
    flags[#flags + 1] = "[+]"
  end
  if vim.bo[bufnr].readonly or not vim.bo[bufnr].modifiable then
    flags[#flags + 1] = "[RO]"
  end
  local flag_str = #flags > 0 and (" " .. table.concat(flags, "")) or ""
  return "%#StatusLine# " .. display .. flag_str .. " "
end

local function diagnostics_segment(bufnr)
  local counts = vim.diagnostic.count(bufnr)
  local items = {}
  local e = counts[vim.diagnostic.severity.ERROR] or 0
  local w = counts[vim.diagnostic.severity.WARN] or 0
  local i = counts[vim.diagnostic.severity.INFO] or 0
  local h = counts[vim.diagnostic.severity.HINT] or 0
  if e > 0 then items[#items + 1] = "%#DiagnosticError#E:" .. e end
  if w > 0 then items[#items + 1] = "%#DiagnosticWarn#W:" .. w end
  if i > 0 then items[#items + 1] = "%#DiagnosticInfo#I:" .. i end
  if h > 0 then items[#items + 1] = "%#DiagnosticHint#H:" .. h end
  if #items == 0 then
    return ""
  end
  return " " .. table.concat(items, " ") .. "%#StatusLine# "
end

local function kaiju_segment()
  local kaiju = package.loaded["inkstone.plugins.kaiju"]
  local state = kaiju and kaiju.status_badge and kaiju.status_badge()
  if not state then return "" end
  local hl = state == "online" and "InkstoneKaijuOnline"
    or (state == "error" or state == "mismatch") and "InkstoneKaijuError"
    or state == "checking" and "InkstoneStatusKey" or "InkstoneStatusMuted"
  return "%#" .. hl .. "#" .. escape_stl(" Kaiju:" .. state .. " ") .. "%#StatusLine#"
end

local function lsp_segment(bufnr)
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  if #clients == 0 then
    return ""
  end
  local names = {}
  for _, c in ipairs(clients) do
    names[#names + 1] = escape_stl(c.name)
  end
  return "%#InkstoneStatusMuted# LSP:" .. table.concat(names, ",") .. " %#StatusLine#"
end

local function org_segment(bufnr)
  local ok, org = pcall(require, "inkstone.plugins.org")
  if not ok or type(org.status_badge) ~= "function" then
    return ""
  end
  local badge = org.status_badge(bufnr)
  if not badge then
    return ""
  end
  return "%#" .. badge.hl .. "# " .. escape_stl(badge.text) .. " %#StatusLine#"
end

local platform = require("inkstone.core.platform")
local spinner_frames = (platform.is_win and not platform.supports_truecolor())
  and { "|", "/", "-", "\\" }
  or { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

-- Clean up any prior statusline spinner timer on :InkstoneReload.
if _G._inkstone_stl_spinner_timer and not _G._inkstone_stl_spinner_timer:is_closing() then
  pcall(function()
    _G._inkstone_stl_spinner_timer:stop()
    _G._inkstone_stl_spinner_timer:close()
  end)
end
_G._inkstone_stl_spinner_timer = nil

local spinner_idx = 1
local activity_timer = nil
local timer_mode = nil -- "spinner" | "blink" | nil
local notify_blink_on = true
local blink_ticks = 0

local function stop_activity_timer()
  if activity_timer and not activity_timer:is_closing() then
    pcall(function()
      activity_timer:stop()
      activity_timer:close()
    end)
  end
  activity_timer = nil
  timer_mode = nil
  notify_blink_on = true
  blink_ticks = 0
  _G._inkstone_stl_spinner_timer = nil
end

local function query_ai_activity()
  local at = package.loaded["inkstone.plugins.agent_term"]
  local ac = package.loaded["inkstone.plugins.ai_chat"]
  local ai_mod = package.loaded["inkstone.plugins.ai"]
  local org_mod = package.loaded["inkstone.plugins.org"]
  local osync = package.loaded["inkstone.plugins.org_sync"]
  local kaiju_mod = package.loaded["inkstone.plugins.kaiju"]
  local tel = package.loaded["inkstone.plugins.telemetry"]
  local dev_busy = type(at) == "table" and type(at.is_busy) == "function" and at.is_busy() == true
  local chat_busy = type(ac) == "table" and type(ac.is_busy) == "function" and ac.is_busy() == true
  local analyse_busy = (type(ai_mod) == "table" and type(ai_mod.is_analyse_busy) == "function" and ai_mod.is_analyse_busy() == true)
    or (type(org_mod) == "table" and type(org_mod.is_ai_busy) == "function" and org_mod.is_ai_busy() == true)
  local fb_busy = type(tel) == "table" and type(tel.is_analyzing) == "function" and tel.is_analyzing() == true
  local org_sync_busy = type(osync) == "table" and type(osync.is_syncing) == "function" and osync.is_syncing() == true
  local kaiju_sync_busy = type(kaiju_mod) == "table" and type(kaiju_mod.is_syncing) == "function" and kaiju_mod.is_syncing() == true
  local dev_unread = type(at) == "table" and type(at.has_unread_reply) == "function" and at.has_unread_reply() == true
  local chat_unread = type(ac) == "table" and type(ac.has_unread_reply) == "function" and ac.has_unread_reply() == true
  local tel_panel_open = type(tel) == "table" and type(tel.is_panel_open) == "function" and tel.is_panel_open() == true
  local open_bugs, open_imps = 0, 0
  local review_count = 0
  if not tel_panel_open then
    if type(tel) == "table" and type(tel.open_insight_counts) == "function" then
      local b, i = tel.open_insight_counts()
      open_bugs = tonumber(b) or 0
      open_imps = tonumber(i) or 0
    end
    review_count = (type(tel) == "table" and type(tel.pending_review_count) == "function")
      and (tonumber(tel.pending_review_count()) or 0) or 0
  end
  return {
    dev_busy = dev_busy,
    chat_busy = chat_busy,
    analyse_busy = analyse_busy,
    fb_busy = fb_busy,
    org_sync_busy = org_sync_busy,
    kaiju_sync_busy = kaiju_sync_busy,
    dev_unread = dev_unread,
    chat_unread = chat_unread,
    open_bugs = open_bugs,
    open_imps = open_imps,
    review_count = review_count,
  }
end

local function activity_has_spinner(q)
  return q.dev_busy or q.chat_busy or q.analyse_busy or q.fb_busy or q.org_sync_busy or q.kaiju_sync_busy
end

local function activity_has_blink(q)
  return (q.dev_unread and not q.dev_busy)
    or (q.chat_unread and not q.chat_busy)
    or (q.open_bugs > 0)
    or (q.open_imps > 0)
    or (q.review_count > 0)
end

function M.notify_activity_change()
  local q = query_ai_activity()
  local want_spinner = activity_has_spinner(q)
  local want_blink = (not want_spinner) and activity_has_blink(q)
  local blink_ms = math.max(40, tonumber(vim.g.inkstone_notify_blink_ms) or 600)

  if want_spinner then
    if timer_mode ~= "spinner" or not activity_timer or activity_timer:is_closing() then
      stop_activity_timer()
      timer_mode = "spinner"
      notify_blink_on = true
      blink_ticks = 0
      activity_timer = vim.uv.new_timer()
      _G._inkstone_stl_spinner_timer = activity_timer
      local ticks_per_blink = math.max(1, math.floor(blink_ms / 120))
      activity_timer:start(120, 120, vim.schedule_wrap(function()
        local cur = query_ai_activity()
        if not activity_has_spinner(cur) then
          M.notify_activity_change()
          return
        end
        spinner_idx = (spinner_idx % #spinner_frames) + 1
        if activity_has_blink(cur) then
          blink_ticks = blink_ticks + 1
          if blink_ticks >= ticks_per_blink then
            blink_ticks = 0
            notify_blink_on = not notify_blink_on
          end
        else
          blink_ticks = 0
          notify_blink_on = true
        end
        pcall(vim.cmd, "redrawstatus")
      end))
    end
  elseif want_blink then
    if timer_mode ~= "blink" or not activity_timer or activity_timer:is_closing() then
      stop_activity_timer()
      timer_mode = "blink"
      notify_blink_on = true
      activity_timer = vim.uv.new_timer()
      _G._inkstone_stl_spinner_timer = activity_timer
      activity_timer:start(blink_ms, blink_ms, vim.schedule_wrap(function()
        local cur = query_ai_activity()
        if activity_has_spinner(cur) or not activity_has_blink(cur) then
          M.notify_activity_change()
          return
        end
        notify_blink_on = not notify_blink_on
        pcall(vim.cmd, "redrawstatus")
      end))
    end
  else
    stop_activity_timer()
  end
  vim.schedule(function()
    pcall(vim.cmd, "redrawstatus")
  end)
end

local function ai_activity_pills()
  local q = query_ai_activity()
  local pills = {}
  if q.dev_busy then
    pills[#pills + 1] = { text = spinner_frames[spinner_idx] .. " Dev", hl = "InkstoneDevBusy" }
  end
  if q.chat_busy then
    local idx = ((spinner_idx + 2) % #spinner_frames) + 1
    pills[#pills + 1] = { text = spinner_frames[idx] .. " Chat", hl = "InkstoneChatBusy" }
  end
  if q.analyse_busy then
    local idx = ((spinner_idx + 5) % #spinner_frames) + 1
    pills[#pills + 1] = { text = spinner_frames[idx] .. " Analyse", hl = "InkstoneAnalyseBusy" }
  end
  if q.fb_busy then
    local idx = ((spinner_idx + 7) % #spinner_frames) + 1
    pills[#pills + 1] = { text = spinner_frames[idx] .. " Feedback", hl = "InkstoneFeedbackBusy" }
  end
  if q.org_sync_busy then
    local idx = ((spinner_idx + 4) % #spinner_frames) + 1
    pills[#pills + 1] = { text = spinner_frames[idx] .. " OrgSync", hl = "InkstoneOrgSyncBusy" }
  end
  if q.kaiju_sync_busy then
    local idx = ((spinner_idx + 6) % #spinner_frames) + 1
    pills[#pills + 1] = { text = spinner_frames[idx] .. " KaijuSync", hl = "InkstoneKaijuSyncBusy" }
  end
  local show_dev_u = q.dev_unread and not q.dev_busy
  local show_chat_u = q.chat_unread and not q.chat_busy
  local notify_hl = notify_blink_on and "InkstoneAiNotify" or "InkstoneAiNotifyDim"
  if show_dev_u and show_chat_u then
    pills[#pills + 1] = { text = "! Dev / Chat新回复", hl = notify_hl }
  elseif show_dev_u then
    pills[#pills + 1] = { text = "! Dev新回复", hl = notify_hl }
  elseif show_chat_u then
    pills[#pills + 1] = { text = "! Chat新回复", hl = notify_hl }
  end
  if q.open_bugs > 0 or q.open_imps > 0 then
    local open_hl = notify_blink_on and "InkstoneFeedbackOpenNotify" or "InkstoneFeedbackOpenNotifyDim"
    local txt
    if q.open_bugs > 0 and q.open_imps > 0 then
      txt = "! Bug:" .. tostring(q.open_bugs) .. " 改进:" .. tostring(q.open_imps)
    elseif q.open_bugs > 0 then
      txt = "! Bug:" .. tostring(q.open_bugs)
    else
      txt = "! 改进:" .. tostring(q.open_imps)
    end
    pills[#pills + 1] = { text = txt, hl = open_hl }
  end
  if q.review_count > 0 then
    local rev_hl = notify_blink_on and "InkstoneFeedbackReviewNotify" or "InkstoneFeedbackReviewNotifyDim"
    pills[#pills + 1] = { text = "? 待确认:" .. tostring(q.review_count), hl = rev_hl }
  end
  return pills
end

local function ai_activity_segment()
  local pills = ai_activity_pills()
  if #pills == 0 then
    return "", 0
  end
  local parts = {}
  local total_w = 0
  for i, p in ipairs(pills) do
    if i > 1 then
      parts[#parts + 1] = "%#StatusLine# "
      total_w = total_w + 1
    end
    parts[#parts + 1] = "%#" .. p.hl .. "# " .. p.text .. " %#StatusLine#"
    total_w = total_w + vim.fn.strdisplaywidth(p.text) + 2
  end
  return table.concat(parts, ""), total_w
end



local function ai_segment(bufnr)
  local ok, ai = pcall(require, "inkstone.plugins.ai")
  if not ok or type(ai.status_badge) ~= "function" then
    return ""
  end
  local badge = ai.status_badge(bufnr)
  if not badge then
    return ""
  end
  if type(badge.parts) == "table" and #badge.parts > 0 then
    local segs = {}
    for _, p in ipairs(badge.parts) do
      segs[#segs + 1] = "%#" .. p.hl .. "#" .. escape_stl(p.text)
    end
    return "%#" .. badge.parts[1].hl .. "# " .. table.concat(segs) .. " %#StatusLine#"
  end
  return "%#" .. badge.hl .. "# " .. escape_stl(badge.text) .. " %#StatusLine#"
end

local context_providers = {
  inkstone_agent_term = function(_, mode)
    local ok_at, agent_term = pcall(require, "inkstone.plugins.agent_term")
    if ok_at and type(agent_term.statusline_hints) == "function" then
      return agent_term.statusline_hints(mode)
    end
    return { label = "InkstoneDev", hints = { { "<C-h>", "回代码" }, { "<M-q>", "隐藏" } } }
  end,
  inkstone_explorer = {
    label = "Explorer",
    hints = {
      { "<CR>/l", "展开/打开" },
      { "-", "上级" },
      { "g<CR>", "进目录" },
      { "h", "收起" },
      { "v/s", "分屏" },
      { "a", "新建" },
      { "r", "重命名" },
      { "d", "删除" },
      { ".", "隐藏文件" },
      { "R", "刷新" },
      { "<C-l>", "回代码" },
      { "q", "关闭" },
    },
  },
  inkstone_dir = {
    label = "Dir",
    hints = {
      { "<CR>/l", "展开/打开" },
      { "g<CR>", "进目录" },
      { "-", "上级" },
      { "v/s", "分屏" },
      { "a", "新建" },
      { "r", "重命名" },
      { "d", "删除" },
      { ".", "隐藏" },
      { "R", "刷新" },
    },
  },
  inkstone_outline = {
    label = "Outline",
    hints = {
      { "<CR>", "跳转" },
      { "o", "预览" },
      { "<Space>", "折叠" },
      { "<C-h>", "回代码" },
      { "R", "刷新" },
      { "q", "关闭" },
    },
  },
  inkstone_git = {
    label = "Git",
    hints = {
      { "s", "暂存" },
      { "u", "取消暂存" },
      { "d", "差异" },
      { "c", "提交" },
      { "R", "刷新" },
      { "q", "关闭" },
    },
  },
  inkstone_blame = {
    label = "Blame",
    hints = {
      { "<C-f>/<C-b>", "翻页" },
      { "q", "关闭" },
    },
  },
  inkstone_ai_sessions = {
    label = "AI Sessions",
    hints = {
      { "<CR>", "切换" },
      { "r", "命名" },
      { "/", "搜索" },
      { "N", "新建" },
      { "f", "分叉" },
      { "L", "导入" },
      { "d/D", "删除" },
      { "q", "返回" },
    },
  },
  inkstone_ai_files = {
    label = "AI Files",
    hints = {
      { "<CR>", "跳转" },
      { "d", "移除" },
      { "q", "返回" },
    },
  },
  inkstone_ai_context = {
    label = "AI Context",
    hints = {
      { "<Space>/<CR>", "勾选" },
      { "A", "全选" },
      { "b/d/s/r/w/t/o", "快选" },
      { "C", "清空" },
      { "q", "返回" },
    },
  },
  inkstone_help = {
    label = "Help",
    hints = {
      { "<C-f>/<C-b>", "翻页" },
      { "q", "关闭" },
    },
  },
  qf = {
    label = "Quickfix",
    hints = {
      { "<CR>", "跳转" },
      { "q", "关闭" },
    },
  },
  help = {
    label = "Help",
    hints = {
      { "<C-]>", "跳转" },
      { "<C-o>", "返回" },
      { "<C-f>/<C-b>", "翻页" },
      { "q", "关闭" },
    },
  },
  man = {
    label = "Man",
    hints = {
      { "<C-f>/<C-b>", "翻页" },
      { "q", "关闭" },
    },
  },
  lspinfo = {
    label = "LSP Info",
    hints = {
      { "<C-f>/<C-b>", "翻页" },
      { "q", "关闭" },
    },
  },
}

--- Register a pure-memory contextual shortcut hint provider for a filetype.
---@param ft string
---@param provider table|function
function M.register_context(ft, provider)
  if type(ft) == "string" and ft ~= "" and (type(provider) == "table" or type(provider) == "function") then
    context_providers[ft] = provider
  end
end

local function esc_stl(str)
  return tostring(str or ""):gsub("%%", "%%%%")
end

local function resolve_context_spec(bufnr, mode)
  local bspec = vim.b[bufnr].inkstone_status_hints
  if type(bspec) == "function" then
    local ok, res = pcall(bspec, bufnr, mode)
    if ok and type(res) == "table" then
      return res
    end
  elseif type(bspec) == "table" then
    return bspec
  end
  local ft = vim.bo[bufnr].filetype
  local provider = ft ~= "" and context_providers[ft] or nil
  if type(provider) == "function" then
    local ok, res = pcall(provider, bufnr, mode)
    if ok and type(res) == "table" then
      return res
    end
  elseif type(provider) == "table" then
    return provider
  end
  return nil
end

local function render_context_statusline(info, spec, mode)
  local label = tostring(spec.label or "Inkstone")
  local label_hl = spec.hl or "InkstoneAiBadge"
  local lead = mode:sub(1, 1)
  local list
  if lead == "t" then
    list = spec.terminal or spec.hints
  elseif lead == "i" then
    list = spec.insert or spec.hints
  else
    list = spec.normal or spec.hints
  end

  local nseg, notify_w = ai_activity_segment()
  local avail = vim.o.columns - vim.fn.strdisplaywidth(info[1]) - vim.fn.strdisplaywidth(label) - notify_w - 14
  local used = 0
  local hint_parts = {}
  for _, h in ipairs(list or {}) do
    local key = tostring(h[1] or "")
    local desc = tostring(h[2] or "")
    local item_w = vim.fn.strdisplaywidth(key) + 1 + vim.fn.strdisplaywidth(desc)
    local sep_w = #hint_parts > 0 and 3 or 0
    if (#hint_parts == 0 and avail > 8) or (used + sep_w + item_w <= avail) then
      hint_parts[#hint_parts + 1] = "%#InkstoneStatusKey#" .. esc_stl(key) .. "%#InkstoneStatusMuted# " .. esc_stl(desc)
      used = used + sep_w + item_w
    else
      break
    end
  end

  local left = table.concat({
    "%#" .. info[2] .. "# " .. info[1] .. " ",
    "%#" .. label_hl .. "# " .. esc_stl(label) .. " %#StatusLine#",
    nseg,
  })
  local right_hints = #hint_parts > 0
    and (" " .. table.concat(hint_parts, "%#InkstoneStatusMuted# | ") .. " ")
    or ""
  local right = table.concat({
    right_hints,
    "%#" .. info[2] .. "# %p%% ",
  })
  return left .. "%=" .. right
end

local cmd_order = {
  "InkstoneDev",
  "InkstoneFeedback",
  "InkstoneNote",
  "InkstoneReload",
  "AI",
  "Org",
  "Lsp",
  "Kaiju",
  "Session",
  "Git",
}

local cmd_hints = {
  InkstoneDev = {
    category = "Inkstone 元命令",
    sig = ":InkstoneDev[!] [sub|<id>]",
    desc = "右侧保活 AI 开发抽屉（支持选区范围）",
    subcommands = {
      { "(空)", "开关/续聊", default = true },
      { "new", "新建会话" },
      { "send", "发文本或选区", usage = "send [text]" },
      { "<id>", "接管指定会话" },
      { "!", "强制重启" },
    },
  },
  InkstoneFeedback = {
    category = "Inkstone 元命令",
    sig = ":InkstoneFeedback[!] [sub]",
    desc = "体验反馈、AI 自诊与 FEEDBACK.md 面板",
    subcommands = {
      { "(空)", "打开反馈面板", default = true },
      { "analyze", "AI自我诊断" },
      { "clear", "清空遥测与笔记", usage = "clear (加!全清)" },
    },
  },
  InkstoneNote = {
    category = "Inkstone 元命令",
    sig = ":InkstoneNote [text]",
    desc = "快速记录体验痛点或改进想法",
    subcommands = {
      { "(空)", "弹窗输入笔记", default = true },
      { "[text]", "直接记录体验笔记" },
    },
  },
  InkstoneReload = {
    category = "Inkstone 元命令",
    sig = ":InkstoneReload [module]",
    desc = "热重载模块与主题（保活开发抽屉）",
    subcommands = {
      { "(空)", "热重载全部模块与主题", default = true },
      { "[module]", "重载指定模块" },
    },
  },
  AI = {
    category = "AI (ACP)",
    sig = ":AI[!] [sub] [args]",
    desc = "ACP 代码分析、多轮对话与模型管理",
    subcommands = {
      { "status", "状态与配额", default = true, key = "<leader>as" },
      { "clear", "清当前诊断", usage = "clear (加!清忽略指纹)", key = "<leader>ax" },
      { "cancel", "取消在途请求" },
      { "restart", "重启ACP" },
      { "model", "切换模型", usage = "model [query]", key = "<leader>am" },
      { "chat", "多轮对话", usage = "chat [question]", key = "<leader>ac" },
      { "review", "深度审查", usage = "review [focus]", key = "<leader>aA" },
      { "diff", "审查Git Diff", usage = "diff [focus]", key = "<leader>aD" },
    },
  },
  Org = {
    category = "Org 与写作",
    sig = ":Org [sub] [args]",
    desc = "任务仪表盘、捕获、日志、计时、周报与同步",
    subcommands = {
      { "agenda", "仪表盘", usage = "agenda [filter]", default = true, key = "<leader>na" },
      { "capture", "快速捕获", usage = "capture [text]", key = "<leader>nc" },
      { "journal", "工作日志", usage = "journal [±天]", key = "<leader>nj" },
      {
        "report",
        "AI周/日报",
        sub = {
          { "weekly", "生成周报", default = true, key = "<leader>nw" },
          { "daily", "生成日报" },
        },
      },
      {
        "clock",
        "任务计时",
        sub = {
          { "report", "耗时统计", default = true },
          { "in", "开始计时", key = "<leader>ni" },
          { "out", "结束计时", key = "<leader>no" },
        },
      },
      {
        "sync",
        "Git同步",
        sub = {
          { "(空)", "立即双向同步", default = true, key = "<leader>nS" },
          { "init", "初始化远端 [url]" },
          { "status", "同步状态" },
        },
      },
      { "help", "速查卡", key = "<leader>n?" },
    },
  },
  Lsp = {
    category = "开发、Git 与会话",
    sig = ":Lsp [sub]",
    desc = "查看或重启当前语言服务器",
    subcommands = {
      { "info", "客户端与服务状态", default = true },
      { "restart", "重启当前LSP" },
    },
  },
  Kaiju = {
    category = "开发、Git 与会话",
    sig = ":Kaiju [sub]",
    desc = "查看 Kaiju 工程、场景选择与构建操作",
    subcommands = {
      { "info", "查看编辑器 MCP 会话", default = true },
      { "selection", "查看 Stage 选中实体" },
      { "validate", "校验工程" },
      {
        "build",
        "构建工程（默认 debug）",
        usage = "build [debug|release]",
        sub = {
          { "debug", "构建调试版本", default = true },
          { "release", "构建发布版本" },
        },
      },
      {
        "play",
        "构建并运行（默认 debug）",
        usage = "play [debug|release]",
        sub = {
          { "debug", "构建并运行调试版本", default = true },
          { "release", "构建并运行发布版本" },
        },
      },
      { "playtest", "运行默认 Playtest" },
      { "sync", "同步 Kaiju 源码并检查接口" },
    },
  },
  Session = {
    category = "开发、Git 与会话",
    sig = ":Session [sub] [name]",
    desc = "保存、加载、恢复与删除工作区会话",
    subcommands = {
      { "load", "加载会话", usage = "load [name]", default = true, key = "<leader>sl" },
      { "save", "保存会话", usage = "save [name]", key = "<leader>ss" },
      { "restore", "恢复cwd会话", key = "<leader>sr" },
      { "delete", "删除会话", usage = "delete [name]", key = "<leader>sd" },
    },
  },
  Git = {
    category = "开发、Git 与会话",
    sig = ":Git [args...]",
    desc = "Git 状态面板或透传 git 子命令",
    subcommands = {
      { "(空)", "状态面板", default = true, key = "<leader>gg" },
      { "<args>", "执行git子命令" },
    },
  },
}

if (_G._inkstone_plugin_options or {}).kaiju == false then
  cmd_hints.Kaiju = nil
  cmd_order = vim.tbl_filter(function(name) return name ~= "Kaiju" end, cmd_order)
end

--- Register live subcommand hints for a `:` user command.
---@param name string
---@param spec table  { subcommands = { { name, desc, usage?, default?, sub? }, ... }, category?, sig?, desc? }
function M.register_command_hints(name, spec)
  if type(name) == "string" and name ~= "" and type(spec) == "table" and type(spec.subcommands) == "table" then
    cmd_hints[name] = spec
    if not vim.tbl_contains(cmd_order, name) then
      cmd_order[#cmd_order + 1] = name
    end
  end
end

--- Return a deep copy of registered command metadata & ordering (SSOT for Commands Cheat Sheet).
---@return table { order = string[], commands = table<string, table> }
function M.get_command_hints()
  return {
    order = vim.deepcopy(cmd_order),
    commands = vim.deepcopy(cmd_hints),
  }
end

local function cmd_entries_to_pairs(list)
  local out = {}
  for _, e in ipairs(list or {}) do
    local key = tostring(e[1] or "")
    if e.default == true then
      key = (key == "(空)") and "(默认)" or (key .. "(默认)")
    end
    out[#out + 1] = { key, e[2] }
  end
  return out
end

local function filter_cmd_prefix(list, prefix)
  local p = tostring(prefix or ""):lower()
  if p == "" then
    return list
  end
  local matched = {}
  for _, e in ipairs(list or {}) do
    local name = tostring(e[1] or "")
    local first = name:sub(1, 1)
    if first ~= "(" and first ~= "<" and first ~= "[" and first ~= "!" then
      if name:lower():sub(1, #p) == p then
        matched[#matched + 1] = e
      end
    end
  end
  return #matched > 0 and matched or list
end

local function find_cmd_entry(list, token)
  local low = tostring(token or ""):lower()
  for _, e in ipairs(list or {}) do
    if tostring(e[1] or ""):lower() == low then
      return e
    end
  end
  return nil
end

function M._cmdline_context_spec(cmdline)
  if type(cmdline) ~= "string" or cmdline == "" then
    return nil
  end
  local cmd_name, bang, rest = cmdline:match("^[%s%d%.,%$%%'<>%+%-]*([A-Z][%w_]*)(!?)(.*)$")
  if not cmd_name then
    return nil
  end
  local spec = cmd_hints[cmd_name]
  if not spec or type(spec.subcommands) ~= "table" then
    return nil
  end

  local has_space = rest:match("%s+$") ~= nil
  local trimmed = vim.trim(rest)
  local tokens = trimmed ~= "" and vim.split(trimmed, "%s+", { trimempty = true }) or {}
  local base_label = ":" .. cmd_name .. (bang ~= "" and "!" or "")

  if #tokens == 0 then
    return { label = base_label, hints = cmd_entries_to_pairs(spec.subcommands) }
  end
  if #tokens == 1 and not has_space then
    return { label = base_label, hints = cmd_entries_to_pairs(filter_cmd_prefix(spec.subcommands, tokens[1])) }
  end

  local sub1 = find_cmd_entry(spec.subcommands, tokens[1])
  if sub1 then
    if type(sub1.sub) == "table" and #sub1.sub > 0 then
      local label2 = ":" .. cmd_name .. " " .. sub1[1]
      if #tokens == 1 then
        return { label = label2, hints = cmd_entries_to_pairs(sub1.sub) }
      end
      if #tokens == 2 and not has_space then
        return { label = label2, hints = cmd_entries_to_pairs(filter_cmd_prefix(sub1.sub, tokens[2])) }
      end
      local sub2 = find_cmd_entry(sub1.sub, tokens[2])
      if sub2 then
        return { label = label2 .. " " .. sub2[1], hints = { { sub2.usage or sub2[1], sub2[2] } } }
      end
      return { label = label2, hints = cmd_entries_to_pairs(sub1.sub) }
    end
    return { label = ":" .. cmd_name .. " " .. sub1[1], hints = { { sub1.usage or sub1[1], sub1[2] } } }
  end

  return { label = ":" .. cmd_name, hints = cmd_entries_to_pairs(spec.subcommands) }
end

function M.render()
  local bufnr = vim.api.nvim_get_current_buf()
  local m = vim.api.nvim_get_mode().mode
  local info = mode_map[m] or mode_map[m:sub(1, 1)] or { m:upper(), "InkstoneStatusNormal" }

  if m:sub(1, 1) == "c" and vim.fn.getcmdtype() == ":" then
    local cmd_spec = M._cmdline_context_spec(vim.fn.getcmdline())
    if cmd_spec then
      return render_context_statusline(info, cmd_spec, m)
    end
  end

  local ctx_spec = resolve_context_spec(bufnr, m)
  if ctx_spec then
    return render_context_statusline(info, ctx_spec, m)
  end

  local left = table.concat({
    "%#" .. info[2] .. "# " .. info[1] .. " ",
    git_segment(bufnr),
    file_segment(bufnr),
  })

  local ft = vim.bo[bufnr].filetype
  ft = ft ~= "" and ft or "text"
  local enc = (vim.bo[bufnr].fileencoding ~= "" and vim.bo[bufnr].fileencoding) or vim.o.encoding
  local ff = vim.bo[bufnr].fileformat

  local right = table.concat({
    diagnostics_segment(bufnr),
    org_segment(bufnr),
    (ai_activity_segment()),
    ai_segment(bufnr),
    kaiju_segment(),
    lsp_segment(bufnr),
    "%#InkstoneStatusMuted# " .. ft .. " | " .. enc .. "[" .. ff .. "] ",
    "%#InkstoneStatusSection# %l:%c ",
    "%#" .. info[2] .. "# %p%% ",
  })

  return left .. "%=" .. right
end

function M.setup()
  vim.o.statusline = "%!v:lua.require('inkstone.plugins.statusline').render()"

  local group = vim.api.nvim_create_augroup("InkstoneStatusline", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained", "DirChanged" }, {
    group = group,
    callback = function(ev)
      refresh_branch(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "CmdlineEnter", "CmdlineChanged" }, {
    group = group,
    callback = function()
      if vim.fn.getcmdtype() == ":" then
        pcall(vim.cmd, "redrawstatus")
      end
    end,
  })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    callback = function()
      pcall(vim.cmd, "redrawstatus")
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      stop_activity_timer()
    end,
  })
  refresh_branch(vim.api.nvim_get_current_buf())
  M.notify_activity_change()
end

M._spinner_running = function()
  return activity_timer ~= nil and timer_mode == "spinner"
end

M._blink_running = function()
  return activity_timer ~= nil and timer_mode == "blink"
end

return M
