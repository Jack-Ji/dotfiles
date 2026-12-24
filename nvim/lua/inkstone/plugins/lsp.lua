-- Declarative native vim.lsp manager (Neovim 0.13+).
-- Uses vim.lsp.config/enable, native diagnostics, codelens, documentColor, linkedEditingRange, and LSP folding.
local platform = require("inkstone.core.platform")
local M = {}

M.servers = {
  gopls = {
    cmd = { "gopls" },
    filetypes = { "go", "gomod", "gowork", "gotmpl" },
    root_markers = { "go.work", "go.mod", ".git" },
    settings = {
      gopls = {
        hints = {
          assignVariableTypes = true,
          compositeLiteralFields = true,
          constantValues = true,
          functionTypeParameters = true,
          parameterNames = true,
          rangeVariableTypes = true,
        },
      },
    },
  },
  templ = {
    cmd = { "templ", "lsp" },
    filetypes = { "templ" },
    root_markers = { "go.work", "go.mod", ".git" },
  },
  rust_analyzer = {
    cmd = { "rust-analyzer" },
    filetypes = { "rust" },
    root_markers = { "Cargo.toml", "rust-project.json", ".git" },
  },
  clangd = {
    cmd = { "clangd", "--background-index", "--clang-tidy" },
    filetypes = { "c", "cpp", "objc", "objcpp" },
    root_markers = { "compile_commands.json", ".clangd", "CMakeLists.txt", "Makefile", ".git" },
  },
  phpactor = {
    cmd = { "phpactor", "language-server" },
    filetypes = { "php" },
    root_markers = { "composer.json", ".phpactor.json", ".git" },
  },
  zls = {
    cmd = { "zls" },
    filetypes = { "zig" },
    root_markers = { "build.zig", "build.zig.zon", ".git" },
  },
  ols = {
    cmd = { "ols" },
    filetypes = { "odin" },
    root_markers = { "ols.json", ".git" },
  },
  dartls = {
    cmd = { "dart", "language-server", "--client-id", "neovim", "--client-version", "0.13" },
    filetypes = { "dart" },
    root_markers = { "pubspec.yaml", ".git" },
  },
  goose = {
    cmd = { "goose", "lsp" },
    filetypes = { "goose" },
    root_markers = { ".git" },
  },
  -- Optional extras (auto-attach whenever installed in PATH).
  lua_ls = {
    cmd = { "lua-language-server" },
    filetypes = { "lua" },
    root_markers = { ".luarc.json", ".luarc.jsonc", ".stylua.toml", ".git" },
    settings = {
      Lua = {
        diagnostics = { globals = { "vim" } },
      },
    },
  },
  pyright = {
    cmd = { "pyright-langserver", "--stdio" },
    filetypes = { "python" },
    root_markers = { "pyproject.toml", "setup.py", "requirements.txt", ".git" },
  },
  ts_ls = {
    cmd = { "typescript-language-server", "--stdio" },
    filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
    root_markers = { "package.json", "tsconfig.json", "jsconfig.json", ".git" },
  },
}

local function build_capabilities()
  local caps = vim.lsp.protocol.make_client_capabilities()
  caps.textDocument.completion.completionItem.snippetSupport = true
  caps.textDocument.completion.completionItem.insertReplaceSupport = true
  caps.textDocument.completion.completionItem.resolveSupport = {
    properties = { "documentation", "detail", "additionalTextEdits" },
  }
  return caps
end

local function diag_jump(dir)
  vim.diagnostic.jump({ count = dir })
end

