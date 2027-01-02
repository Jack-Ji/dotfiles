-- Pure-Lua async Git two-way sync engine for Inkstone's global Org notes directory.
local platform = require("inkstone.core.platform")
local M = {}

local sync_state = _G._inkstone_org_sync_state or {
  state = "idle", -- idle | syncing | ok | conflict | error | no_repo
  last_sync_at = 0,
  last_msg = "",
  branch = nil,
  remote = nil,
  conflict_files = {},
}

local sync_timer, pending_probe
_G._inkstone_org_sync_state = sync_state

local function refresh_statusline()
  local stl = package.loaded["inkstone.plugins.statusline"]
  if type(stl) == "table" and type(stl.notify_activity_change) == "function" then
    pcall(stl.notify_activity_change)
  else
    vim.schedule(function()
      pcall(vim.cmd, "redrawstatus")
    end)
  end
end

local function ensure_dir(dir)
  if dir and dir ~= "" and vim.fn.isdirectory(dir) == 0 then
    vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
  end
end

local function has_git_dir(org_dir)
  return org_dir and org_dir ~= "" and vim.fn.isdirectory(platform.join(org_dir, ".git")) == 1
end

local function is_nothing_to_commit(res)
  local combined = (tostring(res and res.stdout or "") .. "\n" .. tostring(res and res.stderr or "")):lower()
  return combined:find("nothing to commit", 1, true) ~= nil
    or combined:find("nothing added to commit", 1, true) ~= nil
    or combined:find("no changes added to commit", 1, true) ~= nil
end

local function run_git(dir, args, cb)
  if vim.fn.executable("git") == 0 then
    vim.schedule(function()
      cb({ code = 127, stdout = "", stderr = "git not found in PATH" })
    end)
    return
  end
  local cmd = { "git", "-C", dir }
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = a
  end
  local done = vim.schedule_wrap(cb)
  local ok, err = pcall(vim.system, platform.resolve_cmd(cmd), {
    text = true, timeout = 30000, env = { GIT_TERMINAL_PROMPT = "0", LC_ALL = "C" },
  }, done)
  if not ok then done({ code = 127, stdout = "", stderr = tostring(err) }) end
end

