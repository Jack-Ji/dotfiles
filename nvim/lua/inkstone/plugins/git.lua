-- Real-time inline git gutter (vim.text.diff), hunk actions, blame float, and :Git panel.
local platform = require("inkstone.core.platform")
local M = {}

local ns = vim.api.nvim_create_namespace("InkstoneGitGutter")
local cache = {} -- bufnr -> { git_root, rel_path, index_text, hunks, summary, timer }

local function normalize_eol(text)
  if not text then
    return ""
  end
  return (text:gsub("\r\n", "\n"))
end

local function buf_text(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if #lines == 0 then
    return ""
  end
  return table.concat(lines, "\n") .. (vim.bo[bufnr].endofline and "\n" or "")
end

local function compute_hunks(old_text, new_text)
  local ok, raw = pcall(vim.text.diff, normalize_eol(old_text), normalize_eol(new_text), { result_type = "indices" })
  if not ok or type(raw) ~= "table" then
    return {}, { added = 0, changed = 0, removed = 0 }
  end
  local hunks = {}
  local added, changed, removed = 0, 0, 0
  for _, h in ipairs(raw) do
    local s_old, c_old, s_new, c_new = h[1], h[2], h[3], h[4]
    local kind
    if c_old == 0 then
      kind = "add"
      added = added + c_new
    elseif c_new == 0 then
      kind = "delete"
      removed = removed + c_old
    else
      kind = "change"
      changed = changed + math.max(c_old, c_new)
    end
    hunks[#hunks + 1] = {
      kind = kind,
      start_old = s_old,
      count_old = c_old,
      start_new = s_new,
      count_new = c_new,
    }
  end
  return hunks, { added = added, changed = changed, removed = removed }
end

local function render_signs(bufnr, hunks)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  local max_line = vim.api.nvim_buf_line_count(bufnr)
  for _, h in ipairs(hunks or {}) do
    if h.kind == "delete" then
      local line = math.max(1, math.min(h.start_new, max_line))
      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, line - 1, 0, {
        sign_text = "▁",
        sign_hl_group = "InkstoneGitDelete",
        priority = 10,
      })
    else
      local hl = h.kind == "add" and "InkstoneGitAdd" or "InkstoneGitChange"
      for l = h.start_new, h.start_new + h.count_new - 1 do
        if l >= 1 and l <= max_line then
          pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, l - 1, 0, {
            sign_text = "▎",
            sign_hl_group = hl,
            priority = 10,
          })
        end
      end
    end
  end
end

function M.update_hunks(bufnr)
  local info = cache[bufnr]
  if not info or info.index_text == nil or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local hunks, summary = compute_hunks(info.index_text, buf_text(bufnr))
  info.tick = vim.api.nvim_buf_get_changedtick(bufnr)
  info.hunks = hunks
  info.summary = summary
  render_signs(bufnr, hunks)
end

--- Public helper used in tests to verify vim.diff hunk calculation directly.
function M._compute_hunks(old_text, new_text)
  return compute_hunks(old_text, new_text)
end

function M.status_summary(bufnr)
  local info = cache[bufnr]
  return info and info.summary or nil
end

function M.refresh_index(bufnr)
  if not vim.api.nvim_buf_is_loaded(bufnr) then return end
  local old = cache[bufnr]
  if old and old.timer then old.timer:stop(); old.timer:close(); old.timer = nil end
  local file = vim.api.nvim_buf_get_name(bufnr)
  local info = { file = file }
  cache[bufnr] = info
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  if vim.bo[bufnr].buftype ~= "" or file == "" or vim.fn.executable("git") == 0 then return end
  local function current()
    return cache[bufnr] == info and vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_name(bufnr) == file
  end
  local dir = vim.fn.fnamemodify(file, ":p:h")
  vim.system({ "git", "-C", dir, "rev-parse", "--show-toplevel" }, { text = true }, vim.schedule_wrap(function(res)
    if not current() or res.code ~= 0 then return end
    local root = platform.normalize((res.stdout or ""):gsub("\n$", ""))
    local rel = platform.relative_to(file, root)
    if not rel or rel == "" then return end
    vim.system({ "git", "-C", root, "show", ":" .. rel }, {}, vim.schedule_wrap(function(index)
      if not current() or index.code ~= 0 then return end
      local raw = index.stdout or ""
      if raw:find("\0", 1, true) then return end
      info.git_root, info.rel_path = root, rel
      info.raw, info.index_text = raw, normalize_eol(raw)
      M.update_hunks(bufnr)
    end))
  end))
