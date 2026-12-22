-- Unified entrypoint for the Inkstone pure-Lua Neovim toolset (0.10+ / 0.11+ ready).
local M = {}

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
  "completion",
  "session",
  "ai",
  "org",
  "agent_term",
}

local reloadable_modules = {
  "telemetry",
  "ui",
  "editing",
  "statusline",
  "picker",
  "explorer",
  "outline",
  "git",
  "org_parser",
  "org_sync",
  "org",
  "agent_term",
}

---@param target string|nil  Optional short plugin module name to reload.
function M.reload(target)
  local list = reloadable_modules
  if type(target) == "string" and vim.trim(target) ~= "" then
    list = { vim.trim(target) }
  end
  local reloaded = {}
  local failed = {}
  for _, short_name in ipairs(list) do
    local full_name = "inkstone.plugins." .. short_name
    package.loaded[full_name] = nil
    local ok, mod = pcall(require, full_name)
    if not ok then
      failed[#failed + 1] = short_name .. ": " .. tostring(mod)
    else
      if type(mod) == "table" and type(mod.setup) == "function" then
        local sok, err = pcall(mod.setup, {})
        if not sok then
          failed[#failed + 1] = short_name .. ".setup: " .. tostring(err)
        end
      end
      reloaded[#reloaded + 1] = short_name
    end
  end
  pcall(vim.cmd.colorscheme, "inkstone")
  pcall(vim.cmd, "redrawstatus")
  if #failed > 0 then
    vim.notify("[InkstoneReload] errors: " .. table.concat(failed, "; "), vim.log.levels.ERROR)
    return false
  end
  vim.notify("[InkstoneReload] reloaded: " .. table.concat(reloaded, ", "), vim.log.levels.INFO)
  return true
end

---@param opts table|nil  Optional per-plugin setup options table, keyed by plugin name.
function M.setup(opts)
  opts = opts or {}

  if vim.fn.has("nvim-0.10") == 0 then
    vim.api.nvim_echo({
      { "Inkstone requires Neovim >= 0.10.0. Detected older version.", "WarningMsg" },
    }, true, {})
  end

  for _, mod_name in ipairs(core_modules) do
    local ok, err = pcall(require, mod_name)
    if not ok then
      pcall(function()
        require("inkstone.plugins.telemetry").record_error(mod_name, tostring(err))
      end)
      vim.notify(
        string.format("Inkstone failed to load core module '%s': %s", mod_name, tostring(err)),
        vim.log.levels.ERROR
      )
    end
  end

  pcall(vim.cmd.colorscheme, "inkstone")

  local plugin_opts = opts.plugins or {}
  for _, short_name in ipairs(plugin_modules) do
    local full_name = "inkstone.plugins." .. short_name
    local cfg = plugin_opts[short_name]
    if cfg ~= false then
      local ok, mod = pcall(require, full_name)
      if not ok then
        pcall(function()
          require("inkstone.plugins.telemetry").record_error(short_name, tostring(mod))
        end)
        vim.notify(
          string.format("Inkstone failed to load module '%s': %s", full_name, tostring(mod)),
          vim.log.levels.ERROR
        )
      elseif type(mod) == "table" and type(mod.setup) == "function" then
        local sok, err = pcall(mod.setup, type(cfg) == "table" and cfg or {})
        if not sok then
          pcall(function()
            require("inkstone.plugins.telemetry").record_error(short_name, tostring(err))
          end)
          vim.notify(
            string.format("Inkstone failed to setup module '%s': %s", full_name, tostring(err)),
            vim.log.levels.ERROR
          )
        end
      end
    end
  end

  vim.api.nvim_create_user_command("InkstoneReload", function(args)
    M.reload(args.args ~= "" and args.args or nil)
  end, {
    nargs = "?",
    complete = function()
      return reloadable_modules
    end,
    desc = "Hot-reload Inkstone plugin modules and colorscheme",
  })
end

return M
