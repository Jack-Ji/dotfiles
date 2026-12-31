-- Unified entrypoint for the Inkstone pure-Lua Neovim toolset (Neovim 0.13+).
local M = {}

-- Shared by AI sessions and feedback analysis. An empty string follows the backend.
if vim.g.inkstone_ai_model == nil then
  vim.g.inkstone_ai_model = "gemini-pro-orchestrator-neon"
end

-- Persist per-module registered command names across :InkstoneReload.
_G._inkstone_module_commands = _G._inkstone_module_commands or {}

local core_modules = {
  "inkstone.core.options",
  "inkstone.core.filetypes",
  "inkstone.core.keymaps",
  "inkstone.core.autocmds",
}

local plugin_modules = {
  "telemetry",
  "ui",
  "editing",
  "statusline",
  "picker",
  "explorer",
  "outline",
  "git",
  "lsp",
  "kaiju",
  "completion",
  "session",
  "ai",
  "org",
  "agent_term",
}

-- ACP reload order depends on active requests. Completion stays live.
local reloadable_modules = {
  "telemetry",
  "ui",
  "editing",
  "statusline",
  "picker",
  "explorer",
  "outline",
  "git",
  "lsp",
  "kaiju",
  "session",
  "ai_context",
  "ai_store",
  "ai_app_server",
  "ai_quota",
  "ai_chat",
  "ai",
  "org_parser",
  "org_sync",
  "org",
  "agent_term",
}

local legacy_exact_commands = {
  Explorer = true,
  Outline = true,
  Picker = true,
  KeymapsHelp = true,
  Format = true,
  OR = true,
  Git = true,
  Kaiju = true,
  Kaiji = true,
  Ai = true,
}

local function snapshot_commands()
  local map = {}
  local ok, cmds = pcall(vim.api.nvim_get_commands, {})
  if ok and type(cmds) == "table" then
    for name in pairs(cmds) do
      map[name] = true
    end
  end
  return map
end

local function del_command_safe(name)
  if type(name) == "string" and name ~= "" and name ~= "InkstoneReload" then
    pcall(vim.api.nvim_del_user_command, name)
  end
end

