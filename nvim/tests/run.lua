-- Cross-platform Inkstone test runner (Linux / macOS / Windows).
-- Run via: nvim -l nvim/tests/run.lua [-j|--jobs <N>] [--only <suite|install|kaiju_go>] [--soak] [--bench] [--save-baseline <path>] [--compare-baseline <path>]

local is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
local sep = is_win and "\\" or "/"

local function join(...)
  local parts = { ... }
  local out = ""
  for _, p in ipairs(parts) do
    if p and p ~= "" then
      if out == "" then
        out = p
      else
        out = out:gsub("[/\\]+$", "") .. sep .. p:gsub("^[/\\]+", "")
      end
    end
  end
  return out
end

local function norm(p)
  if is_win then
    return (p:gsub("/", "\\"))
  end
  return (p:gsub("\\", "/"))
end

local function default_job_count()
  local env_j = tonumber(vim.env.INKSTONE_TEST_JOBS)
  if env_j and env_j >= 1 then
    return math.floor(env_j)
  end
  local cpu = nil
  if vim.uv and type(vim.uv.available_parallelism) == "function" then
    local ok, n = pcall(vim.uv.available_parallelism)
    if ok and tonumber(n) and tonumber(n) >= 1 then
      cpu = tonumber(n)
    end
  end
  if not cpu and vim.uv and type(vim.uv.cpu_info) == "function" then
    local ok, info = pcall(vim.uv.cpu_info)
    if ok and type(info) == "table" and #info >= 1 then
      cpu = #info
    end
  end
  return math.min(6, math.max(2, cpu or 2))
end

local function parse_args()
  local opts = {
    only = nil,
    soak = false,
    bench = false,
    save_baseline = nil,
    compare_baseline = nil,
    jobs = default_job_count(),
  }
  local argv = _G.arg or {}
  local i = 1
  while i <= #argv do
    local a = argv[i]
    if a == "--only" and argv[i + 1] then
      opts.only = argv[i + 1]
      i = i + 2
    elseif a:sub(1, 7) == "--only=" then
      opts.only = a:sub(8)
      i = i + 1
    elseif a == "--save-baseline" and argv[i + 1] then
      opts.save_baseline = argv[i + 1]
      i = i + 2
    elseif a:sub(1, 16) == "--save-baseline=" then
      opts.save_baseline = a:sub(17)
      i = i + 1
    elseif a == "--compare-baseline" and argv[i + 1] then
      opts.compare_baseline = argv[i + 1]
      i = i + 2
    elseif a:sub(1, 19) == "--compare-baseline=" then
      opts.compare_baseline = a:sub(20)
      i = i + 1
    elseif (a == "-j" or a == "--jobs") and argv[i + 1] then
      local n = tonumber(argv[i + 1])
      if not n or n < 1 or n % 1 ~= 0 then
        io.stderr:write("Invalid job count: " .. tostring(argv[i + 1]) .. "\n")
        os.exit(2)
      end
      opts.jobs = n
      i = i + 2
    elseif a:sub(1, 7) == "--jobs=" then
      local raw = a:sub(8)
      local n = tonumber(raw)
      if not n or n < 1 or n % 1 ~= 0 then
        io.stderr:write("Invalid job count: " .. tostring(raw) .. "\n")
        os.exit(2)
      end
      opts.jobs = n
      i = i + 1
    elseif a:match("^%-j(%d+)$") then
      local n = tonumber(a:match("^%-j(%d+)$"))
      if not n or n < 1 then
        io.stderr:write("Invalid job count: " .. tostring(a) .. "\n")
        os.exit(2)
      end
      opts.jobs = n
      i = i + 1
    elseif a == "--soak" then
      opts.soak = true
      i = i + 1
    elseif a == "--bench" then
      opts.bench = true
      i = i + 1
    elseif a == "-h" or a == "--help" then
      io.stdout:write("Usage: nvim -l nvim/tests/run.lua [-j|--jobs <N>] [--only <suite|install|kaiju_go>] [--soak] [--bench] [--save-baseline <path>] [--compare-baseline <path>]\n")
      os.exit(0)
    else
      io.stderr:write("Unknown option: " .. tostring(a) .. "\n")
      os.exit(2)
    end
  end
  return opts
