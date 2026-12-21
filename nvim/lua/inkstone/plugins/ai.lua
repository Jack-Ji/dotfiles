-- Backend-agnostic AI assistant (real-time analysis, bug hints, diff-preview refactoring,
-- and streaming Q&A) powered by any standard ACP server (default: `agy acp --stdio`).
local acp = require("inkstone.plugins.acp")
local platform = require("inkstone.core.platform")
local M = {}

local diag_ns = vim.api.nvim_create_namespace("InkstoneAi")

local config = {
  auto = true,
  debounce_ms = 3000,
  max_lines = 2500,
  max_turns_per_session = 6,
}

local excluded_fts = {
  gitcommit = true,
  gitrebase = true,
  help = true,
  qf = true,
  man = true,
  lspinfo = true,
  markdown = true,
  text = true,
}

local spinner_frames = (platform.is_win and not platform.supports_truecolor())
  and { "|", "/", "-", "\\" }
  or { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local buf_state = {} -- bufnr -> { timer, last_hash, in_flight, req_seq, suggestions }
local analysis_session = { cwd = nil, sid = nil, turns = 0 }
local chat_session = { cwd = nil, sid = nil }
local active_ask_sid = nil
local ask_win = nil
local ask_buf = nil

local spinner_timer = nil
local spinner_idx = 1
local active_activity = nil -- "starting" | "analyzing" | "refactoring" | "asking" | nil
local hint_timer = nil
local hint_shown = false

local function is_interactive()
  return #vim.api.nvim_list_uis() > 0 or vim.g.inkstone_ai_headless == true
end

local function is_excluded_buf(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return true
  end
  local ft = vim.bo[bufnr].filetype
  if ft == "" or excluded_fts[ft] or ft:match("^inkstone_") then
    return true
  end
  return false
end

local function get_state(bufnr)
  local s = buf_state[bufnr]
  if not s then
    s = {
      timer = nil,
      last_hash = nil,
      in_flight = false,
      req_seq = 0,
      suggestions = {},
    }
    buf_state[bufnr] = s
  end
  return s
end

local function stop_timer(timer)
  if timer then
    timer:stop()
    timer:close()
  end
  return nil
end

local function any_buf_in_flight()
  for _, s in pairs(buf_state) do
    if s.in_flight then
      return true
    end
  end
  return false
end

local function current_activity()
  if active_activity then
    return active_activity
  end
  if any_buf_in_flight() then
    return "analyzing"
  end
  if acp.status().state == "starting" then
    return "starting"
  end
  if acp.is_busy() then
    return "working"
  end
  return nil
end

local function refresh_statusline()
  vim.schedule(function()
    pcall(vim.cmd, "redrawstatus")
  end)
end

local function sync_spinner()
  local busy = current_activity() ~= nil
  if busy then
    if not spinner_timer then
      spinner_timer = vim.uv.new_timer()
      spinner_timer:start(120, 120, vim.schedule_wrap(function()
        if current_activity() == nil then
          spinner_timer = stop_timer(spinner_timer)
          pcall(vim.cmd, "redrawstatus")
          return
        end
        spinner_idx = (spinner_idx % #spinner_frames) + 1
        pcall(vim.cmd, "redrawstatus")
      end))
    end
  else
    if spinner_timer then
      spinner_timer = stop_timer(spinner_timer)
    end
  end
  refresh_statusline()
end

local function set_activity(activity)
  active_activity = activity
  sync_spinner()
end

local function find_root(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name ~= "" then
    local root = vim.fs.root(bufnr, { ".git", "go.mod", "Cargo.toml", "package.json", "pyproject.toml", "build.zig" })
    if root then
      return platform.normalize(root)
    end
    return platform.normalize(vim.fn.fnamemodify(name, ":p:h"))
  end
  return platform.normalize(vim.fn.getcwd())
end

local function get_visual_range()
  local mode = vim.fn.mode(1)
  if mode:match("[vV\22]") then
    local l1 = vim.fn.line("v")
    local l2 = vim.fn.line(".")
    if l1 > l2 then l1, l2 = l2, l1 end
    return l1, l2
  end
  local l1 = vim.fn.line("'<")
  local l2 = vim.fn.line("'>")
  if l1 > 0 and l2 >= l1 then
    return l1, l2
  end
  return nil, nil
end

local function ensure_session(slot, cwd, refresh_after, cb)
  if slot.sid and slot.cwd == cwd and (not refresh_after or slot.turns < refresh_after) then
    cb(nil, slot.sid)
    return
  end
  acp.new_session(cwd, function(err, sid)
    if err then
      cb(err, nil)
      return
    end
    slot.cwd = cwd
    slot.sid = sid
    slot.turns = 0
    cb(nil, sid)
  end)
end

local function severity_from_str(sev)
  local s = tostring(sev or "hint"):lower()
  if s == "error" or s == "err" or s == "bug" then
    return vim.diagnostic.severity.ERROR
  elseif s == "warn" or s == "warning" then
    return vim.diagnostic.severity.WARN
  elseif s == "info" or s == "information" then
    return vim.diagnostic.severity.INFO
  end
  return vim.diagnostic.severity.HINT
end

local function strip_fences(text)
  if type(text) ~= "string" then
    return ""
  end
  local trimmed = vim.trim(text)
  local fenced = trimmed:match("^```[%w_%-]*%s*\n(.-)\n```%s*$")
  if fenced then
    return fenced
  end
  return trimmed
end

--- Extract code block content from an LLM refactor response.
---@param text string
---@return string
function M._extract_code_block(text)
  if type(text) ~= "string" then
    return ""
  end
  local inner = text:match("```[%w_%-]*%s*\n(.-)\n```")
  if inner ~= nil then
    return inner
  end
  return (text:gsub("\r\n", "\n"))
end

--- Parse a JSON array of AI findings into validated records.
---@param text string
---@param max_line integer|nil
---@return table[]
function M._parse_findings(text, max_line)
  if type(text) ~= "string" or text == "" then
    return {}
  end
  local cleaned = strip_fences(text)
  local start_idx = cleaned:find("%[")
  local end_idx = cleaned:match(".*()%]" )
  if not start_idx or not end_idx or end_idx < start_idx then
    return {}
  end
  local json_str = cleaned:sub(start_idx, end_idx)
  local ok, decoded = pcall(vim.json.decode, json_str)
  if not ok or type(decoded) ~= "table" then
    return {}
  end
  local out = {}
  for _, item in ipairs(decoded) do
    if type(item) == "table" and (item.message or item.title) then
      local l1 = math.max(1, tonumber(item.line) or 1)
      local l2 = math.max(l1, tonumber(item.end_line) or l1)
      if max_line and max_line > 0 then
        l1 = math.min(l1, max_line)
        l2 = math.min(l2, max_line)
      end
      out[#out + 1] = {
        line = l1,
        end_line = l2,
        severity = severity_from_str(item.severity),
        severity_label = tostring(item.severity or "hint"):lower(),
        category = tostring(item.category or "suggestion"):lower(),
        title = tostring(item.title or item.category or "Suggestion"),
        message = tostring(item.message or ""),
        suggestion = type(item.suggestion) == "string" and item.suggestion ~= "" and (item.suggestion:gsub("\r\n", "\n")) or nil,
      }
    end
  end
  return out
end

local function format_diag_message(f)
  local msg = string.format("[AI:%s] %s", f.category, f.title)
  if f.message ~= "" then
    msg = msg .. ": " .. f.message
  end
  if f.suggestion then
    msg = msg .. "  (<leader>af to preview fix)"
  end
  return msg
end

local function apply_diagnostics(bufnr, findings)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local s = get_state(bufnr)
  s.suggestions = findings or {}
  local diags = {}
  for _, f in ipairs(s.suggestions) do
    diags[#diags + 1] = {
      lnum = math.max(0, f.line - 1),
      end_lnum = math.max(0, f.end_line - 1),
      col = 0,
      severity = f.severity,
      source = "ai",
      message = format_diag_message(f),
      user_data = f,
    }
  end
  vim.diagnostic.set(diag_ns, bufnr, diags, {})
  refresh_statusline()
end

--- Compute a non-intrusive command-line hint if the cursor line has a long/truncated
--- AI suggestion or an applicable fix.
---@param bufnr integer
---@param lnum integer  1-indexed line number
---@param win integer|nil
---@return string|nil
function M._line_hint(bufnr, lnum, win)
  local s = buf_state[bufnr]
  if not s or #s.suggestions == 0 then
    return nil
  end
  win = win or vim.api.nvim_get_current_win()
  local info = vim.fn.getwininfo(win)[1]
  local win_width = info and info.width or vim.api.nvim_win_get_width(win)
  local textoff = info and info.textoff or 0
  local line_text = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
  local avail = math.max(12, win_width - textoff - vim.fn.strdisplaywidth(line_text) - 4)

  local needs_hint = false
  local has_fix = false
  for _, f in ipairs(s.suggestions) do
    if lnum >= f.line and lnum <= f.end_line then
      local full_msg = format_diag_message(f)
      local msg_w = vim.fn.strdisplaywidth(full_msg)
      if f.suggestion then
        has_fix = true
        needs_hint = true
      elseif msg_w > avail or vim.fn.strdisplaywidth(f.message) > 60 or f.message:find("\n", 1, true) then
        needs_hint = true
      end
    end
  end

  if not needs_hint then
    return nil
  end
  if has_fix then
    return "[AI] 内容较长，按 <Space>d 查看完整详情 · <Space>af 预览/应用修复 · <Space>al 查看全部建议"
  end
  return "[AI] 内容较长，按 <Space>d 查看完整详情 · <Space>al 查看全部建议"
end

local function clear_echo_hint()
  if hint_shown then
    hint_shown = false
    pcall(vim.api.nvim_echo, { { "" } }, false, {})
  end
end

local function update_cursor_hint()
  if vim.fn.mode(1) ~= "n" then
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local hint = M._line_hint(bufnr, lnum, win)
  if hint then
    hint_shown = true
    pcall(vim.api.nvim_echo, { { hint, "MoreMsg" } }, false, {})
  else
    clear_echo_hint()
  end
end

local function open_diff_preview(bufnr, start_line, end_line, new_text, title, on_applied)
  local old_lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local old_text = #old_lines > 0 and (table.concat(old_lines, "\n") .. "\n") or ""
  local normalized_new = (new_text:gsub("\r\n", "\n"))
  local new_lines = vim.split(normalized_new, "\n", { plain = true })
  if #new_lines > 1 and new_lines[#new_lines] == "" then
    new_lines[#new_lines] = nil
  end
  local new_joined = #new_lines > 0 and (table.concat(new_lines, "\n") .. "\n") or ""

  local ok, unified = pcall(vim.diff, old_text, new_joined, {
    result_type = "unified",
    ctxlen = 2,
  })
  local diff_lines
  if ok and type(unified) == "string" and unified ~= "" then
    diff_lines = vim.split(unified:gsub("\n$", ""), "\n", { plain = true })
  else
    diff_lines = { "(no textual diff)" }
  end

  local ui = require("inkstone.plugins.ui")
  local fbuf, fwin = ui.float_win(diff_lines, {
    title = title or "AI Diff (<CR>/a: apply, q: close)",
    filetype = "diff",
    width = math.min(math.max(52, vim.o.columns - 12), 100),
    height = math.min(math.max(6, #diff_lines), math.floor(vim.o.lines * 0.65)),
    cursorline = true,
  })

  local function apply()
    if vim.api.nvim_win_is_valid(fwin) then
      vim.api.nvim_win_close(fwin, true)
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    vim.api.nvim_buf_set_lines(bufnr, start_line - 1, end_line, false, new_lines)
    if on_applied then
      on_applied()
    end
    vim.notify("AI fix applied (press 'u' to undo).", vim.log.levels.INFO)
  end

  local o = { buffer = fbuf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", apply, o)
  vim.keymap.set("n", "a", apply, o)
end

local function build_analysis_prompt(bufnr, start_line, end_line)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    path = "[unnamed]"
  end
  local ft = vim.bo[bufnr].filetype
  local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local numbered = {}
  for i, line in ipairs(lines) do
    numbered[i] = string.format("%4d | %s", start_line + i - 1, line)
  end

  local lsp_notes = {}
  for _, d in ipairs(vim.diagnostic.get(bufnr)) do
    if d.namespace ~= diag_ns then
      local ln = (d.lnum or 0) + 1
      if ln >= start_line and ln <= end_line then
        lsp_notes[#lsp_notes + 1] = string.format("L%d: %s", ln, (d.message or ""):gsub("\n", " "))
        if #lsp_notes >= 12 then
          break
        end
      end
    end
  end

  local parts = {
    "You are an inline code reviewer inside Neovim. Do NOT call any tools, do NOT read/edit files, do NOT run commands.",
    "Analyze the provided code for real bugs, edge cases, security/memory risks, performance issues, and high-value refactors.",
    "Do NOT duplicate existing LSP diagnostics unless adding deeper insight or a concrete fix.",
    "Return ONLY a JSON array (empty [] if no meaningful issues). Each item schema:",
    '{"line":<int>,"end_line":<int>,"severity":"error|warn|info|hint","category":"bug|perf|security|refactor","title":"<short>","message":"<concise Chinese explanation>","suggestion":"<optional exact replacement code for lines line..end_line, no markdown fences>"}',
    "",
    string.format("File: %s (filetype=%s, lines=%d..%d)", path, ft, start_line, end_line),
  }
  if #lsp_notes > 0 then
    parts[#parts + 1] = "Existing LSP diagnostics:\n" .. table.concat(lsp_notes, "\n")
  end
  parts[#parts + 1] = "```" .. ft .. "\n" .. table.concat(numbered, "\n") .. "\n```"
  return table.concat(parts, "\n")
end

--- Trigger code analysis for buffer or line range.
---@param bufnr integer|nil
---@param opts table|nil  { force = boolean, start_line = integer, end_line = integer, manual = boolean }
function M.analyze(bufnr, opts)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return
  end
  if not acp.is_available() then
    if opts.manual then
      vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    end
    return
  end
  if not opts.manual and not is_interactive() then
    return
  end
  if not opts.manual and is_excluded_buf(bufnr) then
    return
  end

  local total = vim.api.nvim_buf_line_count(bufnr)
  local start_line = opts.start_line or 1
  local end_line = opts.end_line or math.min(total, start_line + config.max_lines - 1)
  if total == 0 or start_line > end_line then
    return
  end

  local slice = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local hash = vim.fn.sha256(string.format("%d:%d:%s", start_line, end_line, table.concat(slice, "\n")))
  local s = get_state(bufnr)
  if not opts.force and s.last_hash == hash then
    return
  end

  s.timer = stop_timer(s.timer)
  if s.in_flight and analysis_session.sid then
    acp.cancel(analysis_session.sid)
  end

  s.req_seq = s.req_seq + 1
  local my_seq = s.req_seq
  local my_tick = vim.b[bufnr].changedtick
  s.in_flight = true
  set_activity("analyzing")

  local cwd = find_root(bufnr)
  local prompt = build_analysis_prompt(bufnr, start_line, end_line)
  ensure_session(analysis_session, cwd, config.max_turns_per_session, function(serr, sid)
    if s.req_seq ~= my_seq then
      return
    end
    if serr then
      s.in_flight = false
      set_activity(nil)
      if opts.manual then
        vim.notify("AI analysis failed: " .. tostring(serr.message or serr), vim.log.levels.ERROR)
      end
      return
    end
    analysis_session.turns = analysis_session.turns + 1
    acp.prompt(sid, prompt, {
      on_done = function(perr, full_text)
        vim.schedule(function()
          if s.req_seq ~= my_seq then
            return
          end
          s.in_flight = false
          set_activity(nil)
          if perr then
            if opts.manual then
              vim.notify("AI analysis error: " .. tostring(perr.message or perr), vim.log.levels.ERROR)
            end
            return
          end
          if not vim.api.nvim_buf_is_valid(bufnr) or vim.b[bufnr].changedtick ~= my_tick then
            return
          end
          s.last_hash = hash
          local line_count = vim.api.nvim_buf_line_count(bufnr)
          local findings = M._parse_findings(full_text, line_count)
          apply_diagnostics(bufnr, findings)
          if opts.manual then
            vim.notify(string.format("AI analysis done: %d suggestion(s).", #findings), vim.log.levels.INFO)
          end
        end)
      end,
    })
  end)
end

local function find_suggestion_near_cursor(bufnr)
  local s = get_state(bufnr)
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local best, best_idx, best_dist = nil, nil, math.huge
  for i, f in ipairs(s.suggestions) do
    if f.suggestion then
      local dist = 0
      if line < f.line then
        dist = f.line - line
      elseif line > f.end_line then
        dist = line - f.end_line
      end
      if dist <= 2 and dist < best_dist then
        best = f
        best_idx = i
        best_dist = dist
      end
    end
  end
  return best, best_idx
end

function M.fix_at_cursor()
  local bufnr = vim.api.nvim_get_current_buf()
  local f, idx = find_suggestion_near_cursor(bufnr)
  if not f then
    vim.notify("No AI fix suggestion near cursor.", vim.log.levels.INFO)
    return
  end
  open_diff_preview(
    bufnr,
    f.line,
    f.end_line,
    f.suggestion,
    string.format("AI Fix: %s (<CR>/a: apply, q: close)", f.title),
    function()
      local s = get_state(bufnr)
      if idx and s.suggestions[idx] == f then
        table.remove(s.suggestions, idx)
        apply_diagnostics(bufnr, s.suggestions)
      end
    end
  )
end

function M.list_suggestions()
  local bufnr = vim.api.nvim_get_current_buf()
  local s = get_state(bufnr)
  if #s.suggestions == 0 then
    vim.notify("No AI suggestions for current buffer.", vim.log.levels.INFO)
    return
  end
  local items = {}
  for _, f in ipairs(s.suggestions) do
    local fix_mark = f.suggestion and " [FIX]" or ""
    items[#items + 1] = {
      bufnr = bufnr,
      lnum = f.line,
      col = 1,
      finding = f,
      display = string.format("L%-4d [%-8s] %s%s — %s", f.line, f.category, f.title, fix_mark, f.message),
    }
  end
  require("inkstone.plugins.picker").open({
    title = "AI Suggestions",
    items = items,
    on_choice = function(choice)
      vim.cmd("normal! m'")
      pcall(vim.api.nvim_win_set_cursor, 0, { choice.lnum, 0 })
      vim.cmd("normal! zz")
      if choice.finding.suggestion then
        M.fix_at_cursor()
      end
    end,
  })
end

function M.refactor(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end
  local start_line, end_line
  if opts.start_line and opts.end_line then
    start_line, end_line = opts.start_line, opts.end_line
  else
    local l1, l2 = get_visual_range()
    local total = vim.api.nvim_buf_line_count(bufnr)
    if l1 and l2 and opts.visual then
      start_line, end_line = l1, l2
    else
      local cur = vim.api.nvim_win_get_cursor(0)[1]
      start_line = math.max(1, cur - 20)
      end_line = math.min(total, cur + 20)
    end
  end

  local function run_refactor(instruction)
    if not instruction or vim.trim(instruction) == "" then
      instruction = "优化重构、修复潜在 bug 并提升可读性"
    end
    local ft = vim.bo[bufnr].filetype
    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    local prompt = table.concat({
      "You are a refactoring assistant inside Neovim. Do NOT call any tools or modify files.",
      "Instruction: " .. instruction,
      "Return ONLY the replacement code wrapped inside a single markdown code block (```" .. ft .. " ... ```), preserving indentation style.",
      "",
      "File: " .. vim.api.nvim_buf_get_name(bufnr),
      "```" .. ft,
      table.concat(lines, "\n"),
      "```",
    }, "\n")

    local cwd = find_root(bufnr)
    set_activity("refactoring")
    ensure_session(chat_session, cwd, nil, function(serr, sid)
      if serr then
        set_activity(nil)
        vim.notify("AI refactor failed: " .. tostring(serr.message or serr), vim.log.levels.ERROR)
        return
      end
      acp.prompt(sid, prompt, {
        on_done = function(perr, full_text)
          vim.schedule(function()
            set_activity(nil)
            if perr then
              vim.notify("AI refactor error: " .. tostring(perr.message or perr), vim.log.levels.ERROR)
              return
            end
            local code = M._extract_code_block(full_text)
            if code == "" then
              vim.notify("AI returned empty refactor output.", vim.log.levels.WARN)
              return
            end
            open_diff_preview(bufnr, start_line, end_line, code, "AI Refactor (<CR>/a: apply, q: close)")
          end)
        end,
      })
    end)
  end

  if opts.instruction then
    run_refactor(opts.instruction)
  else
    vim.ui.input({ prompt = "AI refactor instruction", default = "优化重构并修复潜在 bug" }, run_refactor)
  end
end

function M.ask(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  if not acp.is_available() then
    vim.notify("ACP agent CLI not found in PATH.", vim.log.levels.WARN)
    return
  end

  local start_line, end_line
  if opts.start_line and opts.end_line then
    start_line, end_line = opts.start_line, opts.end_line
  elseif opts.visual then
    start_line, end_line = get_visual_range()
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  if not start_line or not end_line then
    local cur = vim.api.nvim_win_get_cursor(0)[1]
    start_line = math.max(1, cur - 30)
    end_line = math.min(total, cur + 30)
  end

  local function run_ask(question)
    if not question or vim.trim(question) == "" then
      return
    end
    local ft = vim.bo[bufnr].filetype
    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    local prompt = table.concat({
      "Answer concisely in Chinese without calling file-edit tools.",
      "Question: " .. question,
      "",
      string.format("Context (%s:%d-%d):", vim.api.nvim_buf_get_name(bufnr), start_line, end_line),
      "```" .. ft,
      table.concat(lines, "\n"),
      "```",
    }, "\n")

    local ui = require("inkstone.plugins.ui")
    if ask_win and vim.api.nvim_win_is_valid(ask_win) then
      pcall(vim.api.nvim_win_close, ask_win, true)
    end
    ask_buf, ask_win = ui.float_win({ "Thinking..." }, {
      title = "AI Ask (<C-c>: cancel, q: close)",
      filetype = "markdown",
      wrap = true,
      width = math.min(82, math.max(40, vim.o.columns - 10)),
      height = math.min(20, math.max(8, math.floor(vim.o.lines * 0.55))),
    })
    vim.keymap.set("n", "<C-c>", function()
      M.cancel()
    end, { buffer = ask_buf, silent = true, nowait = true, desc = "Cancel AI request" })

    local acc = ""
    local cwd = find_root(bufnr)
    set_activity("asking")
    ensure_session(chat_session, cwd, nil, function(serr, sid)
      if serr then
        set_activity(nil)
        if ask_buf and vim.api.nvim_buf_is_valid(ask_buf) then
          vim.bo[ask_buf].modifiable = true
          vim.api.nvim_buf_set_lines(ask_buf, 0, -1, false, { "Error: " .. tostring(serr.message or serr) })
          vim.bo[ask_buf].modifiable = false
        end
        return
      end
      active_ask_sid = sid
      acp.prompt(sid, prompt, {
        on_chunk = function(chunk, kind)
          if kind ~= "agent_message_chunk" or chunk == "" then
            return
          end
          acc = acc .. chunk
          vim.schedule(function()
            if not ask_buf or not vim.api.nvim_buf_is_valid(ask_buf) then
              return
            end
            local render_lines = vim.split(acc:gsub("\r\n", "\n"), "\n", { plain = true })
            vim.bo[ask_buf].modifiable = true
            vim.api.nvim_buf_set_lines(ask_buf, 0, -1, false, render_lines)
            vim.bo[ask_buf].modifiable = false
            if ask_win and vim.api.nvim_win_is_valid(ask_win) then
              ui.update_scrollbar(ask_win)
            end
          end)
        end,
        on_done = function(perr)
          active_ask_sid = nil
          set_activity(nil)
          if perr then
            vim.schedule(function()
              if ask_buf and vim.api.nvim_buf_is_valid(ask_buf) then
                vim.bo[ask_buf].modifiable = true
                vim.api.nvim_buf_set_lines(ask_buf, -1, -1, false, { "", "Error: " .. tostring(perr.message or perr) })
                vim.bo[ask_buf].modifiable = false
              end
            end)
          end
        end,
      })
    end)
  end

  if opts.question then
    run_ask(opts.question)
  else
    vim.ui.input({ prompt = "Ask AI" }, run_ask)
  end
end

function M.toggle_auto()
  config.auto = not config.auto
  vim.notify("AI auto-analysis: " .. (config.auto and "ON" or "OFF"), vim.log.levels.INFO)
  refresh_statusline()
end

function M.clear(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local s = buf_state[bufnr]
  if s then
    s.timer = stop_timer(s.timer)
    s.suggestions = {}
    s.last_hash = nil
  end
  vim.diagnostic.reset(diag_ns, bufnr)
  clear_echo_hint()
  refresh_statusline()
end

function M.cancel()
  if active_ask_sid then
    acp.cancel(active_ask_sid)
  end
  if analysis_session.sid then
    acp.cancel(analysis_session.sid)
  end
  for _, s in pairs(buf_state) do
    s.timer = stop_timer(s.timer)
    s.in_flight = false
  end
  set_activity(nil)
end

function M.show_status()
  local st = acp.status()
  local lines = {
    "AI (ACP) Status",
    string.rep("-", 52),
    "Available:      " .. tostring(st.available),
    "Process state:  " .. tostring(st.state),
    "Busy:           " .. tostring(current_activity() or "idle"),
    "Command:        " .. table.concat(st.cmd, " "),
    "Auto-analysis:  " .. (config.auto and "ON" or "OFF") .. string.format(" (debounce=%dms)", config.debounce_ms),
    "Agent:          " .. (st.agent_info and (tostring(st.agent_info.name) .. " " .. tostring(st.agent_info.version)) or "(not initialized)"),
    "Last error:     " .. tostring(st.last_error or "none"),
    "Analysis SID:   " .. tostring(analysis_session.sid or "none"),
    "Chat SID:       " .. tostring(chat_session.sid or "none"),
  }
  if #st.stderr_tail > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Recent stderr:"
    local start = math.max(1, #st.stderr_tail - 10)
    for i = start, #st.stderr_tail do
      lines[#lines + 1] = "  " .. st.stderr_tail[i]
    end
  end
  require("inkstone.plugins.ui").float_win(lines, {
    title = "AI (ACP) Status",
    filetype = "inkstone_help",
  })
end

--- Lightweight pure-memory statusline badge descriptor with animated spinner while ACP works.
---@param bufnr integer
---@return table|nil  { text = string, hl = string }
function M.status_badge(bufnr)
  if not acp.is_available() then
    return nil
  end
  local activity = current_activity()
  if activity then
    local frame = spinner_frames[spinner_idx] or spinner_frames[1]
    return { text = frame .. " ACP:" .. activity, hl = "InkstoneAiBusy" }
  end
  if not config.auto then
    return { text = "AI:off", hl = "InkstoneStatusMuted" }
  end
  local s = buf_state[bufnr]
  local n = s and #s.suggestions or 0
  if n > 0 then
    return { text = "AI:" .. n, hl = "InkstoneAiBadge" }
  end
  return { text = "AI", hl = "InkstoneStatusMuted" }
end

local function schedule_auto(bufnr)
  if not config.auto or not is_interactive() or is_excluded_buf(bufnr) then
    return
  end
  if vim.fn.pumvisible() == 1 then
    return
  end
  local s = get_state(bufnr)
  s.timer = stop_timer(s.timer)
  s.timer = vim.uv.new_timer()
  s.timer:start(config.debounce_ms, 0, vim.schedule_wrap(function()
    s.timer = stop_timer(s.timer)
    M.analyze(bufnr, { force = false, manual = false })
  end))
end

function M.setup()
  if vim.g.inkstone_ai_auto ~= nil then
    config.auto = vim.g.inkstone_ai_auto == true or vim.g.inkstone_ai_auto == 1
  end
  if tonumber(vim.g.inkstone_ai_debounce_ms) then
    config.debounce_ms = tonumber(vim.g.inkstone_ai_debounce_ms)
  end

  acp.on_busy_change(function()
    sync_spinner()
  end)

  acp.on_exit(function()
    analysis_session = { cwd = nil, sid = nil, turns = 0 }
    chat_session = { cwd = nil, sid = nil }
    active_ask_sid = nil
    for _, s in pairs(buf_state) do
      s.in_flight = false
    end
    set_activity(nil)
  end)

  local group = vim.api.nvim_create_augroup("InkstoneAi", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
    group = group,
    callback = function(ev)
      schedule_auto(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(ev)
      if not config.auto or not is_interactive() or is_excluded_buf(ev.buf) then
        return
      end
      local s = get_state(ev.buf)
      s.timer = stop_timer(s.timer)
      M.analyze(ev.buf, { force = false, manual = false })
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    callback = function()
      hint_timer = stop_timer(hint_timer)
      hint_timer = vim.uv.new_timer()
      hint_timer:start(120, 0, vim.schedule_wrap(function()
        hint_timer = stop_timer(hint_timer)
        update_cursor_hint()
      end))
    end,
  })
  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = function()
      hint_timer = stop_timer(hint_timer)
      clear_echo_hint()
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      local s = buf_state[ev.buf]
      if s then
        s.timer = stop_timer(s.timer)
        buf_state[ev.buf] = nil
      end
    end,
  })

  -- Backend-agnostic user commands (:Ai*)
  vim.api.nvim_create_user_command("AiAnalyze", function(args)
    if args.range > 0 then
      M.analyze(0, { force = true, manual = true, start_line = args.line1, end_line = args.line2 })
    else
      M.analyze(0, { force = true, manual = true })
    end
  end, { range = true, desc = "Analyze buffer or selection via ACP" })
  vim.api.nvim_create_user_command("AiFix", M.fix_at_cursor, { desc = "Preview and apply AI fix at cursor" })
  vim.api.nvim_create_user_command("AiList", M.list_suggestions, { desc = "List AI suggestions in picker" })
  vim.api.nvim_create_user_command("AiRefactor", function(args)
    local opts = {}
    if args.range > 0 then
      opts.start_line = args.line1
      opts.end_line = args.line2
    end
    if args.args ~= "" then
      opts.instruction = args.args
    end
    M.refactor(opts)
  end, { nargs = "?", range = true, desc = "Refactor selection or block via ACP" })
  vim.api.nvim_create_user_command("AiAsk", function(args)
    local opts = {}
    if args.range > 0 then
      opts.start_line = args.line1
      opts.end_line = args.line2
    end
    if args.args ~= "" then
      opts.question = args.args
    end
    M.ask(opts)
  end, { nargs = "?", range = true, desc = "Ask AI about current code (streaming float)" })
  vim.api.nvim_create_user_command("AiToggle", M.toggle_auto, { desc = "Toggle real-time AI auto-analysis" })
  vim.api.nvim_create_user_command("AiClear", function() M.clear(0) end, { desc = "Clear AI diagnostics" })
  vim.api.nvim_create_user_command("AiCancel", M.cancel, { desc = "Cancel in-flight ACP request" })
  vim.api.nvim_create_user_command("AiStatus", M.show_status, { desc = "Show ACP server status" })
  vim.api.nvim_create_user_command("AiRestart", function()
    acp.restart(function(err)
      if err then
        vim.notify("ACP restart failed: " .. tostring(err.message or err), vim.log.levels.ERROR)
      else
        vim.notify("ACP restarted.", vim.log.levels.INFO)
      end
    end)
  end, { desc = "Restart ACP server" })

  -- Keymaps (<leader>a* namespace — verified conflict-free)
  local map = vim.keymap.set
  map("n", "<leader>aa", function() M.analyze(0, { force = true, manual = true }) end, { desc = "AI: analyze buffer" })
  map("v", "<leader>aa", function()
    local l1, l2 = get_visual_range()
    M.analyze(0, { force = true, manual = true, start_line = l1, end_line = l2 })
  end, { desc = "AI: analyze selection" })
  map("n", "<leader>af", M.fix_at_cursor, { desc = "AI: preview & apply fix" })
  map("n", "<leader>al", M.list_suggestions, { desc = "AI: list suggestions" })
  map("n", "<leader>ar", function() M.refactor({ visual = false }) end, { desc = "AI: refactor block" })
  map("v", "<leader>ar", function() M.refactor({ visual = true }) end, { desc = "AI: refactor selection" })
  map("n", "<leader>ac", function() M.ask({ visual = false }) end, { desc = "AI: ask about code" })
  map("v", "<leader>ac", function() M.ask({ visual = true }) end, { desc = "AI: ask about selection" })
  map("n", "<leader>at", M.toggle_auto, { desc = "AI: toggle auto-analysis" })
  map("n", "<leader>ax", function() M.clear(0) end, { desc = "AI: clear diagnostics" })
  map("n", "<leader>as", M.show_status, { desc = "AI: ACP status" })
end

-- Expose internals for headless testing.
M._diag_ns = diag_ns
M._ask_win = function() return (ask_win and vim.api.nvim_win_is_valid(ask_win)) and ask_win or nil end
M._ask_buf = function() return (ask_buf and vim.api.nvim_buf_is_valid(ask_buf)) and ask_buf or nil end
M._spinner_running = function() return spinner_timer ~= nil end

return M
