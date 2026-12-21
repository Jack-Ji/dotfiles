-- Central orchestrator for self-contained pure-Lua plugin modules.
local M = {}

local modules = {
  { "plugins.ui" },
  { "plugins.editing" },
  { "plugins.statusline" },
  { "plugins.picker" },
  { "plugins.explorer" },
  { "plugins.outline" },
  { "plugins.git" },
  { "plugins.lsp" },
  { "plugins.completion" },
  { "plugins.session" },
}

function M.setup()
  for _, entry in ipairs(modules) do
    local name, opts = entry[1], entry[2] or {}
    local ok, mod = pcall(require, name)
    if not ok then
      vim.notify(
        string.format("Failed to load module '%s': %s", name, tostring(mod)),
        vim.log.levels.ERROR
      )
    elseif type(mod) == "table" and type(mod.setup) == "function" then
      local sok, err = pcall(mod.setup, opts)
      if not sok then
        vim.notify(
          string.format("Failed to setup module '%s': %s", name, tostring(err)),
          vim.log.levels.ERROR
        )
      end
    end
  end
end

return M