local function is_inkstone_managed_command(name)
  if name == "InkstoneReload" then
    return false
  end
  if legacy_exact_commands[name] then
    return true
  end
  for _, prefix in ipairs({ "Inkstone", "AI", "Ai", "Org", "Lsp", "Session" }) do
    if name:sub(1, #prefix) == prefix then
      return true
    end
  end
  return false
end

local function clear_module_commands(short_name)
  local prev = _G._inkstone_module_commands[short_name]
  if type(prev) == "table" then
    for name in pairs(prev) do
      del_command_safe(name)
    end
  end
  _G._inkstone_module_commands[short_name] = {}
end

local function setup_plugin_tracked(short_name, mod, cfg)
  clear_module_commands(short_name)
  local before = snapshot_commands()
  local ok, err = xpcall(mod.setup, debug.traceback, cfg)
  local after = snapshot_commands()
  local added = {}
  for name in pairs(after) do
    if not before[name] then
      added[name] = true
    end
  end
  _G._inkstone_module_commands[short_name] = added
  return ok, err
end

local function register_reload_command()
  local completion_modules = vim.list_extend({ "acp" }, reloadable_modules)
  vim.api.nvim_create_user_command("InkstoneReload", function(args)
    require("inkstone").reload(args.args ~= "" and args.args or nil)
  end, {
    nargs = "?",
    complete = function(arg_lead)
      return vim.tbl_filter(function(s)
        return s:sub(1, #arg_lead) == arg_lead
      end, completion_modules)
    end,
    desc = "Hot-reload Inkstone plugin modules, prune stale commands, and reload colorscheme",
  })
end

local function cleanup_legacy_cursor_anim()
  local prev = _G._inkstone_cursor_anim
  if prev then
    for _, t in ipairs({ prev.timer, prev.breathe_timer }) do
      if t and not t:is_closing() then
        pcall(function() t:stop(); t:close() end)
      end
    end
    if prev.win and vim.api.nvim_win_is_valid(prev.win) then
      pcall(vim.api.nvim_win_close, prev.win, true)
    end
    if prev.ghosts then
      for _, g in ipairs(prev.ghosts) do
        if g.win and vim.api.nvim_win_is_valid(g.win) then
          pcall(vim.api.nvim_win_close, g.win, true)
        end
      end
    end
    _G._inkstone_cursor_anim = nil
    pcall(vim.api.nvim_ui_send, "\x1b]112\x07")
  end
end

-- The entrypoint itself is re-required on each reload. Keep one subscription
-- across invocations and wait until RPC callbacks have finished dispatching.
local function defer_busy_reload(acp, full)
  local pending = _G._inkstone_pending_reload
  if pending then
    pending.full = pending.full or full
    return
  end
  pending = { full = full }
  _G._inkstone_pending_reload = pending
  pending.unsubscribe = acp.on_busy_change(function(busy)
    if busy then return end
    vim.schedule(function()
      if _G._inkstone_pending_reload ~= pending or acp.is_busy() then return end
      pending.unsubscribe()
      _G._inkstone_pending_reload = nil
      if package.loaded["inkstone.plugins.acp"] ~= acp or vim.v.exiting ~= vim.NIL then return end
      if pending.full then require("inkstone").reload() else require("inkstone").reload("acp") end
    end)
  end)
  vim.notify("[InkstoneReload] ACP 正忙，请求结束后自动重载")
end

function M._reload_impl(target)
  cleanup_legacy_cursor_anim()
  local is_full = not (type(target) == "string" and vim.trim(target) ~= "")
  local list = is_full and vim.deepcopy(reloadable_modules) or { vim.trim(target) }
  local configs = _G._inkstone_plugin_options or {}
  if (is_full or list[1] == "acp") and configs.acp ~= false then
    local acp = package.loaded["inkstone.plugins.acp"]
    if acp and acp.switch_target() then acp.cancel_switch() end
    if acp and acp.is_busy() then
      defer_busy_reload(acp, is_full)
      return true
    end
    local pending = _G._inkstone_pending_reload
    if pending then
      pending.unsubscribe()
      _G._inkstone_pending_reload = nil
      if pending.full and not is_full then return M._reload_impl() end
    end
    if is_full then table.insert(list, 1, "acp") end
  end
  if not is_full and list[1] == "acp" then
    for _, dep in ipairs({ "telemetry", "ai_chat", "ai", "org" }) do
      list[#list + 1] = dep
    end
  elseif list[1]:match("^ai_") then
    if list[1] == "ai_app_server" then list[#list + 1] = "ai_quota" end
    if list[1] == "ai_context" then list[#list + 1] = "ai_chat" end
    list[#list + 1] = "ai"
  elseif list[1] == "org_parser" or list[1] == "org_sync" then
    list[#list + 1] = "org"
  end
  list = vim.tbl_filter(function(name) return configs[name] ~= false end, list)
  local removed = {}

  if is_full then
    -- Sweep commands previously tracked by Inkstone modules plus any stale legacy commands.
    for mod_name, cmds in pairs(_G._inkstone_module_commands) do
      if type(cmds) == "table" then
        for name in pairs(cmds) do
          if name ~= "InkstoneReload" and vim.fn.exists(":" .. name) == 2 then
            del_command_safe(name)
            removed[name] = true
          end
        end
      end
      _G._inkstone_module_commands[mod_name] = {}
    end
    for name in pairs(snapshot_commands()) do
      if is_inkstone_managed_command(name) then
        del_command_safe(name)
        removed[name] = true
      end
    end
  else
    for _, name in ipairs(list) do clear_module_commands(name) end
  end

  local reloaded = {}
  local failed = {}
  if is_full then
    -- Idempotent core modules (augroups clear=true, keymaps overwrite) so option/keymap/autocmd
    -- fixes such as guicursor blink and coalesced <A-Left>/<A-Right> resize take effect immediately.
    for _, core_name in ipairs({ "inkstone.core.platform", "inkstone.core.options", "inkstone.core.keymaps", "inkstone.core.autocmds" }) do
      package.loaded[core_name] = nil
      local cok, cerr = xpcall(require, debug.traceback, core_name)
      if cok then
        reloaded[#reloaded + 1] = core_name:gsub("^inkstone%.", "")
      else
        failed[#failed + 1] = core_name .. ": " .. tostring(cerr)
      end
    end
  end
  for _, short_name in ipairs(list) do
    local full_name = "inkstone.plugins." .. short_name
    if short_name == "org_sync" and package.loaded[full_name] then package.loaded[full_name].stop_timers() end
    local old = package.loaded[full_name]
    if type(old) == "table" and old.teardown then old.teardown() end
    -- New clock readers need the current snapshot API. Pending writers keep
    -- their own revision and module closure until their save succeeds.
    if short_name == "org" then package.loaded["inkstone.core.file"] = nil end
    package.loaded[full_name] = nil
    local ok, mod = xpcall(require, debug.traceback, full_name)
    if not ok then
      failed[#failed + 1] = short_name .. ": " .. tostring(mod)
    else
      if type(mod) == "table" and type(mod.setup) == "function" then
        local sok, err = setup_plugin_tracked(short_name, mod, type(configs[short_name]) == "table" and configs[short_name] or {})
        if not sok then
          failed[#failed + 1] = short_name .. ".setup: " .. tostring(err)
        end
      end
      reloaded[#reloaded + 1] = short_name
    end
  end

  register_reload_command()
  pcall(vim.cmd.colorscheme, "inkstone")

  -- Opt-in experimental Neovim 0.12+/0.13 UI2 message/cmdline layer.
  if vim.g.inkstone_ui2 == true then
    pcall(function()
      require("vim._core.ui2").enable({})
    end)
  end
  pcall(vim.cmd, "redrawstatus")

  -- Count commands that were actually dropped (present before reload, absent after).
  local pruned = {}
  local after_cmds = snapshot_commands()
  for name in pairs(removed) do
    if not after_cmds[name] then
      pruned[#pruned + 1] = name
    end
  end
  table.sort(pruned)

  if #failed > 0 then
    vim.notify("[InkstoneReload] errors: " .. table.concat(failed, "; "), vim.log.levels.ERROR)
    return false
  end
  local msg = "[InkstoneReload] reloaded: " .. table.concat(reloaded, ", ")
  if #pruned > 0 then
    msg = msg .. string.format(" (pruned %d stale cmd: %s)", #pruned, table.concat(pruned, ", "))
  end
  vim.notify(msg, vim.log.levels.INFO)
  return true
end

---@param target string|nil  Optional short plugin module name to reload.
function M.reload(target)
  -- Re-load inkstone entrypoint itself so edits to init.lua take effect on :InkstoneReload.
  package.loaded["inkstone"] = nil
  return require("inkstone")._reload_impl(target)
end

---@param opts table|nil  Optional per-plugin setup options table, keyed by plugin name.
function M.setup(opts)
  opts = opts or {}

  if vim.fn.has("nvim-0.13") == 0 then
    vim.api.nvim_echo({
      { "Inkstone requires Neovim >= 0.13.0. Detected older version.", "WarningMsg" },
    }, true, {})
  end
  cleanup_legacy_cursor_anim()

  for _, mod_name in ipairs(core_modules) do
    local ok, err = xpcall(require, debug.traceback, mod_name)
    if not ok then
      pcall(function()
        require("inkstone.plugins.telemetry").record_error(mod_name, tostring(err), { source = "require" })
      end)
      vim.notify(
        string.format("Inkstone failed to load core module '%s': %s", mod_name, tostring(err)),
        vim.log.levels.ERROR
      )
    end
  end

  pcall(vim.cmd.colorscheme, "inkstone")

  -- Opt-in experimental Neovim 0.12+/0.13 UI2 message/cmdline layer.
  if vim.g.inkstone_ui2 == true then
    pcall(function()
      require("vim._core.ui2").enable({})
    end)
  end

  local plugin_opts = opts.plugins or {}
  _G._inkstone_plugin_options = vim.deepcopy(plugin_opts)
  for _, short_name in ipairs(plugin_modules) do
    local full_name = "inkstone.plugins." .. short_name
    local cfg = plugin_opts[short_name]
    if cfg ~= false then
      local ok, mod = xpcall(require, debug.traceback, full_name)
      if not ok then
        pcall(function()
          require("inkstone.plugins.telemetry").record_error(short_name, tostring(mod), { source = "require" })
        end)
        vim.notify(
          string.format("Inkstone failed to load module '%s': %s", full_name, tostring(mod)),
          vim.log.levels.ERROR
        )
      elseif type(mod) == "table" and type(mod.setup) == "function" then
        local sok, err = setup_plugin_tracked(short_name, mod, type(cfg) == "table" and cfg or {})
        if not sok then
          pcall(function()
            require("inkstone.plugins.telemetry").record_error(short_name, tostring(err), { source = "setup" })
          end)
          vim.notify(
            string.format("Inkstone failed to setup module '%s': %s", full_name, tostring(err)),
            vim.log.levels.ERROR
          )
        end
      end
    end
  end

  register_reload_command()
end

return M
