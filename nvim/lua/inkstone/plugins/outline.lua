-- Right-side LSP symbol outline (replaces tagbar) with ctags fallback.
local M = {}

local ns = vim.api.nvim_create_namespace("InkstoneOutline")

-- Persist live handle and cache across :InkstoneReload.
_G._inkstone_outline_state = _G._inkstone_outline_state or {
  buf = nil,
  win = nil,
  src_buf = nil,
  src_win = nil,
  symbols = {},
  rows = {},
  collapsed = {},
  width = 34,
  cursor_timer = nil,
}
local state = _G._inkstone_outline_state
if state.cursor_timer then
  pcall(state.cursor_timer.stop, state.cursor_timer)
  pcall(state.cursor_timer.close, state.cursor_timer)
  state.cursor_timer = nil
end

local kind_abbrev = {
  File = "File",
  Module = "Mod",
  Namespace = "NS",
  Package = "Pkg",
  Class = "Cls",
  Method = "Mth",
  Property = "Prp",
  Field = "Fld",
  Constructor = "Ctor",
  Enum = "Enum",
  Interface = "If",
  Function = "Fn",
  Variable = "Var",
  Constant = "Cst",
  String = "Str",
  Number = "Num",
  Boolean = "Bool",
  Array = "Arr",
  Object = "Obj",
  Struct = "Strt",
  TypeParameter = "TPar",
}

-- Struct/class fields, enum members and function-local variables make the outline
-- far too long; keep only navigable top-level declarations and methods.
local hidden_kinds = { Field = true, Property = true, EnumMember = true }
local local_hidden_parents = { Function = true, Method = true, Constructor = true }
local local_kinds = { Variable = true, Constant = true, Object = true, Array = true,
  String = true, Number = true, Boolean = true, Key = true, Null = true }

