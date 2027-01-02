-- Declarative native vim.lsp manager (Neovim 0.13+).
-- Uses vim.lsp.config/enable, native diagnostics, codelens, documentColor, linkedEditingRange, and LSP folding.
local platform = require("inkstone.core.platform")
local M = {}

local function lua_ls_path(key, subdir)
  local path = vim.env[key]
  return path and path ~= "" and path or vim.fs.joinpath(vim.fn.stdpath("cache"), "lua_ls", subdir)
end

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
    -- LuaLS otherwise writes caches and generated definitions beside the executable.
    cmd = {
      "lua-language-server",
      "--logpath=" .. lua_ls_path("LLS_LOG_PATH", "log"),
      "--metapath=" .. lua_ls_path("LLS_META_PATH", "meta"),
    },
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
            bufnr = it.bufnr and it.bufnr > 0 and it.bufnr or nil,
            lnum = it.lnum or 1,
            col = it.col or 1,
            end_lnum = it.end_lnum,
            end_col = it.end_col,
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
        if action.disabled then goto continue end
        if not action.edit and not action.command and client:supports_method("codeAction/resolve") then
          local resolved = client:request_sync("codeAction/resolve", action, 2000, bufnr)
          if not resolved or type(resolved.result) ~= "table" or resolved.result.disabled then goto continue end
          action = resolved.result
        end
        if action.edit then
          vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
        end
        if type(action.command) == "table" then
          client:exec_cmd(action.command, { bufnr = bufnr })
        elseif type(action.command) == "string" then
          client:exec_cmd(action, { bufnr = bufnr })
        end
        ::continue::
      end
    end
  end
end

local function find_lsp_float()
  local cur_win = vim.api.nvim_get_current_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if win ~= cur_win and vim.api.nvim_win_is_valid(win) then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative ~= "" and not cfg.hide then
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.b[buf].inkstone_scrollbar ~= true
          and vim.b[buf].inkstone_no_scrollbar ~= true
          and vim.b[buf].inkstone_modal_backdrop ~= true
        then
          local ft = vim.bo[buf].filetype
          local bt = vim.bo[buf].buftype
          if bt == "nofile" or bt == "nowrite" or vim.wo[win].previewwindow or ft == "markdown" or ft == "" then
            return win, buf
          end
        end
      end
    end
  end
  return nil, nil
end

local function scroll_lsp_float(direction)
  local win, buf = find_lsp_float()
  if not win then
    return false
  end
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
  return true
end

local function pan_lsp_float(delta)
  local win = find_lsp_float()
  if not win then
    return false
  end
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok and type(ui.pan_float) == "function" then
    ui.pan_float(win, delta)
  end
  return true
end

local INLAY_META_COOLDOWN_SEC = 300
local inlay_meta_warned = {}
local now_sec = os.time

local function is_gopls_no_package_metadata(err, ctx)
  if type(err) ~= "table" or type(err.message) ~= "string" then
    return false
  end
  local codes = vim.lsp.protocol.ErrorCodes
  if err.code == codes.ContentModified or err.code == codes.ServerCancelled then
    return false
  end
  local client = ctx and ctx.client_id and vim.lsp.get_client_by_id(ctx.client_id) or nil
  if client and client.name ~= "gopls" then
    return false
  end
  return err.message:lower():find("no package metadata", 1, true) ~= nil
end

local function handle_gopls_inlay_hint(err, result, ctx, config)
  if not is_gopls_no_package_metadata(err, ctx) then
    return vim.lsp.handlers["textDocument/inlayHint"](err, result, ctx, config)
  end
  local client_id = (ctx and ctx.client_id) or 0
  local client = vim.lsp.get_client_by_id(client_id)
  local client_name = (client and client.name) or "gopls"
  local root_dir = (client and client.config and client.config.root_dir) or ""
  local buf_path = (ctx and ctx.bufnr and vim.api.nvim_buf_is_valid(ctx.bufnr))
    and vim.api.nvim_buf_get_name(ctx.bufnr) or ""
  local key = tostring(client_id) .. "|" .. platform.path_key(root_dir)
  local now = now_sec()
  local suppressed = (inlay_meta_warned[key] ~= nil) and ((now - inlay_meta_warned[key]) < INLAY_META_COOLDOWN_SEC)
  local raw_msg = string.format("%s: %s: %s", client_name, tostring(err.code), err.message)
  pcall(function()
    require("inkstone.plugins.telemetry").record_friction("lsp_inlay_hint_no_metadata", "lsp", raw_msg, {
      client = client_name,
      client_id = client_id,
      root = root_dir,
      method = "textDocument/inlayHint",
      code = err.code,
      path = buf_path,
      suppressed = suppressed,
    })
  end)
  if not suppressed then
    inlay_meta_warned[key] = now
    local target = (buf_path ~= "" and root_dir ~= "" and platform.relative_to(buf_path, root_dir))
      or (buf_path ~= "" and vim.fn.fnamemodify(buf_path, ":t"))
      or (root_dir ~= "" and root_dir)
      or "workspace"
    vim.notify(
      string.format("[LSP] gopls 缺少包元数据，已限频同类 InlayHint 提示（%s）。请检查 go.work、模块根目录或构建标签（//go:build）。", target),
      vim.log.levels.WARN,
      { inkstone_telemetry_recorded = true }
    )
  end
  pcall(vim.lsp.inlay_hint.on_inlayhint, err, nil, ctx)