end

local function matches_only(only, name)
  if not only or only == "" then
    return true
  end
  local a = only:lower():gsub("%.lua$", "")
  local b = name:lower():gsub("%.lua$", "")
  return a == b or ("verify_" .. a) == b or a == ("verify_" .. b)
end

local function write_block(name, res, elapsed_s, ok)
  io.stdout:write("=== Running " .. name .. " ===\n")
  if res.stdout and #res.stdout > 0 then
    io.stdout:write(res.stdout)
    if res.stdout:sub(-1) ~= "\n" then io.stdout:write("\n") end
  end
  if res.stderr and #res.stderr > 0 then
    io.stderr:write(res.stderr)
    if res.stderr:sub(-1) ~= "\n" then io.stderr:write("\n") end
  end
  if ok then
    io.stdout:write(string.format("=== PASS: %s (%.2fs) ===\n", name, elapsed_s))
  else
    io.stderr:write(string.format("=== FAIL: %s (exit=%s, %.2fs) ===\n", name, tostring(res.code), elapsed_s))
  end
  io.stdout:flush()
  io.stderr:flush()
end

local function run_cmd(cmd, opts)
  opts = opts or {}
  opts.text = false
  local res = vim.system(cmd, opts):wait()
  if not opts.silent then
    if res.stdout and #res.stdout > 0 then
      io.stdout:write(res.stdout)
      if res.stdout:sub(-1) ~= "\n" then io.stdout:write("\n") end
    end
    if res.stderr and #res.stderr > 0 then
      io.stderr:write(res.stderr)
      if res.stderr:sub(-1) ~= "\n" then io.stderr:write("\n") end
    end
    io.stdout:flush()
    io.stderr:flush()
  end
  return res
end

local function mkdir_p(dir)
  if vim.fn.isdirectory(dir) == 0 then
    vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
  end
end

local function remove_link_safe(path)
  if not path or path == "" then return end
  if is_win then
    local st = vim.uv.fs_lstat(path)
    if st then
      local ok = vim.uv.fs_rmdir(path)
      if not ok then
        pcall(function()
          vim.system({ "cmd.exe", "/c", "rmdir", norm(path) }):wait()
        end)
      end
    end
  else
    local st = vim.uv.fs_lstat(path)
    if st and st.type == "link" then
      pcall(vim.uv.fs_unlink, path)
    end
  end
end

local function link_dir(target, link_path)
  if is_win then
    local res = vim.system({ "cmd.exe", "/c", "mklink", "/J", norm(link_path), norm(target) }):wait()
    if res.code ~= 0 then
      error("Failed to create Windows junction: " .. tostring(res.stderr or res.stdout))
    end
  else
    local ok, err = vim.uv.fs_symlink(target, link_path, { dir = true })
    if not ok then
      error("Failed to symlink " .. link_path .. " -> " .. target .. ": " .. tostring(err))
    end
  end
end

local function file_contains(path, pattern, plain)
  local f = io.open(path, "rb")
  if not f then return false, nil end
  local data = f:read("*a")
  f:close()
  if plain then
    return data:find(pattern, 1, true) ~= nil, data
  end
  return data:find(pattern) ~= nil, data
end

local t_wall0 = vim.uv.hrtime()
local opts = parse_args()
local src = debug.getinfo(1, "S").source or ""
if src:sub(1, 1) == "@" then src = src:sub(2) end
local tests_dir = vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(src, ":p")))
local nvim_dir = vim.fs.dirname(tests_dir)
local nvim_bin = (vim.env.NVIM_BIN and vim.env.NVIM_BIN ~= "") and vim.env.NVIM_BIN or vim.v.progpath

-- Capture Go build cache before overriding XDG_CACHE_HOME.
local orig_gocache = nil
if vim.fn.executable("go") == 1 then
  local gr = vim.system({ "go", "env", "GOCACHE" }, { text = true }):wait()
  if gr.code == 0 and gr.stdout then
    local trimmed = vim.trim(gr.stdout)
    if trimmed ~= "" then orig_gocache = trimmed end
  end
end

