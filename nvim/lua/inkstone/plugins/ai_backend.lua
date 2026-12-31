-- ACP and the interactive drawer have different entry points and failure modes.
local M = {}
local providers = {
  { name = "agy", acp = { "agy", "acp", "--stdio" }, dev = { "agy" } },
  { name = "codex", acp = { "codex-acp" }, dev = { "codex" } },
  { name = "dsh", acp = { "dsh", "--profile", "acp" }, dev = { "dsh", "--profile", "dsh-tui" } },
}

local state_dir = vim.fn.stdpath("state")
local state_path = vim.fs.joinpath(state_dir, "inkstone_ai_backend.json")
local file = require("inkstone.core.file")
local saved = file.snapshot(state_path)
local mode = "auto"
for _, provider in ipairs(providers) do
  if saved and saved.mode == provider.name then mode = provider.name end
end

function M.mode()
  return mode
end

function M.acp_name(bin)
  local base = vim.fn.fnamemodify(bin, ":t"):lower():gsub("%.exe$", ""):gsub("%.cmd$", ""):gsub("%.bat$", "")
  for _, provider in ipairs(providers) do
    if base == provider.acp[1] then return provider.name end
  end
  return "custom"
end

function M.set_mode(name)
  mode = name
  local ok, saved_ok, err = pcall(function()
    vim.fs.mkdir(state_dir, { parents = true, mode = 0x1ed })
    return file.replace(state_path, vim.json.encode({ mode = name }) .. "\n")
  end)
  if not ok or not saved_ok then
    vim.notify("AI 服务选择仅本次生效，保存失败：" .. tostring(err or saved_ok), vim.log.levels.WARN)
  end
end

local path, cache, blocked
local function available(bin)
  local now = vim.uv.now()
  if path ~= vim.env.PATH or not cache then
    path, cache, blocked = vim.env.PATH, {}, { acp = {}, dev = {} }
  end
  local hit = cache[bin]
  if not hit or hit.until_ms <= now then
    hit = { ok = vim.fn.executable(bin) == 1, until_ms = now + 5000 }
    cache[bin] = hit
  end
  return hit.ok
end

local function provider_cmd(p, kind)
  if kind == "dev" and p.name == "dsh" and available("dsh-tui") then
    return { "dsh-tui" }
  end
  return p[kind]
end

-- Only an automatically selected, healthy candidate gets a retry identity.
function M.choose(kind, tried, target)
  if target then cache = {} end -- Manual checks must see newly installed executables.
  target = target or mode
  if target ~= "auto" then
    for _, p in ipairs(providers) do
      if p.name == target then
        local cmd = provider_cmd(p, kind)
        return vim.list_slice(cmd), available(cmd[1])
      end
    end
    return nil, false
  end
  local cfg = vim.g["inkstone_" .. kind .. "_cmd"]
  if type(cfg) == "string" and vim.trim(cfg) ~= "" then
    cfg = kind == "acp" and { vim.trim(cfg), "acp", "--stdio" } or { vim.trim(cfg) }
  end
  if type(cfg) == "table" and #cfg > 0 then
    return cfg, available(cfg[1])
  end
  for _, p in ipairs(providers) do
    local cmd = provider_cmd(p, kind)
    if not (tried and tried[p.name]) and available(cmd[1]) and (blocked[kind][p.name] or 0) <= vim.uv.now() then
      return vim.list_slice(cmd), true, p.name
    end
  end
  return vim.list_slice(providers[1][kind]), available("agy")
end

function M.reject(kind, name, service)
  if not name then return end
  local until_ms = vim.uv.now() + 60000
  blocked[kind][name] = until_ms
  if service then blocked.dev[name] = until_ms end
end

return M