local function check_unresolved_conflicts(org_dir, cb)
  local git_dir = platform.join(org_dir, ".git")
  local in_progress = vim.fn.isdirectory(platform.join(git_dir, "rebase-merge")) == 1
    or vim.fn.isdirectory(platform.join(git_dir, "rebase-apply")) == 1
    or vim.fn.filereadable(platform.join(git_dir, "MERGE_HEAD")) == 1
    or vim.fn.filereadable(platform.join(git_dir, "CHERRY_PICK_HEAD")) == 1
  run_git(org_dir, { "ls-files", "-u" }, function(ures)
    if ures.code ~= 0 then cb(nil, {}, "git ls-files -u failed"); return end
    local files, seen = {}, {}
    if ures.code == 0 and ures.stdout then
      for line in ures.stdout:gmatch("[^\r\n]+") do
        local f = line:match("\t(.+)$")
        if f and f ~= "" and not seen[f] then
          seen[f] = true
          files[#files + 1] = f
        end
      end
    end
    if #files > 0 then
      cb(true, files)
    elseif in_progress then
      cb(true, { "(rebase/merge in progress)" })
    else
      cb(false, {})
    end
  end)
end

local function set_status(new_state, msg)
  sync_state.state = new_state
  sync_state.last_msg = msg or ""
  refresh_statusline()
end

function M.status()
  return vim.deepcopy(sync_state)
end

function M.is_syncing()
  return sync_state.in_flight == true or sync_state.state == "syncing"
end

function M.status_badge()
  if sync_state.state == "conflict" then
    return { text = "ORG:conflict", hl = "InkstoneStatusDiagError" }
  elseif sync_state.state == "error" then
    return { text = "ORG:err", hl = "InkstoneStatusDiagError" }
  end
  return nil
end

function M._parse_shortstat(out)
  local s = tostring(out or "")
  local files = tonumber(s:match("(%d+)%s+file[s]?%s+changed")) or 0
  local ins = tonumber(s:match("(%d+)%s+insertion")) or 0
  local del = tonumber(s:match("(%d+)%s+deletion")) or 0
  if files == 0 and ins == 0 and del == 0 then
    return nil
  end
  return { files = files, ins = ins, del = del }
end

function M._format_sync_summary(local_stat, pull_stat, branch, has_remote)
  local function fmt_stat(label, st)
    if not st then
      return nil
    end
    return string.format("%s %d 文件 (+%d/-%d)", label, st.files, st.ins, st.del)
  end
  local parts = {}
  local ls = fmt_stat("本地提交", local_stat)
  local ps = fmt_stat("拉取合并", pull_stat)
  if ls then parts[#parts + 1] = ls end
  if ps then parts[#parts + 1] = ps end
  if #parts == 0 then
    if has_remote then
      return string.format("已是最新 (%s)，无变更", branch or "main")
    end
    return "本地仓库已干净（无 origin 远端）"
  end
  local prefix = has_remote and string.format("同步完成 (%s): ", branch or "main") or "本地提交完成（无 origin 远端）: "
  return prefix .. table.concat(parts, "; ")
end

function M.stop_timers()
  pending_probe = nil
  if sync_timer then
    pcall(function()
      sync_timer:stop()
      sync_timer:close()
    end)
    sync_timer = nil
  end
end

--- Initialize org_dir as a Git repository with optional origin remote.
---@param org_dir string
---@param remote_url string|nil
---@param cb function|nil  cb(ok, msg)
function M.init_repo(org_dir, remote_url, cb)
  if sync_state.in_flight then
    if cb then cb(false, "Org sync already in progress.") end
    return
  end
  local function done(ok, msg)
    sync_state.in_flight = false
    refresh_statusline()
    if cb then
      cb(ok, msg)
    end
  end

  ensure_dir(org_dir)
  M.stop_timers()
  sync_state.in_flight = true
  set_status("syncing", "initializing...")
  local function ensure_gitignore()
    local gi = platform.join(org_dir, ".gitignore")
    if vim.fn.filereadable(gi) == 1 then return true end
    local ok, err = require("inkstone.core.file").create_lines(gi, { ".DS_Store", "*.swp", "*.swo", "*~" })
    if not ok then
      set_status("error", tostring(err))
      done(false, sync_state.last_msg)
    end
    return ok
  end

  local function commit_initial(ok_status, ok_msg)
    run_git(org_dir, { "add", "-A" }, function(ares)
      if ares.code ~= 0 then
        local err = vim.trim(ares.stderr or ares.stdout or "git add failed")
        set_status("error", err)
        done(false, err)
        return
      end
      run_git(org_dir, { "status", "--porcelain" }, function(sres)
        if sres.code ~= 0 then
          local err = vim.trim(sres.stderr or sres.stdout or "git status failed")
          set_status("error", err)
          done(false, err)
          return
        end
        if vim.trim(sres.stdout or "") == "" then
          set_status("ok", ok_status)
          done(true, ok_msg)
          return
        end
        run_git(org_dir, { "commit", "-m", "org: initial notes" }, function(cres)
          if cres.code ~= 0 and not is_nothing_to_commit(cres) then
            local err = vim.trim(cres.stderr or cres.stdout or "git commit failed")
            set_status("error", err)
            done(false, "initial commit failed: " .. err)
            return
          end
          set_status("ok", ok_status)
          done(true, ok_msg)
        end)
      end)
    end)
  end

  local function configure_remote()
    local url = type(remote_url) == "string" and vim.trim(remote_url) or ""
    if url == "" then
      run_git(org_dir, { "rev-parse", "--verify", "HEAD" }, function(hres)
        if hres.code == 0 then
          set_status("ok", "repository initialized")
          done(true, "Org git repo ready: " .. org_dir)
          return
        end
        commit_initial("repository initialized", "Org git repo initialized: " .. org_dir)
      end)
      return
    end
    run_git(org_dir, { "remote", "get-url", "origin" }, function(rres)
      local remote_args = rres.code == 0
        and { "remote", "set-url", "origin", url }
        or { "remote", "add", "origin", url }
      run_git(org_dir, remote_args, function(sres)
        if sres.code ~= 0 then
          set_status("error", vim.trim(sres.stderr or "failed to set remote"))
          done(false, sync_state.last_msg)
          return
        end
        sync_state.remote = url
        run_git(org_dir, { "rev-parse", "--verify", "HEAD" }, function(hres)
          if hres.code == 0 then
            set_status("ok", "remote configured: " .. url)
            done(true, "Org git remote configured: " .. url)
            return
          end
          commit_initial("initialized with remote", "Org git repo initialized with remote: " .. url)
        end)
      end)
    end)
  end

  if has_git_dir(org_dir) then
    if ensure_gitignore() then configure_remote() end
    return
  end

  run_git(org_dir, { "init", "-b", "main" }, function(ires)
    if ires.code ~= 0 then
      -- Fallback for older git versions without -b
      run_git(org_dir, { "init" }, function(ires2)
        if ires2.code ~= 0 then
          set_status("error", vim.trim(ires2.stderr or "git init failed"))
          done(false, sync_state.last_msg)
          return
        end
        if ensure_gitignore() then configure_remote() end
      end)
      return
    end
    if ensure_gitignore() then configure_remote() end
  end)
end

function M._format_sync_error(err)
  local s = tostring(err or "git sync failed")
  if s:find("Permission denied (publickey", 1, true)
    or s:find("Could not read from remote repository", 1, true)
    or s:find("Host key verification failed", 1, true)
  then
    return s .. "（排查提示：请检查 ssh-add -l / ~/.ssh/config 公钥配置，或执行 :Org sync init <remote_url> 更新远端地址）"
  end
  return s
end

--- Perform async two-way Git sync: add -> commit -> pull --rebase --autostash -> push.
---@param org_dir string
---@param opts table|nil  { manual = boolean }
---@param cb function|nil  cb(ok, msg)
function M.sync(org_dir, opts, cb)
  opts = opts or {}
  local function done(ok, msg)
    sync_state.in_flight = false
    refresh_statusline()
    if opts.manual then
      vim.notify("[Org Sync] " .. tostring(msg), ok and vim.log.levels.INFO or vim.log.levels.WARN)
    elseif ok then
      pcall(vim.api.nvim_echo, { { "[Org Sync] " .. tostring(msg), "DiagnosticInfo" } }, false, {})
    end
    if cb then
      cb(ok, msg)
    end
  end

  if sync_state.in_flight then
    if opts.manual then
      vim.notify("[Org Sync] sync already in progress.", vim.log.levels.INFO)
    end
    return
  end
  if not has_git_dir(org_dir) then
    set_status("no_repo", "not a git repository (run :Org sync init)")
    if opts.manual then
      vim.notify("[Org Sync] " .. org_dir .. " is not a git repo. Run :Org sync init [remote_url] first.", vim.log.levels.WARN)
    end
    if cb then
      cb(false, sync_state.last_msg)
    end
    return
  end

  M.stop_timers()
  sync_state.in_flight = true
  sync_state.conflict_files = {}
  set_status("syncing", "syncing...")

  local function do_push(branch, local_stat, pull_stat)
    run_git(org_dir, { "push", "-u", "origin", branch }, function(pres)
      if pres.code ~= 0 then
        local err = M._format_sync_error(vim.trim(pres.stderr or pres.stdout or "git push failed"))
        set_status("error", err)
        done(false, "push failed: " .. err)
        return
      end
      sync_state.last_sync_at = os.time()
      local summary = M._format_sync_summary(local_stat, pull_stat, branch, true)
      sync_state.last_summary = summary
      set_status("ok", summary)
      done(true, summary)
    end)
  end

  local function do_pull_then_push(branch, local_stat)
    run_git(org_dir, { "ls-remote", "--heads", "origin", branch }, function(lres)
      if lres.code ~= 0 then
        local err = M._format_sync_error(vim.trim(lres.stderr or "failed to contact remote"))
        set_status("error", err)
        done(false, "remote check failed: " .. err)
        return
      end
      if vim.trim(lres.stdout or "") == "" then
        -- Empty remote branch: push directly.
        do_push(branch, local_stat, nil)
        return
      end
      run_git(org_dir, { "rev-parse", "HEAD" }, function(hres)
        local before_head = (hres.code == 0 and vim.trim(hres.stdout or "") ~= "") and vim.trim(hres.stdout) or nil
        run_git(org_dir, { "pull", "--rebase", "--autostash", "origin", branch }, function(pull_res)
          if pull_res.code == 0 then
            if before_head then
              run_git(org_dir, { "diff", "--shortstat", before_head, "HEAD" }, function(sdres)
                local pull_stat = sdres.code == 0 and M._parse_shortstat(sdres.stdout) or nil
                if pull_stat then
                  vim.schedule(function() pcall(vim.cmd, "checktime") end)
                end
                do_push(branch, local_stat, pull_stat)
              end)
            else
              do_push(branch, local_stat, nil)
            end
            return
          end
          run_git(org_dir, { "diff", "--name-only", "--diff-filter=U" }, function(dres)
            local files = {}
            for line in (dres.stdout or ""):gmatch("[^\r\n]+") do
              local clean = vim.trim(line)
              if clean ~= "" then
                files[#files + 1] = clean
              end
            end
            if #files > 0 then
              sync_state.conflict_files = files
              local msg = "conflict in: " .. table.concat(files, ", ")
              set_status("conflict", msg)
              done(false, msg)
            else
              local err = M._format_sync_error(vim.trim(pull_res.stderr or pull_res.stdout or "git pull failed"))
              set_status("error", err)
              done(false, "pull failed: " .. err)
            end
          end)
        end)
      end)
    end)
  end

  local branch
  local function after_commit(local_stat)
    run_git(org_dir, { "remote", "get-url", "origin" }, function(rres)
      if rres.code ~= 0 then
        sync_state.remote = nil
        sync_state.last_sync_at = os.time()
        local summary = M._format_sync_summary(local_stat, nil, nil, false)
        sync_state.last_summary = summary
        set_status("ok", summary)
        done(true, summary)
        return
      end
      sync_state.remote = vim.trim(rres.stdout or "")
      do_pull_then_push(branch, local_stat)
    end)
  end

  local function checked(has_conflict, files, err)
    if err then
      set_status("error", err)
      done(false, err)
      return
    end
    if has_conflict then
      sync_state.conflict_files = files
      local msg = "unresolved conflict in: " .. table.concat(files, ", ")
      set_status("conflict", msg)
      done(false, msg)
      return
    end
    run_git(org_dir, { "status", "--porcelain" }, function(sres)
      if sres.code ~= 0 then
        local err = vim.trim(sres.stderr or "git status failed")
        set_status("error", err)
        done(false, err)
        return
      end
      if vim.trim(sres.stdout or "") == "" then
        after_commit(nil)
        return
      end
      run_git(org_dir, { "add", "-A" }, function(ares)
        if ares.code ~= 0 then
          local err = vim.trim(ares.stderr or "git add failed")
          set_status("error", err)
          done(false, err)
          return
        end
        run_git(org_dir, { "diff", "--cached", "--shortstat" }, function(stres)
          local local_stat = stres.code == 0 and M._parse_shortstat(stres.stdout) or nil
          local msg = "org: sync " .. os.date("%Y-%m-%d %H:%M:%S")
          run_git(org_dir, { "commit", "-m", msg }, function(cres)
            if cres.code ~= 0 then
              if is_nothing_to_commit(cres) then
                after_commit(nil)
                return
              end
              local err = vim.trim(cres.stderr or cres.stdout or "git commit failed")
              set_status("error", err)
              done(false, "commit failed: " .. err)
              return
            end
            after_commit(local_stat)
          end)
        end)
      end)
    end)
  end
  run_git(org_dir, { "symbolic-ref", "--short", "HEAD" }, function(res)
    branch = vim.trim(res.stdout or "")
    if res.code ~= 0 or branch == "" then
      set_status("error", "Org sync requires a checked-out branch")
      done(false, sync_state.last_msg)
      return
    end
    sync_state.branch = branch
    check_unresolved_conflicts(org_dir, checked)
  end)
end

function M.schedule_auto_sync(org_dir, debounce_ms)
  if not has_git_dir(org_dir) then
    return
  end
  M.stop_timers()
  local timer = assert(vim.uv.new_timer())
  sync_timer = timer
  timer:start(debounce_ms or 5000, 0, vim.schedule_wrap(function()
    if sync_timer ~= timer then return end
    M.stop_timers()
    pending_probe = timer
    run_git(org_dir, { "remote", "get-url", "origin" }, function(rres)
      if pending_probe ~= timer then return end
      pending_probe = nil
      if rres.code == 0 then M.sync(org_dir, { manual = false }) end
    end)
  end))
end

function M.confirm_sync(org_dir, cb)
  if sync_state.in_flight or not has_git_dir(org_dir) then
    return M.sync(org_dir, { manual = true }, cb)
  end
  require("inkstone.plugins.ui").confirm("提交笔记修改并双向同步 Org 仓库？", {
    confirm_label = "确认同步",
  }, function(confirmed)
    if confirmed then M.sync(org_dir, { manual = true }, cb) end
  end)
end

function M.show_status(org_dir)
  local function render(logs, branch, remote)
    local last_str = sync_state.last_sync_at > 0 and os.date("%Y-%m-%d %H:%M:%S", sync_state.last_sync_at) or "never"
    local lines = {
      "Inkstone Org Git Sync Status",
      string.rep("─", 60),
      "Directory:    " .. tostring(org_dir),
      "Git Repo:     " .. tostring(has_git_dir(org_dir)),
      "Branch:       " .. tostring(branch or sync_state.branch or "n/a"),
      "Remote:       " .. tostring(remote or sync_state.remote or "(none)"),
      "State:        " .. tostring(sync_state.state),
      "Last Sync:    " .. last_str,
      "Last Message: " .. tostring(sync_state.last_msg ~= "" and sync_state.last_msg or "n/a"),
    }
    if #sync_state.conflict_files > 0 then
      lines[#lines + 1] = "Conflicts:    " .. table.concat(sync_state.conflict_files, ", ")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Recent Commits:"
    if #logs == 0 then
      lines[#lines + 1] = "  (none)"
    else
      for _, l in ipairs(logs) do
        lines[#lines + 1] = "  " .. l
      end
    end
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui then
      local buf = ui.float_win(lines, {
        status_hints = { label = "Org Sync", hints = { { "s", "同步" }, { "q", "关闭" } } },
        title = "Org Sync Status",
        filetype = "inkstone_help",
        width = math.min(math.max(64, vim.o.columns - 10), 96),
        height = math.min(math.max(12, #lines + 2), math.floor(vim.o.lines * 0.7)),
      })
      ui.style_kv_buf(buf)
      vim.keymap.set("n", "s", function()
        M.confirm_sync(org_dir)
      end, { buf = buf, silent = true, nowait = true })
    end
  end

  if not has_git_dir(org_dir) then
    render({}, nil, nil)
    return
  end
  run_git(org_dir, { "symbolic-ref", "--short", "HEAD" }, function(bres)
    local branch = bres.code == 0 and vim.trim(bres.stdout or "") or nil
    run_git(org_dir, { "remote", "get-url", "origin" }, function(rres)
      local remote = rres.code == 0 and vim.trim(rres.stdout or "") or nil
      run_git(org_dir, { "log", "-n", "8", "--oneline" }, function(lres)
        local logs = {}
        if lres.code == 0 then
          for line in (lres.stdout or ""):gmatch("[^\r\n]+") do
            logs[#logs + 1] = line
          end
        end
        render(logs, branch, remote)
      end)
    end)
  end)
end

return M
