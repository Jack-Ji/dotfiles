-- Cursor-inspired AI context engine (P0 + P1):
-- semantic block expansion, file header/imports, cached repo map & project rules,
-- explicit @mentions, persistent Context Tray with token-budget estimation,
-- git diff snapshots, and bounded LSP-driven related context.
local platform = require("inkstone.core.platform")
local M = {}

local DEFAULT_BUDGET_CHARS = 100000
local DEFAULT_RULES_MAX_CHARS = 10000
local CACHE_TTL_SEC = 60

local repo_map_cache = {} -- path_key(root) -> { ts = number, text = string, file_count = number }
local rules_cache = {} -- path_key(root .. "::" .. dir) -> { ts = number, text = string|nil, files = string[] }

local tray = {} -- ordered list of { kind, key, label, path }
local tray_ui = nil

local ignore_dirs = {
  [".git"] = true,
  [".hg"] = true,
  [".svn"] = true,
  ["node_modules"] = true,
  ["target"] = true,
  ["zig-out"] = true,
  ["zig-cache"] = true,
  ["dist"] = true,
  ["build"] = true,
  [".venv"] = true,
  ["__pycache__"] = true,
}

local manifest_files = {
  "go.mod",
  "Cargo.toml",
  "package.json",
  "pyproject.toml",
  "build.zig",
  "CMakeLists.txt",
  "composer.json",
  "pubspec.yaml",
}

local rule_filenames = {
  ".inkstone-ai.md",
  "AGENTS.md",
  "CLAUDE.md",
  ".cursorrules",
  "DESIGN.md",
}

local kind_specs = {
  { kind = "buffers", key = "b", label = "@buffers", desc = "已打开的其他代码缓冲区列表与修改状态" },
  { kind = "diff", key = "g", label = "@diff", desc = "工作区未暂存的 git diff 改动" },
  { kind = "staged", key = "s", label = "@staged", desc = "暂存区 git diff --cached 改动" },
  { kind = "refs", key = "r", label = "@refs", desc = "光标处符号的 LSP 定义片段与引用调用点" },
  { kind = "diagnostics", key = "w", label = "@diagnostics", desc = "工作区非 AI 来源的 ERROR/WARN 诊断汇总" },
  { kind = "tree", key = "t", label = "@tree", desc = "项目目录骨架（Repo Map）与清单文件片段" },
}

local kind_desc_map = {}
for _, spec in ipairs(kind_specs) do
  kind_desc_map[spec.kind] = spec.desc
end

function M.kind_descriptions()
  return vim.deepcopy(kind_specs)
end

-- ---------------------------------------------------------------------------
-- Budget & Text Helpers
-- ---------------------------------------------------------------------------
function M.budget_chars()
  local v = tonumber(vim.g.inkstone_ai_context_budget) or DEFAULT_BUDGET_CHARS
  return math.max(4000, math.min(400000, math.floor(v)))
end

function M.estimate_tokens(chars)
  return math.ceil(math.max(0, tonumber(chars) or 0) / 3.5)
end

function M.clamp_text(text, max_chars)
  if type(text) ~= "string" then
    return ""
  end
  if not max_chars or max_chars <= 0 then
    return ""
  end
  if #text <= max_chars then
    return text
  end
  local suffix = "\n... [truncated]"
  if max_chars <= #suffix + 16 then
    return text:sub(1, max_chars)
  end
  local cut = max_chars - #suffix
  local nl = nil
  for i = cut, math.max(1, cut - 300), -1 do
    if text:byte(i) == 10 then
      nl = i - 1
      break
    end
  end
  return text:sub(1, nl or cut) .. suffix
end