local function normalize_lsp_tree(items, out, depth, parent_id, parent_kind, encoding)
  out = out or {}
  depth = depth or 0
  for _, sym in ipairs(items or {}) do
    local kind_name = vim.lsp.protocol.SymbolKind[sym.kind] or "Sym"
    if hidden_kinds[kind_name] or (parent_kind and local_hidden_parents[parent_kind] and local_kinds[kind_name]) then
      goto continue
    end
    local range = sym.selectionRange or sym.range or (sym.location and sym.location.range)
    local lnum = range and (range.start.line + 1) or 1
    local col = range and (range.start.character + 1) or 1
    local full_range = sym.range or range
    local end_lnum = full_range and (full_range["end"].line + 1) or lnum
    local id = string.format("%s:%s:%d", parent_id or "", sym.name or "?", lnum)
    local node = {
      id = id,
      name = sym.name or "?",
      kind = kind_abbrev[kind_name] or kind_name,
      lnum = lnum,
      end_lnum = end_lnum,
      col = col, encoding = encoding,
      depth = depth,
      children = {},
    }
    if sym.children and #sym.children > 0 then
      normalize_lsp_tree(sym.children, node.children, depth + 1, id, kind_name, encoding)
    end
    out[#out + 1] = node
    ::continue::
  end
  return out
end

local function flatten_rows(nodes, out)
  out = out or {}
  for _, n in ipairs(nodes or {}) do
    out[#out + 1] = n
    if #n.children > 0 and not state.collapsed[n.id] then
      flatten_rows(n.children, out)
    end
  end
  return out
end

local function find_current_row(src_lnum)
  local best = nil
  for idx, node in ipairs(state.rows) do
    if node.lnum <= src_lnum and src_lnum <= math.max(node.lnum, node.end_lnum) then
      best = idx
    end
  end
  return best
end

local function render()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  state.rows = flatten_rows(state.symbols)

  local title = "Outline"
  if state.src_buf and vim.api.nvim_buf_is_valid(state.src_buf) then
    local name = vim.api.nvim_buf_get_name(state.src_buf)
    if name ~= "" then
      title = "Outline: " .. vim.fn.fnamemodify(name, ":t")
    end
  end
  local lines = { " " .. title }
  local highlights = {}

  if #state.rows == 0 then
    lines[#lines + 1] = "  (no symbols)"
    highlights[#highlights + 1] = { 1, "InkstoneFeedbackMuted", 0, -1 }
  else
    for _, n in ipairs(state.rows) do
      local indent = string.rep("  ", n.depth)
      local fold = #n.children > 0 and (state.collapsed[n.id] and "▸ " or "▾ ") or "  "
      local kind_str = string.format("[%s]", n.kind)
      local line = string.format(" %s%s%-6s %s", indent, fold, kind_str, n.name)
      local lidx = #lines
      lines[#lines + 1] = line
      local kstart = 1 + #indent + #fold
      highlights[#highlights + 1] = { lidx, "InkstoneOutlineKind", kstart, kstart + #kind_str }
    end
  end

  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false

  local ui = require("inkstone.plugins.ui")
  vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  ui.add_hl(state.buf, ns, "Title", 0, 0, -1)
  for _, h in ipairs(highlights) do
    ui.add_hl(state.buf, ns, h[2], h[1], h[3], h[4])
  end

  if state.src_win and vim.api.nvim_win_is_valid(state.src_win) and #state.rows > 0 then
    local src_lnum = vim.api.nvim_win_get_cursor(state.src_win)[1]
    local cur_row = find_current_row(src_lnum)
    if cur_row then
      ui.add_hl(state.buf, ns, "InkstoneOutlineCurrent", cur_row, 0, -1)
    end
  end
end

local function fetch_ctags(src_buf)
  local file = vim.api.nvim_buf_get_name(src_buf)
  if file == "" or vim.fn.executable("ctags") == 0 then
    state.symbols = {}
    render()
    return
  end
  vim.system({ "ctags", "-x", "--sort=no", file }, { text = true }, function(res)
    local nodes = {}
    if res.code == 0 and res.stdout then
      for line in res.stdout:gmatch("[^\r\n]+") do
        local name, kind, lnum = line:match("^(%S+)%s+(%S+)%s+(%d+)")
        local kl = kind and kind:lower() or ""
        if kl == "member" or kl == "field" or kl == "enumerator" or kl == "local" or kl == "property" then
          name = nil
        end
        if name and lnum then
          local ln = tonumber(lnum) or 1
          nodes[#nodes + 1] = {
            id = name .. ":" .. ln,
            name = name,
            kind = kind:sub(1, 4),
            lnum = ln,
            end_lnum = ln,
            col = 1,
            depth = 0,
            children = {},
          }
        end
      end
    end
    vim.schedule(function()
      if state.src_buf == src_buf then
        state.symbols = nodes
        render()
      end
    end)
  end)
end

function M.refresh(src_buf)
  src_buf = src_buf or state.src_buf
  if not src_buf or not vim.api.nvim_buf_is_valid(src_buf) then
    state.symbols = {}
    render()
    return
  end
  local clients = vim.lsp.get_clients({ bufnr = src_buf, method = "textDocument/documentSymbol" })
  if #clients == 0 then
    if vim.bo[src_buf].filetype == "markdown" then
      local ok_org, org_parser = pcall(require, "inkstone.plugins.org_parser")
      if ok_org and type(org_parser.build_heading_tree) == "function" then
        state.symbols = org_parser.build_heading_tree(vim.api.nvim_buf_get_lines(src_buf, 0, -1, false))
        render()
        return
      end
    end
    fetch_ctags(src_buf)
    return
  end
  local params = { textDocument = vim.lsp.util.make_text_document_params(src_buf) }
  vim.lsp.buf_request(src_buf, "textDocument/documentSymbol", params, function(err, result, ctx)
    local client = ctx and vim.lsp.get_client_by_id(ctx.client_id)
    vim.schedule(function()
      if state.src_buf ~= src_buf then
        return
      end
      if err or not result then
        state.symbols = {}
      else
        state.symbols = normalize_lsp_tree(result, nil, nil, nil, nil, client and client.offset_encoding or "utf-16")
      end
      render()
    end)
  end)
end

local function jump(keep_focus)
  if not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return
  end
  local row = vim.api.nvim_win_get_cursor(state.win)[1]
  local node = state.rows[row - 1]
  if not node or not state.src_win or not vim.api.nvim_win_is_valid(state.src_win) then
    return
  end
  if vim.api.nvim_win_get_buf(state.src_win) ~= state.src_buf then return end
  local col = math.max(0, node.col - 1)
  if node.encoding then
    local text = vim.api.nvim_buf_get_lines(state.src_buf, node.lnum - 1, node.lnum, false)[1] or ""
    col = vim.str_byteindex(text, node.encoding, col, false)
  end
  pcall(vim.api.nvim_win_set_cursor, state.src_win, { node.lnum, col })
  vim.api.nvim_win_call(state.src_win, function()
    vim.cmd("normal! zz")
  end)
  if not keep_focus then
    vim.api.nvim_set_current_win(state.src_win)
  end
end

local function toggle_fold()
  local row = vim.api.nvim_win_get_cursor(state.win)[1]
  local node = state.rows[row - 1]
  if not node or #node.children == 0 then
    return
  end
  state.collapsed[node.id] = not state.collapsed[node.id]
  render()
end

local function setup_keymaps(buf)
  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", function() jump(false) end, o)
  vim.keymap.set("n", "o", function() jump(true) end, o)
  vim.keymap.set("n", "za", toggle_fold, o)
  vim.keymap.set("n", "<Space>", toggle_fold, o)
  vim.keymap.set("n", "R", function() M.refresh() end, o)
  vim.keymap.set("n", "q", function() M.close() end, o)
end

function M.is_open()
  return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui and type(ui.close_sidebar_win) == "function" then
      ui.close_sidebar_win(state.win)
    else
      pcall(vim.api.nvim_win_close, state.win, true)
    end
  end
  state.win = nil
end

function M.open(opts)
  opts = opts or {}
  local focus = opts.focus == true
  local prev_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_get_current_buf()
  if vim.bo[cur_buf].filetype ~= "inkstone_outline" and vim.bo[cur_buf].filetype ~= "inkstone_explorer" then
    state.src_buf = cur_buf
    state.src_win = prev_win
  end

  if M.is_open() then
    if focus then
      vim.api.nvim_set_current_win(state.win)
    end
    M.refresh(state.src_buf)
    return
  end

  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.buf].filetype = "inkstone_outline"
    vim.bo[state.buf].buftype = "nofile"
    vim.bo[state.buf].bufhidden = "hide"
    vim.bo[state.buf].swapfile = false
    vim.bo[state.buf].buflisted = false
    setup_keymaps(state.buf)
    local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
    if ok_ui and type(ui.attach_panel_scroll) == "function" then
      ui.attach_panel_scroll(state.buf)
    end
  end

  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local pre_snap = (ok_ui and type(ui.snapshot_fixed_widths) == "function") and ui.snapshot_fixed_widths() or nil
  vim.cmd("botright vertical " .. state.width .. "split")
  state.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.win, state.buf)
  vim.wo[state.win].number = false
  vim.wo[state.win].relativenumber = false
  vim.wo[state.win].signcolumn = "no"
  vim.wo[state.win].cursorline = true
  vim.wo[state.win].wrap = false
  vim.wo[state.win].winfixwidth = true
  vim.wo[state.win].winbar = " Outline"
  vim.wo[state.win].winhighlight = "Normal:InkstoneSidebar,NormalNC:InkstoneSidebar,WinBar:InkstoneSidebarWinBar,WinBarNC:InkstoneSidebarWinBarNC"

  M.refresh(state.src_buf)
  if not focus and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
  if ok_ui and type(ui.register_sidebar_win) == "function" then
    ui.register_sidebar_win(state.win, pre_snap, state.width)
  end
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

function M.setup()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    setup_keymaps(state.buf)
    if not M.is_open() then
      local bw = vim.fn.bufwinid(state.buf)
      if bw and bw ~= -1 and vim.api.nvim_win_is_valid(bw) then
        state.win = bw
      end
    end
  end
  local group = vim.api.nvim_create_augroup("InkstoneOutline", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost" }, {
    group = group,
    callback = function(ev)
      if not M.is_open() then return end
      if vim.bo[ev.buf].buftype ~= "" then return end
      local ft = vim.bo[ev.buf].filetype
      if ft == "inkstone_outline" or ft == "inkstone_explorer" then return end
      state.src_buf = ev.buf
      state.src_win = vim.api.nvim_get_current_win()
      M.refresh(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    callback = function(ev)
      if not M.is_open() or ev.buf ~= state.src_buf then return end
      if state.cursor_timer then
        state.cursor_timer:stop()
        state.cursor_timer:close()
      end
      state.cursor_timer = vim.uv.new_timer()
      state.cursor_timer:start(150, 0, vim.schedule_wrap(function()
        if state.cursor_timer then
          state.cursor_timer:stop()
          state.cursor_timer:close()
          state.cursor_timer = nil
        end
        if M.is_open() then
          render()
        end
      end))
    end,
  })

  vim.keymap.set("n", "<leader>o", M.toggle, { desc = "Outline: toggle" })
end

M._normalize_lsp_tree = normalize_lsp_tree

return M