end

local function clear_inlay_meta_client(client_id)
  local prefix = tostring(client_id) .. "|"
  for key in pairs(inlay_meta_warned) do
    if key:sub(1, #prefix) == prefix then
      inlay_meta_warned[key] = nil
    end
  end
end

M._smart_list_handler = smart_list_handler
M._scroll_lsp_float = scroll_lsp_float
M._handle_gopls_inlay_hint = handle_gopls_inlay_hint
M._reset_inlay_hint_throttle = function(clock_fn, cooldown_sec)
  inlay_meta_warned = {}
  now_sec = type(clock_fn) == "function" and clock_fn or os.time
  INLAY_META_COOLDOWN_SEC = tonumber(cooldown_sec) or 300
end

local function configure_and_enable_servers()
  vim.lsp.config("*", {
    exit_timeout = 1000,
  })
  for name, cfg in pairs(M.servers) do
    local markers = cfg.root_markers
    -- Reuse the PATH lookup for Windows wrapper resolution and activation.
    local exe = vim.fn.exepath(cfg.cmd[1])
    local server_cfg = {
      cmd = platform.resolve_cmd(cfg.cmd, false, exe),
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
      on_exit = function(code, signal, client_id)
        vim.schedule(function()
          if client_id then clear_inlay_meta_client(client_id) end
          if code ~= 0 and vim.v.exiting == vim.NIL then
            pcall(function()
              require("inkstone.plugins.telemetry").record_lsp_error(name, code, signal)
            end)
          end
        end)
      end,
    }
    if name == "gopls" then
      server_cfg.handlers = {
        ["textDocument/inlayHint"] = handle_gopls_inlay_hint,
      }
    end
    vim.lsp.config[name] = server_cfg
    vim.lsp.enable(name, exe ~= "")
  end
end

function M.show_info()
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  local ui = require("inkstone.plugins.ui")
  local lines = {
    "LSP Status for current buffer (" .. (vim.bo[bufnr].filetype ~= "" and vim.bo[bufnr].filetype or "none") .. ")",
    ui.divider(56),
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
  local buf = ui.float_win(lines, {
    title = "LSP Info",
    filetype = "lspinfo",
  })
  ui.style_kv_buf(buf)
end

-- Keep native grn/gra/grx/K and signature help. Only enhance location results.
local bindings = {
  { "n", "gd", "definition", "Definitions" },
  { "n", "gD", "declaration", "Declarations" },
  { "n", "grt", "typeDefinition", "Type Definitions", "type_definition" },
  { "n", "gri", "implementation", "Implementations" },
  { "n", "grr", "references", "References", function()
    vim.lsp.buf.references(nil, smart_list_handler("References"))
  end },
  { "n", "<leader>lf", "formatting", "Format buffer", function() vim.lsp.buf.format({ async = true }) end },
  { "x", "<leader>lf", "rangeFormatting", "Format selection", function() vim.lsp.buf.format({ async = true }) end },
  { "n", "<leader>lo", "codeAction", "Organize imports", function() organize_imports(0) end },
  { "n", "<leader>th", "inlayHint", "Toggle inlay hints", function()
    local opts = { bufnr = vim.api.nvim_get_current_buf() }
    vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled(opts), opts)
  end },
}

local owned = {}
local function sync_bindings(buf, clients)
  if not vim.api.nvim_buf_is_valid(buf) then owned[buf] = nil; return end
  local installed = owned[buf] or {}
  local current = {}
  for _, mode in ipairs({ "n", "x" }) do
    for _, km in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      current[mode .. vim.keycode(km.lhs)] = km
    end
  end
  for _, spec in ipairs(bindings) do
    local mode, lhs, method, label, action = unpack(spec)
    local key = mode .. vim.keycode(lhs)
    local existing = current[key]
    local supported = false
    for _, client in ipairs(clients) do
      if client:supports_method("textDocument/" .. method, buf) then supported = true; break end
    end
    if installed[key] and (not existing or existing.callback ~= installed[key]) then installed[key] = nil end
    if supported and not existing then
      local callback = type(action) == "function" and action or function()
        vim.lsp.buf[action or method](smart_list_handler(label))
      end
      vim.keymap.set(mode, lhs, callback, { buf = buf, silent = true, desc = "LSP: " .. label })
      installed[key] = callback
    elseif not supported and installed[key] then
      vim.keymap.del(mode, lhs, { buf = buf })
      installed[key] = nil
    end
  end
  owned[buf] = next(installed) and installed or nil
end

local function fit_diagnostic_float(fwin, fbuf, max_width)
  if not fwin or not vim.api.nvim_win_is_valid(fwin) or not fbuf or not vim.api.nvim_buf_is_valid(fbuf) then
    return
  end
  local cfg = vim.api.nvim_win_get_config(fwin)
  if not cfg or cfg.relative == "" then
    return
  end
  local border = cfg.border
  local has_border = border ~= nil and border ~= "none" and border ~= ""
  local border_v = has_border and 2 or 0
  local border_h = has_border and 2 or 0

  -- Horizontal fit based on actual display width (avoid premature wrapping on wide screens).
  local lines = vim.api.nvim_buf_get_lines(fbuf, 0, -1, false)
  local max_line_dw = 0
  for _, line in ipairs(lines) do
    local dw = vim.fn.strdisplaywidth(line)
    if dw > max_line_dw then
      max_line_dw = dw
    end
  end
  local desired_w = math.max(1, math.min(max_width, max_line_dw))
  local parent_valid = cfg.relative == "win" and cfg.win and vim.api.nvim_win_is_valid(cfg.win)
  if parent_valid and cfg.width < desired_w and desired_w + border_h <= math.max(1, vim.o.columns - 2) then
    local win_col = (vim.api.nvim_win_get_position(cfg.win)[2] or 0)
    local cur_col = tonumber(cfg.col) or 0
    if (cfg.anchor == "NW" or cfg.anchor == "SW") and win_col + cur_col + desired_w + border_h > vim.o.columns then
      cfg.col = math.max(0, vim.o.columns - border_h - desired_w - win_col)
    end
    cfg.width = desired_w
    pcall(vim.api.nvim_win_set_config, fwin, cfg)
  end

  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok and ui.apply_prose_wrap and vim.wo[fwin].wrap then
    ui.apply_prose_wrap(fwin, fbuf)
  end

  -- Exact visual height fit via nvim_win_text_height (handles linebreak & CJK wrapping).
  cfg = vim.api.nvim_win_get_config(fwin)
  local ok_th, th_info = pcall(vim.api.nvim_win_text_height, fwin, {})
  local needed_h = (ok_th and th_info and th_info.all) or vim.api.nvim_buf_line_count(fbuf)
  local screen_bottom = math.max(1, vim.o.lines - vim.o.cmdheight - 1)
  local win_row = (cfg.relative == "win" and cfg.win and vim.api.nvim_win_is_valid(cfg.win))
    and (vim.api.nvim_win_get_position(cfg.win)[1] or 0)
    or 0
  local cur_row = tonumber(cfg.row) or 0
  local anchor_row = win_row + cur_row
  local anchor_changed = false
  local avail_h
  if cfg.anchor == "SW" or cfg.anchor == "SE" then
    local avail_above = math.max(1, math.floor(anchor_row) - border_v)
    local avail_below = math.max(1, screen_bottom - math.floor(anchor_row + 1) - border_v)
    if needed_h > avail_above and avail_below > avail_above then
      cfg.anchor = (cfg.anchor == "SW") and "NW" or "NE"
      cfg.row = cur_row + 1
      avail_h = avail_below
      anchor_changed = true
    else
      avail_h = avail_above
    end
  else
    local avail_below = math.max(1, screen_bottom - math.floor(anchor_row) - border_v)
    local avail_above = math.max(1, math.floor(anchor_row - 1) - border_v)
    if needed_h > avail_below and avail_above > avail_below then
      cfg.anchor = (cfg.anchor == "NE") and "SE" or "SW"
      cfg.row = math.max(0, cur_row - 1)
      avail_h = avail_above
      anchor_changed = true
    else
      avail_h = avail_below
    end
  end
  local max_h = math.max(1, math.min(avail_h, math.max(8, math.floor(vim.o.lines * 0.6))))
  local target_h = math.max(1, math.min(needed_h, max_h))
  if target_h ~= cfg.height or anchor_changed then
    cfg.height = target_h
    pcall(vim.api.nvim_win_set_config, fwin, cfg)
  end
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok and ui.update_scrollbar then
    ui.update_scrollbar(fwin)
  end
end

local function open_diagnostic_float(opts)
  opts = opts or {}
  local max_width = opts.max_width or math.min(96, math.max(36, vim.o.columns - 8))
  local merged = vim.tbl_extend("keep", {
    border = opts.border or "rounded",
    max_width = max_width,
  }, opts)
  local fbuf, fwin = vim.diagnostic.open_float(merged)
  if fwin and vim.api.nvim_win_is_valid(fwin) and fbuf and vim.api.nvim_buf_is_valid(fbuf) then
    fit_diagnostic_float(fwin, fbuf, max_width)
  end
  return fbuf, fwin
end

M.open_diagnostic_float = open_diagnostic_float

function M.teardown()
  inlay_meta_warned = {}
  for buf in pairs(owned) do sync_bindings(buf, {}) end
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
        open_diagnostic_float({ bufnr = bufnr, scope = "cursor", focus = false })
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
  vim.keymap.set("n", "<leader>d", function()
    open_diagnostic_float({ scope = "line", focus = false })
  end, { desc = "Diagnostic: show line float" })

  -- Unified contextual float scrolling/panning (<M-h/j/k/l> for K hover, diagnostics, and preview floats; #151).
  for _, sk in ipairs({ { "<M-j>", 1 }, { "<A-j>", 1 }, { "<M-k>", -1 }, { "<A-k>", -1 } }) do
    vim.keymap.set("n", sk[1], function()
      if not scroll_lsp_float(sk[2]) then
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(sk[1], true, false, true), "n", false)
      end
    end, { silent = true, desc = "Scroll floating hover/preview vertically" })
  end
  for _, pk in ipairs({ { "<M-h>", -8 }, { "<A-h>", -8 }, { "<M-l>", 8 }, { "<A-l>", 8 } }) do
    vim.keymap.set("n", pk[1], function()
      if not pan_lsp_float(pk[2]) then
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(pk[1], true, false, true), "n", false)
      end
    end, { silent = true, desc = "Pan floating hover/preview horizontally" })
  end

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

      sync_bindings(bufnr, vim.lsp.get_clients({ bufnr = bufnr }))
    end,
  })
  vim.api.nvim_create_autocmd("LspDetach", {
    group = group,
    callback = function(ev)
      local remaining = vim.tbl_filter(function(c) return c.id ~= ev.data.client_id end,
        vim.lsp.get_clients({ bufnr = ev.buf }))
      sync_bindings(ev.buf, remaining)
      for _, c in ipairs(remaining) do
        if c:supports_method("textDocument/documentHighlight", ev.buf) then return end
      end
      pcall(vim.api.nvim_del_augroup_by_name, "InkstoneLspHighlight_" .. ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev) owned[ev.buf] = nil end,
  })
  -- Attached clients do not emit another LspAttach on :InkstoneReload.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local clients = vim.lsp.get_clients({ bufnr = buf })
    if #clients > 0 then sync_bindings(buf, clients) end
  end
  for _, client in ipairs(vim.lsp.get_clients({ name = "gopls" })) do
    client.handlers = client.handlers or {}
    client.handlers["textDocument/inlayHint"] = handle_gopls_inlay_hint
  end

  vim.api.nvim_create_user_command("Lsp", function(args)
    local sub = vim.trim(args.args or "")
    if sub == "" or sub == "info" then
      M.show_info()
    elseif sub == "restart" then
      local bufnr = vim.api.nvim_get_current_buf()
      local names = {}
      for name, cfg in pairs(M.servers) do
        if vim.tbl_contains(cfg.filetypes or {}, vim.bo[bufnr].filetype) and vim.fn.executable(cfg.cmd[1]) == 1 then
          names[name] = true
        end
      end
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
        names[client.name] = true
        client:stop()
      end
      for name in pairs(names) do vim.lsp.enable(name, false) end
      vim.defer_fn(function()
        for name in pairs(names) do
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
