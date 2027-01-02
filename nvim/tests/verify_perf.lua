-- Performance benchmark & resource-leak guard suite (pure Lua, cross-platform).

local is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
local is_mac = vim.fn.has("mac") == 1 or vim.fn.has("macunix") == 1
local failures = {}
local function check(cond, msg)
  if not cond then
    failures[#failures + 1] = msg
    io.stdout:write("FAIL: " .. msg .. "\n")
  else
    io.stdout:write("PASS: " .. msg .. "\n")
  end
end

local function median(values)
  local copy = vim.deepcopy(values)
  table.sort(copy)
  local n = #copy
  if n == 0 then return 0 end
  if n % 2 == 1 then return copy[(n + 1) / 2] end
  return (copy[n / 2] + copy[n / 2 + 1]) / 2
end

local function max_val(values)
  local m = 0
  for _, v in ipairs(values) do
    if v > m then m = v end
  end
  return m
end

vim.g.inkstone_ai_auto = false
vim.g.inkstone_telemetry_auto_analyze = false

local metrics = {
  platform = is_win and "windows" or (vim.fn.has("mac") == 1 and "macos" or "linux"),
  timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
}

-- 1. Cold startup latency via --startuptime
;(function()
  local runs = tonumber(vim.env.INKSTONE_PERF_STARTUP_RUNS) or 5
  local init_lua = vim.fs.joinpath(vim.fn.stdpath("config"), "init.lua")
  local samples = {}
  local last_top5 = {}
  for i = 1, runs do
    local log_path = vim.fn.tempname()
    local res = vim.system(
      { vim.v.progpath, "--headless", "-u", init_lua, "--startuptime", log_path, "-c", "qa!" },
      { text = true }
    ):wait()
    if res.code == 0 and vim.fn.filereadable(log_path) == 1 then
      local lines = vim.fn.readfile(log_path)
      local total_ms = nil
      local items = {}
      for _, line in ipairs(lines) do
        local tot, self_ms, desc = line:match("^%s*([%d%.]+)%s+[%d%.]+%s+([%d%.]+):%s*(.+)$")
        if tot then
          total_ms = tonumber(tot)
          items[#items + 1] = { ms = tonumber(self_ms) or 0, desc = desc }
        else
          local t2 = line:match("^%s*([%d%.]+)%s+[%d%.]+:%s*")
          if t2 then total_ms = tonumber(t2) end
        end
      end
      if total_ms then
        samples[#samples + 1] = total_ms
      end
      if i == runs then
        table.sort(items, function(a, b) return a.ms > b.ms end)
        last_top5 = {}
        for j = 1, math.min(5, #items) do
          last_top5[#last_top5 + 1] = string.format("%.1fms:%s", items[j].ms, items[j].desc:sub(1, 48))
        end
      end
    end
    pcall(vim.fn.delete, log_path)
  end

  local med = median(samples)
  local mx = max_val(samples)
  local limit = is_win and 350 or 150
  metrics.cold_startup_median_ms = tonumber(string.format("%.2f", med))
  metrics.cold_startup_max_ms = tonumber(string.format("%.2f", mx))
  io.stdout:write(string.format("PERF: cold_startup runs=%d median=%.2fms max=%.2fms limit=%dms top5=[%s]\n",
    #samples, med, mx, limit, table.concat(last_top5, " | ")))
  check(#samples >= math.min(3, runs) and med < limit,
    string.format("cold startup median %.2fms < %dms (max=%.2fms)", med, limit, mx))
end)()

-- 2. Statusline hot path latency + strict zero-subprocess invariant
;(function()
  local statusline = require("inkstone.plugins.statusline")
  local calls = 0
  local orig_sys = vim.system
  local orig_job = vim.fn.jobstart
  local orig_fsys = vim.fn.system
  local orig_fsysl = vim.fn.systemlist
  vim.system = function(...) calls = calls + 1; return orig_sys(...) end
  vim.fn.jobstart = function(...) calls = calls + 1; return orig_job(...) end
  vim.fn.system = function(...) calls = calls + 1; return orig_fsys(...) end
  vim.fn.systemlist = function(...) calls = calls + 1; return orig_fsysl(...) end

  local iterations = 500
  local samples = {}
  local t_all0 = vim.uv.hrtime()
  for i = 1, iterations do
    local t0 = vim.uv.hrtime()
    local _ = statusline.render()
    samples[i] = (vim.uv.hrtime() - t0) / 1e6
  end
  local total_ms = (vim.uv.hrtime() - t_all0) / 1e6

  vim.system = orig_sys
  vim.fn.jobstart = orig_job
  vim.fn.system = orig_fsys
  vim.fn.systemlist = orig_fsysl

  local med = median(samples)
  local mx = max_val(samples)
  metrics.statusline_median_ms = tonumber(string.format("%.4f", med))
  metrics.statusline_total_ms = tonumber(string.format("%.2f", total_ms))
  io.stdout:write(string.format("PERF: statusline_render n=%d total=%.2fms median=%.4fms max=%.4fms subprocess=%d\n",
    iterations, total_ms, med, mx, calls))
  check(calls == 0, "statusline.render() spawned zero subprocesses (got " .. calls .. ")")
  check(med < 1.0 and total_ms < 500,
    string.format("statusline.render() stays fast (median=%.4fms total=%.2fms)", med, total_ms))
end)()

-- 3. Large-input core algorithm latency benchmarks
;(function()
  -- 3a. git._compute_hunks on 10,000 lines with 200 scattered modifications
  local git_mod = require("inkstone.plugins.git")
  local old_t, new_t = {}, {}
  for i = 1, 10000 do
    local s = string.format("local item_%d = %d -- payload text line", i, i)
    old_t[i] = s
    if i % 50 == 0 then
      new_t[i] = s .. " MODIFIED"
    else
      new_t[i] = s
    end
  end
  local old_s = table.concat(old_t, "\n") .. "\n"
  local new_s = table.concat(new_t, "\n") .. "\n"
  local t0 = vim.uv.hrtime()
  local hunks = git_mod._compute_hunks(old_s, new_s)
  local dt_git = (vim.uv.hrtime() - t0) / 1e6
  local lim_git = is_win and 200 or 100
  metrics.git_10k_ms = tonumber(string.format("%.2f", dt_git))
  io.stdout:write(string.format("PERF: git_compute_hunks lines=10000 hunks=%d elapsed=%.2fms limit=%dms\n", #hunks, dt_git, lim_git))
  check(#hunks == 200 and dt_git < lim_git,
    string.format("git._compute_hunks 10k lines (hunks=%d elapsed=%.2fms < %dms)", #hunks, dt_git, lim_git))

  -- 3b. picker fuzzy filtering on 5,000 mixed ASCII + CJK paths across 10 incremental queries
  local picker = require("inkstone.plugins.picker")
  local items = {}
  for i = 1, 5000 do
    items[i] = string.format("nvim/lua/pkg_%02d/%s_handler_%d.lua", i % 40, (i % 4 == 0) and "中文模块" or "alpha_beta", i)
  end
  local s = picker.open({ title = "Perf Picker", items = items, preview = false })
  local queries = { "a", "al", "alp", "alpha", "pkg_12", "handler_4", "中文", "中文模块", "beta_2", "nvim" }
  local q_ms = {}
  for _, q in ipairs(queries) do
    local tq0 = vim.uv.hrtime()
    vim.api.nvim_buf_set_lines(s.prompt_buf, 0, -1, false, { q })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = s.prompt_buf })
    q_ms[#q_ms + 1] = (vim.uv.hrtime() - tq0) / 1e6
  end
  picker.close()
  local med_p = median(q_ms)
  local lim_p = is_win and 100 or 50
  metrics.picker_5k_median_ms = tonumber(string.format("%.2f", med_p))
  io.stdout:write(string.format("PERF: picker_fuzzy_5000 queries=%d median=%.2fms max=%.2fms limit=%dms\n",
    #queries, med_p, max_val(q_ms), lim_p))
  check(med_p < lim_p,
    string.format("picker 5k fuzzy filter median %.2fms < %dms", med_p, lim_p))

  -- 3c. org_parser parse + CJK table alignment on 2,000 lines (500 tasks + 50-row CJK table)
  local org_parser = require("inkstone.plugins.org_parser")
  local olines = {}
  for i = 1, 500 do
    olines[#olines + 1] = string.format("## TODO [#B] Task %d 中文任务 :work: @sched(2026-12-31)", i)
    olines[#olines + 1] = string.format("- [ ] Subtask %d details line", i)
    olines[#olines + 1] = ""
  end
  local tbl_start = #olines + 1
  olines[#olines + 1] = "| 名称 | 状态 | 备注说明 |"
  olines[#olines + 1] = "| --- | --- | --- |"
  for i = 1, 50 do
    olines[#olines + 1] = string.format("| 项目%d | 进行中 | 第%d行中文对齐测试 |", i, i)
  end
  while #olines < 2000 do olines[#olines + 1] = "filler text line " .. (#olines + 1) end
  local samples, parsed = {}, nil
  for i = 1, 5 do
    local start = vim.uv.hrtime()
    parsed = org_parser.parse_lines(olines, "perf_test.md")
    samples[i] = (vim.uv.hrtime() - start) / 1e6
  end
  table.sort(samples)
  local lim_parse = is_win and 40 or (is_mac and 30 or 20)
  check(samples[3] < lim_parse, string.format("org_parser_2000 median %.2fms < %dms", samples[3], lim_parse))
  local to0 = vim.uv.hrtime()
  parsed = org_parser.parse_lines(olines, "perf_test.md")
  local formatted = require("inkstone.plugins.org_table").format_table(olines, tbl_start)
  local dt_org = (vim.uv.hrtime() - to0) / 1e6
  local lim_org = is_win and 200 or 100
  metrics.org_2k_ms = tonumber(string.format("%.2f", dt_org))
  local task_count = (type(parsed) == "table" and type(parsed.tasks) == "table") and #parsed.tasks or -1
  io.stdout:write(string.format("PERF: org_parser_2000 tasks=%d fmt=%s elapsed=%.2fms limit=%dms\n",
    task_count, tostring(formatted ~= nil), dt_org, lim_org))
  check(task_count >= 500 and dt_org < lim_org,
    string.format("org_parser 2k lines + CJK table (tasks=%d elapsed=%.2fms < %dms)", task_count, dt_org, lim_org))

  -- 3d. ai_context.build_bundle latency with budget cap
  local ai_ctx = require("inkstone.plugins.ai_context")
  local b_buf = vim.api.nvim_create_buf(false, true)
  local blines = {}
  for i = 1, 400 do blines[i] = string.format("local function fn_%d(a, b) return a + b + %d end", i, i) end
  vim.api.nvim_buf_set_lines(b_buf, 0, -1, false, blines)
  local done_b = false
  local tb0 = vim.uv.hrtime()
  ai_ctx.build_bundle({
    bufnr = b_buf,
    root = vim.fn.getcwd(),
    prompt = "Explain fn_1 and check design",
    lsp_timeout_ms = 50,
    include_org = false,
  }, function()
    done_b = true
  end)
  vim.wait(2000, function() return done_b end, 10)
  local dt_ai = (vim.uv.hrtime() - tb0) / 1e6
  local lim_ai = is_win and 250 or 150
  metrics.ai_context_ms = tonumber(string.format("%.2f", dt_ai))
  io.stdout:write(string.format("PERF: ai_context_build_bundle done=%s elapsed=%.2fms limit=%dms\n",
    tostring(done_b), dt_ai, lim_ai))
  check(done_b and dt_ai < lim_ai,
    string.format("ai_context.build_bundle elapsed %.2fms < %dms", dt_ai, lim_ai))
  pcall(vim.api.nvim_buf_delete, b_buf, { force = true })
end)()

-- 4. Reload & modal resource-leak guard
;(function()
  local function count_floats()
    local n = 0
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then n = n + 1 end
    end
    return n
  end
  local function count_loaded_bufs()
    local n = 0
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) then n = n + 1 end
    end
    return n
  end
  local function count_inkstone_autocmds()
    local aus = vim.api.nvim_get_autocmds({})
    local n = 0
    for _, a in ipairs(aus) do
      if type(a.group_name) == "string" and a.group_name:match("^Inkstone") then
        n = n + 1
      end
    end
    return n
  end

  local function run_modal_rounds(rounds)
    local picker = require("inkstone.plugins.picker")
    local explorer = require("inkstone.plugins.explorer")
    local outline = require("inkstone.plugins.outline")
    local ui = require("inkstone.plugins.ui")
    for _ = 1, rounds do
      picker.open({ title = "Leak Check", items = { "a", "b", "c" }, preview = false })
      picker.close()
      ui.show_keymaps_help()
      vim.api.nvim_feedkeys(vim.keycode("q"), "mx", false)
      explorer.toggle()
      if explorer.is_open() then explorer.toggle() end
      outline.toggle()
      if outline.is_open() then outline.toggle() end
    end
  end

  -- Warm up once so lazy module caches settle before taking baseline.
  require("inkstone").reload()
  run_modal_rounds(2)
  vim.wait(50)
  local base_floats = count_floats()
  local base_bufs = count_loaded_bufs()
  local base_aus = count_inkstone_autocmds()

  for _ = 1, 5 do
    require("inkstone").reload()
    run_modal_rounds(4)
  end
  vim.wait(50)

  local end_floats = count_floats()
  local end_bufs = count_loaded_bufs()
  local end_aus = count_inkstone_autocmds()
  metrics.leak_floats_delta = end_floats - base_floats
  metrics.leak_bufs_delta = end_bufs - base_bufs
  metrics.leak_autocmds_delta = end_aus - base_aus

  io.stdout:write(string.format(
    "PERF: leak_guard floats=%d->%d bufs=%d->%d inkstone_autocmds=%d->%d\n",
    base_floats, end_floats, base_bufs, end_bufs, base_aus, end_aus
  ))
  check(end_floats == base_floats,
    string.format("zero leaked floats after 5 reloads + 20 modal cycles (%d -> %d)", base_floats, end_floats))
  check(end_aus == base_aus,
    string.format("zero leaked Inkstone* autocmds across reloads (%d -> %d)", base_aus, end_aus))
  check((end_bufs - base_bufs) <= 4,
    string.format("bounded loaded buffer count delta <= 4 (%d -> %d)", base_bufs, end_bufs))
  check(vim.v.errmsg == "", "zero Vim errmsg during perf/leak suite (got='" .. vim.v.errmsg .. "')")
end)()

if vim.env.INKSTONE_PERF_OUT and vim.env.INKSTONE_PERF_OUT ~= "" then
  local out_dir = vim.fs.dirname(vim.env.INKSTONE_PERF_OUT)
  if out_dir and out_dir ~= "" and vim.fn.isdirectory(out_dir) == 0 then
    vim.fs.mkdir(out_dir, { parents = true, mode = 0x1ed })
  end
  local f = io.open(vim.env.INKSTONE_PERF_OUT, "wb")
  if f then
    f:write(vim.json.encode(metrics) .. "\n")
    f:close()
  end
end

io.stdout:write("PERF E2E SUMMARY: " .. #failures .. " failure(s)\n")
if #failures > 0 then vim.cmd("cquit 1") else vim.cmd("qa!") end