local function smart_list_handler(title)
  return {
    on_list = function(options)
      local items = options.items or {}
      if #items == 0 then
        vim.notify(title .. ": no results.", vim.log.levels.INFO)
        return
      end
      if #items == 1 then
        local it = items[1]
        local cur_buf = vim.api.nvim_get_current_buf()
        local cur_name = vim.api.nvim_buf_get_name(cur_buf)
        local target_name = it.filename or ""
        local same_buf = (it.bufnr and it.bufnr == cur_buf)
          or (target_name ~= "" and cur_name ~= "" and platform.path_key(target_name) == platform.path_key(cur_name))
        vim.cmd("normal! m'")
        if not same_buf then
          if it.bufnr and vim.api.nvim_buf_is_valid(it.bufnr) then
            vim.api.nvim_set_current_buf(it.bufnr)
          elseif target_name ~= "" then
            vim.cmd("edit " .. vim.fn.fnameescape(target_name))
          end
        end
        pcall(vim.api.nvim_win_set_cursor, 0, { it.lnum or 1, math.max(0, (it.col or 1) - 1) })
        vim.cmd("normal! zz")
        return
      end
      local picker_ok, picker = pcall(require, "inkstone.plugins.picker")
      if picker_ok and type(picker.open) == "function" and #vim.api.nvim_list_uis() > 0 then
        local list = {}
        for _, it in ipairs(items) do
          local path = it.filename or (it.bufnr and vim.api.nvim_buf_get_name(it.bufnr)) or ""
          local rel = path ~= "" and vim.fn.fnamemodify(path, ":.") or ""
          list[#list + 1] = {
            path = path,
            lnum = it.lnum or 1,
            col = it.col or 1,
            display = string.format("%s:%d  %s", rel, it.lnum or 1, vim.trim(it.text or "")),
          }
        end
        picker.open({ title = title, items = list })
      else
        vim.fn.setqflist({}, " ", options)
        vim.cmd.copen()
      end
    end,
  }
end

local function organize_imports(bufnr)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if client:supports_method("textDocument/codeAction") then
      local params = vim.lsp.util.make_range_params(0, client.offset_encoding)
      params.context = { only = { "source.organizeImports" }, diagnostics = {} }
      local resp = client:request_sync("textDocument/codeAction", params, 2000, bufnr)
      for _, action in ipairs((resp and resp.result) or {}) do
        if action.edit then
          vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
        end
        if type(action.command) == "table" then
          client:exec_cmd(action.command, { bufnr = bufnr })
        end
      end
    end
  end
end

local function scroll_lsp_float(direction)
  local cur_win = vim.api.nvim_get_current_win()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if win ~= cur_win and vim.api.nvim_win_is_valid(win) then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative ~= "" and not cfg.hide then
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.b[buf].inkstone_scrollbar ~= true
          and vim.b[buf].inkstone_no_scrollbar ~= true
          and vim.b[buf].inkstone_modal_backdrop ~= true
        then
          local ft = vim.bo[buf].filetype
          if vim.bo[buf].buftype == "nofile" or ft == "markdown" or ft == "" then
            local h = vim.api.nvim_win_get_height(win)
            local line_count = vim.api.nvim_win_text_height and vim.api.nvim_win_text_height(win, {}).all
              or vim.api.nvim_buf_line_count(buf)
            if line_count > h then
              local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
              if ui_ok and type(ui.page_scroll) == "function" then
                ui.page_scroll(win, direction, true)
              else
                vim.api.nvim_win_call(win, function()
                  local key = direction > 0 and "<C-d>" or "<C-u>"
                  vim.cmd("normal! " .. vim.api.nvim_replace_termcodes(key, true, false, true))
                end)
                if ui_ok then
                  ui.update_scrollbar(win)
                end
              end
            end
            -- Consume <C-f>/<C-b> whenever a preview float is open so the editing buffer never scrolls.
            return true
          end
        end
      end
    end
  end
  return false
end

M._smart_list_handler = smart_list_handler
M._scroll_lsp_float = scroll_lsp_float

local function configure_and_enable_servers()
  vim.lsp.config("*", {
    capabilities = build_capabilities(),
    exit_timeout = 1000,
  })
  for name, cfg in pairs(M.servers) do
    local markers = cfg.root_markers
    vim.lsp.config[name] = {
      cmd = platform.resolve_cmd(cfg.cmd),
      filetypes = cfg.filetypes,
      root_markers = markers,
      root_dir = function(bufnr, on_dir)
        local root = vim.fs.root(bufnr, markers)
        if not root then
          local fname = vim.api.nvim_buf_get_name(bufnr)
          root = fname ~= "" and vim.fn.fnamemodify(fname, ":p:h") or vim.fn.getcwd()
        end
        on_dir(root)
      end,
      settings = cfg.settings,
      on_exit = function(code, signal)
        if code ~= 0 and vim.v.exiting == vim.NIL then
          vim.schedule(function()
            pcall(function()
              require("inkstone.plugins.telemetry").record_lsp_error(name, code, signal)
            end)
          end)
        end
      end,
    }
    vim.lsp.enable(name, vim.fn.executable(cfg.cmd[1]) == 1)
  end
