-- Kaiju editor sessions are local to one project. Never persist the API key.
local platform = require("inkstone.core.platform")
local M = {}

local DEFAULT_SUBCOMMANDS = { "info", "selection", "validate", "build", "play", "playtest", "rebuild", "reboot", "sync" }
local BUILD_MODES = { "debug", "release" }
local SYNC_SUBCOMMANDS = { "status" }
local PLAYTEST_TIMEOUT_MIN = 1
local PLAYTEST_TIMEOUT_MAX = 600
local PROBE_TIMEOUT_MS = 4000
local ACTION_TIMEOUT_MS = 15000
local REFRESH_INTERVAL_MS = 15000
local REBUILD_POLL_INTERVAL_MS = 1500
local REBUILD_STATUS_TIMEOUT_MS = 95000
local REBUILD_MAX_DURATION_MS = 300000
local REBUILD_MAX_POLL_ERRORS = 3
local SYNC_INTERVAL_SEC = 86400
local SYNC_ERROR_BACKOFF_SEC = 3600
local SYNC_STARTUP_DELAY_MS = 5000
local SYNC_LOCAL_TIMEOUT_MS = 15000
local SYNC_PANEL_TICK_MS = 1000
local SYNC_LOG_MAX = 40
local SYNC_INSIGHT_PREFIX = "Kaiju 上游"

local actions = {
  build = "editor.build",
  play = "editor.buildAndRun",
  playtest = "editor.runPlaytest",
  rebuild = "editor.rebuildPlugins",
}

local aux_fts = {
  inkstone_explorer = true,
  inkstone_outline = true,
  inkstone_git = true,
  inkstone_blame = true,
  inkstone_help = true,
  inkstone_kaiju = true,
  inkstone_kaiju_sync = true,
}

function M.is_embedded()
  return vim.g.inkstone_kaiju_embedded == true
end

local quit_cmd_map = {
  q = "q", qu = "q", qui = "q", quit = "q",
  wq = "wq", wqu = "wq", wqui = "wq", wquit = "wq",
  x = "x", xi = "x", xit = "x",
  qa = "qa", qal = "qa", qall = "qa",
  wqa = "wqa", wqal = "wqa", wqall = "wqa",
  cq = "cq", cqu = "cq", cqui = "cq", cquit = "cq",
}

local function parse_quit_cmdline(raw)
  local s = vim.trim(tostring(raw or ""))
  if s == "" then return nil end
  -- Strip optional leading :silent[!] / :confirm / :conf modifiers.
  while true do
    local rest = s:match("^silent!?%s+(.+)$")
      or s:match("^sil!?%s+(.+)$")
      or s:match("^confirm%s+(.+)$")
      or s:match("^conf%s+(.+)$")
    if not rest then break end
    s = rest
  end
  local cmd, bang = s:match("^(%a+)(!?)$")
  if not cmd then return nil end
  local kind = quit_cmd_map[cmd]
  if not kind then return nil end
  if kind == "cq" then
    return "qa", true
  end
  return kind, bang == "!"
end

local function is_aux_win(w)
  if not vim.api.nvim_win_is_valid(w) then return false end
  local b = vim.api.nvim_win_get_buf(w)
  return aux_fts[vim.bo[b].filetype] == true or vim.bo[b].buftype ~= ""
end