local function read_file_lines_prefer_buf(abs_path, max_lines)
  if not abs_path or abs_path == "" then
    return nil
  end
  local key = platform.path_key(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and platform.path_key(name) == key then
        local total = vim.api.nvim_buf_line_count(b)
        local end_l = max_lines and math.min(total, max_lines) or total
        return vim.api.nvim_buf_get_lines(b, 0, end_l, false)
      end
    end
  end
  if vim.fn.filereadable(abs_path) == 0 then
    return nil
  end
  local ok, lines = pcall(vim.fn.readfile, abs_path, "", max_lines or -1)
  if not ok or type(lines) ~= "table" then
    return nil
  end
  return lines
end

local function resolve_rel_path(path, root)
  if not path or path == "" then
    return nil
  end
  local norm = platform.normalize(path)
  if root and root ~= "" then
    local rel = platform.relative_to(norm, root)
    if rel and rel ~= "" then
      return rel
    end
  end
  return norm
end

local function resolve_abs_path(path, root)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  local clean = path:gsub("^~", vim.fn.expand("~"))
  if clean:match("^/") or clean:match("^%a:[/\\]") then
    return platform.normalize(vim.fn.fnamemodify(clean, ":p"))
  end
  local base = (root and root ~= "") and root or vim.fn.getcwd()
  return platform.normalize(vim.fn.fnamemodify(platform.join(base, clean), ":p"))
end

function M.invalidate_cache(root)
  if root then
    local rk = platform.path_key(root)
    repo_map_cache[rk] = nil
    for k in pairs(rules_cache) do
      if k:sub(1, #rk) == rk then
        rules_cache[k] = nil
      end
    end
  else
    repo_map_cache = {}
    rules_cache = {}
  end
end

-- ---------------------------------------------------------------------------
-- P0.1 Semantic Block & File Header Extraction
-- ---------------------------------------------------------------------------
local ts_func_types = {
  function_definition = true,
  function_declaration = true,
  method_declaration = true,
  method_definition = true,
  function_item = true,
  fn_decl = true,
  func_literal = true,
  arrow_function = true,
  function_expression = true,
  procedure_declaration = true,
  lambda_expression = true,
  local_function_declaration = true,
}

local ts_container_types = {
  class_declaration = true,
  class_definition = true,
  struct_specifier = true,
  struct_item = true,
  impl_item = true,
  interface_declaration = true,
  type_declaration = true,
  enum_specifier = true,
  trait_item = true,
  module_declaration = true,
}

local function extract_ts_name(node, bufnr)
  if not node then
    return nil
  end
  local ok_f, fields = pcall(function()
    return node:field("name")
  end)
  if ok_f and type(fields) == "table" and fields[1] then
    local ok_t, text = pcall(vim.treesitter.get_node_text, fields[1], bufnr)
    if ok_t and type(text) == "string" and text ~= "" then
      return text:match("^[^\r\n]+")
    end
  end
  local ok_d, decls = pcall(function()
    return node:field("declarator")
  end)
  if ok_d and type(decls) == "table" and decls[1] then
    local ok_t, text = pcall(vim.treesitter.get_node_text, decls[1], bufnr)
    if ok_t and type(text) == "string" and text ~= "" then
      return text:match("([%w_]+)%s*%(") or text:match("^[^\r\n%(]+")
    end
  end
  return nil
end

local function clamp_span_around(sr, er, cursor_line, total)
  local max_span = 220
  if (er - sr + 1) <= max_span then
    return math.max(1, sr), math.min(total, er)
  end
  local half = 80
  local l1 = math.max(sr, cursor_line - half)
  local l2 = math.min(er, l1 + 159)
  if l2 - l1 < 159 then
    l1 = math.max(sr, l2 - 159)
  end
  return math.max(1, l1), math.min(total, l2)
end

local function ts_semantic_range(bufnr, cursor_line, total)
  if not vim.treesitter or type(vim.treesitter.get_node) ~= "function" then
    return nil
  end
  local line = vim.api.nvim_buf_get_lines(bufnr, cursor_line - 1, cursor_line, false)[1] or ""
  local col = (line:find("%S") or 1) - 1
  local ok, node = pcall(vim.treesitter.get_node, {
    bufnr = bufnr,
    pos = { cursor_line - 1, col },
  })
  if not ok or not node then
    return nil
  end

  local best_func = nil
  local best_container = nil
  local cur = node
  local depth = 0
  while cur and depth < 40 do
    local t = cur:type()
    if not best_func and ts_func_types[t] then
      best_func = cur
    elseif not best_container and ts_container_types[t] then
      best_container = cur
    end
    if best_func then
      break
    end
    cur = cur:parent()
    depth = depth + 1
  end

  local chosen = best_func or best_container
  if not chosen then
    return nil
  end
  local sr, _, er, ec = chosen:range()
  local start_line = sr + 1
  local end_line = (ec == 0 and er > sr) and er or (er + 1)
  if start_line < 1 then start_line = 1 end
  if end_line > total then end_line = total end
  if end_line < start_line then
    return nil
  end
  local cl1, cl2 = clamp_span_around(start_line, end_line, cursor_line, total)
  return {
    start_line = cl1,
    end_line = cl2,
    kind = best_func and "function" or "type",
    name = extract_ts_name(chosen, bufnr),
    source = "treesitter",
  }
end

local lsp_wanted_kinds = {
  [5] = "class",
  [6] = "method",
  [9] = "constructor",
  [10] = "enum",
  [11] = "interface",
  [12] = "function",
  [23] = "struct",
}

local function lsp_semantic_range(bufnr, cursor_line, total)
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  local supports = false
  for _, c in ipairs(clients) do
    if c.server_capabilities and c.server_capabilities.documentSymbolProvider then
      supports = true
      break
    end
  end
  if not supports then
    return nil
  end
  local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
  local ok, results = pcall(vim.lsp.buf_request_sync, bufnr, "textDocument/documentSymbol", params, 400)
  if not ok or type(results) ~= "table" then
    return nil
  end

  local best = nil
  local function visit(syms)
    if type(syms) ~= "table" then
      return
    end
    for _, sym in ipairs(syms) do
      if type(sym) == "table" then
        local r = sym.range or (sym.location and sym.location.range)
        if r and r.start and r["end"] then
          local l1 = (r.start.line or 0) + 1
          local l2 = (r["end"].line or 0) + 1
          local kind_label = lsp_wanted_kinds[sym.kind]
          if kind_label and cursor_line >= l1 and cursor_line <= l2 then
            local span = l2 - l1
            if not best or span < best.span then
              best = {
                start_line = l1,
                end_line = l2,
                span = span,
                kind = kind_label,
                name = sym.name,
                source = "lsp",
              }
            end
          end
        end
        if sym.children then
          visit(sym.children)
        end
      end
    end
  end

  for _, resp in pairs(results) do
    if resp and resp.result then
      visit(resp.result)
    end
  end
  if not best then
    return nil
  end
  local cl1, cl2 = clamp_span_around(best.start_line, best.end_line, cursor_line, total)
  best.start_line = cl1
  best.end_line = cl2
  best.span = nil
  return best
end

--- Expand cursor position to enclosing semantic function/type block via
--- Treesitter -> LSP documentSymbol -> +-30 line window fallback.
---@param bufnr integer
---@param cursor_line integer|nil
---@return table { start_line, end_line, kind, name, source }
function M.semantic_range(bufnr, cursor_line)
  local total = vim.api.nvim_buf_line_count(bufnr)
  if total <= 0 then
    return { start_line = 1, end_line = 1, kind = "window", source = "fallback" }
  end
  cursor_line = math.max(1, math.min(total, cursor_line or vim.api.nvim_win_get_cursor(0)[1]))

  local ts_res = ts_semantic_range(bufnr, cursor_line, total)
  if ts_res then
    return ts_res
  end

  local lsp_res = lsp_semantic_range(bufnr, cursor_line, total)
  if lsp_res then
    return lsp_res
  end

  return {
    start_line = math.max(1, cursor_line - 30),
    end_line = math.min(total, cursor_line + 30),
    kind = "window",
    source = "fallback",
  }
end

local function is_header_decl(line)
  local trimmed = vim.trim(line)
  if trimmed == "" then
    return false
  end
  return trimmed:match("^#include%s") ~= nil
    or trimmed:match("^#pragma%s") ~= nil
    or trimmed:match("^package%s") ~= nil
    or trimmed:match("^import%s") ~= nil
    or trimmed:match("^import%(") ~= nil
    or trimmed:match("^from%s+[%w_%./]+%s+import%s") ~= nil
    or trimmed:match("^export%s+.-%s+from%s") ~= nil
    or trimmed:match("^use%s") ~= nil
    or trimmed:match("^pub%s+use%s") ~= nil
    or trimmed:match("^mod%s") ~= nil
    or trimmed:match("^extern%s+crate%s") ~= nil
    or trimmed:match("^namespace%s") ~= nil
    or trimmed:match("^using%s") ~= nil
    or trimmed:match("^<%?php") ~= nil
    or trimmed:match("^library%s") ~= nil
    or trimmed:match("^part%s") ~= nil
    or trimmed:match("^local%s+[%w_]+%s*=%s*require%s*[%(\"']") ~= nil
    or trimmed:match("^local%s+require%s*[%(\"']") ~= nil
    or trimmed:match("^require%s*[%(\"']") ~= nil
    or trimmed:match("^const%s+[%w_]+%s*=%s*@import%s*%(") ~= nil
    or trimmed:match("^const%s+[%w_{}%s,]+=%s*require%s*%(") ~= nil
end

--- Extract top-of-file package/import/include/require declarations.
---@param bufnr integer
---@param opts table|nil { max_lines = 45, max_chars = 2500, exclude_from_line = integer|nil }
---@return string|nil
function M.file_header(bufnr, opts)
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local max_lines = opts.max_lines or 45
  local max_chars = opts.max_chars or 2500
  local total = vim.api.nvim_buf_line_count(bufnr)
  local scan_end = math.min(total, 120)
  if opts.exclude_from_line and opts.exclude_from_line > 1 then
    scan_end = math.min(scan_end, opts.exclude_from_line - 1)
  end
  if scan_end < 1 then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, scan_end, false)
  local out = {}
  local in_import_block = false
  local non_header_streak = 0

  for i, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    if in_import_block then
      out[#out + 1] = string.format("%4d | %s", i, line)
      if trimmed:find(")", 1, true) then
        in_import_block = false
      end
      non_header_streak = 0
    elseif is_header_decl(line) then
      out[#out + 1] = string.format("%4d | %s", i, line)
      if trimmed:match("^import%s*%($") or trimmed:match("^from%s+[%w_%./]+%s+import%s*%($") then
        in_import_block = true
      end
      non_header_streak = 0
    elseif trimmed == "" or trimmed:match("^//") or trimmed:match("^%-%-") or trimmed:match("^#[^i]") or trimmed:match("^/%*") or trimmed:match("^%*") then
      -- Allow comments/blank lines between imports without breaking scan.
      non_header_streak = non_header_streak
    else
      non_header_streak = non_header_streak + 1
      if non_header_streak >= 4 and #out > 0 then
        break
      elseif non_header_streak >= 8 then
        break
      end
    end
    if #out >= max_lines then
      break
    end
  end

  if #out == 0 then
    return nil
  end
  return M.clamp_text(table.concat(out, "\n"), max_chars)
end

-- ---------------------------------------------------------------------------
-- P0.2 Repo Map & Project Rules Discovery
-- ---------------------------------------------------------------------------
local function list_repo_files(root, limit)
  limit = limit or 600
  if vim.fn.executable("git") == 1 and platform.is_git_repo(root) then
    local ok, res = pcall(function()
      return vim.system(
        { "git", "ls-files", "--cached", "--others", "--exclude-standard" },
        { cwd = root, text = true }
      ):wait(1500)
    end)
    if ok and res and res.code == 0 and res.stdout then
      local out = {}
      for line in res.stdout:gmatch("[^\r\n]+") do
        if line ~= "" then
          out[#out + 1] = platform.normalize(line)
          if #out >= limit then
            break
          end
        end
      end
      if #out > 0 then
        table.sort(out)
        return out
      end
    end
  end

  local results = {}
  local stack = { "" }
  while #stack > 0 and #results < limit do
    local rel_dir = table.remove(stack)
    local abs_dir = rel_dir == "" and root or platform.join(root, rel_dir)
    local iter = vim.fs.dir(abs_dir)
    if iter then
      for name, ftype in iter do
        if ftype == "directory" then
          if not ignore_dirs[name] then
            stack[#stack + 1] = rel_dir == "" and name or (rel_dir .. "/" .. name)
          end
        elseif ftype == "file" or ftype == "link" then
          results[#results + 1] = rel_dir == "" and name or (rel_dir .. "/" .. name)
          if #results >= limit then
            break
          end
        end
      end
    end
  end
  table.sort(results)
  return results
end

--- Return cached lightweight repository file skeleton + manifest snippets.
---@param root string
---@param opts table|nil { max_files = 100, max_chars = 3500 }
---@return string|nil, integer
function M.repo_map(root, opts)
  opts = opts or {}
  root = platform.normalize(root or vim.fn.getcwd())
  local max_files = opts.max_files or 100
  local max_chars = opts.max_chars or 3500
  local key = platform.path_key(root)
  local now = os.time()
  local cached = repo_map_cache[key]
  if cached and (now - cached.ts) < CACHE_TTL_SEC then
    return M.clamp_text(cached.text, max_chars), cached.file_count
  end

  local files = list_repo_files(root, 600)
  if #files == 0 then
    repo_map_cache[key] = { ts = now, text = nil, file_count = 0 }
    return nil, 0
  end

  local lines = { string.format("Root: %s (%d files indexed)", root, #files) }
  local shown = math.min(#files, max_files)
  for i = 1, shown do
    lines[#lines + 1] = "  " .. files[i]
  end
  if #files > shown then
    local counts = {}
    for i = shown + 1, #files do
      local top = files[i]:match("^([^/]+)/") or "."
      counts[top] = (counts[top] or 0) + 1
    end
    local summary = {}
    for dir, n in pairs(counts) do
      summary[#summary + 1] = string.format("%s/ (%d)", dir, n)
    end
    table.sort(summary)
    lines[#lines + 1] = string.format("  ... (+%d more files: %s)", #files - shown, table.concat(summary, ", "))
  end

  local manifests = {}
  local m_budget = 1800
  for _, mf in ipairs(manifest_files) do
    local abs = platform.join(root, mf)
    if vim.fn.filereadable(abs) == 1 then
      local ok, mlines = pcall(vim.fn.readfile, abs, "", 25)
      if ok and type(mlines) == "table" and #mlines > 0 then
        local chunk = "### " .. mf .. "\n" .. table.concat(mlines, "\n")
        if #chunk <= m_budget then
          manifests[#manifests + 1] = chunk
          m_budget = m_budget - #chunk
        elseif m_budget > 120 then
          manifests[#manifests + 1] = M.clamp_text(chunk, m_budget)
          break
        end
      end
    end
  end
  if #manifests > 0 then
    lines[#lines + 1] = "\nKey manifests:"
    for _, c in ipairs(manifests) do
      lines[#lines + 1] = c
    end
  end

  local full = table.concat(lines, "\n")
  repo_map_cache[key] = { ts = now, text = full, file_count = #files }
  return M.clamp_text(full, max_chars), #files
end

--- Discover and load project rule/design documents (capped at max_chars).
---@param root string
---@param bufnr integer|nil
---@param max_chars integer|nil
---@return table { text = string|nil, files = string[] }
function M.project_rules(root, bufnr, max_chars)
  root = platform.normalize(root or vim.fn.getcwd())
  max_chars = max_chars or tonumber(vim.g.inkstone_ai_rules_max_chars) or DEFAULT_RULES_MAX_CHARS

  local buf_dir = root
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name ~= "" then
      buf_dir = platform.normalize(vim.fn.fnamemodify(name, ":p:h"))
    end
  end
  local cache_key = platform.path_key(root) .. "::" .. platform.path_key(buf_dir)
  local now = os.time()
  local cached = rules_cache[cache_key]
  if cached and (now - cached.ts) < CACHE_TTL_SEC then
    return {
      text = cached.text and M.clamp_text(cached.text, max_chars) or nil,
      files = vim.deepcopy(cached.files),
    }
  end

  local search_dirs = {}
  local seen_dirs = {}
  local function push_dir(d)
    local norm = platform.normalize(d)
    local k = platform.path_key(norm)
    if not seen_dirs[k] then
      seen_dirs[k] = true
      search_dirs[#search_dirs + 1] = norm
    end
  end
  push_dir(root)
  local root_key = platform.path_key(root)
  local cur = buf_dir
  for _ = 1, 6 do
    local ck = platform.path_key(cur)
    if ck == root_key or ck:sub(1, #root_key) ~= root_key then
      break
    end
    push_dir(cur)
    local parent = platform.normalize(vim.fn.fnamemodify(cur, ":h"))
    if parent == cur then
      break
    end
    cur = parent
  end

  local seen_files = {}
  local found = {}
  local chunks = {}
  local used = 0
  local full_cap = math.max(max_chars, DEFAULT_RULES_MAX_CHARS)

  for _, fname in ipairs(rule_filenames) do
    for _, dir in ipairs(search_dirs) do
      if #found >= 2 or used >= full_cap then
        break
      end
      local abs = platform.join(dir, fname)
      local fk = platform.path_key(abs)
      if not seen_files[fk] and vim.fn.filereadable(abs) == 1 then
        seen_files[fk] = true
        local ok, lines = pcall(vim.fn.readfile, abs, "", 500)
        if ok and type(lines) == "table" and #lines > 0 then
          local rel = resolve_rel_path(abs, root)
          local remain = full_cap - used
          local body = M.clamp_text(table.concat(lines, "\n"), remain - #rel - 12)
          local piece = string.format("### %s\n%s", rel, body)
          chunks[#chunks + 1] = piece
          found[#found + 1] = rel
          used = used + #piece
        end
      end
    end
    if #found >= 2 or used >= full_cap then
      break
    end
  end

  local combined = #chunks > 0 and table.concat(chunks, "\n\n") or nil
  rules_cache[cache_key] = { ts = now, text = combined, files = found }
  return {
    text = combined and M.clamp_text(combined, max_chars) or nil,
    files = vim.deepcopy(found),
  }
end

-- ---------------------------------------------------------------------------
-- P1.1 Git Diff, @mentions & Persistent Context Tray
-- ---------------------------------------------------------------------------
function M.git_diff(root, staged, max_chars)
  root = platform.normalize(root or vim.fn.getcwd())
  max_chars = max_chars or 25000
  if vim.fn.executable("git") == 0 or not platform.is_git_repo(root) then
    return nil, {}
  end
  local diff_args = { "git", "diff", "--no-color", "--unified=3" }
  local name_args = { "git", "diff", "--name-only" }
  if staged then
    diff_args[#diff_args + 1] = "--cached"
    name_args[#name_args + 1] = "--cached"
  end
  local ok_d, dres = pcall(function()
    return vim.system(diff_args, { cwd = root, text = true }):wait(2000)
  end)
  if not ok_d or not dres or dres.code ~= 0 then
    return nil, {}
  end
  local raw = dres.stdout or ""
  if vim.trim(raw) == "" then
    return nil, {}
  end
  local files = {}
  local ok_n, nres = pcall(function()
    return vim.system(name_args, { cwd = root, text = true }):wait(1500)
  end)
  if ok_n and nres and nres.code == 0 and nres.stdout then
    for line in nres.stdout:gmatch("[^\r\n]+") do
      if line ~= "" then
        files[#files + 1] = platform.normalize(line)
      end
    end
  end
  return M.clamp_text(raw, max_chars), files
end

local function make_item(kind, root, abs_path)
  if kind == "file" then
    if not abs_path or abs_path == "" then
      return nil
    end
    local norm = platform.normalize(abs_path)
    local rel = resolve_rel_path(norm, root)
    return {
      kind = "file",
      key = "file:" .. platform.path_key(norm),
      path = norm,
      label = "@" .. rel,
    }
  end
  local labels = {
    buffers = "@buffers",
    diff = "@diff",
    staged = "@staged",
    refs = "@refs",
    diagnostics = "@diagnostics",
    tree = "@tree",
  }
  local label = labels[kind]
  if not label then
    return nil
  end
  return {
    kind = kind,
    key = kind,
    label = label,
  }
end

function M.tray_items()
  return vim.deepcopy(tray)
end

function M.tray_add(item)
  if type(item) ~= "table" or not item.key then
    return false
  end
  for _, existing in ipairs(tray) do
    if existing.key == item.key then
      return false
    end
  end
  tray[#tray + 1] = vim.deepcopy(item)
  return true
end

function M.tray_remove(key_or_idx)
  if type(key_or_idx) == "number" then
    if key_or_idx >= 1 and key_or_idx <= #tray then
      table.remove(tray, key_or_idx)
      return true
    end
    return false
  end
  for i, item in ipairs(tray) do
    if item.key == key_or_idx then
      table.remove(tray, i)
      return true
    end
  end
  return false
end

function M.tray_toggle(kind, root)
  local item = make_item(kind, root)
  if not item then
    return false
  end
  for i, existing in ipairs(tray) do
    if existing.key == item.key then
      table.remove(tray, i)
      return false
    end
  end
  tray[#tray + 1] = item
  return true
end

function M.tray_clear()
  tray = {}
end

--- Toggle all 6 context kinds in the tray (`#37`): select all if any missing, else clear.
---@param root string|nil
---@return boolean selected_all
function M.tray_select_all(root)
  root = platform.normalize(root or vim.fn.getcwd())
  local present = {}
  for _, it in ipairs(tray) do
    present[it.kind] = true
  end
  local all_on = true
  for _, spec in ipairs(kind_specs) do
    if not present[spec.kind] then
      all_on = false
      break
    end
  end
  if all_on then
    tray = {}
    return false
  end
  tray = {}
  for _, spec in ipairs(kind_specs) do
    local item = make_item(spec.kind, root)
    if item then
      tray[#tray + 1] = item
    end
  end
  return true
end

local function is_readable_or_loaded(abs_path)
  if not abs_path then
    return false
  end
  local key = platform.path_key(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and platform.path_key(name) == key then
        return true
      end
    end
  end
  return vim.fn.filereadable(abs_path) == 1
end

local dir_ignore = {
  [".git"] = true, [".hg"] = true, [".svn"] = true,
  ["node_modules"] = true, ["zig-out"] = true, ["zig-cache"] = true, ["target"] = true,
}
local dir_bin_ext = {
  exe = true, pdb = true, so = true, dll = true, o = true, obj = true, dylib = true, a = true,
  png = true, jpg = true, jpeg = true, gif = true, pdf = true, zip = true, tar = true, gz = true,
}

local function walk_dir_for_mention(dir_abs, limit)
  limit = limit or 50
  local out = {}
  local stack = { dir_abs }
  while #stack > 0 and #out < limit do
    local cur = table.remove(stack)
    local iter = vim.fs.dir(cur)
    if iter then
      local names = {}
      for name, ftype in iter do
        names[#names + 1] = { name, ftype }
      end
      table.sort(names, function(a, b) return a[1] < b[1] end)
      for _, pair in ipairs(names) do
        local name, ftype = pair[1], pair[2]
        local full = platform.join(cur, name)
        if ftype == "directory" and not dir_ignore[name] then
          stack[#stack + 1] = full
        elseif ftype == "file" then
          local ext = name:match("%.([^./\\]+)$")
          if not (ext and dir_bin_ext[ext:lower()]) then
            out[#out + 1] = full
            if #out >= limit then break end
          end
        end
      end
    end
  end
  return out
end

--- Preview files and estimated total tokens that would be attached for `@dir:<path>` (#24 / #39).
---@param dir_abs string
---@param limit integer|nil
---@return table { files = { rel, bytes, tokens }[], total_bytes = int, total_tokens = int, truncated = bool }
function M.preview_dir_files(dir_abs, limit)
  limit = limit or 50
  local norm = platform.normalize(dir_abs or "")
  local raw = walk_dir_for_mention(norm, limit + 1)
  local truncated = #raw > limit
  if truncated then
    raw = { unpack(raw, 1, limit) }
  end
  local files = {}
  local total_bytes = 0
  for _, fpath in ipairs(raw) do
    local st = vim.uv.fs_stat(fpath)
    local sz = (st and st.size) or 0
    total_bytes = total_bytes + sz
    local rel = platform.relative_to(fpath, norm) or vim.fn.fnamemodify(fpath, ":t")
    files[#files + 1] = {
      rel = rel,
      bytes = sz,
      tokens = M.estimate_tokens(sz),
    }
  end
  return {
    files = files,
    total_bytes = total_bytes,
    total_tokens = M.estimate_tokens(total_bytes),
    truncated = truncated,
  }
end

--- Parse inline @mentions (@buffers, @diff, @staged, @refs, @diagnostics, @tree,
--- @file:<path>, @dir:<path>, or @<path>). Ignores email-like tokens such as foo@bar.com.
---@param text string
---@param root string|nil
---@return table { items = table[], labels = string[] }
function M.parse_mentions(text, root)
  local items = {}
  local labels = {}
  local seen = {}
  if type(text) ~= "string" or text == "" then
    return { items = items, labels = labels }
  end
  root = platform.normalize(root or vim.fn.getcwd())

  local function push(item)
    if item and not seen[item.key] then
      seen[item.key] = true
      items[#items + 1] = item
      labels[#labels + 1] = item.label
    end
  end

  local pos = 1
  local len = #text
  while pos <= len do
    local s, e, token = text:find("@([~%w_%-%./\\:]+)", pos)
    if not s then
      break
    end
    local prev = s > 1 and text:sub(s - 1, s - 1) or ""
    if prev == "" or not prev:match("[%w_]") then
      local low = token:lower()
      if low == "buffers" or low == "bufs" then
        push(make_item("buffers", root))
      elseif low == "diff" then
        push(make_item("diff", root))
      elseif low == "staged" then
        push(make_item("staged", root))
      elseif low == "refs" then
        push(make_item("refs", root))
      elseif low == "diagnostics" or low == "diag" then
        push(make_item("diagnostics", root))
      elseif low == "tree" or low == "repo" then
        push(make_item("tree", root))
      elseif low:sub(1, 4) == "dir:" and #token > 4 then
        local raw_p = token:sub(5):gsub("[%,%;%.%)%]]+$", "")
        local abs = resolve_abs_path(raw_p, root)
        if abs and vim.fn.isdirectory(abs) == 1 then
          for _, fpath in ipairs(walk_dir_for_mention(abs, 50)) do
            push(make_item("file", root, fpath))
          end
        end
      elseif low:sub(1, 5) == "file:" and #token > 5 then
        local raw_p = token:sub(6):gsub("[%,%;%.%)%]]+$", "")
        local abs = resolve_abs_path(raw_p, root)
        if is_readable_or_loaded(abs) then
          push(make_item("file", root, abs))
        end
      else
        local raw_p = token:gsub("[%,%;%.%)%]]+$", "")
        local abs = resolve_abs_path(raw_p, root)
        if abs and vim.fn.isdirectory(abs) == 1 then
          for _, fpath in ipairs(walk_dir_for_mention(abs, 50)) do
            push(make_item("file", root, fpath))
          end
        elseif is_readable_or_loaded(abs) then
          push(make_item("file", root, abs))
        end
      end
    end
    pos = e + 1
  end

  return { items = items, labels = labels }
end

local function format_open_buffers(root, exclude_bufnr, max_chars)
  local lines = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= exclude_bufnr and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" then
        local rel = resolve_rel_path(name, root)
        local ft = vim.bo[b].filetype
        local cnt = vim.api.nvim_buf_line_count(b)
        local mod = vim.bo[b].modified and " [modified]" or ""
        lines[#lines + 1] = string.format("- %s (%s, %d lines)%s", rel, ft ~= "" and ft or "text", cnt, mod)
      end
    end
  end
  if #lines == 0 then
    return nil
  end
  return M.clamp_text(table.concat(lines, "\n"), max_chars)
end

local function format_workspace_diagnostics(root, exclude_ns, max_items)
  max_items = max_items or 15
  local out = {}
  for _, d in ipairs(vim.diagnostic.get(nil)) do
    if d.namespace ~= exclude_ns and (d.severity == vim.diagnostic.severity.ERROR or d.severity == vim.diagnostic.severity.WARN) then
      local b = d.bufnr
      local name = (b and vim.api.nvim_buf_is_valid(b)) and vim.api.nvim_buf_get_name(b) or ""
      local rel = name ~= "" and resolve_rel_path(name, root) or "[buffer]"
      local sev = d.severity == vim.diagnostic.severity.ERROR and "ERROR" or "WARN"
      local msg = (d.message or ""):gsub("\r?\n", " ")
      out[#out + 1] = string.format("%s:%d [%s] %s", rel, (d.lnum or 0) + 1, sev, msg)
      if #out >= max_items then
        break
      end
    end
  end
  if #out == 0 then
    return nil
  end
  return table.concat(out, "\n")
end

-- ---------------------------------------------------------------------------
-- P1.2 Bounded Async LSP Related Context
-- ---------------------------------------------------------------------------
local function uri_to_abs(uri)
  if type(uri) ~= "string" or uri == "" then
    return nil
  end
  local ok, fname = pcall(vim.uri_to_fname, uri)
  if ok and type(fname) == "string" and fname ~= "" then
    return platform.normalize(fname)
  end
  return nil
end

local function location_snippet(loc, root, ctx_before, ctx_after)
  local uri = loc.targetUri or loc.uri
  local range = loc.targetSelectionRange or loc.targetRange or loc.range
  local abs = uri_to_abs(uri)
  if not abs or not range or not range.start then
    return nil
  end
  local lnum = (range.start.line or 0) + 1
  local lines = read_file_lines_prefer_buf(abs, lnum + ctx_after)
  if not lines or #lines == 0 then
    return nil
  end
  local s = math.max(1, lnum - ctx_before)
  local e = math.min(#lines, lnum + ctx_after)
  local out = {}
  for i = s, e do
    out[#out + 1] = string.format("%4d | %s", i, lines[i] or "")
  end
  return {
    rel = resolve_rel_path(abs, root),
    line = lnum,
    text = table.concat(out, "\n"),
    one_line = string.format("%s:%d: %s", resolve_rel_path(abs, root), lnum, vim.trim(lines[lnum] or "")),
  }
end

--- Gather bounded LSP definitions, references, and workspace diagnostics asynchronously.
---@param bufnr integer
---@param root string
---@param opts table|nil { timeout_ms = 600, diag_ns = integer|nil }
---@param cb function(res)
function M.gather_lsp_context(bufnr, root, opts, cb)
  opts = opts or {}
  root = platform.normalize(root or vim.fn.getcwd())
  local ws_diag = format_workspace_diagnostics(root, opts.diag_ns, 15)

  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    cb({ definitions = {}, references = {}, diagnostics = ws_diag })
    return
  end

  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  local can_def, can_ref = false, false
  for _, c in ipairs(clients) do
    local caps = c.server_capabilities or {}
    if caps.definitionProvider then can_def = true end
    if caps.referencesProvider then can_ref = true end
  end
  if not can_def and not can_ref then
    cb({ definitions = {}, references = {}, diagnostics = ws_diag })
    return
  end

  local pending = (can_def and 1 or 0) + (can_ref and 1 or 0)
  local done = false
  local defs = {}
  local refs = {}
  local timer = nil

  local function finish()
    if done then
      return
    end
    done = true
    if timer then
      timer:stop()
      timer:close()
      timer = nil
    end
    cb({ definitions = defs, references = refs, diagnostics = ws_diag })
  end

  timer = vim.uv.new_timer()
  timer:start(opts.timeout_ms or 600, 0, vim.schedule_wrap(finish))

  local enc = (clients[1] and clients[1].offset_encoding) or "utf-16"
  local ok_p, pos_params = pcall(vim.lsp.util.make_position_params, 0, enc)
  if not ok_p or not pos_params then
    finish()
    return
  end

  local function handle_one()
    pending = pending - 1
    if pending <= 0 then
      finish()
    end
  end

  if can_def then
    vim.lsp.buf_request(bufnr, "textDocument/definition", pos_params, function(err, result)
      if not done and not err and result then
        local list = vim.islist and vim.islist(result) and result or { result }
        local seen = {}
        for _, loc in ipairs(list) do
          if #defs >= 3 then break end
          if type(loc) == "table" then
            local sn = location_snippet(loc, root, 2, 10)
            if sn and not seen[sn.rel .. ":" .. sn.line] then
              seen[sn.rel .. ":" .. sn.line] = true
              defs[#defs + 1] = sn
            end
          end
        end
      end
      handle_one()
    end)
  end

  if can_ref then
    local ref_params = vim.deepcopy(pos_params)
    ref_params.context = { includeDeclaration = false }
    vim.lsp.buf_request(bufnr, "textDocument/references", ref_params, function(err, result)
      if not done and not err and type(result) == "table" then
        local seen = {}
        for _, loc in ipairs(result) do
          if #refs >= 8 then break end
          if type(loc) == "table" then
            local sn = location_snippet(loc, root, 0, 0)
            if sn and not seen[sn.rel .. ":" .. sn.line] then
              seen[sn.rel .. ":" .. sn.line] = true
              refs[#refs + 1] = sn.one_line
            end
          end
        end
      end
      handle_one()
    end)
  end
end

-- ---------------------------------------------------------------------------
-- Unified Context Bundle Builder (Respects Token/Char Budget)
-- ---------------------------------------------------------------------------
local function estimate_item_chars(item, root, bufnr, diag_ns)
  if item.kind == "file" then
    local lines = read_file_lines_prefer_buf(item.path, 1500)
    return lines and #table.concat(lines, "\n") or 0
  elseif item.kind == "buffers" then
    local t = format_open_buffers(root, bufnr, 4000)
    return t and #t or 0
  elseif item.kind == "diff" then
    local t = M.git_diff(root, false, 25000)
    return t and #t or 0
  elseif item.kind == "staged" then
    local t = M.git_diff(root, true, 25000)
    return t and #t or 0
  elseif item.kind == "diagnostics" then
    local t = format_workspace_diagnostics(root, diag_ns, 20)
    return t and #t or 0
  elseif item.kind == "tree" then
    local t = M.repo_map(root, { max_files = 80, max_chars = 3000 })
    return t and #t or 0
  elseif item.kind == "refs" then
    return 600
  end
  return 0
end

local function render_mention_item(item, root, bufnr, diag_ns, lsp_res, max_chars)
  if max_chars <= 80 then
    return nil
  end
  if item.kind == "file" then
    local lines = read_file_lines_prefer_buf(item.path, 1500)
    if not lines or #lines == 0 then
      return nil
    end
    local rel = resolve_rel_path(item.path, root)
    local ft = vim.filetype.match({ filename = item.path }) or ""
    local numbered = {}
    for i, l in ipairs(lines) do
      numbered[i] = string.format("%4d | %s", i, l)
    end
    local body = M.clamp_text(table.concat(numbered, "\n"), max_chars - #rel - 32)
    return string.format("Attached file (%s):\n```%s\n%s\n```", rel, ft, body)
  elseif item.kind == "buffers" then
    local t = format_open_buffers(root, bufnr, max_chars - 24)
    return t and ("Open buffers:\n" .. t) or nil
  elseif item.kind == "diff" then
    local t = M.git_diff(root, false, max_chars - 32)
    return t and ("Git diff (unstaged):\n```diff\n" .. t .. "\n```") or nil
  elseif item.kind == "staged" then
    local t = M.git_diff(root, true, max_chars - 32)
    return t and ("Git diff (staged):\n```diff\n" .. t .. "\n```") or nil
  elseif item.kind == "diagnostics" then
    local t = format_workspace_diagnostics(root, diag_ns, 25)
    return t and ("Workspace diagnostics:\n" .. M.clamp_text(t, max_chars - 32)) or nil
  elseif item.kind == "tree" then
    local t = M.repo_map(root, { max_files = 100, max_chars = max_chars - 24 })
    return t and ("Repository map:\n" .. t) or nil
  elseif item.kind == "refs" then
    if lsp_res and lsp_res.references and #lsp_res.references > 0 then
      return "Symbol references:\n" .. M.clamp_text(table.concat(lsp_res.references, "\n"), max_chars - 24)
    end
    return nil
  end
  return nil
end

--- Build a prioritized, budget-bounded context bundle asynchronously.
---@param opts table
---@param cb function(bundle)
function M.build_bundle(opts, cb)
  opts = opts or {}
  local bufnr = opts.bufnr
  local root = platform.normalize(opts.root or vim.fn.getcwd())
  local budget = opts.budget_chars or M.budget_chars()
  local start_line = opts.start_line or 1

  -- Merge explicit @mentions + Context Tray (deduplicated by key).
  local merged = {}
  local seen = {}
  local function push_item(item)
    if item and item.key and not seen[item.key] then
      seen[item.key] = true
      merged[#merged + 1] = item
    end
  end
  if type(opts.extra_mentions) == "table" then
    for _, it in ipairs(opts.extra_mentions) do
      push_item(it)
    end
  end
  if opts.include_tray then
    for _, it in ipairs(tray) do
      push_item(it)
    end
  end

  local need_lsp = opts.include_lsp == true
  if not need_lsp then
    for _, it in ipairs(merged) do
      if it.kind == "refs" then
        need_lsp = true
        break
      end
    end
  end

  local function assemble(lsp_res)
    local sections = {}
    local summary = {}
    local special_injected = {}
    local special_seen = {}
    local injected_files = {}
    local used = 0

    local function push_special(tag)
      if tag and tag ~= "" and not special_seen[tag] then
        special_seen[tag] = true
        special_injected[#special_injected + 1] = tag
      end
    end

    local function add_section(label, text, cap, special_tag)
      if not text or text == "" then
        return
      end
      local remain = budget - used
      if remain <= 80 then
        return
      end
      local allow = math.min(remain, cap or remain)
      local clamped = M.clamp_text(text, allow)
      if clamped ~= "" then
        sections[#sections + 1] = clamped
        used = used + #clamped + 2
        if label then
          summary[#summary + 1] = label
        end
        if special_tag then
          push_special(special_tag)
        end
      end
    end

    -- 1. Project rules (up to min(25% of budget, inkstone_ai_rules_max_chars))
    if opts.include_rules then
      local rules_limit = tonumber(vim.g.inkstone_ai_rules_max_chars) or DEFAULT_RULES_MAX_CHARS
      local rcap = math.min(math.floor(budget * 0.25), rules_limit)
      local rules = M.project_rules(root, bufnr, rcap)
      if rules.text then
        local rtag = "Rules(" .. table.concat(rules.files, ",") .. ")"
        add_section("rules:" .. table.concat(rules.files, ","), "Project Rules & Architecture:\n" .. rules.text, rcap, rtag)
      end
    end

    -- 2. Explicit @mentions + Context Tray (up to 45% of budget)
    if #merged > 0 then
      local m_budget = math.min(budget - used, math.floor(budget * 0.45))
      local per_item = math.max(400, math.floor(m_budget / #merged))
      local m_used = 0
      for _, it in ipairs(merged) do
        local left = m_budget - m_used
        if left <= 120 then
          break
        end
        local rendered = render_mention_item(it, root, bufnr, opts.diag_ns, lsp_res, math.min(left, per_item * 2))
        if rendered then
          sections[#sections + 1] = rendered
          used = used + #rendered + 2
          m_used = m_used + #rendered + 2
          summary[#summary + 1] = it.label
          if it.kind == "file" then
            injected_files[#injected_files + 1] = {
              path = it.path,
              rel = resolve_rel_path(it.path, root),
              chars = #rendered,
            }
          else
            push_special(it.label)
          end
        end
      end
    end

    -- 3. LSP Related Context (up to 20% of budget)
    if opts.include_lsp and lsp_res then
      local lcap = math.floor(budget * 0.20)
      local lparts = {}
      if lsp_res.definitions and #lsp_res.definitions > 0 then
        local dchunks = {}
        for _, d in ipairs(lsp_res.definitions) do
          dchunks[#dchunks + 1] = string.format("-- %s:%d\n%s", d.rel, d.line, d.text)
        end
        lparts[#lparts + 1] = "Related Definitions (LSP):\n" .. table.concat(dchunks, "\n")
      end
      if lsp_res.references and #lsp_res.references > 0 then
        lparts[#lparts + 1] = "References (LSP):\n" .. table.concat(lsp_res.references, "\n")
      end
      if lsp_res.diagnostics and lsp_res.diagnostics ~= "" then
        lparts[#lparts + 1] = "Workspace Diagnostics:\n" .. lsp_res.diagnostics
      end
      if #lparts > 0 then
        add_section("lsp", table.concat(lparts, "\n\n"), lcap, "LSP")
      end
    end

    -- 4. File Header / Imports (up to 10% of budget)
    if opts.include_header and bufnr and start_line > 1 then
      local hcap = math.floor(budget * 0.10)
      local hdr = M.file_header(bufnr, { max_chars = hcap, exclude_from_line = start_line })
      if hdr then
        add_section("imports", "File Header / Imports:\n" .. hdr, hcap, "Imports")
      end
    end

    -- 5. Repo Map + Open Buffers (up to 15% of budget)
    if opts.include_repo_map then
      local tcap = math.floor(budget * 0.15)
      local rmap = M.repo_map(root, { max_files = 100, max_chars = tcap })
      if rmap then
        add_section("tree", "Repository Map:\n" .. rmap, tcap, "RepoMap")
      end
      local bufs = format_open_buffers(root, bufnr, math.min(1200, math.max(0, budget - used)))
      if bufs then
        add_section("buffers", "Open Buffers:\n" .. bufs, 1200, "OpenBuffers")
      end
    end

    local joined = table.concat(sections, "\n\n")
    if #joined > budget then
      joined = M.clamp_text(joined, budget)
    end
    cb({
      text = joined,
      summary = summary,
      special_injected = special_injected,
      injected_files = injected_files,
      total_chars = #joined,
      est_tokens = M.estimate_tokens(#joined),
    })
  end

  if need_lsp then
    M.gather_lsp_context(bufnr, root, { timeout_ms = 600, diag_ns = opts.diag_ns }, assemble)
  else
    assemble(nil)
  end
end

-- ---------------------------------------------------------------------------
-- Interactive Context Tray Float (:AiContext / <leader>aC)
-- ---------------------------------------------------------------------------
local function close_tray()
  local ui_state = tray_ui
  if not ui_state then
    return nil
  end
  tray_ui = nil
  local win = ui_state.win
  local on_close = ui_state.on_close
  local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
  if ui_ok then
    if ui.pop_modal and ui_state.modal_id then
      ui.pop_modal(ui_state.modal_id)
    end
    ui.close_scrollbar(win)
  end
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if ui_state.origin_win and vim.api.nvim_win_is_valid(ui_state.origin_win) then
    pcall(vim.api.nvim_set_current_win, ui_state.origin_win)
  end
  return on_close
end

local function render_tray(st)
  if not st or not st.buf or not vim.api.nvim_buf_is_valid(st.buf) then
    return
  end
  local budget = M.budget_chars()
  local active_kinds = {}
  for _, it in ipairs(tray) do
    active_kinds[it.kind] = true
  end

  local total_chars = 0
  local checked_count = 0
  local rows = {}
  for i, spec in ipairs(kind_specs) do
    local is_on = active_kinds[spec.kind] == true
    local tok_str = "         "
    if is_on then
      checked_count = checked_count + 1
      local sz = estimate_item_chars({ kind = spec.kind, key = spec.kind, label = spec.label }, st.root, st.bufnr, st.diag_ns)
      total_chars = total_chars + sz
      tok_str = string.format("~%4d tok", M.estimate_tokens(sz))
    end
    local cur_mark = (i == st.cursor) and "▸" or " "
    local chk_mark = is_on and "[✓]" or "[ ]"
    rows[#rows + 1] = string.format("%s %s %s  %-12s %s  — %s", cur_mark, chk_mark, spec.key, spec.label, tok_str, spec.desc)
  end

  local lines = {
    string.format(
      "AI Context Tray  (已勾选 %d/%d 项 · ~%d / %d tokens)",
      checked_count, #kind_specs, M.estimate_tokens(total_chars), M.estimate_tokens(budget)
    ),
    string.rep("─", 80),
  }
  for _, r in ipairs(rows) do
    lines[#lines + 1] = r
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "<Space>/<CR>: 勾选/取消 · b/g/s/r/w/t: 快捷切换 · C: 清空 · q/<Esc>: 关闭"

  vim.bo[st.buf].modifiable = true
  vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false

  if st.win and vim.api.nvim_win_is_valid(st.win) then
    st.cursor = math.max(1, math.min(st.cursor, #kind_specs))
    pcall(vim.api.nvim_win_set_cursor, st.win, { 2 + st.cursor, 0 })
    local ui_ok, ui = pcall(require, "inkstone.plugins.ui")
    if ui_ok then
      ui.update_scrollbar(st.win)
    end
  end
end

function M.open_tray(opts)
  opts = opts or {}
  close_tray()
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local root = platform.normalize(opts.root or vim.fn.getcwd())
  local origin_win = vim.api.nvim_get_current_win()
  local ui = require("inkstone.plugins.ui")

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "inkstone_ai_context"
  vim.bo[buf].modifiable = false

  local width = math.min(92, math.max(66, vim.o.columns - 8))
  local height = #kind_specs + 4
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    title = " AI Context Tray (直接勾选注入项) ",
    title_pos = "center",
  })
  vim.wo[win].winhighlight = ui.float_winhighlight(2)
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = true

  local st = {
    buf = buf,
    win = win,
    bufnr = bufnr,
    root = root,
    diag_ns = opts.diag_ns,
    origin_win = origin_win,
    cursor = 1,
    on_close = opts.on_close,
  }
  tray_ui = st

  if type(ui.push_modal) == "function" then
    st.modal_id = ui.push_modal({ wins = { win }, primary_win = win })
  end
  ui.lock_float_keys(buf, { mode = "strict" })

  local function finish_close()
    local cb = close_tray()
    if cb then
      pcall(cb)
    end
  end

  local function move(delta)
    st.cursor = st.cursor + delta
    if st.cursor < 1 then st.cursor = #kind_specs end
    if st.cursor > #kind_specs then st.cursor = 1 end
    render_tray(st)
  end

  local function toggle_kind(kind, row_idx)
    M.tray_toggle(kind, root)
    if row_idx then
      st.cursor = row_idx
    end
    render_tray(st)
  end

  local o = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", finish_close, o)
  vim.keymap.set("n", "<Esc>", finish_close, o)
  vim.keymap.set("n", "<C-c>", finish_close, o)
  vim.keymap.set("n", "j", function() move(1) end, o)
  vim.keymap.set("n", "<Down>", function() move(1) end, o)
  vim.keymap.set("n", "<C-n>", function() move(1) end, o)
  vim.keymap.set("n", "k", function() move(-1) end, o)
  vim.keymap.set("n", "<Up>", function() move(-1) end, o)
  vim.keymap.set("n", "<C-p>", function() move(-1) end, o)
  vim.keymap.set("n", "<Space>", function()
    local spec = kind_specs[st.cursor]
    if spec then toggle_kind(spec.kind, st.cursor) end
  end, o)
  vim.keymap.set("n", "<CR>", function()
    local spec = kind_specs[st.cursor]
    if spec then toggle_kind(spec.kind, st.cursor) end
  end, o)
  vim.keymap.set("n", "x", function()
    local spec = kind_specs[st.cursor]
    if spec then toggle_kind(spec.kind, st.cursor) end
  end, o)
  for idx, spec in ipairs(kind_specs) do
    vim.keymap.set("n", spec.key, function()
      toggle_kind(spec.kind, idx)
    end, o)
  end
  vim.keymap.set("n", "A", function()
    M.tray_select_all(root)
    render_tray(st)
  end, o)
  vim.keymap.set("n", "C", function()
    M.tray_clear()
    render_tray(st)
  end, o)

  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if tray_ui == st then
        vim.schedule(function()
          if tray_ui == st then
            close_tray()
          end
        end)
      end
    end,
  })

  render_tray(st)
  return st
end

M._make_item = make_item
M._tray_state = function() return tray_ui end
M._close_tray = close_tray

return M