end

function M.show_info()
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  local lines = {
    "LSP Status for current buffer (" .. (vim.bo[bufnr].filetype ~= "" and vim.bo[bufnr].filetype or "none") .. ")",
    string.rep("-", 54),
    "",
    "Attached clients: " .. #clients,
  }
  for _, c in ipairs(clients) do
    lines[#lines + 1] = string.format("  * %s (id=%d, root=%s)", c.name, c.id, c.config.root_dir or "?")
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Configured servers (availability in PATH):"
  local names = vim.tbl_keys(M.servers)
  table.sort(names)
  for _, name in ipairs(names) do
    local cfg = M.servers[name]
    local avail = vim.fn.executable(cfg.cmd[1]) == 1 and "OK" or "missing"
    lines[#lines + 1] = string.format("  [%-7s] %-14s cmd=%-26s ft=%s", avail, name, cfg.cmd[1], table.concat(cfg.filetypes, ","))
  end
  require("inkstone.plugins.ui").float_win(lines, {
    title = "LSP Info",
    filetype = "lspinfo",
  })
end

function M.setup()
  -- Diagnostics UI matching inkstone palette without requiring Nerd Fonts.
  vim.diagnostic.config({
    virtual_text = { prefix = "●", spacing = 2 },
    severity_sort = true,
    update_in_insert = false,
    float = { border = "rounded", source = "if_many" },
    jump = {
      on_jump = function(_, bufnr)
        vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false })
      end,
    },
    signs = {
      text = {
        [vim.diagnostic.severity.ERROR] = "E",
        [vim.diagnostic.severity.WARN] = "W",
        [vim.diagnostic.severity.INFO] = "I",
        [vim.diagnostic.severity.HINT] = "H",
      },
    },
  })

  local group = vim.api.nvim_create_augroup("InkstoneLsp", { clear = true })

  -- Global diagnostic & float scroll bindings.
  vim.keymap.set("n", "[d", function() diag_jump(-1) end, { desc = "Diagnostic: previous" })
  vim.keymap.set("n", "]d", function() diag_jump(1) end, { desc = "Diagnostic: next" })
  vim.keymap.set("n", "[g", function() diag_jump(-1) end, { desc = "Diagnostic: previous" })
  vim.keymap.set("n", "]g", function() diag_jump(1) end, { desc = "Diagnostic: next" })
  vim.keymap.set("n", "<leader>d", function()
    vim.diagnostic.open_float(nil, {
      focus = false,
      border = "rounded",
      max_width = math.min(80, math.max(30, vim.o.columns - 8)),
    })
  end, { desc = "Diagnostic: show line float" })

  -- Smart float scrolling (globally available for hover, diagnostic, and preview floats).
  vim.keymap.set("n", "<C-f>", function()
    if not scroll_lsp_float(1) then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-f>", true, false, true), "n", false)
    end
  end, { silent = true, desc = "Scroll floating preview down or page down" })
  vim.keymap.set("n", "<C-b>", function()
    if not scroll_lsp_float(-1) then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-b>", true, false, true), "n", false)
    end
  end, { silent = true, desc = "Scroll floating preview up or page up" })

  vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    desc = "Configure LSP buffer features and keymaps",
    callback = function(ev)
      local bufnr = ev.buf
      local client = vim.lsp.get_client_by_id(ev.data.client_id)
      if not client then
        return
      end

      -- Enable native 0.12+/0.13 LSP capabilities when supported.
      if client:supports_method("textDocument/inlayHint") then
        pcall(vim.lsp.inlay_hint.enable, true, { bufnr = bufnr })
      end
      if client:supports_method("textDocument/codeLens") then
        pcall(vim.lsp.codelens.enable, true, { bufnr = bufnr })
      end
      if client:supports_method("textDocument/documentColor") then
        pcall(vim.lsp.document_color.enable, true, { bufnr = bufnr })
      end
      if client:supports_method("textDocument/linkedEditingRange") then
        pcall(vim.lsp.linked_editing_range.enable, true, { bufnr = bufnr })
      end
      if client:supports_method("textDocument/foldingRange") and vim.bo[bufnr].filetype ~= "markdown" then
        for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
          vim.wo[win].foldmethod = "expr"
          vim.wo[win].foldexpr = "v:lua.vim.lsp.foldexpr()"
          vim.wo[win].foldtext = "v:lua.vim.lsp.foldtext()"
          vim.wo[win].foldlevel = 99
        end
      end

      -- Document highlight on CursorHold.
      if client:supports_method("textDocument/documentHighlight") then
        local hl_group = vim.api.nvim_create_augroup("InkstoneLspHighlight_" .. bufnr, { clear = true })
        vim.api.nvim_create_autocmd({ "CursorHold", "CursorHoldI" }, {
          group = hl_group,
          buf = bufnr,
          callback = vim.lsp.buf.document_highlight,
        })
        vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
          group = hl_group,
          buf = bufnr,
          callback = vim.lsp.buf.clear_references,
        })
      end

      local map = function(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buf = bufnr, silent = true, desc = desc })
      end

      -- Core navigation (preserving gd/gD/gy/gi/gr/K muscle memory + 0.11 gr* aliases).
      map("n", "gd", function() vim.lsp.buf.definition(smart_list_handler("Definitions")) end, "LSP: definition")
      map("n", "gD", function() vim.lsp.buf.declaration(smart_list_handler("Declarations")) end, "LSP: declaration")
      map("n", "gy", function() vim.lsp.buf.type_definition(smart_list_handler("Type Definitions")) end, "LSP: type definition")
      map("n", "grt", function() vim.lsp.buf.type_definition(smart_list_handler("Type Definitions")) end, "LSP: type definition")
      map("n", "gi", function() vim.lsp.buf.implementation(smart_list_handler("Implementations")) end, "LSP: implementation")
      map("n", "gri", function() vim.lsp.buf.implementation(smart_list_handler("Implementations")) end, "LSP: implementation")
      map("n", "gr", function() vim.lsp.buf.references(nil, smart_list_handler("References")) end, "LSP: references")
      map("n", "grr", function() vim.lsp.buf.references(nil, smart_list_handler("References")) end, "LSP: references")
      map("n", "K", vim.lsp.buf.hover, "LSP: hover docs")

      -- Refactor, actions, formatting.
      map("n", "<leader>rn", vim.lsp.buf.rename, "LSP: rename")
      map("n", "grn", vim.lsp.buf.rename, "LSP: rename")
      map({ "n", "v" }, "<leader>ca", vim.lsp.buf.code_action, "LSP: code action")
      map({ "n", "v" }, "gra", vim.lsp.buf.code_action, "LSP: code action")
      map({ "n", "v" }, "<leader>lf", function() vim.lsp.buf.format({ async = true }) end, "LSP: format")
      map("n", "<leader>lo", function() organize_imports(bufnr) end, "LSP: organize imports")
      map("n", "<leader>cl", vim.lsp.codelens.run, "LSP: run code lens")
      map("n", "grx", vim.lsp.codelens.run, "LSP: run code lens")
      map("n", "<leader>th", function()
        if vim.lsp.inlay_hint then
          local enabled = vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr })
          vim.lsp.inlay_hint.enable(not enabled, { bufnr = bufnr })
        end
      end, "LSP: toggle inlay hints")
      map("i", "<C-k>", vim.lsp.buf.signature_help, "LSP: signature help")
    end,
  })

  -- Consolidated LSP command (:Lsp) — frequent actions live on <leader>l* / gd / <leader>rn / <leader>ca.
  vim.api.nvim_create_user_command("Lsp", function(args)
    local sub = vim.trim(args.args or "")
    if sub == "" or sub == "info" then
      M.show_info()
    elseif sub == "restart" then
      local bufnr = vim.api.nvim_get_current_buf()
      local names = {}
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
        names[#names + 1] = client.name
        client:stop(500)
        vim.lsp.enable(client.name, false)
      end
      vim.defer_fn(function()
        for _, name in ipairs(names) do
          vim.lsp.enable(name, true)
        end
      end, 200)
    else
      vim.notify("Usage: :Lsp [info|restart]", vim.log.levels.WARN)
    end
  end, {
    nargs = "?",
    complete = function(arg_lead)
      return vim.tbl_filter(function(s)
        return s:sub(1, #arg_lead) == arg_lead
      end, { "info", "restart" })
    end,
    desc = "LSP client status & restart (:Lsp [info|restart])",
  })

  configure_and_enable_servers()
end

return M