local function list_non_float_wins()
  local non_float = {}
  local editor_wins = {}
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        non_float[#non_float + 1] = w
        if not is_aux_win(w) then
          editor_wins[#editor_wins + 1] = w
        end
      end
    end
  end
  return non_float, editor_wins
end

local function find_next_listed_normal_buf(cur_buf)
  local alt = vim.fn.bufnr("#")
  if alt > 0 and alt ~= cur_buf and vim.api.nvim_buf_is_valid(alt) and vim.bo[alt].buflisted and vim.bo[alt].buftype == "" then
    return alt
  end
  local candidate = nil
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= cur_buf and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
      candidate = b
    end
  end
  return candidate
end

local function is_empty_unnamed_buf(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return false end
  if vim.bo[buf].buftype ~= "" or vim.bo[buf].modified or vim.api.nvim_buf_get_name(buf) ~= "" then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  return #lines == 1 and lines[1] == ""
end

local function close_buf_keep_win(win, buf, force)
  if not force and vim.bo[buf].modified and vim.bo[buf].buftype == "" then
    vim.notify("[Kaiju] E37: No write since last change (add ! to override)", vim.log.levels.ERROR)
    return false
  end
  local next_buf = find_next_listed_normal_buf(buf)
  if next_buf then
    vim.api.nvim_win_set_buf(win, next_buf)
    pcall(vim.api.nvim_buf_delete, buf, { force = force })
    return true
  end
  if is_empty_unnamed_buf(buf) then
    pcall(vim.api.nvim_echo, { { "[Kaiju] 嵌入式 Neovim 保留最后一个窗口", "Comment" } }, false, {})
    return true
  end
  local empty = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(win, empty)
  pcall(vim.api.nvim_buf_delete, buf, { force = force })
  return true
end

function M._exec_quit(kind, bang)
  bang = bang == true
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  if kind == "qa" or kind == "wqa" then
    if kind == "wqa" then
      local ok, err = pcall(vim.cmd, bang and "wall!" or "wall")
      if not ok then
        vim.notify("[Kaiju] " .. tostring(err), vim.log.levels.ERROR)
        return false
      end
    elseif not bang then
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified and vim.bo[b].buftype == "" then
          vim.notify("[Kaiju] E37: No write since last change (add ! to override)", vim.log.levels.ERROR)
          return false
        end
      end
    end
    pcall(vim.cmd, "tabonly!")
    pcall(vim.cmd, "only!")
    win = vim.api.nvim_get_current_win()
    local empty = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(win, empty)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if b ~= empty and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
        pcall(vim.api.nvim_buf_delete, b, { force = bang })
      end
    end
    pcall(vim.api.nvim_echo, { { "[Kaiju] 已关闭所有缓冲区并保留窗口", "Comment" } }, false, {})
    return true
  end

  if kind == "wq" or kind == "x" then
    local wcmd = kind == "wq" and (bang and "write!" or "write") or (bang and "update!" or "update")
    local ok, err = pcall(vim.cmd, wcmd)
    if not ok then
      vim.notify("[Kaiju] " .. tostring(err), vim.log.levels.ERROR)
      return false
    end
  end

  if vim.api.nvim_win_get_config(win).relative ~= "" then
    pcall(vim.cmd, bang and "quit!" or "quit")
    return true
  end
  local non_float, editor_wins = list_non_float_wins()
  if #non_float <= 1 or ((not is_aux_win(win)) and #editor_wins <= 1) then
    return close_buf_keep_win(win, buf, bang)
  end
  pcall(vim.cmd, bang and "quit!" or "quit")
  return true
end

local schedule_embedded_sync

-- Desktop launches often omit the Node manager's bin directory. Never source
-- a shell profile or search the project for executables.
local function nvm_bin(root)
  if root:sub(1, 1) ~= "/" then return end
  local versions = platform.join(root, "versions", "node")
  if vim.fn.isdirectory(versions) == 0 then return end
  local alias = "default"
  -- nvm stores lts/* as a second alias pointing to the release name.
  for _ = 1, 3 do
    local file = platform.join(root, "alias", alias)
    if vim.fn.filereadable(file) == 0 then break end
    local ok, lines = pcall(vim.fn.readfile, file, "", 1)
    if not ok then return end
    alias = vim.trim(lines[1] or "")
    if not alias:match("^lts/[%w*%-]+$") then break end
  end
  local prefix = alias:gsub("^v", "")
  local best
  for name in vim.fs.dir(versions) do
    local v = name:match("^v(%d+%.%d+%.%d+)$")
    if v and (alias == "default" or alias == "node" or vim.startswith(v .. ".", prefix .. "."))
      and (not best or vim.version.gt(v, best)) and vim.fn.isdirectory(platform.join(versions, name, "bin")) == 1 then
      best = v
    end
  end
  if best then return platform.join(versions, "v" .. best, "bin") end
end

local function extend_embedded_path()
  local sep = platform.is_win and ";" or ":"
  local path = vim.env.PATH or ""
  local seen = {}
  for _, dir in ipairs(vim.split(path, sep, { plain = true, trimempty = true })) do
    seen[platform.path_key(dir)] = true
  end
  local function add(dir)
    if not dir or dir:find(sep, 1, true) then return end
    if not (dir:sub(1, 1) == "/" or (platform.is_win and dir:match("^%a:[/\\]"))) or vim.fn.isdirectory(dir) == 0 then return end
    local key = platform.path_key(dir)
    if seen[key] then return end
    seen[key] = true
    path = path == "" and dir or path .. sep .. dir
  end
  if platform.is_win then
    add(vim.env.NVM_SYMLINK)
    if vim.env.APPDATA then add(platform.join(vim.env.APPDATA, "npm")) end
  else
    add(vim.env.NVM_BIN)
    local home = vim.uv.os_homedir()
    if home then
      add(platform.join(home, ".local", "bin"))
      local root = vim.env.NVM_DIR or platform.join(home, ".nvm")
      add(nvm_bin(root))
    end
    if platform.is_mac then add("/opt/homebrew/bin") end
    add("/usr/local/bin")
  end
  if path ~= vim.env.PATH then vim.env.PATH = path end
end

function M.enable_embedded()
  extend_embedded_path()
  vim.g.inkstone_kaiju_embedded = true
  vim.env.KAIJU_EMBEDDED = nil
  vim.keymap.set("c", "<CR>", function()
    if vim.fn.getcmdtype() ~= ":" then
      return "<CR>"
    end
    local kind, bang = parse_quit_cmdline(vim.fn.getcmdline())
    if not kind then
      return "<CR>"
    end
    return string.format("<C-u>lua require('inkstone.plugins.kaiju')._exec_quit(%q,%s)<CR>", kind, tostring(bang))
  end, { expr = true, desc = "Keep last Neovim window open in Kaiju" })
  vim.keymap.set("n", "ZZ", function() M._exec_quit("x", false) end, { silent = true, desc = "Kaiju: save and close buffer (keep last window)" })
  vim.keymap.set("n", "ZQ", function() M._exec_quit("q", true) end, { silent = true, desc = "Kaiju: discard and close buffer (keep last window)" })
  for _, lhs in ipairs({ "<C-w>q", "<C-w><C-q>", "<C-w>c", "<C-w><C-c>" }) do
    vim.keymap.set("n", lhs, function() M._exec_quit("q", false) end, { silent = true, desc = "Kaiju: close window or buffer (keep last window)" })
  end
  schedule_embedded_sync(SYNC_STARTUP_DELAY_MS)
end

function M.prepare_host_shutdown(root)
  local target_root = (type(root) == "string" and root ~= "") and root or (active_root or vim.fn.getcwd())
  local ok_sess, sess = pcall(require, "inkstone.plugins.session")
  if ok_sess and type(sess.save_quiet) == "function" and type(sess.kaiju_session_name) == "function" then
    pcall(sess.save_quiet, sess.kaiju_session_name(target_root), {
      close_floats = true,
      close_terminals = true,
      require_named_file = true,
    })
  end
  local chat = package.loaded["inkstone.plugins.ai_chat"]
  if type(chat) == "table" and type(chat.flush) == "function" then
    pcall(chat.flush)
  end
end

function M.restore_embedded_session(root)
  local target_root = (type(root) == "string" and root ~= "") and root or vim.fn.getcwd()
  local ok_sess, sess = pcall(require, "inkstone.plugins.session")
  if ok_sess and type(sess.load_quiet) == "function" and type(sess.kaiju_session_name) == "function" then
    local ok, loaded = pcall(sess.load_quiet, sess.kaiju_session_name(target_root))
    return ok and loaded == true
  end
  return false
end

M._parse_quit_cmdline = parse_quit_cmdline

local function subcommands()
  local ok, stl = pcall(require, "inkstone.plugins.statusline")
  local spec = ok and type(stl.get_command_hints) == "function"
    and (stl.get_command_hints().commands or {}).Kaiju
  if spec and type(spec.subcommands) == "table" and #spec.subcommands > 0 then
    local out = {}
    for _, entry in ipairs(spec.subcommands) do
      if type(entry) == "table" and type(entry[1]) == "string" and entry[1] ~= "" then
        out[#out + 1] = entry[1]
      end
    end
    if #out > 0 then return out end
  end
  return vim.deepcopy(DEFAULT_SUBCOMMANDS)
end

local function same(a, b)
  return type(a) == "string" and a ~= ""
    and type(b) == "string" and b ~= ""
    and platform.path_key(vim.uv.fs_realpath(a) or a) == platform.path_key(vim.uv.fs_realpath(b) or b)
end

local function scrub_secret(str, token)
  local s = tostring(str or "")
  if type(token) ~= "string" or token == "" then return s end
  local out = {}
  local pos = 1
  while true do
    local i, j = s:find(token, pos, true)
    if not i then
      out[#out + 1] = s:sub(pos)
      break
    end
    if i > pos then out[#out + 1] = s:sub(pos, i - 1) end
    out[#out + 1] = "[REDACTED]"
    pos = j + 1
  end
  return table.concat(out)
end

local function first_nonempty_line(str, max_len)
  for line in tostring(str or ""):gmatch("[^\r\n]+") do
    local trimmed = vim.trim(line)
    if trimmed ~= "" then
      if max_len and #trimmed > max_len then
        return trimmed:sub(1, max_len - 3) .. "..."
      end
      return trimmed
    end
  end
  return nil
end

local function config(cwd)
  local target_cwd = (type(cwd) == "string" and cwd ~= "") and cwd or vim.fn.getcwd()
  -- A nested marker makes vim.fs.root return the directory of project.json.
  local database = vim.fs.root(target_cwd, "database/project.json")
  if not database or vim.fn.filereadable(platform.join(database, "project.json")) ~= 1 then
    return nil, nil
  end
  local root = vim.fs.dirname(database)
  local project_env = vim.trim(vim.env.KAIJU_PROJECT or "")
  if project_env ~= "" and not same(project_env, root) then
    return nil, "mismatch"
  end
  local host = package.loaded["inkstone.kaiju_host"]
  host = type(host) == "table" and host or {}
  local exe = vim.trim(vim.env.KAIJU_EDITOR or "")
  local token = (type(host.token) == "string" and host.token ~= "") and host.token or vim.env.KAIJU_MCP_TOKEN
  if exe == "" or type(token) ~= "string" or token == "" then
    return nil, "off"
  end
  local raw_port = vim.trim(vim.env.KAIJU_MCP_PORT or "")
  if raw_port == "" then raw_port = "39393" end
  local port = raw_port:match("^%d+$") and tonumber(raw_port) or nil
  if not port or port % 1 ~= 0 or port < 1 or port > 65535 then
    return nil, "error"
  end
  return { exe = exe, root = root, token = token, args = { "--attach", "--port", tostring(port) } }
end

-- Only refreshers touch the filesystem or spawn the editor. Rendering reads
-- the last verified connection for the current working directory.
local state, active_root, timer, probe_proc, result_win, sync_timer, rebuild_timer
local sync_in_flight = false
local sync_seq = 0
local sync_active_proc = nil
local sync_done_cb = nil
local sync_win = nil
local sync_buf = nil
local sync_panel_timer = nil
local sync_panel_dirty = false
local sync_run = nil
local rebuild_in_flight = false
local rebuild_stage = nil
local rebuild_job_id = nil
local rebuild_started_ms = 0
local rebuild_seq = 0
local generation = 0
local teardown_gen = 0
local active_procs = {}

local function stop_rebuild_timer()
  if rebuild_timer and not rebuild_timer:is_closing() then
    pcall(function()
      rebuild_timer:stop()
      rebuild_timer:close()
    end)
  end
  rebuild_timer = nil
end

local function stop_sync_timer()
  if sync_timer and not sync_timer:is_closing() then
    pcall(function()
      sync_timer:stop()
      sync_timer:close()
    end)
  end
  sync_timer = nil
end

local function stop_sync_panel_timer()
  if sync_panel_timer and not sync_panel_timer:is_closing() then
    pcall(function()
      sync_panel_timer:stop()
      sync_panel_timer:close()
    end)
  end
  sync_panel_timer = nil
end

local function close_sync_win()
  stop_sync_panel_timer()
  if sync_win and vim.api.nvim_win_is_valid(sync_win) then
    pcall(vim.api.nvim_win_close, sync_win, true)
  end
  sync_win = nil
  sync_buf = nil
  sync_panel_dirty = false
end

local function sync_state_path()
  return platform.join(vim.fn.stdpath("state"), "inkstone_kaiju_sync.json")
end

local function load_sync_state()
  local path = sync_state_path()
  if vim.fn.filereadable(path) ~= 1 then return {} end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= "table" then return {} end
  local dok, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  return (dok and type(data) == "table") and data or {}
end

local function save_sync_state(st)
  local path = sync_state_path()
  local dir = vim.fn.fnamemodify(path, ":h")
  if dir and dir ~= "" and vim.fn.isdirectory(dir) == 0 then
    vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
  end
  local ok, encoded = pcall(vim.json.encode, st or {})
  if not ok or type(encoded) ~= "string" then return false end
  return pcall(function()
    require("inkstone.core.file").replace(path, encoded .. "\n")
  end)
end

local function is_kaiju_repo(dir)
  if type(dir) ~= "string" or dir == "" or vim.fn.isdirectory(dir) ~= 1 then
    return false
  end
  local has_git = vim.fn.isdirectory(platform.join(dir, ".git")) == 1
    or vim.fn.filereadable(platform.join(dir, ".git")) == 1
  if not has_git then return false end
  return vim.fn.filereadable(platform.join(dir, "src/editor/editor_mcp.go")) == 1
    or vim.fn.isdirectory(platform.join(dir, "src/editor/editor_plugin")) == 1
end

local function normalize_repo(dir)
  return platform.normalize(vim.uv.fs_realpath(dir) or dir)
end

local function find_kaiju_repo()
  local override = vim.g.inkstone_kaiju_source_dir
  if type(override) == "string" and vim.trim(override) ~= "" then
    local d = vim.trim(override)
    return is_kaiju_repo(d) and normalize_repo(d) or nil
  end
  local env_dir = vim.trim(vim.env.KAIJU_SOURCE_DIR or "")
  if env_dir ~= "" and is_kaiju_repo(env_dir) then
    return normalize_repo(env_dir)
  end
  local exe = vim.trim(vim.env.KAIJU_EDITOR or "")
  if exe ~= "" then
    local cur = vim.fs.dirname(vim.uv.fs_realpath(exe) or exe)
    for _ = 1, 4 do
      if is_kaiju_repo(cur) then
        return normalize_repo(cur)
      end
      local parent = vim.fs.dirname(cur)
      if not parent or parent == cur then break end
      cur = parent
    end
  end
  local home = vim.uv.os_homedir() or ""
  if home ~= "" then
    local fallback = platform.join(home, "dev/kaiju")
    if is_kaiju_repo(fallback) then
      return normalize_repo(fallback)
    end
  end
  return nil
end

local function classify_changed_files(files)
  local mcp, plugin = {}, {}
  local mcp_seen, plugin_seen = {}, {}
  for _, raw in ipairs(files or {}) do
    local p = tostring(raw or ""):gsub("\\", "/")
    if p ~= "" and not p:match("_test%.go$") then
      local is_mcp = p:match("^src/editor/editor_mcp")
        or p:match("^src/editor/.*_mcp[^/]*%.go$")
        or p:match("^src/editor/editor_action")
        or p:match("^src/editor/editor_actions")
        or p:match("^src/editor/automation/")
      local is_plugin = p:match("^src/editor/editor_plugin")
        or p:match("^src/editor/editor_update_plugins%.go$")
        or p:match("^src/editor/editor_workspace/")
        or p:match("^src/editor/editor_workspace_registry/")
        or p:match("^src/editor/editor_workspace_state")
        or p:match("^src/editor/editor_game_interface%.go$")
        or p:match("^src/editor/editor%.go$")
        or p:match("^src/platform/windowing/")
        or p:match("^src/platform/hid/")
        or p:match("^src/engine/host%.go$")
        or p:match("^src/engine/ui/")
        or p:match("^src/rendering/textures/")
      if is_mcp and not mcp_seen[p] then
        mcp_seen[p] = true
        mcp[#mcp + 1] = p
      end
      if is_plugin and not plugin_seen[p] then
        plugin_seen[p] = true
        plugin[#plugin + 1] = p
      end
    end
  end
  return { mcp = mcp, plugin = plugin }
end

M._classify_changed_files = classify_changed_files

local function run_git(repo, git_args, opts, cb)
  if type(opts) == "number" then
    opts = { timeout = opts }
  else
    opts = opts or {}
  end
  local run_gen = teardown_gen
  local expected_sync_seq = opts.sync_seq
  local cmd = vim.list_extend({ "git" }, git_args)
  local rec = { obj = nil, done = false }
  local stderr_chunks = {}
  local stderr_buf = ""
  local last_was_cr = false
  local last_cr_seg = nil
  local function is_stale()
    return run_gen ~= teardown_gen or (expected_sync_seq ~= nil and expected_sync_seq ~= sync_seq)
  end
  local function emit_progress(seg)
    if seg == "" or not opts.on_progress then return end
    vim.schedule(function()
      if is_stale() or rec.done then return end
      opts.on_progress(seg)
    end)
  end
  local function emit_line(seg)
    if seg == "" or not opts.on_line then return end
    vim.schedule(function()
      if is_stale() or rec.done then return end
      opts.on_line(seg)
    end)
  end
  local function consume_stderr(data)
    if not data or data == "" then return end
    stderr_chunks[#stderr_chunks + 1] = data
    stderr_buf = stderr_buf .. data
    while true do
      if last_was_cr then
        if stderr_buf:sub(1, 1) == "\n" then
          local prev = last_cr_seg
          last_was_cr = false
          last_cr_seg = nil
          stderr_buf = stderr_buf:sub(2)
          if prev and prev ~= "" then emit_line(prev) end
        elseif stderr_buf ~= "" then
          last_was_cr = false
          last_cr_seg = nil
        else
          break
        end
      end
      local cr = stderr_buf:find("\r", 1, true)
      local nl = stderr_buf:find("\n", 1, true)
      if not cr and not nl then break end
      if cr and (not nl or cr < nl) then
        if cr < #stderr_buf and stderr_buf:sub(cr + 1, cr + 1) == "\n" then
          local seg = vim.trim(stderr_buf:sub(1, cr - 1))
          stderr_buf = stderr_buf:sub(cr + 2)
          emit_line(seg)
        elseif cr == #stderr_buf then
          local seg = vim.trim(stderr_buf:sub(1, cr - 1))
          stderr_buf = ""
          last_was_cr = true
          last_cr_seg = seg
          emit_progress(seg)
          break
        else
          local seg = vim.trim(stderr_buf:sub(1, cr - 1))
          stderr_buf = stderr_buf:sub(cr + 1)
          emit_progress(seg)
        end
      else
        local seg = vim.trim(stderr_buf:sub(1, nl - 1))
        stderr_buf = stderr_buf:sub(nl + 1)
        emit_line(seg)
      end
    end
  end
  local function finish(ok, stdout, err)
    if rec.done then return end
    rec.done = true
    if rec.obj then
      active_procs[rec.obj] = nil
      if sync_active_proc == rec.obj then sync_active_proc = nil end
    end
    if is_stale() then return end
    cb(ok, stdout or "", err)
  end
  local sys_opts = {
    cwd = repo,
    text = true,
    env = { GIT_TERMINAL_PROMPT = "0" },
  }
  if type(opts.timeout) == "number" and opts.timeout > 0 then
    sys_opts.timeout = opts.timeout
  end
  if opts.stream == true then
    sys_opts.stderr = function(_, data)
      if data and data ~= "" then
        consume_stderr(data)
      end
    end
  end
  local ok, obj = pcall(vim.system, platform.resolve_cmd(cmd), sys_opts, vim.schedule_wrap(function(res)
    res = res or {}
    if opts.stream == true then
      local tail = vim.trim(stderr_buf)
      stderr_buf = ""
      if tail ~= "" and opts.on_line and not is_stale() and not rec.done then
        opts.on_line(tail)
      end
    end
    if res.code == 0 then
      finish(true, res.stdout or "", nil)
      return
    end
    if res.code == 124 then
      finish(false, res.stdout or "", "git command timed out")
      return
    end
    if res.signal and res.signal ~= 0 then
      finish(false, res.stdout or "", "git command terminated (signal " .. tostring(res.signal) .. ")")
      return
    end
    local stderr_all = opts.stream == true and table.concat(stderr_chunks) or (res.stderr or "")
    local detail = first_nonempty_line(stderr_all, 160) or first_nonempty_line(res.stdout, 160) or ("exit " .. tostring(res.code))
    finish(false, res.stdout or "", detail)
  end))
  if not ok then
    finish(false, "", "Cannot start git")
    return
  end
  if obj and not rec.done then
    rec.obj = obj
    active_procs[obj] = rec
    if expected_sync_seq ~= nil then
      sync_active_proc = obj
    end
  end
end

local function split_nonempty_lines(text)
  local out = {}
  for line in tostring(text or ""):gmatch("[^\r\n]+") do
    local t = vim.trim(line)
    if t ~= "" then out[#out + 1] = t end
  end
  return out
end

local function join_sample(list, max_n)
  local out = {}
  for i = 1, math.min(#list, max_n) do
    out[#out + 1] = list[i]
  end
  if #list > max_n then
    out[#out + 1] = string.format("...(+%d)", #list - max_n)
  end
  return table.concat(out, ", ")
end

local function sync_mode_label(mode)
  if mode == "pulled" then return "已自动快进更新 (ff-only)" end
  if mode == "fetched_dirty" then return "工作区有已追踪改动，仅 fetch" end
  if mode == "fetched_diverged" then return "本地分支领先上游，仅 fetch" end
  return "ff-only 合并受阻，仅 fetch"
end

local function notify_activity()
  local stl = package.loaded["inkstone.plugins.statusline"]
  if type(stl) == "table" and type(stl.notify_activity_change) == "function" then
    pcall(stl.notify_activity_change)
  end
  pcall(vim.cmd, "redrawstatus")
end

local function format_sync_clock(ms)
  local sec = math.max(0, math.floor((tonumber(ms) or 0) / 1000))
  return string.format("%02d:%02d", math.floor(sec / 60), sec % 60)
end

local function sync_log(text)
  if not sync_run then return end
  local line = tostring(text or "")
  if line == "" then return end
  local elapsed_ms = math.max(0, vim.uv.now() - (sync_run.started_ms or vim.uv.now()))
  sync_run.logs = sync_run.logs or {}
  sync_run.logs[#sync_run.logs + 1] = string.format("[%s] %s", format_sync_clock(elapsed_ms), line)
  if #sync_run.logs > SYNC_LOG_MAX then
    table.remove(sync_run.logs, 1)
  end
end

function M.is_syncing()
  return sync_in_flight == true
end

function M.sync_elapsed_sec()
  if not sync_in_flight or not sync_run or not sync_run.started_ms then
    return 0
  end
  return math.max(0, math.floor((vim.uv.now() - sync_run.started_ms) / 1000))
end

function M.sync_status()
  return sync_run and vim.deepcopy(sync_run) or nil
end

local function sync_status_hints()
  if sync_in_flight then
    return {
      label = "Kaiju Sync",
      normal = {
        { "c", "取消拉取" },
        { "q/<Esc>", "后台运行" },
        { "<C-f>/<C-b>", "翻页" },
      },
    }
  end
  return {
    label = "Kaiju Sync",
    normal = {
      { "r", "立即同步" },
      { "q/<Esc>", "关闭" },
      { "<C-f>/<C-b>", "翻页" },
    },
  }
end

local function build_sync_lines()
  local ui = require("inkstone.plugins.ui")
  local div = ui.divider(60)
  local st = load_sync_state()
  local r = sync_run
  local lines = {
    "Kaiju Upstream Sync",
    div,
  }
  local function push_kv(key, val)
    if val ~= nil and tostring(val) ~= "" then
      lines[#lines + 1] = string.format("%-12s %s", key .. ":", tostring(val))
    end
  end

  if r then
    local status_str = tostring(r.state or "idle")
    if r.stage and r.stage ~= "" and r.state == "syncing" then
      status_str = "syncing (" .. r.stage .. ")"
    end
    push_kv("Status", status_str)
    push_kv("Repository", r.repo or st.repo or "(not found)")
    push_kv("Upstream", r.upstream or "n/a")
    if r.old_head and r.old_head ~= "" then
      local head_str = r.old_head:sub(1, 7)
      if r.new_head and r.new_head ~= "" and r.new_head ~= r.old_head then
        head_str = head_str .. " -> " .. r.new_head:sub(1, 7)
      end
      push_kv("Local HEAD", head_str)
    elseif st.last_seen_head and st.last_seen_head ~= "" then
      push_kv("Local HEAD", st.last_seen_head:sub(1, 7))
    end
    if r.target_head and r.target_head ~= "" then
      local rem = r.target_head:sub(1, 7)
      if (tonumber(r.behind) or 0) > 0 or (tonumber(r.ahead) or 0) > 0 then
        rem = string.format("%s (behind %d, ahead %d)", rem, tonumber(r.behind) or 0, tonumber(r.ahead) or 0)
      end
      push_kv("Remote", rem)
    end
    push_kv("Command", r.cmd)
    if sync_in_flight then
      push_kv("Elapsed", string.format("%ds (无强制超时，按 c 可随时取消)", M.sync_elapsed_sec()))
    elseif r.finished_ms and r.started_ms then
      push_kv("Elapsed", string.format("%.1fs", math.max(0, (r.finished_ms - r.started_ms) / 1000)))
    end
    if r.live_line and r.live_line ~= "" then
      push_kv("Progress", r.live_line)
    end
    if r.error and r.error ~= "" then
      push_kv("Error", r.error)
    end
    if type(r.mcp) == "table" and #r.mcp > 0 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "MCP Changes:"
      for _, p in ipairs(r.mcp) do
        lines[#lines + 1] = "  " .. p
      end
    end
    if type(r.plugin) == "table" and #r.plugin > 0 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "Plugin API:"
      for _, p in ipairs(r.plugin) do
        lines[#lines + 1] = "  " .. p
      end
    end
    if type(r.commits) == "table" and #r.commits > 0 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "Incoming Commits:"
      for _, c in ipairs(r.commits) do
        lines[#lines + 1] = "  " .. c
      end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Activity Log:"
    if type(r.logs) == "table" and #r.logs > 0 then
      for _, entry in ipairs(r.logs) do
        lines[#lines + 1] = "  " .. entry
      end
    else
      lines[#lines + 1] = "  (no recent output in this session)"
    end
  else
    local repo = find_kaiju_repo() or st.repo
    push_kv("Status", st.last_status or "idle")
    push_kv("Repository", repo or "(not found)")
    if st.last_seen_head and st.last_seen_head ~= "" then
      push_kv("Local HEAD", st.last_seen_head:sub(1, 7))
    end
    if st.last_reported_ref and st.last_reported_ref ~= "" then
      push_kv("Remote", st.last_reported_ref:sub(1, 7))
    end
    if st.pending_base_head and st.pending_base_head ~= "" then
      push_kv("Pending Base", st.pending_base_head:sub(1, 7))
    end
    local last_ts = tonumber(st.last_check_ts) or tonumber(st.last_attempt_ts)
    if last_ts and last_ts > 0 then
      push_kv("Last Check", os.date("%Y-%m-%d %H:%M:%S", last_ts))
    else
      push_kv("Last Check", "never")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Activity Log:"
    lines[#lines + 1] = "  (no recent output in this session)"
  end
  return lines
end

local function render_sync_panel()
  sync_panel_dirty = false
  if not sync_win or not vim.api.nvim_win_is_valid(sync_win) then
    return
  end
  if not sync_buf or not vim.api.nvim_buf_is_valid(sync_buf) then
    return
  end
  local ui = require("inkstone.plugins.ui")
  local lines = build_sync_lines()
  local view
  pcall(vim.api.nvim_win_call, sync_win, function()
    view = vim.fn.winsaveview()
  end)
  vim.bo[sync_buf].modifiable = true
  vim.api.nvim_buf_set_lines(sync_buf, 0, -1, false, lines)
  vim.bo[sync_buf].modifiable = false
  ui.style_kv_buf(sync_buf)
  if view then
    local max_lnum = math.max(1, #lines)
    if view.lnum > max_lnum then view.lnum = max_lnum end
    if view.topline > max_lnum then view.topline = max_lnum end
    pcall(vim.api.nvim_win_call, sync_win, function()
      vim.fn.winrestview(view)
    end)
  end
  ui.update_scrollbar(sync_win)
  pcall(vim.cmd, "redrawstatus")
end

local function schedule_sync_panel_refresh()
  if not sync_win or not vim.api.nvim_win_is_valid(sync_win) then
    return
  end
  if sync_panel_dirty then return end
  sync_panel_dirty = true
  vim.schedule(function()
    if sync_panel_dirty then
      render_sync_panel()
    end
  end)
end

local function ensure_sync_panel_timer()
  if not sync_in_flight or not sync_win or not vim.api.nvim_win_is_valid(sync_win) then
    stop_sync_panel_timer()
    return
  end
  if sync_panel_timer and not sync_panel_timer:is_closing() then
    return
  end
  sync_panel_timer = vim.uv.new_timer()
  sync_panel_timer:start(SYNC_PANEL_TICK_MS, SYNC_PANEL_TICK_MS, vim.schedule_wrap(function()
    if not sync_in_flight or not sync_win or not vim.api.nvim_win_is_valid(sync_win) then
      stop_sync_panel_timer()
      if sync_win and vim.api.nvim_win_is_valid(sync_win) then
        render_sync_panel()
      end
      return
    end
    render_sync_panel()
    notify_activity()
  end))
end

local function confirm_sync(show_panel)
  local seq = sync_seq
  require("inkstone.plugins.ui").confirm("拉取 Kaiju 上游源码并尝试快进合并？", {
    confirm_label = "确认同步",
  }, function(confirmed)
    if confirmed and not sync_in_flight and seq == sync_seq then
      M.sync_upstream({ force = true, show_panel = show_panel })
    end
  end)
end

function M.open_sync_panel()
  if sync_win and vim.api.nvim_win_is_valid(sync_win) then
    pcall(vim.api.nvim_set_current_win, sync_win)
    render_sync_panel()
    ensure_sync_panel_timer()
    return sync_buf, sync_win
  end
  local ui = require("inkstone.plugins.ui")
  local lines = build_sync_lines()
  local width = math.min(math.max(68, vim.o.columns - 12), 96)
  local height = math.min(math.max(16, #lines + 2), math.floor(vim.o.lines * 0.75))
  local buf, win = ui.float_win(lines, {
    title = "Kaiju Upstream Sync",
    filetype = "inkstone_kaiju_sync",
    wrap = true,
    width = width,
    height = height,
    status_hints = sync_status_hints,
  })
  sync_buf = buf
  sync_win = win
  ui.style_kv_buf(buf)
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if sync_win == win then
        stop_sync_panel_timer()
        sync_win = nil
        sync_buf = nil
        sync_panel_dirty = false
      end
    end,
  })
  vim.keymap.set("n", "c", function()
    if not sync_in_flight then
      pcall(vim.api.nvim_echo, { { "[Kaiju] 当前无进行中的同步任务", "Comment" } }, false, {})
      return
    end
    local my_seq = sync_seq
    local stage = (sync_run and sync_run.stage) or "同步中"
    local elapsed = M.sync_elapsed_sec()
    require("inkstone.plugins.ui").confirm(
      string.format("取消当前 Kaiju 上游同步（%s，已耗时 %ds）？", stage, elapsed),
      {
        confirm_label = "确认取消同步",
        cancel_label = "继续同步",
        cancel_msg = "[Kaiju] 继续同步上游源码",
        danger = true,
      },
      function(confirmed)
        if not confirmed then return end
        if sync_in_flight and sync_seq == my_seq then
          M.cancel_sync()
        else
          pcall(vim.api.nvim_echo, { { "[Kaiju] 同步已结束，无需取消", "Comment" } }, false, {})
        end
      end
    )
  end, { buf = buf, silent = true, nowait = true, desc = "Cancel Kaiju upstream sync" })
  vim.keymap.set("n", "r", function()
    if sync_in_flight then
      render_sync_panel()
    else
      confirm_sync(false)
    end
  end, { buf = buf, silent = true, nowait = true, desc = "Run Kaiju upstream sync" })
  ensure_sync_panel_timer()
  return buf, win
end

function M.cancel_sync()
  if not sync_in_flight then
    return false
  end
  sync_seq = sync_seq + 1
  sync_in_flight = false
  local proc = sync_active_proc
  sync_active_proc = nil
  local cb = sync_done_cb
  sync_done_cb = nil
  if proc then
    active_procs[proc] = nil
    pcall(proc.kill, proc, 15)
    if type(proc.is_closing) == "function" then
      vim.defer_fn(function()
        if not proc:is_closing() then
          pcall(proc.kill, proc, 9)
        end
      end, 2000)
    end
  end
  if sync_run then
    sync_run.state = "cancelled"
    sync_run.stage = "已取消"
    sync_run.stage_key = nil
    sync_run.finished_ms = vim.uv.now()
    sync_run.finished_at = os.time()
    sync_run.live_line = ""
    sync_run.error = "已由用户手动取消"
    sync_log("[cancel] 已由用户手动取消")
  end
  local st = load_sync_state()
  st.last_attempt_ts = os.time()
  st.last_status = "cancelled"
  if sync_run and sync_run.repo then
    st.repo = sync_run.repo
  end
  save_sync_state(st)
  stop_sync_panel_timer()
  notify_activity()
  render_sync_panel()
  vim.notify("[Kaiju] 已取消上游源码同步", vim.log.levels.INFO)
  if type(cb) == "function" then
    cb({ status = "cancelled" })
  end
  return true
end

function M.is_rebuilding()
  return rebuild_in_flight == true
end

function M.rebuild_stage()
  return rebuild_stage
end

local function begin_rebuild()
  stop_rebuild_timer()
  rebuild_seq = rebuild_seq + 1
  rebuild_in_flight = true
  rebuild_stage = "starting"
  rebuild_job_id = nil
  rebuild_started_ms = vim.uv.now()
  notify_activity()
  return rebuild_seq
end

local function set_rebuild_stage(seq, stage)
  if not rebuild_in_flight or seq ~= rebuild_seq then return end
  if rebuild_stage == stage then return end
  rebuild_stage = stage
  notify_activity()
end

local function finish_rebuild(seq)
  if seq ~= nil and seq ~= rebuild_seq then return end
  stop_rebuild_timer()
  local was_busy = rebuild_in_flight
  rebuild_in_flight = false
  rebuild_stage = nil
  rebuild_job_id = nil
  rebuild_started_ms = 0
  if was_busy then
    notify_activity()
  end
end

function M.sync_upstream(opts)
  opts = opts or {}
  local force = opts.force == true
  local show_panel = opts.show_panel == true
  local user_cb = type(opts.cb) == "function" and opts.cb or function() end
  if sync_in_flight then
    if show_panel then
      M.open_sync_panel()
    elseif force then
      vim.notify("[Kaiju] 正在同步上游源码，可运行 :Kaiju sync status 查看详情", vim.log.levels.INFO)
    end
    return false
  end
  local repo = find_kaiju_repo()
  if not repo then
    if force then
      vim.notify("[Kaiju] 未找到本地 Kaiju 源码仓库（可设置 KAIJU_SOURCE_DIR）", vim.log.levels.WARN)
    end
    user_cb({ status = "no_repo" })
    return false
  end
  local st = load_sync_state()
  local now = os.time()
  if not force then
    if tonumber(st.last_check_ts) and (now - tonumber(st.last_check_ts)) < SYNC_INTERVAL_SEC then
      user_cb({ status = "throttled" })
      return false
    end
    if st.last_status == "fetch_error" and tonumber(st.last_attempt_ts) and (now - tonumber(st.last_attempt_ts)) < SYNC_ERROR_BACKOFF_SEC then
      user_cb({ status = "backoff" })
      return false
    end
  end
  sync_seq = sync_seq + 1
  local my_seq = sync_seq
  sync_in_flight = true
  sync_done_cb = user_cb
  sync_run = {
    state = "syncing",
    stage = "读取 HEAD",
    stage_key = "head",
    cmd = "git rev-parse HEAD",
    repo = repo,
    upstream = nil,
    old_head = nil,
    target_head = nil,
    new_head = nil,
    behind = 0,
    ahead = 0,
    started_ms = vim.uv.now(),
    finished_ms = nil,
    started_at = now,
    finished_at = nil,
    live_line = "",
    logs = {},
    error = nil,
    mcp = {},
    plugin = {},
    commits = {},
    manual = force,
  }
  sync_log("开始同步上游源码: " .. repo)
  notify_activity()
  if show_panel then
    M.open_sync_panel()
  else
    ensure_sync_panel_timer()
    schedule_sync_panel_refresh()
  end
  local run_gen = teardown_gen
  local function is_current()
    return run_gen == teardown_gen and my_seq == sync_seq
  end
  local function set_stage(stage_key, stage_label, cmd_label)
    if not is_current() or not sync_run then return end
    sync_run.stage_key = stage_key
    sync_run.stage = stage_label
    if cmd_label then sync_run.cmd = cmd_label end
    sync_run.live_line = ""
    schedule_sync_panel_refresh()
  end
  local function done(res)
    if not is_current() then return end
    sync_in_flight = false
    sync_active_proc = nil
    sync_done_cb = nil
    stop_sync_panel_timer()
    if sync_run then
      sync_run.state = res.status or sync_run.state
      sync_run.stage = res.status or sync_run.stage
      sync_run.stage_key = nil
      sync_run.live_line = ""
      sync_run.finished_ms = vim.uv.now()
      sync_run.finished_at = os.time()
      if res.error and res.error ~= "" then
        sync_run.error = res.error
      end
    end
    notify_activity()
    render_sync_panel()
    user_cb(res)
  end
  local function on_stream_progress(seg)
    if not is_current() or not sync_run then return end
    sync_run.live_line = seg
    schedule_sync_panel_refresh()
  end
  local function on_stream_line(seg)
    if not is_current() or not sync_run then return end
    sync_run.live_line = ""
    sync_log(seg)
    schedule_sync_panel_refresh()
  end
  run_git(repo, { "rev-parse", "HEAD" }, {
    timeout = SYNC_LOCAL_TIMEOUT_MS,
    sync_seq = my_seq,
  }, function(ok_head, head_out, head_err)
    if not ok_head then
      st.last_attempt_ts, st.last_status, st.repo = now, "fetch_error", repo
      save_sync_state(st)
      sync_log("读取 HEAD 失败: " .. tostring(head_err))
      if force then vim.notify("[Kaiju] 读取 HEAD 失败: " .. tostring(head_err), vim.log.levels.WARN) end
      return done({ status = "fetch_error", error = head_err })
    end
    local old_head = vim.trim(head_out)
    sync_run.old_head = old_head
    sync_log("本地 HEAD: " .. old_head:sub(1, 7))
    local function proceed_with_upstream(upstream)
      sync_run.upstream = upstream
      set_stage("fetch", "拉取上游 (fetch)", "git fetch --progress")
      sync_log("执行 git fetch --progress（无强制超时，可按 c 取消）")
      run_git(repo, { "fetch", "--progress" }, {
        timeout = nil,
        stream = true,
        sync_seq = my_seq,
        on_progress = on_stream_progress,
        on_line = on_stream_line,
      }, function(ok_fetch, _, fetch_err)
        if not ok_fetch then
          st.last_attempt_ts, st.last_status, st.repo = now, "fetch_error", repo
          save_sync_state(st)
          sync_log("拉取上游失败: " .. tostring(fetch_err))
          if force then vim.notify("[Kaiju] 拉取上游失败: " .. tostring(fetch_err), vim.log.levels.WARN) end
          return done({ status = "fetch_error", error = fetch_err })
        end
        sync_log("fetch 完成")
        set_stage("compare", "比对提交", "git rev-parse " .. upstream)
        run_git(repo, { "rev-parse", upstream }, {
          timeout = SYNC_LOCAL_TIMEOUT_MS,
          sync_seq = my_seq,
        }, function(ok_tgt, tgt_out, tgt_err)
          if not ok_tgt then
            st.last_attempt_ts, st.last_status, st.repo = now, "fetch_error", repo
            save_sync_state(st)
            sync_log("解析上游分支失败: " .. tostring(tgt_err))
            if force then vim.notify("[Kaiju] 解析上游分支失败: " .. tostring(tgt_err), vim.log.levels.WARN) end
            return done({ status = "fetch_error", error = tgt_err })
          end
          local target_head = vim.trim(tgt_out)
          sync_run.target_head = target_head
          run_git(repo, { "rev-list", "--left-right", "--count", "HEAD..." .. upstream }, {
            timeout = SYNC_LOCAL_TIMEOUT_MS,
            sync_seq = my_seq,
          }, function(ok_cnt, cnt_out, cnt_err)
            if not ok_cnt then
              st.last_attempt_ts, st.last_status, st.repo = now, "fetch_error", repo
              save_sync_state(st)
              sync_log("比对提交数失败: " .. tostring(cnt_err))
              if force then vim.notify("[Kaiju] 比对提交数失败: " .. tostring(cnt_err), vim.log.levels.WARN) end
              return done({ status = "fetch_error", error = cnt_err })
            end
            local a_str, b_str = vim.trim(cnt_out):match("^(%d+)%s+(%d+)$")
            local ahead, behind = tonumber(a_str) or 0, tonumber(b_str) or 0
            sync_run.ahead = ahead
            sync_run.behind = behind
            if behind == 0 then
              st.last_check_ts = now
              st.last_attempt_ts = now
              st.repo = repo
              st.last_seen_head = old_head
              st.last_status = "up_to_date"
              save_sync_state(st)
              sync_log("源码已是最新 (" .. old_head:sub(1, 7) .. ")")
              if force then
                vim.notify("[Kaiju] 源码已是最新 (" .. old_head:sub(1, 7) .. ")", vim.log.levels.INFO)
              end
              return done({ status = "up_to_date", head = old_head })
            end
            local function after_sync(sync_mode, new_head, pull_err)
              local ok_t, telemetry = pcall(require, "inkstone.plugins.telemetry")
              local has_open = ok_t and type(telemetry.has_open_insight) == "function"
                and telemetry.has_open_insight("kaiju", SYNC_INSIGHT_PREFIX)
              local diff_base = (has_open and type(st.pending_base_head) == "string" and st.pending_base_head ~= "")
                and st.pending_base_head or old_head
              set_stage("inspect", "分析上游变更", "git diff --name-only")
              run_git(repo, { "diff", "--name-only", diff_base .. ".." .. target_head }, {
                timeout = SYNC_LOCAL_TIMEOUT_MS,
                sync_seq = my_seq,
              }, function(_, diff_out)
                run_git(repo, { "log", "--oneline", "-n", "12", diff_base .. ".." .. target_head }, {
                  timeout = SYNC_LOCAL_TIMEOUT_MS,
                  sync_seq = my_seq,
                }, function(_, log_out)
                  local files = split_nonempty_lines(diff_out)
                  local commits = split_nonempty_lines(log_out)
                  local classified = classify_changed_files(files)
                  local has_relevant = (#classified.mcp > 0 or #classified.plugin > 0)
                  if sync_run then
                    sync_run.new_head = new_head
                    sync_run.mcp = classified.mcp
                    sync_run.plugin = classified.plugin
                    sync_run.commits = commits
                    sync_run.error = pull_err
                  end
                  sync_log(string.format("%s (+%d commits)", sync_mode_label(sync_mode), behind))
                  if pull_err and pull_err ~= "" then
                    sync_log("merge 错误: " .. pull_err)
                  end
                  st.last_check_ts = now
                  st.last_attempt_ts = now
                  st.repo = repo
                  st.last_seen_head = new_head
                  st.last_status = sync_mode
                  if has_relevant then
                    st.pending_base_head = diff_base
                    st.last_reported_ref = target_head
                    local ev_parts = {
                      sync_mode_label(sync_mode) .. string.format("（+%d commits，%s..%s）", behind, diff_base:sub(1, 7), target_head:sub(1, 7)),
                    }
                    if pull_err and pull_err ~= "" then
                      ev_parts[#ev_parts + 1] = "merge 错误: " .. pull_err
                    end
                    if #classified.mcp > 0 then
                      ev_parts[#ev_parts + 1] = "MCP/Actions: " .. join_sample(classified.mcp, 6)
                    end
                    if #classified.plugin > 0 then
                      ev_parts[#ev_parts + 1] = "Plugin/API: " .. join_sample(classified.plugin, 6)
                    end
                    if #commits > 0 then
                      ev_parts[#ev_parts + 1] = "Commits: " .. join_sample(commits, 5)
                    end
                    local detail = (sync_mode == "pulled")
                      and "本地 Kaiju 源码已快进更新，上游改动涉及 MCP 或 Go 插件/输入接口，请复核 Inkstone 适配。"
                      or "本地 Kaiju 仓库未自动合并，请先清理/合并本地改动后核对上游 MCP 与 Go 插件/输入接口差异。"
                    if ok_t and type(telemetry.upsert_insight) == "function" then
                      telemetry.upsert_insight({
                        kind = "improvement",
                        priority = (#classified.plugin > 0) and "P1" or "P2",
                        module = "kaiju",
                        title = string.format("Kaiju 上游接口/MCP 更新待适配 (%s..%s)", diff_base:sub(1, 7), target_head:sub(1, 7)),
                        evidence = table.concat(ev_parts, "；"),
                        detail = detail,
                        suggestion = "使用 kaiju-upstream-sync 技能核对变更并适配 nvim/kaiju/ 与 nvim/lua/inkstone/plugins/kaiju.lua，跑完 Go/Lua 回归后执行 ./nvim/install.sh --kaiju 并在 Kaiju 编辑器中重编译。",
                      }, { replace_open_prefix = SYNC_INSIGHT_PREFIX })
                    end
                    vim.notify(
                      string.format("[Kaiju] %s (+%d commits，涉及 MCP/插件接口，已写入 FEEDBACK.md)", sync_mode_label(sync_mode), behind),
                      vim.log.levels.INFO
                    )
                  else
                    if not has_open then
                      st.pending_base_head = nil
                      st.last_reported_ref = nil
                    end
                    if sync_mode == "pulled" then
                      vim.notify(
                        string.format("[Kaiju] 源码已更新至 %s (+%d commits，无 MCP/插件接口变更)", new_head:sub(1, 7), behind),
                        vim.log.levels.INFO
                      )
                    else
                      vim.notify(
                        string.format("[Kaiju] 上游有 %d 个新提交（%s，无 MCP/插件接口变更）", behind, sync_mode_label(sync_mode)),
                        vim.log.levels.INFO
                      )
                    end
                  end
                  save_sync_state(st)
                  done({
                    status = sync_mode,
                    old_head = old_head,
                    target_head = target_head,
                    behind = behind,
                    ahead = ahead,
                    relevant = has_relevant,
                    mcp = classified.mcp,
                    plugin = classified.plugin,
                    error = pull_err,
                  })
                end)
              end)
            end
            set_stage("status", "检查工作区", "git status --porcelain --untracked-files=no")
            run_git(repo, { "status", "--porcelain", "--untracked-files=no" }, {
              timeout = SYNC_LOCAL_TIMEOUT_MS,
              sync_seq = my_seq,
            }, function(ok_st, st_out)
              local tracked_dirty = (not ok_st) or (vim.trim(st_out) ~= "")
              if tracked_dirty then
                return after_sync("fetched_dirty", old_head)
              end
              if ahead > 0 then
                return after_sync("fetched_diverged", old_head)
              end
              local merge_cmd = "git merge --ff-only " .. target_head:sub(1, 7)
              set_stage("merge", "快进合并 (ff-only)", merge_cmd)
              sync_log("执行 " .. merge_cmd .. "（无强制超时，可按 c 取消）")
              run_git(repo, { "merge", "--ff-only", target_head }, {
                timeout = nil,
                stream = true,
                sync_seq = my_seq,
                on_progress = on_stream_progress,
                on_line = on_stream_line,
              }, function(ok_merge, merge_out, merge_err)
                if ok_merge then
                  local summary = first_nonempty_line(merge_out, 120)
                  if summary then sync_log(summary) end
                  return after_sync("pulled", target_head)
                end
                return after_sync("fetched_blocked", old_head, merge_err)
              end)
            end)
          end)
        end)
      end)
    end
    run_git(repo, { "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}" }, {
      timeout = SYNC_LOCAL_TIMEOUT_MS,
      sync_seq = my_seq,
    }, function(ok_up, up_out)
      if ok_up and vim.trim(up_out) ~= "" then
        return proceed_with_upstream(vim.trim(up_out))
      end
      run_git(repo, { "rev-parse", "--verify", "origin/master" }, {
        timeout = SYNC_LOCAL_TIMEOUT_MS,
        sync_seq = my_seq,
      }, function()
        proceed_with_upstream("origin/master")
      end)
    end)
  end)
  return true
end

schedule_embedded_sync = function(delay_ms)
  if not M.is_embedded() or vim.g.inkstone_kaiju_auto_sync == false then
    return
  end
  stop_sync_timer()
  local scheduled
  scheduled = vim.defer_fn(function()
    if sync_timer == scheduled then
      sync_timer = nil
      M.sync_upstream({ force = false })
    end
  end, delay_ms)
  sync_timer = scheduled
end

local function set_state(next_state)
  if state == next_state then return end
  state = next_state
  pcall(vim.cmd, "redrawstatus")
end

local function stop_timer()
  if timer and not timer:is_closing() then
    pcall(function()
      timer:stop()
      timer:close()
    end)
  end
  timer = nil
end

local function close_result_win()
  if result_win and vim.api.nvim_win_is_valid(result_win) then
    pcall(vim.api.nvim_win_close, result_win, true)
  end
  result_win = nil
end

local function kill_proc(obj)
  if obj and type(obj.kill) == "function" then
    pcall(obj.kill, obj, 9)
  end
end

local function run(cfg, args, opts, cb)
  if type(opts) == "function" then
    cb = opts
    opts = {}
  else
    opts = opts or {}
  end
  local is_probe = opts.kind == "probe"
  local timeout = opts.timeout or ((is_probe or opts.kind == "connect") and PROBE_TIMEOUT_MS or ACTION_TIMEOUT_MS)
  local run_gen = teardown_gen
  local cmd = vim.list_extend({ cfg.exe }, args)
  vim.list_extend(cmd, cfg.args)

  if is_probe and probe_proc then
    local prev = probe_proc
    probe_proc = nil
    active_procs[prev] = nil
    kill_proc(prev)
  end

  local rec = { obj = nil, on_abort = opts.on_abort, done = false }
  local function finish(data, err)
    if rec.done then return end
    rec.done = true
    if rec.obj then
      active_procs[rec.obj] = nil
      if probe_proc == rec.obj then probe_proc = nil end
    end
    if run_gen ~= teardown_gen then
      if type(rec.on_abort) == "function" then pcall(rec.on_abort) end
      return
    end
    cb(data, err)
  end

  local ok, obj = pcall(vim.system, platform.resolve_cmd(cmd), {
    cwd = cfg.root,
    text = true,
    timeout = timeout,
    env = { KAIJU_MCP_TOKEN = cfg.token },
  }, vim.schedule_wrap(function(res)
    res = res or {}
    local decoded, data = pcall(vim.json.decode, res.stdout or "")
    if decoded and type(data) == "table" and (res.code == 0 or data.valid == false) then
      finish(data, nil)
      return
    end
    if res.code == 124 or (res.signal and res.signal ~= 0) then
      finish(nil, "Kaiju request timed out.")
      return
    end
    if decoded and type(data) == "table" and type(data.error) == "string" and data.error ~= "" then
      finish(nil, scrub_secret(data.error, cfg.token))
      return
    end
    local detail = first_nonempty_line(res.stderr, 160)
    if detail then
      detail = scrub_secret(detail, cfg.token)
      finish(nil, "Kaiju request failed: " .. detail)
      return
    end
    finish(nil, "Kaiju request failed. Check editor MCP settings and permissions.")
  end))
  if not ok then
    finish(nil, "Cannot start KAIJU_EDITOR")
    return
  end
  if obj and not rec.done then
    rec.obj = obj
    active_procs[obj] = rec
    if is_probe then probe_proc = obj end
  end
end

function M.status_badge()
  return state
end

local function connect(cfg, cb, opts)
  opts = opts or {}
  local is_active = same(cfg.root, active_root)
  local seq
  if is_active then
    generation = generation + 1
    seq = generation
  end
  local run_gen = teardown_gen
  run(cfg, { "inspect", "session" }, opts, function(session, err)
    local status = "online"
    if not session then
      status = "error"
    elseif session.mode ~= "editor" or type(session.project) ~= "table" or not same(cfg.root, session.project.root) then
      status, session, err = "mismatch", nil, "Kaiju editor project mismatch"
    end
    if run_gen == teardown_gen and is_active and seq == generation then
      set_state(status)
    end
    cb(session, err)
  end)
end

function M.teardown()
  generation = generation + 1
  teardown_gen = teardown_gen + 1
  sync_seq = sync_seq + 1
  rebuild_seq = rebuild_seq + 1
  stop_timer()
  stop_sync_timer()
  stop_rebuild_timer()
  sync_in_flight = false
  sync_active_proc = nil
  sync_done_cb = nil
  rebuild_in_flight = false
  rebuild_stage = nil
  rebuild_job_id = nil
  rebuild_started_ms = 0
  notify_activity()
  close_result_win()
  close_sync_win()
  active_root = nil
  state = nil
  probe_proc = nil
  local procs = active_procs
  active_procs = {}
  for obj, rec in pairs(procs) do
    rec.done = true
    kill_proc(obj)
    if type(rec.on_abort) == "function" then
      pcall(rec.on_abort)
    end
  end
end

local function monitor(cfg, reason)
  local previous = active_root
  stop_timer()
  generation = generation + 1
  if not cfg then
    active_root = nil
    set_state(reason)
    return
  end
  local changed = not same(previous, cfg.root)
  active_root = cfg.root
  if changed or not state then set_state("checking") end
  local scheduled
  scheduled = vim.defer_fn(function()
    if timer == scheduled then M.refresh() end
  end, REFRESH_INTERVAL_MS)
  timer = scheduled
end

function M.refresh()
  local cfg, reason = config(vim.fn.getcwd())
  monitor(cfg, reason)
  if cfg then
    connect(cfg, function() end, { kind = "probe" })
  end
end

function M.servers(cwd, cb)
  local cfg = config(cwd)
  if not cfg then return cb({}) end
  local settled = false
  local function reply(list)
    if settled then return end
    settled = true
    cb(list)
  end
  connect(cfg, function(session)
    if not session then return reply({}) end
    local cmd = platform.resolve_cmd(vim.list_extend({ cfg.exe, "mcp" }, cfg.args))
    local exe = table.remove(cmd, 1)
    reply({ {
      name = "kaiju",
      command = exe,
      args = cmd,
      env = { { name = "KAIJU_MCP_TOKEN", value = cfg.token } },
    } })
  end, {
    kind = "connect",
    on_abort = function() reply({}) end,
  })
end

local function notify_err(err, token)
  local msg = scrub_secret(err or "Unknown error", token)
  vim.notify("[Kaiju] " .. msg, vim.log.levels.WARN)
end

local function config_error_message(reason)
  if reason == "mismatch" then
    return "Kaiju editor project mismatch"
  elseif reason == "error" then
    return "Invalid KAIJU_MCP_PORT (expected integer 1..65535)"
  elseif reason == "off" then
    return "Configure KAIJU_EDITOR and KAIJU_MCP_TOKEN to connect"
  end
  return "Not inside a Kaiju project (missing database/project.json)"
end

local function split_lines(text)
  local lines = vim.split(tostring(text or ""), "\n", { plain = true })
  if #lines == 0 then lines[1] = "" end
  return lines
end

local function count_unsaved_project_buffers(root)
  local n = 0
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= "" and platform.relative_to(name, root) ~= nil then
        n = n + 1
      end
    end
  end
  return n
end

local function extract_action_result(data)
  if type(data) ~= "table" then return nil end
  if type(data.action) == "table" then return data.action end
  if type(data.value) == "table" then return data.value end
  return data
end

local function extract_task_id(data)
  if type(data) ~= "table" then return nil end
  local candidates = {}
  local function push(tbl)
    if type(tbl) == "table" then
      if type(tbl.data) == "table" then
        candidates[#candidates + 1] = tbl.data
      end
      candidates[#candidates + 1] = tbl
    end
  end
  -- Kaiju eval executes actions.run as a queued command returning { value = true, action = { ok = true, data = { jobId = ... } } }.
  push(data.action)
  push(data.value)
  push(data)
  for _, tbl in ipairs(candidates) do
    local tid = tbl.jobId or tbl.job_id or tbl.taskId or tbl.task_id
    if tid ~= nil and tostring(tid) ~= "" then
      return tostring(tid)
    end
  end
  return nil
end

local function extract_job_status(data)
  if type(data) ~= "table" then return nil end
  local obj = type(data.value) == "table" and data.value
    or (type(data.result) == "table" and data.result)
    or (type(data.action) == "table" and data.action)
    or data
  if type(obj) ~= "table" or type(obj.state) ~= "string" or obj.state == "" then
    return nil
  end
  return obj
end

local restart_hint = "请保存工作并完全退出后重启 Kaiju，再执行 :Kaiju rebuild。:InkstoneReload 只重载 Neovim 配置，无法更新宿主。"

-- The MCP client runs from disk, but compilePlugins runs in the live parent.
local function replaced_host(exe)
  if not M.is_embedded() or not platform.is_linux then return false end
  local running = vim.uv.fs_readlink("/proc/" .. vim.uv.os_getppid() .. "/exe")
  local disk = vim.uv.fs_realpath(exe)
  return disk and running == disk .. " (deleted)"
end

local function is_retryable_rebuild_err(err)
  local s = tostring(err or ""):lower()
  return s:find("timed out", 1, true) ~= nil
    or s:find("unconfirmed", 1, true) ~= nil
    or s:find("eof", 1, true) ~= nil
    or s:find("connection refused", 1, true) ~= nil
    or s:find("connection reset", 1, true) ~= nil
    or s:find("broken pipe", 1, true) ~= nil
    or s:find("connect:", 1, true) ~= nil
end

local schedule_rebuild_poll
schedule_rebuild_poll = function(cfg, job_id, seq, err_count)
  if not rebuild_in_flight or seq ~= rebuild_seq then return end
  local poll_ms = math.max(10, tonumber(M._rebuild_poll_ms) or REBUILD_POLL_INTERVAL_MS)
  local max_ms = math.max(100, tonumber(M._rebuild_max_ms) or REBUILD_MAX_DURATION_MS)
  local status_timeout = math.max(100, tonumber(M._rebuild_status_timeout_ms) or REBUILD_STATUS_TIMEOUT_MS)
  if (vim.uv.now() - rebuild_started_ms) >= max_ms then
    finish_rebuild(seq)
    M.refresh()
    return notify_err(string.format("rebuild status timed out (%s)", job_id), cfg.token)
  end
  stop_rebuild_timer()
  local run_gen = teardown_gen
  local scheduled
  scheduled = vim.defer_fn(function()
    if rebuild_timer ~= scheduled or run_gen ~= teardown_gen or not rebuild_in_flight or seq ~= rebuild_seq then
      return
    end
    rebuild_timer = nil
    run(cfg, { "eval", string.format("return actions.status(%q)", job_id) }, {
      kind = "rebuild_status",
      timeout = status_timeout,
    }, function(data, err)
      if not rebuild_in_flight or seq ~= rebuild_seq then return end
      if err then
        local next_errs = (err_count or 0) + 1
        if is_retryable_rebuild_err(err)
          and next_errs < REBUILD_MAX_POLL_ERRORS
          and (vim.uv.now() - rebuild_started_ms) < max_ms
        then
          return schedule_rebuild_poll(cfg, job_id, seq, next_errs)
        end
        finish_rebuild(seq)
        M.refresh()
        return notify_err("rebuild status failed: " .. tostring(err), cfg.token)
      end
      local st = extract_job_status(data)
      if not st then
        finish_rebuild(seq)
        M.refresh()
        return notify_err("rebuild status returned unexpected response", cfg.token)
      end
      local jstate = st.state
      if jstate == "succeeded" then
        finish_rebuild(seq)
        M.refresh()
        vim.notify(string.format("[Kaiju] rebuild succeeded (%s)", scrub_secret(job_id, cfg.token)), vim.log.levels.INFO)
        return
      end
      if jstate == "failed" then
        finish_rebuild(seq)
        M.refresh()
        local detail = (type(st.error) == "string" and st.error ~= "") and st.error or "unknown error"
        if detail:find("error obtaining VCS status", 1, true) then
          detail = restart_hint .. " 若仍失败，请按 KAIJU.md 从外部重编译编辑器。\n" .. detail
        end
        if type(st.recovery) == "string" and st.recovery ~= "" then
          detail = detail .. " (recovery: " .. st.recovery .. ")"
        end
        return notify_err("rebuild failed: " .. detail, cfg.token)
      end
      set_rebuild_stage(seq, jstate)
      schedule_rebuild_poll(cfg, job_id, seq, 0)
    end)
  end, poll_ms)
  rebuild_timer = scheduled
end

local function yield_embedded_input(active)
  if not M.is_embedded() then return false end
  local host = package.loaded["inkstone.kaiju_host"]
  local ch = type(host) == "table" and tonumber(host.channel) or nil
  if not ch or ch <= 0 then return false end
  local ok, res = pcall(vim.rpcrequest, ch, "inkstone_yield_input", active == true)
  return ok and res == true
end

local dispatch

local function show_float(sub, data, token)
  close_result_win()
  local text = scrub_secret(vim.inspect(data), token)
  local lines = split_lines(text)
  local ui = require("inkstone.plugins.ui")
  local buf, win = ui.float_win(lines, {
    title = "Kaiju: " .. sub,
    filetype = "inkstone_kaiju",
    keep_comment = true,
    status_hints = {
      label = "Kaiju",
      normal = {
        { "r", "刷新" },
        { "<C-f>/<C-b>", "翻页" },
        { "q/<Esc>", "关闭" },
      },
    },
  })
  vim.bo[buf].syntax = "lua"
  result_win = win
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if result_win == win then result_win = nil end
    end,
  })
  vim.keymap.set("n", "r", function()
    dispatch(sub)
  end, { buf = buf, silent = true, nowait = true, desc = "Refresh Kaiju " .. sub })
end

local function show_action_result(sub, data, cfg)
  local act = extract_action_result(data)
  if type(act) == "table" and act.ok == false then
    return notify_err(act.error or "Action failed", cfg.token)
  end
  local task_id = extract_task_id(data)
  local msg
  if task_id then
    msg = string.format("[Kaiju] %s started (task: %s)", sub, scrub_secret(task_id, cfg.token))
  else
    local summary = first_nonempty_line(scrub_secret(vim.inspect(data), cfg.token), 120) or "ok"
    msg = string.format("[Kaiju] %s: %s", sub, summary)
  end
  local unsaved = count_unsaved_project_buffers(cfg.root)
  if unsaved > 0 then
    msg = msg .. string.format(" (note: %d unsaved project buffer(s))", unsaved)
  end
  vim.notify(msg, vim.log.levels.INFO)
end

dispatch = function(raw_args)
  local commands = subcommands()
  local parts = vim.split(vim.trim(tostring(raw_args or "")), "%s+", { trimempty = true })
  local sub = parts[1] or commands[1]
  local mode = parts[2]
  if not vim.tbl_contains(commands, sub) then
    return notify_err("Usage: :Kaiju [" .. table.concat(commands, "|") .. "]")
  end
  local is_build = (sub == "build" or sub == "play")
  local playtest_timeout = nil
  if is_build then
    if #parts > 2 or (mode and not vim.tbl_contains(BUILD_MODES, mode)) then
      return notify_err("Usage: :Kaiju " .. sub .. " [debug|release]")
    end
    mode = mode or "debug"
  elseif sub == "playtest" then
    if #parts > 2 then
      return notify_err("Usage: :Kaiju playtest [1..600]")
    end
    if parts[2] then
      local n = parts[2]:match("^%d+$") and tonumber(parts[2]) or nil
      if not n or n < PLAYTEST_TIMEOUT_MIN or n > PLAYTEST_TIMEOUT_MAX then
        return notify_err("Usage: :Kaiju playtest [1..600]")
      end
      playtest_timeout = n
    end
  elseif sub == "sync" then
    if #parts > 2 or (parts[2] and parts[2] ~= "status") then
      return notify_err("Usage: :Kaiju sync [status]")
    end
    if parts[2] == "status" then
      return M.open_sync_panel()
    end
    if sync_in_flight then
      return M.open_sync_panel()
    end
    return confirm_sync(true)
  elseif sub == "reboot" then
    if #parts > 1 then
      return notify_err("Usage: :Kaiju reboot")
    end
    if not M.is_embedded() then
      return notify_err("reboot 仅支持在 Kaiju 嵌入模式（Inkstone 工作区）下使用")
    end
    if rebuild_in_flight then
      return notify_err("正在重编译插件，请等待完成后再重启")
    end
    local host = package.loaded["inkstone.kaiju_host"]
    local ch = type(host) == "table" and tonumber(host.channel) or nil
    if not ch or ch <= 0 then
      return notify_err("未检测到 Kaiju 宿主 RPC 通道，请先同步插件并重编译 Kaiju")
    end
    local ui = require("inkstone.plugins.ui")
    local dispatch_gen = teardown_gen
    local token = (type(host) == "table" and type(host.token) == "string" and host.token ~= "") and host.token or vim.env.KAIJU_MCP_TOKEN
    ui.confirm("重启 Kaiju 编辑器并重新打开当前工程？", {
      cancel_label = "取消",
      confirm_label = "重启 Kaiju",
      cancel_msg = "[Kaiju] 已取消重启",
      danger = true,
    }, function(confirmed)
      if not confirmed or dispatch_gen ~= teardown_gen then return end
      if not M.is_embedded() then
        return notify_err("reboot 仅支持在 Kaiju 嵌入模式（Inkstone 工作区）下使用", token)
      end
      if rebuild_in_flight then
        return notify_err("正在重编译插件，请等待完成后再重启", token)
      end
      local cur_host = package.loaded["inkstone.kaiju_host"]
      local cur_ch = type(cur_host) == "table" and tonumber(cur_host.channel) or nil
      if not cur_ch or cur_ch <= 0 then
        return notify_err("未检测到 Kaiju 宿主 RPC 通道，请先同步插件并重编译 Kaiju", token)
      end
      local ok, res = pcall(vim.rpcrequest, cur_ch, "inkstone_reboot")
      if not ok then
        return notify_err("宿主插件不支持重启命令或 RPC 调用失败；若运行旧版插件，请先执行 ./nvim/install.sh --kaiju 并重编译重启 Kaiju（" .. tostring(res) .. "）", token)
      end
      if res == true or (type(res) == "table" and res.ok == true) then
        vim.notify("[Kaiju] 正在重启 Kaiju 编辑器...", vim.log.levels.INFO)
        return
      end
      local err_msg = (type(res) == "table" and res.error) or res or "unknown error"
      return notify_err("重启失败: " .. tostring(err_msg), token)
    end)
    return
  elseif #parts > 1 then
    return notify_err("Usage: :Kaiju [" .. table.concat(commands, "|") .. "]")
  end
  if sub == "rebuild" and rebuild_in_flight then
    local suffix = rebuild_job_id and (" (" .. rebuild_job_id .. ")") or ""
    vim.notify("[Kaiju] 正在重编译插件，请稍候" .. suffix, vim.log.levels.INFO)
    return
  end
  local cfg, reason = config(vim.fn.getcwd())
  monitor(cfg, reason)
  if not cfg then
    return notify_err(config_error_message(reason))
  end
  if sub == "rebuild" and replaced_host(cfg.exe) then
    return notify_err("磁盘上的编辑器已替换，当前仍运行旧版。" .. restart_hint, cfg.token)
  end
  local label = is_build and (sub .. " (" .. mode .. ")")
    or (playtest_timeout and string.format("playtest (%ds)", playtest_timeout))
    or sub
  pcall(vim.api.nvim_echo, { { "[Kaiju] Running " .. label .. "...", "Comment" } }, false, {})
  connect(cfg, function(session, err)
    if not session then return notify_err(err, cfg.token) end
    if sub == "info" then
      return run(cfg, { "eval", "return kaiju.editor.state()" }, function(data, problem)
        local state = extract_action_result(data)
        if state then
          session.renderer = state.renderer
          session.rendererPreference = state.rendererPreference
        elseif problem then
          notify_err(problem, cfg.token)
        end
        show_float(sub, session, cfg.token)
      end)
    end
    if sub == "selection" then
      return run(cfg, { "eval", "return kaiju.viewport.selection()" }, function(data, problem)
        if problem then return notify_err(problem, cfg.token) end
        show_float(sub, data, cfg.token)
      end)
    end
    if sub == "validate" then
      return run(cfg, { "validate" }, function(data, problem)
        if problem then return notify_err(problem, cfg.token) end
        show_float(sub, data, cfg.token)
      end)
    end
    local request = string.format("%q", actions[sub])
    if sub == "playtest" then
      if playtest_timeout then
        request = request .. string.format(',{profile="default",timeoutSeconds=%d}', playtest_timeout)
      else
        request = request .. ',{profile="default"}'
      end
    elseif sub == "rebuild" then
      request = request .. ",{}"
    elseif is_build then
      request = request .. string.format(',{mode=%q}', mode)
    end
    local yielded = (sub == "rebuild") and yield_embedded_input(true) or false
    local function release_yield()
      if yielded then
        yielded = false
        yield_embedded_input(false)
      end
    end
    run(cfg, { "eval", "return actions.can_run(" .. request .. ")" }, { on_abort = release_yield }, function(plan, problem)
      release_yield()
      local result = plan and plan.value
      if not result or not result.ok then
        local msg = problem or (result and result.error) or "Action unavailable"
        if sub == "rebuild" and M.is_embedded() and tostring(msg):find("finish the focused input", 1, true) then
          msg = msg .. " (当前 Kaiju 插件尚未同步焦点让渡更新，请先执行 ./nvim/install.sh --kaiju 并重编译编辑器，或先切至 Stage/Settings 标签页)"
        end
        return notify_err(msg, cfg.token)
      end
      local function launch()
        run(cfg, { "eval", "return actions.run(" .. request .. ")" }, function(data, run_err)
          if run_err then return notify_err(run_err, cfg.token) end
          show_action_result(label, data, cfg)
        end)
      end
      if sub == "rebuild" then
        local ui = require("inkstone.plugins.ui")
        local pcount = result.data and tonumber(result.data.pluginCount) or nil
        local prompt = pcount
          and string.format("Rebuild %d enabled Go plugin(s) and restart Kaiju editor?", pcount)
          or "Rebuild enabled Go plugins and restart Kaiju editor?"
        local dispatch_gen = teardown_gen
        ui.confirm(prompt, {
          cancel_label = "Cancel",
          confirm_label = "Rebuild and restart",
          cancel_msg = "[Kaiju] Cancelled",
          danger = true,
        }, function(confirmed)
          if not confirmed or dispatch_gen ~= teardown_gen then return end
          if rebuild_in_flight then
            local suffix = rebuild_job_id and (" (" .. rebuild_job_id .. ")") or ""
            vim.notify("[Kaiju] 正在重编译插件，请稍候" .. suffix, vim.log.levels.INFO)
            return
          end
          local seq = begin_rebuild()
          connect(cfg, function(current, why)
            if not current then
              finish_rebuild(seq)
              return notify_err(why, cfg.token)
            end
            local run_yielded = yield_embedded_input(true)
            local function release_run_yield()
              if run_yielded then
                run_yielded = false
                yield_embedded_input(false)
              end
            end
            run(cfg, { "eval", "return actions.run(" .. request .. ")" }, {
              kind = "rebuild",
              on_abort = release_run_yield,
            }, function(data, run_err)
              release_run_yield()
              if run_err then
                finish_rebuild(seq)
                return notify_err(run_err, cfg.token)
              end
              local act = extract_action_result(data)
              if type(act) == "table" and act.ok == false then
                finish_rebuild(seq)
                return notify_err(act.error or "Action failed", cfg.token)
              end
              show_action_result(label, data, cfg)
              local job_id = extract_task_id(data)
              if not job_id then
                finish_rebuild(seq)
                return
              end
              if rebuild_in_flight and seq == rebuild_seq then
                rebuild_job_id = job_id
                set_rebuild_stage(seq, "building")
                schedule_rebuild_poll(cfg, job_id, seq, 0)
              end
            end)
          end, { kind = "connect" })
        end)
      elseif result.data and result.data.willSave then
        local ui = require("inkstone.plugins.ui")
        ui.confirm("Kaiju will save pending editor changes", {
          cancel_label = "Cancel",
          confirm_label = "Save and continue",
          cancel_msg = "[Kaiju] Cancelled",
        }, function(confirmed)
          if not confirmed then return end
          connect(cfg, function(current, why)
            if current then launch() else notify_err(why, cfg.token) end
          end, { kind = "connect" })
        end)
      else
        launch()
      end
    end)
  end, { kind = "connect" })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("InkstoneKaiju", { clear = true })
  vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained", "TabEnter" }, {
    group = group,
    callback = function(ev)
      M.refresh()
      if ev and ev.event == "FocusGained" and M.is_embedded() and vim.g.inkstone_kaiju_auto_sync ~= false then
        M.sync_upstream({ force = false })
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      local cfg = config(vim.fn.getcwd())
      local cur_root = cfg and cfg.root or nil
      if (cur_root == nil and active_root ~= nil)
        or (cur_root ~= nil and not same(cur_root, active_root))
      then
        M.refresh()
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = M.teardown,
  })
  M.refresh()
  local legacy_embedded = vim.env.KAIJU_EMBEDDED == "1"
  if legacy_embedded then
    vim.env.KAIJU_EMBEDDED = nil
  end
  if M.is_embedded() or (legacy_embedded and (not vim.env.NVIM or vim.env.NVIM == "")) then
    M.enable_embedded()
  end
  vim.api.nvim_create_user_command("Kaiju", function(args)
    dispatch(vim.trim(args.args or ""))
  end, {
    nargs = "*",
    complete = function(lead, cmdline, cursorpos)
      local before = (cmdline or ""):sub(1, cursorpos or #(cmdline or ""))
      local rest = before:gsub("^%s*:?%s*Kaiju%s*", "")
      local trailing = rest:match("%s$") ~= nil
      local tokens = vim.split(vim.trim(rest), "%s+", { trimempty = true })
      if #tokens == 0 or (#tokens == 1 and not trailing) then
        return vim.tbl_filter(function(s)
          return s:sub(1, #lead) == lead
        end, subcommands())
      end
      if (#tokens == 1 and trailing) or (#tokens == 2 and not trailing) then
        if tokens[1] == "build" or tokens[1] == "play" then
          return vim.tbl_filter(function(m)
            return m:sub(1, #lead) == lead
          end, BUILD_MODES)
        elseif tokens[1] == "sync" then
          return vim.tbl_filter(function(m)
            return m:sub(1, #lead) == lead
          end, SYNC_SUBCOMMANDS)
        end
        return {}
      end
      return {}
    end,
    desc = "Inspect, validate, build or play the current Kaiju project",
  })
end

return M