local tmp_xdg = vim.fn.tempname()
mkdir_p(tmp_xdg)
tmp_xdg = vim.uv.fs_realpath(tmp_xdg) or tmp_xdg
local cfg_dir = join(tmp_xdg, "config")
local jobs_root = join(tmp_xdg, "jobs")
local cfg_link = join(cfg_dir, "nvim")
mkdir_p(cfg_dir)
mkdir_p(jobs_root)

local active_jobs = {}

local function kill_active_jobs()
  for handle in pairs(active_jobs) do
    pcall(function() handle:kill(15) end)
  end
  active_jobs = {}
end

local function cleanup()
  kill_active_jobs()
  remove_link_safe(cfg_link)
  local install_link = join(tmp_xdg, "install_test", "xdg", "nvim")
  remove_link_safe(install_link)
  pcall(vim.fn.delete, tmp_xdg, "rf")
end

-- Phase 1 parallel pool ordered longest-first (LPT) to minimize tail latency.
local parallel_suites = {
  "verify_telemetry.lua",
  "verify_ai.lua",
  "verify_ai_ext.lua",
  "verify_agent_term.lua",
  "verify_agent_term_osc.lua",
  "verify_fuzz.lua",
  "verify_feedback.lua",
  "verify_kaiju.lua",
  "verify_org.lua",
  "verify_org_ext.lua",
  "verify_nvim.lua",
  "verify_directory.lua",
  "verify_skills.lua",
}

local function check_kaiju_go_ready()
  local kaiju_dir = join(nvim_dir, "kaiju")
  local go_work = join(kaiju_dir, "go.work")
  if vim.fn.executable("go") == 0 then
    return false, kaiju_dir, "go not found"
  end
  if vim.fn.filereadable(go_work) == 0 then
    return false, kaiju_dir, "go.work not found"
  end
  local ok_r, lines = pcall(vim.fn.readfile, go_work)
  if not ok_r or type(lines) ~= "table" then
    return false, kaiju_dir, "go.work unreadable"
  end
  local in_use = false
  local found_use = false
  for _, line in ipairs(lines) do
    local stripped = (line:gsub("//.*$", ""))
    local trimmed = vim.trim(stripped)
    if trimmed ~= "" then
      local p = nil
      if in_use then
        if trimmed == ")" then
          in_use = false
        else
          p = trimmed
        end
      elseif trimmed:match("^use%s*%($") then
        in_use = true
      else
        p = trimmed:match("^use%s+(.+)$")
      end
      if p and p ~= "" then
        p = p:gsub('^"', ""):gsub('"$', ""):gsub("^'", ""):gsub("'$", "")
        if p ~= "" then
          found_use = true
          if not p:match("^/") and not p:match("^%a:[/\\]") then
            p = join(kaiju_dir, p)
          end
          if vim.fn.isdirectory(p) == 0 then
            return false, kaiju_dir, "unreadable go.work target: " .. p
          end
        end
      end
    end
  end
  if not found_use then
    return false, kaiju_dir, "no use entries in go.work"
  end
  return true, kaiju_dir, nil
end

local function make_job_env(safe_name)
  local jdir = join(jobs_root, safe_name)
  local home = join(jdir, "home")
  mkdir_p(home)
  local j_state = join(jdir, "state")
  local j_data = join(jdir, "data")
  local j_cache = join(jdir, "cache")
  mkdir_p(j_state)
  mkdir_p(j_data)
  mkdir_p(j_cache)
  local store = join(jdir, "mock_acp_store.json")
  pcall(vim.fn.delete, store)
  return {
    HOME = home,
    USERPROFILE = is_win and home or nil,
    TERM = "xterm-256color",
    GIT_CONFIG_NOSYSTEM = "1",
    GIT_CONFIG_GLOBAL = join(home, ".gitconfig"),
    GIT_TERMINAL_PROMPT = "0",
    XDG_CONFIG_HOME = cfg_dir,
    XDG_STATE_HOME = j_state,
    NVIM_LOG_FILE = join(j_state, "nvim.log"),
    XDG_DATA_HOME = j_data,
    XDG_CACHE_HOME = j_cache,
    MOCK_ACP_STORE = store,
    GIT_AUTHOR_NAME = "Inkstone Tester",
    GIT_AUTHOR_EMAIL = "test@inkstone.local",
    GIT_COMMITTER_NAME = "Inkstone Tester",
    GIT_COMMITTER_EMAIL = "test@inkstone.local",
  }
