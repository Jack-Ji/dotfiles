-- Quota adapters produce { name, buckets, primary? } groups for the status UI.
-- A bucket carries label, used_pct, remaining_pct and the local reset time.
local platform = require("inkstone.core.platform")
local M = {}

local function parse_iso_epoch(iso)
  if type(iso) ~= "string" or iso == "" then
    return nil
  end
  local y, m, d, H, M, S = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
  if not y then
    return nil
  end
  local now = os.time()
  local local_t = os.date("*t", now)
  local utc_t = os.date("!*t", now)
  utc_t.isdst = local_t.isdst
  local offset = os.difftime(os.time(local_t), os.time(utc_t))
  local utc_epoch = os.time({
    year = tonumber(y),
    month = tonumber(m),
    day = tonumber(d),
    hour = tonumber(H),
    min = tonumber(M),
    sec = tonumber(S),
  })
  if not utc_epoch then
    return nil
  end
  return utc_epoch + offset
end

local function format_reset_time(iso)
  if type(iso) ~= "string" or iso == "" then
    return ""
  end
  local epoch = parse_iso_epoch(iso)
  if not epoch then
    return iso
  end
  return os.date("%Y-%m-%d %H:%M", epoch)
end

function M.parse_usage(stdout)
  if type(stdout) ~= "string" or vim.trim(stdout) == "" then
    return nil, "empty usage output"
  end
  local ok, decoded = pcall(vim.json.decode, stdout, { luanil = { object = true } })
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid usage JSON"
  end
  if decoded.status == "ERROR" or decoded.error or decoded.error_message then
    return nil, tostring(decoded.error or decoded.error_message or decoded.message or decoded.response or "usage command error")
  end
  local data = type(decoded.command) == "table" and decoded.command.data
  local groups_in = type(data) == "table" and data.groups
  if type(groups_in) == "table" and #groups_in > 0 then
    local groups = {}
    for _, g in ipairs(groups_in) do
      if type(g) == "table" and type(g.buckets) == "table" then
        local buckets = {}
        for _, b in ipairs(g.buckets) do
          if type(b) == "table" and not b.disabled then
            local rem = tonumber(b.remaining_fraction)
            if rem then
              rem = math.max(0, math.min(1, rem))
              local rem_pct = math.floor(rem * 100 + 0.5)
              local used_pct = 100 - rem_pct
              local win_label = tostring(b.window or b.name or b.id or "?")
              if win_label == "weekly" then
                win_label = "Weekly"
              elseif win_label == "5h" then
                win_label = "5-Hour"
              end
              buckets[#buckets + 1] = {
                label = win_label,
                used_pct = used_pct,
                remaining_pct = rem_pct,
                reset = format_reset_time(b.reset_time),
                reset_at = parse_iso_epoch(b.reset_time),
              }
            end
          end
        end
        if #buckets > 0 then
          groups[#groups + 1] = { name = tostring(g.name or "Quota"), buckets = buckets }
        end
      end
    end
    if #groups > 0 then return groups end
  end
  if type(decoded.response) == "string" and decoded.response ~= "" then
    local by_name = {}
    local order = {}
    for line in decoded.response:gmatch("[^\r\n]+") do
      local gname, bname, pct_str, reset_iso = line:match("^([^\t]+)\t([^\t]+)\t(%d+)%%\t?(.*)$")
      if gname and pct_str then
        if not by_name[gname] then
          by_name[gname] = { name = gname, buckets = {} }
          order[#order + 1] = by_name[gname]
        end
        local rem_pct = math.max(0, math.min(100, tonumber(pct_str) or 0))
        by_name[gname].buckets[#by_name[gname].buckets + 1] = {
          label = bname,
          used_pct = 100 - rem_pct,
          remaining_pct = rem_pct,
          reset = format_reset_time(reset_iso),
          reset_at = parse_iso_epoch(reset_iso),
        }
      end
    end
    if #order > 0 then
      return order, nil
    end
  end
  return nil, "no quota groups found"
end

local function window_label(minutes, fallback)
  if type(minutes) ~= "number" or minutes <= 0 then
    return fallback
  elseif minutes == 10080 then
    return "Weekly"
  elseif minutes % 60 == 0 then
    return ("%dh"):format(minutes / 60)
  end
  return ("%dm"):format(minutes)
end

function M.parse_limits(result)
  local groups = {}
  local function add(snapshot, id)
    if type(snapshot) ~= "table" then
      return
    end
    local buckets = {}
    for _, key in ipairs({ "primary", "secondary" }) do
      local w = snapshot[key]
      if type(w) == "table" and type(w.usedPercent) == "number" then
        local used = math.max(0, math.min(100, math.floor(w.usedPercent + 0.5)))
        buckets[#buckets + 1] = {
          label = window_label(w.windowDurationMins, key),
          used_pct = used,
          remaining_pct = 100 - used,
          reset = type(w.resetsAt) == "number" and os.date("%Y-%m-%d %H:%M", w.resetsAt) or "",
          reset_at = type(w.resetsAt) == "number" and w.resetsAt or nil,
        }
      end
    end
    if #buckets > 0 then
      local name = id == "codex" and "Codex" or id
      if type(snapshot.limitName) == "string" and snapshot.limitName ~= "" then
        name = snapshot.limitName
      end
      groups[#groups + 1] = { name = name, buckets = buckets, primary = id == "codex" }
    end
  end

  local by_id = type(result.rateLimitsByLimitId) == "table" and result.rateLimitsByLimitId or {}
  local main = result.rateLimits
  local id = type(main) == "table" and type(main.limitId) == "string" and main.limitId or "codex"
  add(main, id)
  local seen = groups[1] and id
  for key, snapshot in vim.spairs(by_id) do
    if key ~= seen then
      add(snapshot, key)
    end
  end
  if #groups == 0 then
    return nil, "Codex returned no quota windows (check ChatGPT login)"
  end
  return groups
end

local function quota_groups_for_model(groups, model_id)
  if groups[1] and groups[1].primary ~= nil then
    -- Other limit IDs (e.g. code review) have independent budgets.
    for _, group in ipairs(groups) do
      if group.primary then return { group } end
    end
    return {}
  end
  local m = tostring(model_id or ""):lower()
  local target = nil
  if m:find("claude", 1, true) or m:find("gpt", 1, true) or m:find("openai", 1, true) or m:find("anthropic", 1, true) then
    target = { "claude", "gpt", "openai", "anthropic" }
  elseif m:find("gemini", 1, true) then
    target = { "gemini" }
  end
  if not target then
    return groups
  end
  local filtered = {}
  for _, g in ipairs(groups) do
    local gname = tostring(g.name or ""):lower()
    for _, kw in ipairs(target) do
      if gname:find(kw, 1, true) then
        filtered[#filtered + 1] = g
        break
      end
    end
  end
  return #filtered > 0 and filtered or groups
end

function M.active_quota_info(groups, model_id)
  local min_rem = nil
  local reset_at = nil
  for _, g in ipairs(quota_groups_for_model(groups, model_id)) do
    for _, b in ipairs(g.buckets or {}) do
      local rem = tonumber(b.remaining_pct)
      if rem then
        local ra = tonumber(b.reset_at)
        if min_rem == nil or rem < min_rem then
          min_rem = rem
          reset_at = ra
        elseif rem == min_rem and ra then
          if reset_at == nil then
            reset_at = ra
          elseif min_rem == 0 and ra > reset_at then
            reset_at = ra
          elseif min_rem > 0 and ra < reset_at then
            reset_at = ra
          end
        end
      end
    end
  end
  return min_rem, reset_at
end

function M.remaining_pct(groups, model_id)
  local min_rem = M.active_quota_info(groups, model_id)
  return min_rem
end

function M.format_countdown(reset_at, now)
  local rem = math.floor((tonumber(reset_at) or 0) - (now or os.time()))
  if rem <= 0 then
    return "0m"
  elseif rem >= 86400 then
    return string.format("%dd%dh", math.floor(rem / 86400), math.floor((rem % 86400) / 3600))
  elseif rem >= 3600 then
    return string.format("%dh%dm", math.floor(rem / 3600), math.floor((rem % 3600) / 60))
  elseif rem >= 60 then
    return string.format("%dm", math.floor(rem / 60))
  end
  return string.format("%ds", rem)
end

local DEFAULT_TIMEOUT_MS = 12000
local RETRY_DELAY_MS = 300
local MAX_ATTEMPTS = 2

---@return number
function M.timeout_ms()
  local raw = tonumber(vim.g.inkstone_ai_quota_timeout_ms)
  if not raw or raw <= 0 then
    raw = DEFAULT_TIMEOUT_MS
  end
  return math.max(100, math.min(60000, math.floor(raw)))
end

local function query_usage(cmd, timeout, done)
  return vim.system(cmd, { text = true, timeout = timeout }, vim.schedule_wrap(function(res)
    if res.code ~= 0 then return done(res) end
    local ok, groups, err = pcall(M.parse_usage, res.stdout)
    if not ok then return done(res, nil, tostring(groups)) end
    done(res, groups, err)
  end))
end

local function query_limits(cmd, timeout, done)
  return require("inkstone.plugins.ai_app_server").request(cmd, timeout, "account/rateLimits/read", nil, M.parse_limits, done)
end

-- Retry usage queries once on timeout or transient/parse failure. Each attempt
-- receives the full caller timeout; the handle cancels both the job and timer.
local function start_with_retry(query, cmd, timeout, done)
  local cancelled = false
  local attempt = 0
  local current_job, retry_timer
  local function stop_timer()
    if retry_timer then
      if not retry_timer:is_closing() then
        pcall(function()
          retry_timer:stop()
          retry_timer:close()
        end)
      end
      retry_timer = nil
    end
  end
  local function finish(res, groups, err)
    if cancelled then return end
    cancelled = true
    stop_timer()
    current_job = nil
    done(res, groups, err)
  end
  local function attempt_once()
    if cancelled then return end
    attempt = attempt + 1
    local ok, job = pcall(query, platform.resolve_cmd(cmd), timeout, function(res, groups, err)
      if cancelled then return end
      current_job = nil
      local succeeded = res and res.code == 0 and type(groups) == "table" and err == nil
      if not succeeded and attempt < MAX_ATTEMPTS then
        retry_timer = vim.uv.new_timer()
        if retry_timer then
          retry_timer:start(RETRY_DELAY_MS, 0, vim.schedule_wrap(function()
            stop_timer()
            if not cancelled then attempt_once() end
          end))
          return
        end
      end
      finish(res, groups, err)
    end)
    if not ok then
      current_job = nil
      if attempt < MAX_ATTEMPTS then
        retry_timer = vim.uv.new_timer()
        if retry_timer then
          retry_timer:start(RETRY_DELAY_MS, 0, vim.schedule_wrap(function()
            stop_timer()
            if not cancelled then attempt_once() end
          end))
          return
        end
      end
      finish({ code = 1 }, nil, tostring(job))
      return
    end
    current_job = job
  end
  attempt_once()
  return {
    kill = function()
      if cancelled then return end
      cancelled = true
      stop_timer()
      local job = current_job
      current_job = nil
      if job and type(job.kill) == "function" then
        pcall(job.kill, job, "sigkill")
      end
    end,
  }
end

-- An independent account query can fail even when ACP is healthy.
local adapters = {
  ["codex-acp"] = function()
    return { "codex", "app-server" }, query_limits, false
  end,
  agy = function(bin)
    return { bin, "usage", "--json" }, query_usage, true
  end,
}

function M.resolve(bin)
  local override = vim.g.inkstone_ai_usage_cmd
  local cmd, query, tracks_health, retries
  if type(override) == "string" and override ~= "" then
    cmd, query, tracks_health, retries = { override }, query_usage, true, 1
  elseif type(override) == "table" and #override > 0 then
    cmd, query, tracks_health, retries = override, query_usage, true, 1
  else
    local base = vim.fn.fnamemodify(bin or "", ":t"):lower():gsub("%.exe$", ""):gsub("%.cmd$", ""):gsub("%.bat$", "")
    local adapter = adapters[base]
    if not adapter then return nil end
    cmd, query, tracks_health = adapter(bin)
    retries = query == query_usage and 1 or 0
  end
  if type(cmd[1]) ~= "string" or vim.fn.executable(cmd[1]) ~= 1 then
    return nil, tostring(cmd[1]) .. " CLI not found in PATH"
  end
  return {
    key = { backend = bin, command = cmd, query = query },
    tracks_health = tracks_health,
    start = function(timeout, done)
      if retries > 0 then
        return start_with_retry(query, cmd, timeout, done)
      end
      return query(platform.resolve_cmd(cmd), timeout, done)
    end,
  }
end

return M
