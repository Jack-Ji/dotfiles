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
  no = { "O-PEND", "InkstoneStatusCommand" },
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

local function git_segment(bufnr, hide_diff)
  local dir = buf_dir(bufnr)
  local branch = branch_cache[dir]
  if not branch then
    return ""
  end
  local parts = { " git:" .. escape_stl(branch) }
  if not hide_diff then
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
  end
  return "%#InkstoneStatusSection#" .. table.concat(parts) .. " %#StatusLine#"
end

local function file_segment(bufnr, path_mode)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local display
  if name == "" then
    display = "[No Name]"
  elseif path_mode == "tail" then
    display = vim.fn.fnamemodify(name, ":t")
    if display == "" then display = name end
  else
    display = vim.fn.fnamemodify(name, ":.")
    if display == "" then
      display = name
    end
    if path_mode == "short" then
      display = vim.fn.pathshorten(display)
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
  local flag_str = #flags > 0
    and (" %#InkstoneStatusFileFlag#" .. table.concat(flags, "") .. "%#StatusLine#")
    or ""
  return "%#StatusLine# " .. display .. flag_str .. " "
end

local function diagnostics_segment(bufnr)
  local counts = vim.diagnostic.count(bufnr)
  local items = {}
  local e = counts[vim.diagnostic.severity.ERROR] or 0
  local w = counts[vim.diagnostic.severity.WARN] or 0
  local i = counts[vim.diagnostic.severity.INFO] or 0
  local h = counts[vim.diagnostic.severity.HINT] or 0
  if e > 0 then items[#items + 1] = "%#InkstoneStatusDiagError#E:" .. e end
  if w > 0 then items[#items + 1] = "%#InkstoneStatusDiagWarn#W:" .. w end
  if i > 0 then items[#items + 1] = "%#InkstoneStatusDiagInfo#I:" .. i end
  if h > 0 then items[#items + 1] = "%#InkstoneStatusDiagHint#H:" .. h end
  if #items == 0 then
    return ""
  end
  return " " .. table.concat(items, "%#StatusLine# ") .. "%#StatusLine# "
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
local spinner_frames = platform.spinner_frames()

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
local blink_toggles = 0
local last_notify_sig = ""
local blink_settled = false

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
  local acp = package.loaded["inkstone.plugins.acp"]
  local org_mod = package.loaded["inkstone.plugins.org"]
  local osync = package.loaded["inkstone.plugins.org_sync"]
  local kaiju_mod = package.loaded["inkstone.plugins.kaiju"]
  local tel = package.loaded["inkstone.plugins.telemetry"]
  local dev_busy = type(at) == "table" and (
    (type(at.is_busy) == "function" and at.is_busy() == true)
    or (type(at.is_starting) == "function" and at.is_starting() == true)
  )
  local chat_busy = type(ac) == "table" and type(ac.is_busy) == "function" and ac.is_busy() == true
  local analyse_busy = (type(ai_mod) == "table" and type(ai_mod.is_analyse_busy) == "function" and ai_mod.is_analyse_busy() == true)
    or (type(org_mod) == "table" and type(org_mod.is_ai_busy) == "function" and org_mod.is_ai_busy() == true)
  local fb_busy = type(tel) == "table" and type(tel.is_analyzing) == "function" and tel.is_analyzing() == true
  local org_sync_busy = type(osync) == "table" and type(osync.is_syncing) == "function" and osync.is_syncing() == true
  local kaiju_sync_busy = type(kaiju_mod) == "table" and type(kaiju_mod.is_syncing) == "function" and kaiju_mod.is_syncing() == true
  local kaiju_sync_elapsed = kaiju_sync_busy and type(kaiju_mod.sync_elapsed_sec) == "function" and kaiju_mod.sync_elapsed_sec() or 0
  local kaiju_rebuild_busy = type(kaiju_mod) == "table" and type(kaiju_mod.is_rebuilding) == "function" and kaiju_mod.is_rebuilding() == true
  local kaiju_rebuild_stage = kaiju_rebuild_busy and type(kaiju_mod.rebuild_stage) == "function" and kaiju_mod.rebuild_stage() or nil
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
    handoff = ai_mod and ai_mod.is_handoff_busy and ai_mod.is_handoff_busy(),
    switch_target = acp and acp.switch_target and acp.switch_target(),
    fb_busy = fb_busy,
    org_sync_busy = org_sync_busy,
    kaiju_sync_busy = kaiju_sync_busy,
    kaiju_sync_elapsed = kaiju_sync_elapsed,
    kaiju_rebuild_busy = kaiju_rebuild_busy,
    kaiju_rebuild_stage = kaiju_rebuild_stage,
    dev_unread = dev_unread,
    chat_unread = chat_unread,
    open_bugs = open_bugs,
    open_imps = open_imps,
    review_count = review_count,
  }
end

local function activity_has_spinner(q)
  return q.dev_busy or q.chat_busy or q.analyse_busy or q.fb_busy or q.org_sync_busy or q.kaiju_sync_busy or q.kaiju_rebuild_busy
end

local function activity_has_blink(q)
  return (q.dev_unread and not q.dev_busy)
    or (q.chat_unread and not q.chat_busy)
    or (q.open_bugs > 0)
    or (q.open_imps > 0)
    or (q.review_count > 0)
end

local function notify_signature(q)
  local dev_u = (q.dev_unread and not q.dev_busy) and "1" or "0"
  local chat_u = (q.chat_unread and not q.chat_busy) and "1" or "0"
  local bugs = tonumber(q.open_bugs) or 0
  local imps = tonumber(q.open_imps) or 0
  local rev = tonumber(q.review_count) or 0
  if dev_u == "0" and chat_u == "0" and bugs == 0 and imps == 0 and rev == 0 then
    return ""
  end
  return string.format("%s:%s:%d:%d:%d", dev_u, chat_u, bugs, imps, rev)
end

local function max_blink_toggles()
  if platform.reduced_motion() then
    return 0
  end
  local cycles = tonumber(vim.g.inkstone_notify_blink_cycles) or 3
  return math.max(0, math.floor(cycles)) * 2
end

function M.notify_activity_change()
  local q = query_ai_activity()
  local sig = notify_signature(q)
  if sig == "" then
    last_notify_sig = ""
    blink_toggles = 0
    blink_settled = false
    notify_blink_on = true
  elseif sig ~= last_notify_sig then
    last_notify_sig = sig
    blink_toggles = 0
    blink_settled = false
    notify_blink_on = true
  end

  local reduced = platform.reduced_motion()
  if reduced then
    stop_activity_timer()
    notify_blink_on = true
    vim.schedule(function()
      pcall(vim.cmd, "redrawstatus")
    end)
    return
  end

  local max_toggles = max_blink_toggles()
  local want_spinner = activity_has_spinner(q)
  local need_blink = activity_has_blink(q) and max_toggles > 0 and not blink_settled
  local want_blink = (not want_spinner) and need_blink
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
        local cur_max = max_blink_toggles()
        if activity_has_blink(cur) and cur_max > 0 and not blink_settled then
          blink_ticks = blink_ticks + 1
          if blink_ticks >= ticks_per_blink then
            blink_ticks = 0
            blink_toggles = blink_toggles + 1
            if blink_toggles >= cur_max then
              notify_blink_on = true
              blink_settled = true
            else
              notify_blink_on = not notify_blink_on
            end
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
        local cur_max = max_blink_toggles()
        if activity_has_spinner(cur) or not activity_has_blink(cur) or cur_max <= 0 or blink_settled then
          M.notify_activity_change()
          return
        end
        blink_toggles = blink_toggles + 1
        if blink_toggles >= cur_max then
          notify_blink_on = true
          blink_settled = true
          stop_activity_timer()
        else
          notify_blink_on = not notify_blink_on
        end
        pcall(vim.cmd, "redrawstatus")
      end))
    end
  else
    stop_activity_timer()
    notify_blink_on = true
  end
  vim.schedule(function()
    pcall(vim.cmd, "redrawstatus")
  end)
end

local function ai_activity_pills()
  local q = query_ai_activity()
  local pills = {}
  local function busy_prefix(offset)
    return platform.spinner_frame(spinner_idx + (offset or 0))
  end
  if q.dev_busy then
    pills[#pills + 1] = { text = busy_prefix(0) .. " Dev", hl = "InkstoneDevBusy" }
  end
  if q.chat_busy then
    pills[#pills + 1] = { text = busy_prefix(2) .. " Chat", hl = "InkstoneChatBusy" }
  end
  if q.analyse_busy then
    local label = q.handoff and "Dev 交接" or q.switch_target and ("AI:switch " .. q.switch_target) or "Analyse"
    pills[#pills + 1] = { text = busy_prefix(5) .. " " .. label, hl = "InkstoneAnalyseBusy" }
  end
  if q.fb_busy then
    pills[#pills + 1] = { text = busy_prefix(7) .. " Feedback", hl = "InkstoneFeedbackBusy" }
  end
  if q.org_sync_busy then
    pills[#pills + 1] = { text = busy_prefix(4) .. " OrgSync", hl = "InkstoneOrgSyncBusy" }
  end
  if q.kaiju_sync_busy then
    local label = "KaijuSync"
    if (q.kaiju_sync_elapsed or 0) >= 5 then
      label = string.format("KaijuSync %ds", math.floor(q.kaiju_sync_elapsed))
    end
    pills[#pills + 1] = { text = busy_prefix(6) .. " " .. label, hl = "InkstoneKaijuSyncBusy" }
  end
  if q.kaiju_rebuild_busy then
    local label = "KaijuRebuild"
    if q.kaiju_rebuild_stage == "restarting" then
      label = "KaijuRebuild:restart"
    elseif q.kaiju_rebuild_stage == "recovering" then
      label = "KaijuRebuild:recover"
    end
    pills[#pills + 1] = { text = busy_prefix(8) .. " " .. label, hl = "InkstoneKaijuRebuildBusy" }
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
    return { label = "AI dev", hints = { { "<C-h>", "回代码" }, { "<M-q>", "隐藏" } } }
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
  elseif lead == "v" or lead == "V" or lead == "\22" then
    list = spec.visual or spec.normal or spec.hints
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
    sig = ":InkstoneReload",
    desc = "全量重载模块与主题（保留开发抽屉）",
    subcommands = {
      { "(空)", "热重载全部模块与主题", default = true },
    },
  },
  AI = {
    category = "AI (ACP)",
    sig = ":AI [sub] [args]",
    desc = "ACP 代码分析、多轮对话与模型管理",
    subcommands = {
      { "status", "状态与配额", default = true, key = "<leader>as" },
      { "clear", "清当前诊断", key = "<leader>ax" },
      { "clear!", "清全部建议与忽略指纹", key = "<leader>aX" },
      { "cancel", "取消切换或在途请求" },
      { "restart", "重启ACP" },
      { "switch", "检查并切换 AI 服务", sub = {
        { "agy", "Antigravity" }, { "codex", "Codex" }, { "dsh", "DeepSeek Harness" }, { "auto", "恢复自动选择" },
      } },
      { "dev", "开发抽屉，指定 UUID 恢复会话", sub = {
        { "(空)", "开关/续聊", default = true },
        { "new", "新建会话" },
        { "send", "发送文本或选区", usage = "send [text]" },
      } },
      { "dev!", "强制重启开发抽屉", usage = "dev! [UUID]" },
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
      {
        "agenda",
        "仪表盘",
        default = true,
        key = "<leader>na",
        sub = {
          { "list", "分区列表", default = true },
          { "week", "周视图" },
          { "day", "日视图" },
          { "archived", "归档视图" },
        },
      },
      {
        "capture",
        "快速捕获",
        usage = "capture [tpl|text]",
        key = "<leader>nc",
      },
      { "journal", "工作日志", usage = "journal [+/-天]", key = "<leader>nj" },
      { "refile", "跨文件移动子树", key = "<leader>nR" },
      {
        "table",
        "表格管理",
        sub = {
          { "menu", "表格动作菜单", default = true, key = "<leader>nT" },
          { "create", "新建表格 [列x行]" },
          { "align", "对齐当前表" },
          { "sort", "按当前列排序" },
          { "calc", "重算表格公式" },
          { "csv", "CSV/TSV互转" },
        },
      },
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
      { "playtest", "运行默认 Playtest（可选超时秒数）", usage = "playtest [1..600]" },
      { "rebuild", "重编译 Go 插件并重启编辑器" },
      { "reboot", "重启 Kaiju 编辑器（仅嵌入模式）" },
      {
        "sync",
        "同步 Kaiju 源码并检查接口",
        usage = "sync [status]",
        sub = {
          { "(空)", "立即同步并查看详情", default = true },
          { "status", "查看同步详情与进度" },
        },
      },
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

local function sync_capture_hints()
  local names = { task = "待办", heading = "标题", journal = "日志", meeting = "会议", code = "代码" }
  for _, item in ipairs(cmd_hints.Org.subcommands) do
    if item[1] == "capture" then
      item.sub = {}
      for _, key in ipairs(require("inkstone.plugins.org_capture").template_keys()) do
        item.sub[#item.sub + 1] = { key, names[key] or "自定义模板", default = key == "task" }
      end
      break
    end
  end
end

--- Return a deep copy of registered command metadata & ordering (SSOT for Commands Cheat Sheet).
---@return table { order = string[], commands = table<string, table> }
function M.get_command_hints()
  sync_capture_hints()
  return {
    order = vim.deepcopy(cmd_order),
    commands = vim.deepcopy(cmd_hints),
  }
end

--- Systematically audit consistency across all Inkstone command & keymap discovery surfaces:
--- 1. SSOT cmd_hints <-> live Neovim Ex commands & tracked Inkstone commands
--- 2. SSOT fixed subcommands <-> live cmdline Tab completion (level 1 & level 2)
--- 3. SSOT <-> Commands Cheat Sheet (ui._build_commands_help)
--- 4. SSOT <-> Command Palette (picker._build_command_palette_items)
--- 5. SSOT <-> Statusline cmdline hints (statusline._cmdline_context_spec)
--- 6. Keymaps Cheat Sheet (ui._build_keymaps_help) <-> live keymaps & zero leaked commands
---@return table { ok = boolean, errors = string[] }
function M.audit_command_surfaces()
  local errors = {}
  local function fail(msg)
    errors[#errors + 1] = msg
  end

  local meta = M.get_command_hints()
  local order_set = {}
  for _, name in ipairs(meta.order or {}) do
    if order_set[name] then
      fail("duplicate command in cmd_order: " .. name)
    end
    order_set[name] = true
    local spec = meta.commands[name]
    if type(spec) ~= "table" then
      fail("cmd_order entry missing from cmd_hints: " .. name)
    else
      if type(spec.sig) ~= "string" or vim.trim(spec.sig) == "" then
        fail("missing sig in cmd_hints: " .. name)
      end
      if type(spec.desc) ~= "string" or vim.trim(spec.desc) == "" then
        fail("missing desc in cmd_hints: " .. name)
      end
      if type(spec.category) ~= "string" or vim.trim(spec.category) == "" then
        fail("missing category in cmd_hints: " .. name)
      end
      if vim.fn.exists(":" .. name) ~= 2 then
        fail("SSOT command not registered in Neovim: :" .. name)
      end
    end
  end
  for name, _ in pairs(meta.commands or {}) do
    if not order_set[name] then
      fail("cmd_hints entry missing from cmd_order: " .. name)
    end
  end

  -- Every Inkstone-tracked user command must exist in SSOT.
  if type(_G._inkstone_module_commands) == "table" then
    for mod_name, cmds in pairs(_G._inkstone_module_commands) do
      if type(cmds) == "table" then
        for cname, active in pairs(cmds) do
          if active and not order_set[cname] then
            fail("tracked module command missing from statusline cmd_hints: :" .. cname .. " (" .. tostring(mod_name) .. ")")
          end
        end
      end
    end
  end

  local function is_fixed_sub(s)
    local first = s:sub(1, 1)
    return s ~= "" and first ~= "(" and first ~= "<" and first ~= "[" and first ~= "!"
  end

  local function sorted_copy(list)
    local out = vim.deepcopy(list or {})
    table.sort(out)
    return out
  end

  -- 2. Live Tab completion sync (level 1 & level 2).
  for _, name in ipairs(meta.order or {}) do
    local spec = meta.commands[name]
    if spec then
      local fixed_l1 = {}
      for _, sub in ipairs(spec.subcommands or {}) do
        local sname = tostring(sub[1] or "")
        if is_fixed_sub(sname) then
          fixed_l1[#fixed_l1 + 1] = sname
        end
      end
      if #fixed_l1 > 0 then
        local live = vim.fn.getcompletion(name .. " ", "cmdline")
        if not vim.deep_equal(sorted_copy(live), sorted_copy(fixed_l1)) then
          fail(string.format(
            "L1 Tab completion drift for :%s (live=%s, ssot=%s)",
            name, vim.inspect(live), vim.inspect(fixed_l1)
          ))
        end
      end
      for _, sub in ipairs(spec.subcommands or {}) do
        local sname = tostring(sub[1] or "")
        if is_fixed_sub(sname) and type(sub.sub) == "table" and #sub.sub > 0 then
          local fixed_l2 = {}
          for _, l2 in ipairs(sub.sub) do
            local l2name = tostring(l2[1] or "")
            if is_fixed_sub(l2name) then
              fixed_l2[#fixed_l2 + 1] = l2name
            end
          end
          if #fixed_l2 > 0 then
            local live2 = vim.fn.getcompletion(name .. " " .. sname .. " ", "cmdline")
            if not vim.deep_equal(sorted_copy(live2), sorted_copy(fixed_l2)) then
              fail(string.format(
                "L2 Tab completion drift for :%s %s (live=%s, ssot=%s)",
                name, sname, vim.inspect(live2), vim.inspect(fixed_l2)
              ))
            end
          end
        end
      end
    end
  end

  -- 3. Commands Cheat Sheet (ui._build_commands_help) sync.
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local cmds_text = ""
  local keymaps_text = ""
  if ok_ui and type(ui._build_commands_help) == "function" then
    cmds_text = table.concat(ui._build_commands_help(120).lines or {}, "\n")
    for _, name in ipairs(meta.order or {}) do
      local spec = meta.commands[name]
      if spec then
        if type(spec.sig) == "string" and spec.sig ~= "" and not cmds_text:find(spec.sig, 1, true) then
          fail("Commands Cheat Sheet missing sig: " .. spec.sig)
        end
        if type(spec.desc) == "string" and spec.desc ~= "" and not cmds_text:find(spec.desc, 1, true) then
          fail("Commands Cheat Sheet missing root desc for :" .. name .. " (" .. spec.desc .. ")")
        end
        for _, sub in ipairs(spec.subcommands or {}) do
          local sdesc = tostring(sub[2] or "")
          if sdesc ~= "" and not cmds_text:find(sdesc, 1, true) then
            fail("Commands Cheat Sheet missing sub desc for :" .. name .. " " .. tostring(sub[1]) .. " (" .. sdesc .. ")")
          end
          if sub.key and not cmds_text:find(sub.key, 1, true) then
            fail("Commands Cheat Sheet missing paired key " .. sub.key .. " for :" .. name .. " " .. tostring(sub[1]))
          end
          if type(sub.sub) == "table" then
            for _, l2 in ipairs(sub.sub) do
              local l2desc = tostring(l2[2] or "")
              if l2desc ~= "" and not cmds_text:find(l2desc, 1, true) then
                fail("Commands Cheat Sheet missing L2 desc for :" .. name .. " " .. tostring(sub[1]) .. " " .. tostring(l2[1]))
              end
              if l2.key and not cmds_text:find(l2.key, 1, true) then
                fail("Commands Cheat Sheet missing L2 paired key " .. l2.key)
              end
            end
          end
        end
      end
    end
  else
    fail("ui._build_commands_help unavailable")
  end

  -- 4. Command Palette (picker._build_command_palette_items) sync.
  local ok_pk, picker = pcall(require, "inkstone.plugins.picker")
  if ok_pk and type(picker._build_command_palette_items) == "function" then
    local items = picker._build_command_palette_items()
    local roots_by_cmd = {}
    local subs_by_key = {}
    local l2_by_key = {}
    for _, it in ipairs(items) do
      if it.depth == 1 then
        if roots_by_cmd[it.exec] then
          fail("Command Palette duplicate depth-1 root item: " .. tostring(it.exec))
        end
        roots_by_cmd[it.exec] = it
      elseif it.depth == 2 then
        local k = tostring(it.parts[1] or "") .. "\0" .. tostring(it.sub_raw or it.parts[2] or "")
        subs_by_key[k] = it
      elseif it.depth == 3 then
        local k = tostring(it.parts[1] or "") .. "\0" .. tostring(it.parts[2] or "") .. "\0" .. tostring(it.sub_raw or it.parts[3] or "")
        l2_by_key[k] = it
      end
      local root_name = it.exec and it.exec:match("^(%S+)") or ""
      if not order_set[root_name] then
        fail("Command Palette contains command not in SSOT: " .. tostring(it.exec))
      end
    end
    for _, name in ipairs(meta.order or {}) do
      local spec = meta.commands[name]
      local root_it = roots_by_cmd[name]
      if not root_it then
        fail("Command Palette missing depth-1 root item: " .. name)
      elseif root_it.desc ~= (spec.desc or "") then
        fail(string.format(
          "Command Palette root desc drift for :%s (palette=%q, ssot=%q)",
          name, tostring(root_it.desc), tostring(spec.desc)
        ))
      end
      for _, sub in ipairs(spec.subcommands or {}) do
        local sname = tostring(sub[1] or "")
        if sname ~= "!" then
          local k = name:lower() .. "\0" .. sname
          local sit = subs_by_key[k]
          if not sit then
            fail("Command Palette missing depth-2 item: :" .. name .. " " .. sname)
          else
            if sit.desc ~= tostring(sub[2] or spec.desc or "") then
              fail(string.format(
                "Command Palette L1 desc drift for :%s %s (palette=%q, ssot=%q)",
                name, sname, tostring(sit.desc), tostring(sub[2])
              ))
            end
            if (sub.default == true) ~= (sit.default == true) then
              fail("Command Palette default flag drift for :" .. name .. " " .. sname)
            end
            if sub.key and not sit.display:find(sub.key, 1, true) then
              fail("Command Palette missing paired key " .. sub.key .. " for :" .. name .. " " .. sname)
            end
          end
          if type(sub.sub) == "table" then
            for _, l2 in ipairs(sub.sub) do
              local l2name = tostring(l2[1] or "")
              if l2name ~= "(空)" then
                local k2 = name:lower() .. "\0" .. sname:lower() .. "\0" .. l2name
                local l2it = l2_by_key[k2]
                if not l2it then
                  fail("Command Palette missing depth-3 item: :" .. name .. " " .. sname .. " " .. l2name)
                else
                  if l2it.desc ~= tostring(l2[2] or "") then
                    fail(string.format(
                      "Command Palette L2 desc drift for :%s %s %s (palette=%q, ssot=%q)",
                      name, sname, l2name, tostring(l2it.desc), tostring(l2[2])
                    ))
                  end
                  if (l2.default == true) ~= (l2it.default == true) then
                    fail("Command Palette L2 default flag drift for :" .. name .. " " .. sname .. " " .. l2name)
                  end
                  if l2.key and not l2it.display:find(l2.key, 1, true) then
                    fail("Command Palette missing L2 paired key " .. l2.key)
                  end
                end
              end
            end
          end
        end
      end
    end
  else
    fail("picker._build_command_palette_items unavailable")
  end

  -- 5. Statusline cmdline hints (_cmdline_context_spec) sync.
  for _, name in ipairs(meta.order or {}) do
    local spec = meta.commands[name]
    if spec then
      local cspec = M._cmdline_context_spec(name .. " ")
      if not cspec or #(cspec.hints or {}) ~= #(spec.subcommands or {}) then
        fail("statusline cmdline hint count drift for :" .. name)
      else
        for i, sub in ipairs(spec.subcommands or {}) do
          local h = cspec.hints[i]
          if not h or h[2] ~= sub[2] then
            fail(string.format(
              "statusline cmdline hint desc drift for :%s #%d (got=%q, ssot=%q)",
              name, i, tostring(h and h[2]), tostring(sub[2])
            ))
          end
        end
      end
      for _, sub in ipairs(spec.subcommands or {}) do
        local sname = tostring(sub[1] or "")
        if is_fixed_sub(sname) and type(sub.sub) == "table" and #sub.sub > 0 then
          local c2 = M._cmdline_context_spec(name .. " " .. sname .. " ")
          if not c2 or #(c2.hints or {}) ~= #sub.sub then
            fail("statusline L2 cmdline hint count drift for :" .. name .. " " .. sname)
          else
            for i, l2 in ipairs(sub.sub) do
              local h2 = c2.hints[i]
              if not h2 or h2[2] ~= l2[2] then
                fail(string.format(
                  "statusline L2 cmdline hint desc drift for :%s %s #%d (got=%q, ssot=%q)",
                  name, sname, i, tostring(h2 and h2[2]), tostring(l2[2])
                ))
              end
            end
          end
        end
      end
    end
  end

  -- 6. Keymaps Cheat Sheet hygiene & live global keymap check.
  local buffer_local_keys = {
    ["<leader>lf"] = true,
    ["<leader>lo"] = true,
    ["<leader>th"] = true,
    ["<leader>ni"] = true,
    ["<leader>nT"] = true,
    ["<leader>nR"] = true,
    ["<leader>r"] = true,
  }
  if ok_ui and type(ui._build_keymaps_help) == "function" then
    local km = ui._build_keymaps_help(140)
    keymaps_text = table.concat(km.lines or {}, "\n")
    for _, name in ipairs(meta.order or {}) do
      if keymaps_text:find(":" .. name, 1, true) then
        fail("Keymaps Cheat Sheet must not list Ex command :" .. name .. " (belongs on Commands tab)")
      end
    end
    local function is_leader_mapped(seq)
      local lhs = seq:gsub("^<leader>", "<Space>")
      return vim.fn.maparg(lhs, "n") ~= "" or vim.fn.maparg(lhs, "x") ~= ""
    end
    -- Every paired global key in cmd_hints must exist as a live keymap and appear in Keymaps Cheat Sheet.
    for _, name in ipairs(meta.order or {}) do
      local spec = meta.commands[name]
      local function check_key(k, ctx)
        if type(k) ~= "string" or not k:match("^<leader>") then
          return
        end
        if not buffer_local_keys[k] then
          if not is_leader_mapped(k) then
            fail("paired key in cmd_hints is not mapped in Neovim: " .. k .. " (" .. ctx .. ")")
          end
          local suffix = k:sub(#"<leader>" + 1)
          local has_direct = keymaps_text:find(k, 1, true) ~= nil
          local has_pair = keymaps_text:find("/ " .. suffix, 1, true) ~= nil
          if not has_direct and not has_pair then
            fail("paired global key missing from Keymaps Cheat Sheet: " .. k .. " (" .. ctx .. ")")
          end
        end
      end
      for _, sub in ipairs(spec and spec.subcommands or {}) do
        check_key(sub.key, ":" .. name .. " " .. tostring(sub[1]))
        for _, l2 in ipairs(type(sub.sub) == "table" and sub.sub or {}) do
          check_key(l2.key, ":" .. name .. " " .. tostring(sub[1]) .. " " .. tostring(l2[1]))
        end
      end
    end
    -- Every global <leader>xx listed in Keymaps Cheat Sheet must be mapped in Neovim.
    for _, line in ipairs(km.lines or {}) do
      for tok in line:gmatch("<leader>[%a%p]") do
        if tok ~= "<leader>x" and not buffer_local_keys[tok] then
          if tok == "<leader>:" or tok == "<leader>q" or tok == "<leader>d" or tok == "<leader>e" or tok == "<leader>o" then
            if not is_leader_mapped(tok) then
              fail("Keymaps Cheat Sheet lists unmapped global key: " .. tok)
            end
          end
        end
      end
      for tok in line:gmatch("<leader>[%a][%a%p]") do
        if not buffer_local_keys[tok] and not is_leader_mapped(tok) then
          fail("Keymaps Cheat Sheet lists unmapped global key: " .. tok)
        end
      end
    end
  else
    fail("ui._build_keymaps_help unavailable")
  end

  return { ok = #errors == 0, errors = errors }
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
  if cmd_name == "Org" then sync_capture_hints() end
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

local function stl_display_width(str)
  if not str or str == "" then
    return 0
  end
  local plain = str
    :gsub("%%#[^#]*#", "")
    :gsub("%%=", "")
    :gsub("%%l:%%c", "999:99")
    :gsub("%%p%%%%", "100%%")
    :gsub("%%%%", "%%")
  return vim.fn.strdisplaywidth(plain)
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

  local ft = vim.bo[bufnr].filetype
  ft = ft ~= "" and ft or "text"
  local enc = (vim.bo[bufnr].fileencoding ~= "" and vim.bo[bufnr].fileencoding) or vim.o.encoding
  local ff = vim.bo[bufnr].fileformat

  local mode_seg = "%#" .. info[2] .. "# " .. info[1] .. " "
  local diag_seg = diagnostics_segment(bufnr)
  local org_seg = org_segment(bufnr)
  local act_seg = (ai_activity_segment())
  local ai_seg = ai_segment(bufnr)
  local kaiju_seg = kaiju_segment()
  local lsp_seg = lsp_segment(bufnr)
  local meta_full = "%#InkstoneStatusMuted# " .. escape_stl(ft) .. " | " .. escape_stl(enc) .. "[" .. escape_stl(ff) .. "] "
  local meta_ft = "%#InkstoneStatusMuted# " .. escape_stl(ft) .. " "
  local pos_seg = "%#InkstoneStatusSection# %l:%c %#" .. info[2] .. "# %p%% "

  local cols = math.max(20, vim.o.columns or 120)
  local function assemble(opts)
    local gseg = opts.hide_git and "" or git_segment(bufnr, opts.hide_git_diff)
    local fseg = file_segment(bufnr, opts.path_mode)
    local left = mode_seg .. gseg .. fseg
    local right = table.concat({
      diag_seg,
      org_seg,
      act_seg,
      kaiju_seg,
      ai_seg,
      opts.hide_lsp and "" or lsp_seg,
      opts.meta_mode == "none" and "" or (opts.meta_mode == "ft" and meta_ft or meta_full),
      pos_seg,
    })
    return left .. "%=" .. right, stl_display_width(left) + stl_display_width(right) + 1
  end

  local tiers = {
    { meta_mode = "full", hide_lsp = false, path_mode = "full",  hide_git_diff = false, hide_git = false },
    { meta_mode = "ft",   hide_lsp = false, path_mode = "full",  hide_git_diff = false, hide_git = false },
    { meta_mode = "ft",   hide_lsp = true,  path_mode = "full",  hide_git_diff = false, hide_git = false },
    { meta_mode = "ft",   hide_lsp = true,  path_mode = "short", hide_git_diff = false, hide_git = false },
    { meta_mode = "none", hide_lsp = true,  path_mode = "short", hide_git_diff = false, hide_git = false },
    { meta_mode = "none", hide_lsp = true,  path_mode = "short", hide_git_diff = true,  hide_git = false },
    { meta_mode = "none", hide_lsp = true,  path_mode = "tail",  hide_git_diff = true,  hide_git = false },
    { meta_mode = "none", hide_lsp = true,  path_mode = "tail",  hide_git_diff = true,  hide_git = true  },
  }
  local out = ""
  for _, tier in ipairs(tiers) do
    local candidate, w = assemble(tier)
    out = candidate
    if w <= cols then
      break
    end
  end
  return out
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