end

local function run_parallel_jobs(tasks, max_jobs, per_task_timeout_ms)
  local results = {}
  local any_failed = false
  if #tasks == 0 then
    return results, any_failed
  end
  local next_idx = 1
  local running = 0
  local completed = 0
  local pool = math.max(1, math.min(max_jobs, #tasks))

  local function dispatch()
    while running < pool and next_idx <= #tasks do
      local task = tasks[next_idx]
      next_idx = next_idx + 1
      running = running + 1
      local t0 = vim.uv.hrtime()
      local sys_opts = vim.tbl_extend("force", task.sys_opts or {}, {
        text = false,
        timeout = per_task_timeout_ms,
      })
      local handle
      handle = vim.system(task.cmd, sys_opts, vim.schedule_wrap(function(res)
        local elapsed_s = (vim.uv.hrtime() - t0) / 1e9
        if handle then active_jobs[handle] = nil end
        running = running - 1
        completed = completed + 1
        local ok = res.code == 0
        if not ok then any_failed = true end
        write_block(task.name, res, elapsed_s, ok)
        results[#results + 1] = {
          name = task.name,
          ok = ok,
          code = res.code,
          elapsed_s = elapsed_s,
        }
        dispatch()
      end))
      if handle then
        active_jobs[handle] = true
      end
    end
  end

  dispatch()
  local waves = math.ceil(#tasks / pool)
  local total_wait_ms = waves * per_task_timeout_ms + 15000
  local finished = vim.wait(total_wait_ms, function()
    return completed >= #tasks
  end, 20)
  if not finished then
    kill_active_jobs()
    any_failed = true
    io.stderr:write(string.format("=== FAIL: parallel pool timed out (%d/%d completed) ===\n", completed, #tasks))
  end
  return results, any_failed
end

local function run_install_checks()
  local t0 = vim.uv.hrtime()
  local ok = true
  io.stdout:write("=== Running install script checks ===\n")
  io.stdout:flush()

  if not is_win and vim.fn.executable("bash") == 1 then
    local sh = join(nvim_dir, "install.sh")
    local r1 = run_cmd({ "bash", "-n", sh })
    if r1.code ~= 0 then
      io.stderr:write("FAIL: bash -n install.sh\n")
      ok = false
    else
      io.stdout:write("PASS: bash -n install.sh\n")
    end

    local r2 = run_cmd({ "bash", sh, "--dry-run" }, { silent = true })
    if r2.code ~= 0 then
      io.stderr:write("FAIL: install.sh --dry-run\n" .. tostring(r2.stderr or r2.stdout))
      ok = false
    else
      io.stdout:write("PASS: install.sh --dry-run\n")
    end

    local ih = join(tmp_xdg, "install_test", "home")
    local ix = join(tmp_xdg, "install_test", "xdg")
    mkdir_p(ih)
    mkdir_p(ix)
    local target = join(ix, "nvim")
    local env_tbl = { HOME = ih, XDG_CONFIG_HOME = ix }
    local r3 = run_cmd({ "bash", sh }, { env = env_tbl, silent = true })
    local r4 = run_cmd({ "bash", sh }, { env = env_tbl, silent = true })
    local st = vim.uv.fs_lstat(target)
    local perm = vim.fn.getfperm(ix)
    if r3.code == 0 and r4.code == 0 and st and st.type == "link" and perm == "rwxr-xr-x" then
      io.stdout:write("PASS: install.sh isolated install + idempotent rerun (dir perm 0755)\n")
    else
      io.stderr:write(string.format(
        "FAIL: install.sh roundtrip (r3=%s r4=%s link=%s perm=%s)\n%s%s",
        tostring(r3.code), tostring(r4.code), tostring(st and st.type), tostring(perm),
        tostring(r3.stderr or ""), tostring(r4.stderr or "")
      ))
      ok = false
    end

    local r5 = run_cmd({ "bash", sh, "--uninstall" }, { env = env_tbl, silent = true })
    local st_after = vim.uv.fs_lstat(target)
    if r5.code == 0 and not st_after and vim.fn.filereadable(join(nvim_dir, "init.lua")) == 1 then
      io.stdout:write("PASS: install.sh --uninstall removed symlink and preserved repo files\n")
    else
      io.stderr:write("FAIL: install.sh --uninstall check failed\n" .. tostring(r5.stderr or ""))
      ok = false
    end
  else
    io.stdout:write("=== SKIP: install.sh checks (not Unix or bash unavailable) ===\n")
  end

  local ps1 = join(nvim_dir, "install.ps1")
  local has_unlink, ps1_bytes = file_contains(ps1, "Directory]::Delete", true)
  if not ps1_bytes then
    io.stderr:write("FAIL: install.ps1 unreadable\n")
    ok = false
  else
    local has_bom = ps1_bytes:sub(1, 3) == "\239\187\191"
    if not has_bom and has_unlink then
      io.stdout:write("PASS: install.ps1 static check (no UTF-8 BOM, safe junction unlink present)\n")
    else
      io.stderr:write(string.format("FAIL: install.ps1 static check (bom=%s unlink=%s)\n", tostring(has_bom), tostring(has_unlink)))
      ok = false
    end
    local ps_bin = vim.fn.executable("pwsh") == 1 and "pwsh" or (vim.fn.executable("powershell") == 1 and "powershell" or nil)
    if is_win and ps_bin then
      local parse_cmd = string.format(
        "$e = $null; [System.Management.Automation.Language.Parser]::ParseFile('%s', [ref]$null, [ref]$e) | Out-Null; if ($e.Count -gt 0) { $e | ForEach-Object { Write-Error $_ }; exit 1 }",
        ps1:gsub("'", "''")
      )
      local rp = run_cmd({ ps_bin, "-NoProfile", "-Command", parse_cmd })
      if rp.code == 0 then
        io.stdout:write("PASS: install.ps1 PowerShell AST syntax check\n")
      else
        io.stderr:write("FAIL: install.ps1 PowerShell AST syntax check\n")
        ok = false
      end
    else
      io.stdout:write("=== SKIP: install.ps1 live PowerShell AST parse (non-Windows or pwsh unavailable) ===\n")
    end
  end

  local elapsed_s = (vim.uv.hrtime() - t0) / 1e9
  if ok then
    io.stdout:write(string.format("=== PASS: install script checks (%.2fs) ===\n", elapsed_s))
  else
    io.stderr:write(string.format("=== FAIL: install script checks (%.2fs) ===\n", elapsed_s))
  end
  io.stdout:flush()
  io.stderr:flush()
  return ok, elapsed_s
end

local failed = 0
local summary = {}
local ok_all, err_all = xpcall(function()
  link_dir(nvim_dir, cfg_link)

  -- Clear host-specific env once so all child jobs inherit a clean base environment.
  -- A runner started by a Git hook must not redirect fixture writes to the
  -- caller's repository, alternate index or object database.
  for _, name in ipairs({
    "LLS_LOG_PATH", "LLS_META_PATH",
    "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
    "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX", "GIT_CONFIG", "GIT_CONFIG_COUNT",
    "GIT_CONFIG_PARAMETERS", "GIT_TEMPLATE_DIR", "GIT_NAMESPACE",
  }) do
    vim.env[name] = nil
  end
  vim.env.KAIJU_EMBEDDED = nil
  vim.env.KAIJU_EDITOR = nil
  vim.env.KAIJU_PROJECT = nil
  vim.env.KAIJU_MCP_TOKEN = nil
  vim.env.KAIJU_MCP_PORT = nil
  vim.env.NVIM = nil
  vim.env.NVIM_LISTEN_ADDRESS = nil
  -- A failed parent log open otherwise prompts even nested PTYs about the host path.
  vim.env.__NVIM_LOG_FILE_WANT = nil

  if opts.soak then
    vim.env.INKSTONE_FUZZ_STEPS = vim.env.INKSTONE_FUZZ_STEPS or "1000"
    vim.env.INKSTONE_PERF_STARTUP_RUNS = vim.env.INKSTONE_PERF_STARTUP_RUNS or "9"
  end

  local init_lua = join(nvim_dir, "init.lua")
  -- Configure the backend before setup, including in nested interactive PTYs.
  local function suite_cmd(suite)
    return {
      nvim_bin, "--headless", "--cmd", "lua vim.g.inkstone_acp_cmd = { 'inkstone-test-disabled-acp' }",
      "-u", init_lua, "-c", "lua dofile(" .. string.format("%q", join(tests_dir, suite)) .. ")",
    }
  end
  local timeout_ms = opts.soak and 300000 or 120000
  local ran_any = false

  -- Build Phase 1 parallel task list (LPT order).
  local phase1_tasks = {}
  for _, suite in ipairs(parallel_suites) do
    if matches_only(opts.only, suite) then
      ran_any = true
      local safe = suite:gsub("%.lua$", "")
      local cmd = suite_cmd(suite)
      if suite == "verify_skills.lua" then
        cmd = { nvim_bin, "-l", join(tests_dir, suite) }
      elseif suite == "verify_directory.lua" then
        cmd[#cmd + 1] = nvim_dir
      else
        cmd[#cmd + 1] = "-c"
        cmd[#cmd + 1] = "cq 1"
      end
      phase1_tasks[#phase1_tasks + 1] = {
        name = suite,
        cmd = cmd,
        sys_opts = { env = make_job_env(safe) },
      }
    end
  end

  local go_bench_dir = nil
  local go_env
  if matches_only(opts.only, "kaiju_go") then
    ran_any = true
    local go_ready, kaiju_dir, skip_reason = check_kaiju_go_ready()
    if go_ready then
      local cache = orig_gocache
      if cache and vim.fn.isdirectory(cache) == 1 and not vim.uv.fs_access(cache, "W") then
        cache = join(tmp_xdg, "go-build")
        mkdir_p(cache)
        io.stdout:write("=== Kaiju: read-only Go cache, using isolated temporary cache ===\n")
      end
      go_env = cache and { GOCACHE = cache } or nil
      phase1_tasks[#phase1_tasks + 1] = {
        name = "kaiju_go",
        cmd = { "go", "test", "-tags=editor,debug,rawsrc,filedrop", "./..." },
        sys_opts = { cwd = kaiju_dir, env = go_env },
      }
      if opts.bench then
        go_bench_dir = kaiju_dir
      end
    else
      io.stdout:write("=== SKIP: nvim/kaiju Go tests (" .. tostring(skip_reason) .. ") ===\n")
      io.stdout:flush()
    end
  end

  if #phase1_tasks > 0 then
    local eff_jobs = math.min(opts.jobs, #phase1_tasks)
    io.stdout:write(string.format("=== Phase 1: running %d job(s) with concurrency=%d ===\n", #phase1_tasks, eff_jobs))
    io.stdout:flush()
    local p1_results, p1_failed = run_parallel_jobs(phase1_tasks, opts.jobs, timeout_ms)
    for _, r in ipairs(p1_results) do
      summary[#summary + 1] = r
    end
    if p1_failed then failed = 1 end
  end

  -- Install checks (< 0.3s, isolated temp directory).
  if matches_only(opts.only, "install") then
    ran_any = true
    local iok, dt = run_install_checks()
    summary[#summary + 1] = { name = "install", ok = iok, code = iok and 0 or 1, elapsed_s = dt }
    if not iok then failed = 1 end
  end

  -- Phase 2: exclusive quiet runs for perf benchmarks so parallel CPU load never skews timings.
  if go_bench_dir and failed == 0 then
    local t0 = vim.uv.hrtime()
    io.stdout:write("=== Running nvim/kaiju Go benchmarks ===\n")
    io.stdout:flush()
    local bres = run_cmd({ "go", "test", "-tags=editor,debug,rawsrc,filedrop", "-run=^$", "-bench=.", "-benchmem", "./..." }, { cwd = go_bench_dir, env = go_env })
    local bok = bres.code == 0
    local dt = (vim.uv.hrtime() - t0) / 1e9
    summary[#summary + 1] = { name = "kaiju_go_bench", ok = bok, code = bres.code, elapsed_s = dt }
    if not bok then failed = 1 end
  end

  if matches_only(opts.only, "verify_perf.lua") then
    ran_any = true
    io.stdout:write("=== Phase 2: running verify_perf.lua exclusively (zero contention) ===\n")
    io.stdout:flush()
    local perf_env = make_job_env("verify_perf")
    local perf_out = join(tmp_xdg, "perf_metrics.json")
    perf_env.INKSTONE_PERF_OUT = perf_out
    local t0 = vim.uv.hrtime()
    local pres = vim.system(
      vim.list_extend(suite_cmd("verify_perf.lua"), { "-c", "cq 1" }),
      { env = perf_env, text = false, timeout = timeout_ms }
    ):wait()
    local dt = (vim.uv.hrtime() - t0) / 1e9
    local pok = pres.code == 0
    write_block("verify_perf.lua", pres, dt, pok)
    summary[#summary + 1] = { name = "verify_perf.lua", ok = pok, code = pres.code, elapsed_s = dt }
    if not pok then failed = 1 end

    if pok and vim.fn.filereadable(perf_out) == 1 then
      local cur_raw = table.concat(vim.fn.readfile(perf_out), "\n")
      local ok_cur, cur_metrics = pcall(vim.json.decode, cur_raw)
      if ok_cur and type(cur_metrics) == "table" then
        if opts.compare_baseline then
          if vim.fn.filereadable(opts.compare_baseline) ~= 1 then
            io.stderr:write("WARN: baseline file not found: " .. opts.compare_baseline .. "\n")
          else
            local ok_b, base_metrics = pcall(vim.json.decode, table.concat(vim.fn.readfile(opts.compare_baseline), "\n"))
            if ok_b and type(base_metrics) == "table" then
              io.stdout:write(string.format("\n=== Perf Baseline Comparison (%s) ===\n", opts.compare_baseline))
              io.stdout:write(string.format("  %-26s %10s %10s %12s\n", "Metric", "Baseline", "Current", "Delta"))
              local keys = {
                "cold_startup_median_ms", "cold_startup_max_ms",
                "statusline_median_ms", "statusline_total_ms",
                "git_10k_ms", "picker_5k_median_ms", "org_2k_ms", "ai_context_ms",
              }
              for _, k in ipairs(keys) do
                local bv, cv = tonumber(base_metrics[k]), tonumber(cur_metrics[k])
                if bv and cv then
                  local pct = bv > 0 and ((cv - bv) / bv * 100) or 0
                  local flag = (pct > 25) and " [WARN]" or ""
                  io.stdout:write(string.format("  %-26s %9.3fms %9.3fms %+9.1f%%%s\n", k, bv, cv, pct, flag))
                end
              end
              io.stdout:flush()
            end
          end
        end
        if opts.save_baseline then
          local parent = vim.fs.dirname(vim.fn.fnamemodify(opts.save_baseline, ":p"))
          mkdir_p(parent)
          local tmp_b = opts.save_baseline .. ".tmp"
          local f = io.open(tmp_b, "wb")
          if f then
            f:write(cur_raw .. "\n")
            f:close()
            vim.uv.fs_rename(tmp_b, opts.save_baseline)
            io.stdout:write("=== Saved perf baseline: " .. opts.save_baseline .. " ===\n")
            io.stdout:flush()
          else
            io.stderr:write("FAIL: cannot write perf baseline: " .. opts.save_baseline .. "\n")
            failed = 1
          end
        end
      end
    end
  end

  if not ran_any then
    io.stderr:write("No suite matched --only " .. tostring(opts.only) .. "\n")
    failed = 1
  end
end, debug.traceback)

cleanup()

if not ok_all then
  io.stderr:write("Runner error: " .. tostring(err_all) .. "\n")
  os.exit(1)
end

local wall_s = (vim.uv.hrtime() - t_wall0) / 1e9
table.sort(summary, function(a, b) return a.elapsed_s > b.elapsed_s end)
io.stdout:write(string.format("\n=== Test Summary (jobs=%d, wall=%.2fs) ===\n", opts.jobs, wall_s))
for _, r in ipairs(summary) do
  io.stdout:write(string.format("  [%s] %-24s %6.2fs\n", r.ok and "PASS" or "FAIL", r.name, r.elapsed_s))
end
io.stdout:flush()

os.exit(failed)