end

local function hunk_at_cursor(bufnr)
  local info = cache[bufnr]
  if info and info.file ~= vim.api.nvim_buf_get_name(bufnr) then M.refresh_index(bufnr); return end
  if info and info.index_text and info.tick ~= vim.api.nvim_buf_get_changedtick(bufnr) then M.update_hunks(bufnr) end
  if not info or not info.index_text or not info.hunks then
    return nil
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  for _, h in ipairs(info.hunks) do
    local first = math.max(1, h.start_new)
    local last = math.max(first, h.start_new + math.max(1, h.count_new) - 1)
    if line >= first and line <= last then
      return h
    end
  end
  return nil
end

local function nav_hunk(dir)
  local bufnr = vim.api.nvim_get_current_buf()
  local info = cache[bufnr]
  if not info or not info.hunks or #info.hunks == 0 then
    vim.notify("No git hunks in buffer.", vim.log.levels.INFO)
    return
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  if dir > 0 then
    for _, h in ipairs(info.hunks) do
      local target = math.max(1, h.start_new)
      if target > line then
        pcall(vim.api.nvim_win_set_cursor, 0, { target, 0 })
        return
      end
    end
    pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, info.hunks[1].start_new), 0 })
  else
    for i = #info.hunks, 1, -1 do
      local target = math.max(1, info.hunks[i].start_new)
      if target < line then
        pcall(vim.api.nvim_win_set_cursor, 0, { target, 0 })
        return
      end
    end
    pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, info.hunks[#info.hunks].start_new), 0 })
  end
end

local function split_lines(text)
  if not text or text == "" then
    return {}
  end
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  return lines
end

function M.preview_hunk()
  local bufnr = vim.api.nvim_get_current_buf()
  local info = cache[bufnr]
  local h = hunk_at_cursor(bufnr)
  if not info or not h then
    vim.notify("No hunk at cursor.", vim.log.levels.INFO)
    return
  end
  local old_lines = split_lines(info.index_text)
  local new_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local diff_lines = {
    string.format("@@ -%d,%d +%d,%d @@", h.start_old, h.count_old, h.start_new, h.count_new),
  }
  for i = h.start_old, h.start_old + h.count_old - 1 do
    if old_lines[i] ~= nil then
      diff_lines[#diff_lines + 1] = "-" .. old_lines[i]
    end
  end
  for i = h.start_new, h.start_new + h.count_new - 1 do
    if new_lines[i] ~= nil then
      diff_lines[#diff_lines + 1] = "+" .. new_lines[i]
    end
  end
  require("inkstone.plugins.ui").float_win(diff_lines, {
    title = "Git Hunk",
    filetype = "diff",
  })
end

local function confirm_hunk(action, danger, apply)
  local bufnr = vim.api.nvim_get_current_buf()
  local info = cache[bufnr]
  local h = hunk_at_cursor(bufnr)
  if not h or not info.git_root then
    vim.notify("No hunk at cursor.", vim.log.levels.INFO)
    return
  end
  local tick, raw = info.tick, info.raw
  require("inkstone.plugins.ui").confirm(
    string.format("%s Git Hunk（L%d）？", action, h.start_new),
    { confirm_label = "确认" .. action, danger = danger },
    function(confirmed)
      if not confirmed then return end
      if not vim.api.nvim_buf_is_loaded(bufnr) or cache[bufnr] ~= info or info.raw ~= raw
        or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick or vim.api.nvim_buf_get_name(bufnr) ~= info.file then
        vim.notify("Git Hunk 已变化，请重新选择。", vim.log.levels.WARN)
        return
      end
      apply(bufnr, info, h)
    end
  )
end

local function reset_hunk(bufnr, info, h)
  local old_lines = split_lines(info.index_text)
  local replacement = {}
  for i = h.start_old, h.start_old + h.count_old - 1 do
    if old_lines[i] ~= nil then
      replacement[#replacement + 1] = old_lines[i]
    end
  end
  local s_row = math.max(0, h.start_new - 1)
  local e_row = s_row + h.count_new
  if h.kind == "delete" then
    s_row = math.max(0, h.start_new)
    e_row = s_row
  end
  local at_end = e_row == vim.api.nvim_buf_line_count(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, s_row, e_row, false, replacement)
  if at_end then vim.bo[bufnr].endofline = info.index_text:sub(-1) == "\n" end
  M.update_hunks(bufnr)
end

function M.reset_hunk()
  confirm_hunk("重置", true, reset_hunk)
end

local function stage_hunk(bufnr, info, h)
  local new_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local patch = {
    "diff --git a/" .. info.rel_path .. " b/" .. info.rel_path,
    "--- a/" .. info.rel_path,
    "+++ b/" .. info.rel_path,
    string.format("@@ -%d,%d +%d,%d @@", h.start_old, h.count_old, h.start_new, h.count_new),
  }
  local raw_lines = split_lines(info.raw)
  local crlf = info.raw:find("\r\n", 1, true) ~= nil
  local function append(sign, text, no_eol)
    patch[#patch + 1] = sign .. text
    if no_eol then patch[#patch + 1] = "\\ No newline at end of file" end
  end
  for i = h.start_old, h.start_old + h.count_old - 1 do
    append("-", raw_lines[i], i == #raw_lines and info.raw:sub(-1) ~= "\n")
  end
  for i = h.start_new, h.start_new + h.count_new - 1 do
    local no_eol = i == #new_lines and not vim.bo[bufnr].endofline
    append("+", new_lines[i] .. (crlf and not no_eol and "\r" or ""), no_eol)
  end
  local patch_text = table.concat(patch, "\n") .. "\n"

  vim.system(
    { "git", "-C", info.git_root, "apply", "--cached", "--unidiff-zero", "-" },
    { stdin = patch_text },
    function(res)
      vim.schedule(function()
        if res.code == 0 then
          vim.notify("Hunk staged.", vim.log.levels.INFO)
          M.refresh_index(bufnr)
        else
          vim.notify("Stage failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
        end
      end)
    end
  )
end

function M.stage_hunk()
  confirm_hunk("暂存", false, stage_hunk)
end

function M.blame_line()
  if vim.fn.executable("git") == 0 then
    vim.notify("git executable not found in PATH.", vim.log.levels.WARN)
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  if file == "" then return end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local dir = vim.fn.fnamemodify(file, ":p:h")
  vim.system({ "git", "-C", dir, "blame", "-L", lnum .. "," .. lnum, "--porcelain", "--", file }, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.notify("Git blame unavailable.", vim.log.levels.INFO)
        return
      end
      local out = res.stdout or ""
      local sha = out:match("^(%x+)")
      local author = out:match("\nauthor ([^\n]+)") or "unknown"
      local summary = out:match("\nsummary ([^\n]+)") or ""
      local atime = tonumber(out:match("\nauthor%-time (%d+)") or "0") or 0
      local date = atime > 0 and os.date("%Y-%m-%d %H:%M", atime) or ""
      local ui = require("inkstone.plugins.ui")
      local bbuf = ui.float_win({
        string.format("Commit:  %s", (sha or ""):sub(1, 10)),
        string.format("Author:  %s", author),
        string.format("Date:    %s", date),
        string.format("Summary: %s", summary),
      }, {
        title = "Git Blame",
        filetype = "inkstone_blame",
      })
      ui.style_kv_buf(bbuf, nil, { no_title = true })
    end)
  end)
end

function M.diff_this()
  local bufnr = vim.api.nvim_get_current_buf()
  local info = cache[bufnr]
  if not info or not info.index_text then
    vim.notify("File is not tracked in git index.", vim.log.levels.INFO)
    return
  end
  local ft = vim.bo[bufnr].filetype
  local src_lines = split_lines(info.index_text)
  vim.cmd("diffthis")
  vim.cmd("leftabove vnew")
  local dbuf = vim.api.nvim_get_current_buf()
  vim.bo[dbuf].buftype = "nofile"
  vim.bo[dbuf].bufhidden = "wipe"
  vim.bo[dbuf].filetype = ft
  vim.api.nvim_buf_set_lines(dbuf, 0, -1, false, src_lines)
  vim.bo[dbuf].modifiable = false
  vim.b[dbuf].inkstone_status_hints = { label = "Git Index", hints = { { "]c/[c", "差异" }, { "q", "关闭" } } }
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buf = dbuf })
  vim.api.nvim_buf_set_name(dbuf, "index://" .. dbuf .. "/" .. info.rel_path)
  vim.cmd("diffthis")
end

-- Interactive :Git status panel.
function M.status_panel()
  if vim.fn.executable("git") == 0 then
    vim.notify("git executable not found in PATH.", vim.log.levels.WARN)
    return
  end
  local cwd = vim.fn.getcwd()
  vim.system({ "git", "-C", cwd, "rev-parse", "--show-toplevel" }, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.notify("Not inside a git repository.", vim.log.levels.WARN)
        return
      end
      local git_root = platform.normalize(vim.trim(res.stdout or ""))
      local buf = vim.api.nvim_create_buf(false, true)
      vim.bo[buf].filetype = "inkstone_git"
      vim.bo[buf].buftype = "nofile"
      vim.bo[buf].bufhidden = "wipe"
      vim.bo[buf].swapfile = false
      vim.bo[buf].buflisted = false
      local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
      if ok_ui and type(ui.attach_panel_scroll) == "function" then
        ui.attach_panel_scroll(buf)
      end

      vim.cmd("botright 14split")
      local win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win, buf)
      vim.wo[win].number = false
      vim.wo[win].relativenumber = false
      vim.wo[win].signcolumn = "no"
      vim.wo[win].cursorline = true
      vim.wo[win].winbar = " Git Status"
      vim.wo[win].winhighlight = "Normal:InkstoneSidebar,NormalNC:InkstoneSidebar,WinBar:InkstoneSidebarWinBar,WinBarNC:InkstoneSidebarWinBarNC"

      local git_panel_ns = vim.api.nvim_create_namespace("InkstoneGitPanel")
      local entries = {}
      local generation = 0
      local function reload()
        generation = generation + 1
        local request = generation
        vim.system({ "git", "-C", git_root, "status", "--porcelain", "--branch", "-z" }, {}, function(res2)
          vim.schedule(function()
            if request ~= generation or not vim.api.nvim_buf_is_valid(buf) then return end
            entries = {}
            local ui_mod = require("inkstone.plugins.ui")
            local div_w = vim.api.nvim_win_is_valid(win) and (vim.api.nvim_win_get_width(win) - 2) or 60
            local lines = {
              "Git Status  (" .. vim.fn.fnamemodify(git_root, ":t") .. ")",
              ui_mod.divider(div_w),
            }
            local hls = {
              { 0, 0, -1, "Title" },
              { 1, 0, -1, "FloatBorder" },
            }
            local file_count = 0
            if res2.code == 0 and res2.stdout then
              for code, rel in platform.git_status_entries(res2.stdout) do
                local r0 = #lines
                lines[#lines + 1] = code .. " " .. rel:gsub("\n", "\\n")
                if code == "##" then
                  hls[#hls + 1] = { r0, 0, 2, "InkstoneFeedbackMuted" }
                  hls[#hls + 1] = { r0, 3, -1, "InkstoneOrgDate" }
                else
                  entries[#lines] = rel
                  file_count = file_count + 1
                  local ch = code:sub(1, 1)
                  local c2 = code:sub(2, 2)
                  local chl = (ch == "A" or c2 == "A") and "InkstoneGitAdd"
                    or (ch == "D" or c2 == "D") and "InkstoneGitDelete"
                    or (ch == "?" or c2 == "?") and "InkstoneExplorerGitUntracked"
                    or "InkstoneGitChange"
                  hls[#hls + 1] = { r0, 0, 2, chl }
                end
              end
            end
            if file_count == 0 then
              local er0 = #lines
              lines[#lines + 1] = "  (working tree clean)"
              hls[#hls + 1] = { er0, 0, -1, "InkstoneFeedbackMuted" }
            end
            vim.bo[buf].modifiable = true
            vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
            vim.bo[buf].modifiable = false
            vim.api.nvim_buf_clear_namespace(buf, git_panel_ns, 0, -1)
            for _, h in ipairs(hls) do
              ui_mod.add_hl(buf, git_panel_ns, h[4], h[1], h[2], h[3])
            end
          end)
        end)
      end

      local function current_path()
        local row = vim.api.nvim_win_get_cursor(win)[1]
        return entries[row]
      end

      local function update_index(rel, action)
        if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf or current_path() ~= rel then
          vim.notify("Git 选择已变化，请重新选择。", vim.log.levels.WARN)
          return
        end
        local function run_cmd(cmd)
          vim.system(cmd, { text = true }, vim.schedule_wrap(function(res)
            if res.code ~= 0 then
              vim.notify("Git " .. action .. " failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
            end
            if vim.api.nvim_buf_is_valid(buf) then reload() end
          end))
        end
        if action == "reset" then
          vim.system({ "git", "-C", git_root, "rev-parse", "--verify", "-q", "HEAD" }, { text = true }, vim.schedule_wrap(function(hres)
            if hres.code == 0 then
              run_cmd({ "git", "-C", git_root, "--literal-pathspecs", "reset", "HEAD", "--", rel })
            else
              run_cmd({ "git", "-C", git_root, "--literal-pathspecs", "rm", "--cached", "--", rel })
            end
          end))
        else
          run_cmd({ "git", "-C", git_root, "--literal-pathspecs", "add", "--", rel })
        end
      end

      local o = { buf = buf, silent = true, nowait = true }
      vim.keymap.set("n", "s", function()
        local rel = current_path()
        if not rel then return end
        require("inkstone.plugins.ui").confirm(
          "暂存文件 " .. rel .. " (git add)？",
          {
            confirm_label = "确认暂存",
            cancel_label = "取消",
            cancel_msg = "[Git] 已取消暂存",
          },
          function(confirmed)
            if not confirmed then return end
            update_index(rel, "add")
          end
        )
      end, o)
      vim.keymap.set("n", "u", function()
        local rel = current_path()
        if not rel then return end
        require("inkstone.plugins.ui").confirm(
          "取消暂存文件 " .. rel .. " (git reset HEAD)？",
          {
            confirm_label = "确认取消暂存",
            cancel_label = "取消",
            cancel_msg = "[Git] 已取消操作",
            danger = true,
          },
          function(confirmed)
            if not confirmed then return end
            update_index(rel, "reset")
          end
        )
      end, o)
      vim.keymap.set("n", "d", function()
        local rel = current_path()
        if not rel then return end
        vim.system({ "git", "-C", git_root, "--literal-pathspecs", "diff", "--", rel }, { text = true }, function(dres)
          vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(buf) then return end
            local dlines = split_lines(dres.stdout)
            if #dlines == 0 then dlines = { "(no unstaged diff)" } end
            require("inkstone.plugins.ui").float_win(dlines, { title = "Diff: " .. rel, filetype = "diff", status_hints = { label = "Git Diff", hints = { { "q", "关闭" }, { "<C-f/b>", "翻页" } } } })
          end)
        end)
      end, o)
      vim.keymap.set("n", "c", function()
        vim.ui.input({ prompt = "Commit message" }, function(msg)
          if not msg or msg == "" then return end
          vim.system({ "git", "-C", git_root, "commit", "-m", msg }, { text = true }, function(cres)
            vim.schedule(function()
              if cres.code == 0 then
                vim.notify("Committed.", vim.log.levels.INFO)
                reload()
              else
                vim.notify("Commit failed: " .. vim.trim(cres.stderr or ""), vim.log.levels.ERROR)
              end
            end)
          end)
        end)
      end, o)
      vim.keymap.set("n", "R", reload, o)
      vim.keymap.set("n", "q", function()
        if vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_close(win, true)
        end
      end, o)

      reload()
    end)
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("InkstoneGit", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "BufFilePost", "FocusGained" }, {
    group = group,
    callback = function(ev)
      M.refresh_index(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    callback = function(ev)
      local info = cache[ev.buf]
      if not info or info.index_text == nil then
        return
      end
      if info.timer then
        info.timer:stop()
        info.timer:close()
      end
      info.timer = vim.uv.new_timer()
      local timer = info.timer
      timer:start(200, 0, vim.schedule_wrap(function()
        if info.timer ~= timer or cache[ev.buf] ~= info then return end
        if info.timer then
          info.timer:stop()
          info.timer:close()
          info.timer = nil
        end
        M.update_hunks(ev.buf)
      end))
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      local info = cache[ev.buf]
      if info and info.timer then
        info.timer:stop()
        info.timer:close()
      end
      cache[ev.buf] = nil
    end,
  })

  vim.api.nvim_create_user_command("Git", function(args)
    if args.args == "" then
      M.status_panel()
    else
      vim.cmd("!git " .. args.args)
    end
  end, { nargs = "*", desc = "Open interactive Git status panel or run git subcommand" })

  local map = vim.keymap.set
  map("n", "]h", function() nav_hunk(1) end, { desc = "Git: next hunk" })
  map("n", "[h", function() nav_hunk(-1) end, { desc = "Git: previous hunk" })
  map("n", "<leader>gp", M.preview_hunk, { desc = "Git: preview hunk" })
  map("n", "<leader>gr", M.reset_hunk, { desc = "Git: reset hunk" })
  map("n", "<leader>gs", M.stage_hunk, { desc = "Git: stage hunk" })
  map("n", "<leader>gb", M.blame_line, { desc = "Git: blame line" })
  map("n", "<leader>gd", M.diff_this, { desc = "Git: diff against index" })
  map("n", "<leader>gg", M.status_panel, { desc = "Git: status panel" })
end

return M
