-- Cursor-inspired AI context engine (P0 + P1):
-- semantic block expansion, file header/imports, cached repo map & project rules,
-- explicit @mentions, persistent Context Tray with token-budget estimation,
-- git diff snapshots, and bounded LSP-driven related context.
local platform = require("inkstone.core.platform")
local M = {}

local DEFAULT_BUDGET_CHARS = 200000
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
  { kind = "diff", key = "d", label = "@diff", desc = "工作区未暂存的 git diff 改动" },
  { kind = "staged", key = "s", label = "@staged", desc = "暂存区 git diff --cached 改动" },
  { kind = "refs", key = "r", label = "@refs", desc = "光标处符号的 LSP 定义片段与引用调用点" },
  { kind = "diagnostics", key = "w", label = "@diagnostics", desc = "工作区非 AI 来源的 ERROR/WARN 诊断汇总" },
  { kind = "tree", key = "t", label = "@tree", desc = "项目目录骨架（Repo Map）与清单文件片段" },
  { kind = "org", key = "o", label = "@org", desc = "工程 Org 计划、计时任务、:<repo>: 笔记与 :INKSTONE-AI: 偏好" },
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
  return math.max(4000, math.min(800000, math.floor(v)))
end

function M.estimate_text_tokens(text)
  if type(text) ~= "string" or text == "" then
    return 0
  end
  -- ASCII bytes at ~3.5 bytes/token; non-ASCII UTF-8 scalars (e.g. CJK) at ~0.65 tokens/char.
  local _, non_ascii_chars = text:gsub("[\192-\255]", "")
  local _, non_ascii_bytes = text:gsub("[\128-\255]", "")
  local ascii_bytes = #text - non_ascii_bytes
  return math.ceil(ascii_bytes / 3.5 + non_ascii_chars * 0.65)
end

function M.estimate_tokens(chars)
  if type(chars) == "string" then
    return M.estimate_text_tokens(chars)
  end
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
  local function prefix(n)
    while n > 0 and (text:byte(n + 1) or 0) >= 128 and text:byte(n + 1) < 192 do n = n - 1 end
    return text:sub(1, n)
  end
  if max_chars <= #suffix + 16 then
    return prefix(max_chars)
  end
  local cut = max_chars - #suffix
  local nl = nil
  for i = cut, math.max(1, cut - 300), -1 do
    if text:byte(i) == 10 then
      nl = i - 1
      break
    end
  end
  return prefix(nl or cut) .. suffix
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
    if ck == root_key or not platform.relative_to(cur, root) then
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
      if not seen_files[fk] and vim.fn.filereadable(abs) == 1
        and platform.relative_to(vim.uv.fs_realpath(abs), vim.uv.fs_realpath(root)) then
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
    org = "@org",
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

local function resolve_tray(target)
  if type(target) == "table" then
    return target
  end
  return tray
end

function M.tray_items(target)
  return vim.deepcopy(resolve_tray(target))
end

function M.tray_add(item, target)
  if type(item) ~= "table" or not item.key then
    return false
  end
  local t = resolve_tray(target)
  for _, existing in ipairs(t) do
    if existing.key == item.key then
      return false
    end
  end
  t[#t + 1] = vim.deepcopy(item)
  return true
end

function M.tray_remove(key_or_idx, target)
  local t = resolve_tray(target)
  if type(key_or_idx) == "number" then
    if key_or_idx >= 1 and key_or_idx <= #t then
      table.remove(t, key_or_idx)
      return true
    end
    return false
  end
  for i, item in ipairs(t) do
    if item.key == key_or_idx then
      table.remove(t, i)
      return true
    end
  end
  return false
end

function M.tray_toggle(kind, root, target)
  local item = make_item(kind, root)
  if not item then
    return false
  end
  local t = resolve_tray(target)
  for i, existing in ipairs(t) do
    if existing.key == item.key then
      table.remove(t, i)
      return false
    end
  end
  t[#t + 1] = item
  return true
end

function M.tray_clear(target)
  local t = resolve_tray(target)
  for i = #t, 1, -1 do
    t[i] = nil
  end
end

--- Toggle all context kinds in the tray (`#37`): select all if any missing, else clear.
---@param root string|nil
---@param target table|nil
---@return boolean selected_all
function M.tray_select_all(root, target)
  root = platform.normalize(root or vim.fn.getcwd())
  local t = resolve_tray(target)
  local present = {}
  for _, it in ipairs(t) do
    present[it.kind] = true
  end
  local all_on = true
  for _, spec in ipairs(kind_specs) do
    if not present[spec.kind] then
      all_on = false
      break
    end
  end
  for i = #t, 1, -1 do
    t[i] = nil
  end
  if all_on then
    return false
  end
  for _, spec in ipairs(kind_specs) do
    local item = make_item(spec.kind, root)
    if item then
      t[#t + 1] = item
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
  local budget = 2000
  while #stack > 0 and #out < limit and budget > 0 do
    local cur = table.remove(stack)
    local iter = vim.fs.dir(cur)
    if iter then
      local names = {}
      for name, ftype in iter do
        if name:sub(1, 1) ~= "." then names[#names + 1] = { name, ftype } end
        budget = budget - 1
        if budget <= 0 then break end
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

  local function directory_target(raw)
    if raw == "" then return end
    local abs = resolve_abs_path(raw, root)
    if abs and platform.parent_dir(abs) and platform.path_key(abs) ~= platform.path_key(vim.fn.expand("~")) then
      return abs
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
      elseif low == "org" then
        push(make_item("org", root))
      elseif low:sub(1, 4) == "dir:" and #token > 4 then
        local raw_p = token == "dir:." and "." or token:sub(5):gsub("[%,%;%.%)%]]+$", "")
        local abs = directory_target(raw_p)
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
        local abs = directory_target(raw_p)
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
  local ok, fname = pcall(vim.uri.to_fname, uri)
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
  local win = vim.fn.bufwinid(bufnr)
  local requests = {}
  if win ~= -1 then
    for _, c in ipairs(clients) do
      for _, kind in ipairs({ "definition", "references" }) do
        local method = "textDocument/" .. kind
        if c:supports_method(method, bufnr) then
          local params = vim.lsp.util.make_position_params(win, c.offset_encoding or "utf-16")
          if kind == "references" then params.context = { includeDeclaration = false } end
          requests[#requests + 1] = { client = c, method = method, params = params, definition = kind == "definition" }
        end
      end
    end
  end
  local pending = #requests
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

  if pending == 0 then return finish() end
  timer = vim.uv.new_timer()
  timer:start(opts.timeout_ms or 600, 0, vim.schedule_wrap(finish))
  local seen = { [defs] = {}, [refs] = {} }
  for _, req in ipairs(requests) do
    local out = req.definition and defs or refs
    local handled = false
    local function handle(err, result)
      if done or handled then return end
      handled = true
      if not err and type(result) == "table" then
        for _, loc in ipairs(vim.islist(result) and result or { result }) do
          if #out >= (req.definition and 3 or 8) then break end
          if type(loc) == "table" then
            local sn = location_snippet(loc, root, req.definition and 2 or 0, req.definition and 10 or 0)
            if sn then
              local key = sn.rel .. ":" .. sn.line
              if not seen[out][key] then
                seen[out][key] = true
                out[#out + 1] = req.definition and sn or sn.one_line
              end
            end
          end
        end
      end
      pending = pending - 1
      if pending == 0 then finish() end
    end
    local ok, sent = pcall(req.client.request, req.client, req.method, req.params, handle, bufnr)
    if not ok or not sent then handle(true) end
  end
end

-- ---------------------------------------------------------------------------
-- Unified Context Bundle Builder (Respects Token/Char Budget)
-- ---------------------------------------------------------------------------
local function normalize_tag_name(raw)
  local s = tostring(raw or ""):lower():gsub("^:+", ""):gsub(":+$", "")
  s = s:gsub("[^%w_%-]+", "-"):gsub("%-+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  return s
end

local function configured_org_dir()
  local org_mod = package.loaded["inkstone.plugins.org"]
  if type(org_mod) == "table" and type(org_mod.org_dir) == "function" then
    local ok, d = pcall(org_mod.org_dir)
    if ok and type(d) == "string" and d ~= "" then
      return platform.normalize(d)
    end
  end
  local raw = vim.g.inkstone_org_dir
  if type(raw) == "string" and raw ~= "" then
    return platform.normalize(vim.fn.expand(raw))
  end
  return platform.normalize(vim.fn.expand("~/notes"))
end

local function extract_subtree_lines(lines, headings, idx)
  local h = headings[idx]
  local end_lnum = #lines
  for j = idx + 1, #headings do
    if headings[j].level <= h.level then
      end_lnum = headings[j].lnum - 1
      break
    end
  end
  local heading_by_lnum = {}
  for j = idx + 1, #headings do
    if headings[j].lnum > end_lnum then
      break
    end
    heading_by_lnum[headings[j].lnum] = headings[j]
  end
  local out = {}
  local skip_level = nil
  for ln = h.lnum, end_lnum do
    local sub_h = heading_by_lnum[ln]
    if sub_h then
      if skip_level and sub_h.level <= skip_level then
        skip_level = nil
      end
      if not skip_level and (sub_h.state == "DONE" or sub_h.state == "CANCEL") then
        skip_level = sub_h.level
      end
    end
    if not skip_level then
      local line = lines[ln] or ""
      if not line:match("^%s*[-*+]%s+%[[xX%-]%]%s") then
        out[#out + 1] = line
      end
    end
  end
  while #out > 0 and vim.trim(out[#out]) == "" do
    table.remove(out)
  end
  return table.concat(out, "\n"), end_lnum
end

local function walk_org_md_files(dir, rel_prefix, out, limit)
  if #out >= limit or vim.fn.isdirectory(dir) == 0 then
    return
  end
  local entries = {}
  for name, ftype in vim.fs.dir(dir) do
    if name ~= "" and name:sub(1, 1) ~= "." then
      entries[#entries + 1] = { name = name, ftype = ftype }
    end
  end
  table.sort(entries, function(a, b) return a.name < b.name end)
  for _, e in ipairs(entries) do
    if #out >= limit then
      break
    end
    local full = platform.join(dir, e.name)
    local rel = rel_prefix ~= "" and (rel_prefix .. "/" .. e.name) or e.name
    if e.ftype == "directory" then
      local low = e.name:lower()
      if low ~= "archive" and low ~= "reports" and low ~= "node_modules" then
        walk_org_md_files(full, rel, out, limit)
      end
    elseif e.ftype == "file" and e.name:lower():match("%.md$") then
      local in_journal = rel:lower():match("^journal/") ~= nil
      out[#out + 1] = { path = platform.normalize(full), rel = rel, in_journal = in_journal }
    end
  end
end

local function task_sort_rank(t)
  if t.state == "DOING" then return 1 end
  if t.state == "WAIT" then return 2 end
  if t.priority == "A" then return 3 end
  if t.due then return 4 end
  if t.priority == "B" then return 5 end
  return 6
end

local function format_task_line(t, rel)
  local parts = {}
  if t.state then parts[#parts + 1] = "[" .. t.state .. "]" end
  if t.priority then parts[#parts + 1] = "[#" .. t.priority .. "]" end
  parts[#parts + 1] = t.title ~= "" and t.title or vim.trim(t.raw or "")
  if t.due then parts[#parts + 1] = "@due(" .. t.due .. ")" end
  if t.sched then parts[#parts + 1] = "@sched(" .. t.sched .. ")" end
  if rel and rel ~= "" then
    parts[#parts + 1] = "(" .. rel .. ":" .. tostring(t.lnum or 1) .. ")"
  end
  return "- " .. table.concat(parts, " ")
end

--- Collect project & global Org context for AI prompts (respecting privacy & tags).
--- Global `~/notes` uses `:INKSTONE-AI:` (including `journal/`) for preferences and
--- `:<repo>:` (excluding `journal/`) for project design notes. `archive/` & `reports/`
--- are always skipped.
---@param root string|nil
---@param opts table|nil { max_chars = integer, force = boolean }
---@return table { text = string|nil, hash = string|nil, badge = string|nil, summary = table }
function M.org_context(root, opts)
  opts = opts or {}
  root = platform.normalize(root or vim.fn.getcwd())
  local repo_tag = normalize_tag_name(vim.fn.fnamemodify(root, ":t"))
  local empty_sum = { clock = false, doing = 0, todo = 0, prefs = 0, notes = 0, repo_tag = repo_tag }
  if not opts.force and vim.g.inkstone_ai_org_context == false then
    return { text = nil, hash = nil, badge = nil, summary = empty_sum }
  end

  local ok_p, org_parser = pcall(require, "inkstone.plugins.org_parser")
  if not ok_p or type(org_parser.parse_lines) ~= "function" then
    return { text = nil, hash = nil, badge = nil, summary = empty_sum }
  end

  local max_chars = tonumber(opts.max_chars) or tonumber(vim.g.inkstone_ai_org_max_chars) or 3000
  local alias_set = {}
  if repo_tag ~= "" then
    alias_set[repo_tag] = true
  end
  local extra_tags = vim.g.inkstone_ai_org_tags
  if type(extra_tags) == "string" then
    for tok in extra_tags:gmatch("[^,%s]+") do
      local nt = normalize_tag_name(tok)
      if nt ~= "" then alias_set[nt] = true end
    end
  elseif type(extra_tags) == "table" then
    for _, tok in ipairs(extra_tags) do
      local nt = normalize_tag_name(tok)
      if nt ~= "" then alias_set[nt] = true end
    end
  end

  local sum = { clock = false, doing = 0, todo = 0, prefs = 0, notes = 0, repo_tag = repo_tag }
  local task_items = {}
  local clock_line = nil
  local pref_chunks = {}
  local note_chunks = {}

  -- 1. Active clocked task (if org.lua is loaded)
  local org_mod = package.loaded["inkstone.plugins.org"]
  if type(org_mod) == "table" and type(org_mod.active_clock) == "function" then
    local ok_c, act = pcall(org_mod.active_clock)
    if ok_c and type(act) == "table" and act.title and act.title ~= "" and platform.relative_to(act.file, root) then
      sum.clock = true
      local rel = act.file and resolve_rel_path(act.file, root) or ""
      clock_line = string.format("- [CLOCKING] %s%s", act.title, rel ~= "" and (" (" .. rel .. ")") or "")
    end
  end

  -- 2. Repo-local TODO.md / NOTES.md (skipping DONE / CANCEL)
  local seen_files = {}
  for _, fname in ipairs({ "TODO.md", "todo.md" }) do
    local p = platform.join(root, fname)
    local pk = platform.path_key(p)
    if not seen_files[pk] then
      local lines = read_file_lines_prefer_buf(p, 600)
      if lines and #lines > 0 then
        seen_files[pk] = true
        local parsed = org_parser.parse_lines(lines, p)
        for _, t in ipairs(parsed.tasks or {}) do
          if t.state ~= "DONE" and t.state ~= "CANCEL" then
            if t.state == "DOING" then
              sum.doing = sum.doing + 1
            else
              sum.todo = sum.todo + 1
            end
            task_items[#task_items + 1] = { task = t, rel = fname }
          end
        end
      end
    end
  end
  table.sort(task_items, function(a, b)
    local ra, rb = task_sort_rank(a.task), task_sort_rank(b.task)
    if ra ~= rb then return ra < rb end
    if (a.task.due or "9999-99-99") ~= (b.task.due or "9999-99-99") then
      return (a.task.due or "9999-99-99") < (b.task.due or "9999-99-99")
    end
    return (a.task.lnum or 0) < (b.task.lnum or 0)
  end)

  for _, fname in ipairs({ "NOTES.md", "notes.md" }) do
    local p = platform.join(root, fname)
    local pk = platform.path_key(p)
    if not seen_files[pk] then
      local lines = read_file_lines_prefer_buf(p, 600)
      if lines and #lines > 0 then
        seen_files[pk] = true
        local parsed = org_parser.parse_lines(lines, p)
        local headings = parsed.headings or {}
        if #headings > 0 then
          local i = 1
          while i <= #headings do
            local h = headings[i]
            if h.state == "DONE" or h.state == "CANCEL" then
              local end_ln = #lines
              for j = i + 1, #headings do
                if headings[j].level <= h.level then
                  end_ln = headings[j].lnum - 1
                  break
                end
              end
              while i <= #headings and headings[i].lnum <= end_ln do
                i = i + 1
              end
            else
              local text, end_ln = extract_subtree_lines(lines, headings, i)
              if text ~= "" then
                sum.notes = sum.notes + 1
                note_chunks[#note_chunks + 1] = string.format("[%s]\n%s", fname, text)
              end
              i = i + 1
              while i <= #headings and headings[i].lnum <= end_ln do
                i = i + 1
              end
            end
          end
        else
          local body = {}
          for _, l in ipairs(lines) do
            if not l:match("^%s*[-*+]%s+%[[xX%-]%]%s") then
              body[#body + 1] = l
            end
          end
          local txt = vim.trim(table.concat(body, "\n"))
          if txt ~= "" then
            sum.notes = sum.notes + 1
            note_chunks[#note_chunks + 1] = string.format("[%s]\n%s", fname, txt)
          end
        end
      end
    end
  end

  -- 3. Global org_dir tagged with :INKSTONE-AI: (including journal/) or :<repo>: (excluding journal/)
  local gdir = configured_org_dir()
  local gfiles = {}
  if vim.fn.isdirectory(gdir) == 1 then
    walk_org_md_files(gdir, "", gfiles, 300)
  end
  for _, f in ipairs(gfiles) do
    local fk = platform.path_key(f.path)
    if not seen_files[fk] then
      seen_files[fk] = true
      local lines = read_file_lines_prefer_buf(f.path, 800)
      if lines and #lines > 0 then
        local parsed = org_parser.parse_lines(lines, f.path)
        local headings = parsed.headings or {}
        local covered_lines = {}
        local i = 1
        while i <= #headings do
          local h = headings[i]
          local has_ai = false
          local has_repo = false
          for _, tg in ipairs(h.tags or {}) do
            local nt = normalize_tag_name(tg)
            if nt == "inkstone-ai" then
              has_ai = true
            elseif alias_set[nt] then
              has_repo = true
            end
          end
          if h.state == "DONE" or h.state == "CANCEL" then
            local end_ln = #lines
            for j = i + 1, #headings do
              if headings[j].level <= h.level then
                end_ln = headings[j].lnum - 1
                break
              end
            end
            for ln = h.lnum, end_ln do
              covered_lines[ln] = true
            end
            i = i + 1
            while i <= #headings and headings[i].lnum <= end_ln do
              i = i + 1
            end
          elseif has_ai or (not f.in_journal and has_repo) then
            local text, end_ln = extract_subtree_lines(lines, headings, i)
            for ln = h.lnum, end_ln do
              covered_lines[ln] = true
            end
            if text ~= "" then
              if has_ai then
                sum.prefs = sum.prefs + 1
                pref_chunks[#pref_chunks + 1] = string.format("[%s]\n%s", f.rel, text)
              else
                sum.notes = sum.notes + 1
                note_chunks[#note_chunks + 1] = string.format("[%s]\n%s", f.rel, text)
              end
            end
            i = i + 1
            while i <= #headings and headings[i].lnum <= end_ln do
              i = i + 1
            end
          else
            i = i + 1
          end
        end
        -- Also pick standalone tagged checkbox/task lines outside covered headings.
        for _, t in ipairs(parsed.tasks or {}) do
          if t.kind ~= "heading" and not covered_lines[t.lnum] and t.state ~= "DONE" and t.state ~= "CANCEL" then
            local has_ai = false
            local has_repo = false
            for _, tg in ipairs(t.tags or {}) do
              local nt = normalize_tag_name(tg)
              if nt == "inkstone-ai" then
                has_ai = true
              elseif alias_set[nt] then
                has_repo = true
              end
            end
            if has_ai then
              sum.prefs = sum.prefs + 1
              pref_chunks[#pref_chunks + 1] = format_task_line(t, f.rel)
            elseif not f.in_journal and has_repo then
              sum.notes = sum.notes + 1
              note_chunks[#note_chunks + 1] = format_task_line(t, f.rel)
            end
          end
        end
      end
    end
  end

  local sections = {}
  local used = 0
  local function push_section(header, body)
    if not body or body == "" then
      return
    end
    local remain = max_chars - used
    if remain <= 60 then
      return
    end
    local block = M.clamp_text(header .. "\n" .. body, remain)
    if block ~= "" then
      sections[#sections + 1] = block
      used = used + #block + 2
    end
  end

  -- Priority 1: Active Clock & Repo Tasks
  local task_lines = {}
  if clock_line then
    task_lines[#task_lines + 1] = clock_line
  end
  for _, entry in ipairs(task_items) do
    task_lines[#task_lines + 1] = format_task_line(entry.task, entry.rel)
  end
  if #task_lines > 0 then
    push_section("Active Clock & Repo Tasks:", table.concat(task_lines, "\n"))
  end

  -- Priority 2: Global Preferences (:INKSTONE-AI:)
  if #pref_chunks > 0 then
    push_section("Global Preferences (:INKSTONE-AI:):", table.concat(pref_chunks, "\n\n"))
  end

  -- Priority 3: Project Design Notes (:<repo>: & NOTES.md)
  if #note_chunks > 0 then
    local label = repo_tag ~= "" and ("Project Design Notes (:" .. repo_tag .. ": & NOTES.md):") or "Project Design Notes (NOTES.md):"
    push_section(label, table.concat(note_chunks, "\n\n"))
  end

  if #sections == 0 then
    return { text = nil, hash = nil, badge = nil, summary = sum }
  end

  local text = table.concat(sections, "\n\n")
  local badge_parts = {}
  if sum.clock then badge_parts[#badge_parts + 1] = "clock" end
  if sum.doing > 0 then badge_parts[#badge_parts + 1] = sum.doing .. " doing" end
  if sum.todo > 0 then badge_parts[#badge_parts + 1] = sum.todo .. " todo" end
  if sum.prefs > 0 then badge_parts[#badge_parts + 1] = sum.prefs .. " pref" end
  if sum.notes > 0 then badge_parts[#badge_parts + 1] = sum.notes .. " note" end
  local badge = #badge_parts > 0 and ("Org(" .. table.concat(badge_parts, ", ") .. ")") or "Org"
  return {
    text = text,
    hash = vim.fn.sha256(text),
    badge = badge,
    summary = sum,
  }
end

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
  elseif item.kind == "org" then
    local oc = M.org_context(root, { max_chars = tonumber(vim.g.inkstone_ai_org_max_chars) or 3000 })
    return oc.text and #oc.text or 0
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
  elseif item.kind == "org" then
    local oc = M.org_context(root, { max_chars = math.max(200, max_chars - 32), force = true })
    return oc.text and ("Project Org Context (plans, active tasks, preferences):\n" .. oc.text) or nil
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
    local src_tray = type(opts.tray_items) == "table" and opts.tray_items or tray
    for _, it in ipairs(src_tray) do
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
    local org_hash = nil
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

    -- 1b. Project & Global Org context (plans, active tasks, preferences)
    if opts.include_org and not seen["org"] then
      local ocap = math.min(math.floor(budget * 0.15), tonumber(vim.g.inkstone_ai_org_max_chars) or 6000)
      local oc = M.org_context(root, { max_chars = ocap })
      if oc.text then
        org_hash = oc.hash
        add_section("org", "Project Org Context (plans, active tasks, preferences):\n" .. oc.text, ocap, oc.badge or "Org")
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
      org_hash = org_hash,
      total_chars = #joined,
      est_tokens = M.estimate_tokens(#joined),
    })
  end

  if need_lsp then
    M.gather_lsp_context(bufnr, root, { timeout_ms = opts.lsp_timeout_ms or 600, diag_ns = opts.diag_ns }, assemble)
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
  local cur_tray = resolve_tray(st.tray)
  local active_kinds = {}
  for _, it in ipairs(cur_tray) do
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
    local chk_mark = is_on and "[x]" or "[ ]"
    rows[#rows + 1] = string.format("%s %s %s  %-12s %s  - %s", cur_mark, chk_mark, spec.key, spec.label, tok_str, spec.desc)
  end

  local hdr_label = st.session_label and ("AI Context Tray (" .. st.session_label .. ")") or "AI Context Tray"
  local ui_div = require("inkstone.plugins.ui")
  local div_w = (st.win and vim.api.nvim_win_is_valid(st.win)) and (vim.api.nvim_win_get_width(st.win) - 2) or 76
  local lines = {
    string.format(
      "%s  (已勾选 %d/%d 项  ~%d / %d tokens)",
      hdr_label, checked_count, #kind_specs, M.estimate_tokens(total_chars), M.estimate_tokens(budget)
    ),
    ui_div.divider(div_w),
  }
  for _, r in ipairs(rows) do
    lines[#lines + 1] = r
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "<Space>/<CR>: 勾选/取消  b/d/s/r/w/t/o: 快捷切换  A: 全选  C: 清空  q/<Esc>: 关闭"

  vim.bo[st.buf].modifiable = true
  vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false

  local tray_ns = vim.api.nvim_create_namespace("InkstoneAiContextTray")
  vim.api.nvim_buf_clear_namespace(st.buf, tray_ns, 0, -1)
  ui_div.add_hl(st.buf, tray_ns, "Title", 0, 0, #hdr_label)
  ui_div.add_hl(st.buf, tray_ns, "InkstoneFeedbackMuted", 0, #hdr_label, -1)
  ui_div.add_hl(st.buf, tray_ns, "FloatBorder", 1, 0, -1)
  for i, spec in ipairs(kind_specs) do
    local r0 = 1 + i
    local line = lines[r0 + 1] or ""
    local is_on = active_kinds[spec.kind] == true
    local mark_len = (i == st.cursor) and #"▸" or 1
    if i == st.cursor then
      ui_div.add_hl(st.buf, tray_ns, "Special", r0, 0, mark_len)
    end
    local bs, be = line:find(is_on and "[x]" or "[ ]", 1, true)
    if bs then
      ui_div.add_hl(st.buf, tray_ns, is_on and "DiagnosticOk" or "InkstoneFeedbackMuted", r0, bs - 1, be)
      local ks, ke = line:find(spec.key, be + 1, true)
      if ks then ui_div.add_hl(st.buf, tray_ns, "InkstoneFeedbackMenuKey", r0, ks - 1, ke) end
    end
    local ls, le = line:find(spec.label, 1, true)
    if ls then ui_div.add_hl(st.buf, tray_ns, is_on and "Identifier" or "InkstoneFeedbackMuted", r0, ls - 1, le) end
    local ts, te = line:find("~%s*%d+ tok")
    if ts then ui_div.add_hl(st.buf, tray_ns, "InkstoneOrgDate", r0, ts - 1, te) end
    local ds, _ = line:find(" - ", 1, true)
    if ds then ui_div.add_hl(st.buf, tray_ns, "InkstoneFeedbackDetail", r0, ds - 1, -1) end
  end
  ui_div.add_hl(st.buf, tray_ns, "FloatFooter", #lines - 1, 0, -1)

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
  local title = opts.session_label
    and string.format(" AI Context Tray (%s) ", opts.session_label)
    or " AI Context Tray (直接勾选注入项) "
  local layer = (type(ui.float_depth) == "function") and math.max(2, ui.float_depth() + 1) or 2
  local zindex = tonumber(opts.zindex) or (50 + layer * 10)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    zindex = zindex,
    title = title,
    title_pos = "center",
  })
  vim.wo[win].winhighlight = ui.float_winhighlight(layer, nil, { focused = true })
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
    tray = opts.tray,
    session_label = opts.session_label,
    on_change = opts.on_change,
    on_close = opts.on_close,
  }
  tray_ui = st

  local function notify_changed()
    if type(st.on_change) == "function" then
      pcall(st.on_change, M.tray_items(st.tray))
    end
  end

  if type(ui.push_modal) == "function" then
    st.modal_id = ui.push_modal({ wins = { win }, primary_win = win })
  end
  local counts = {}
  for n = 0, 9 do counts[tostring(n)] = true end
  ui.lock_float_keys(buf, { mode = "strict", allow = counts })

  local function finish_close()
    local cb = close_tray()
    if cb then
      pcall(cb)
    end
  end

  -- Moving the marker must not recompute Git or workspace token estimates.
  local tray_ns = vim.api.nvim_create_namespace("InkstoneAiContextTray")
  local nav = ui.attach_item_navigation(buf, win, function(index) return index end, function(index)
    if index == st.cursor then return end
    local old_row = st.cursor + 1
    local new_row = index + 1
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_text(buf, old_row, 0, old_row, #"▸", { " " })
    vim.api.nvim_buf_set_text(buf, new_row, 0, new_row, 1, { "▸" })
    vim.bo[buf].modifiable = false
    ui.add_hl(buf, tray_ns, "InkstoneFloatLayer2", old_row, 0, 1)
    ui.add_hl(buf, tray_ns, "Special", new_row, 0, #"▸")
    st.cursor = index
  end)

  local function toggle_kind(kind, row_idx)
    M.tray_toggle(kind, root, st.tray)
    notify_changed()
    if row_idx then
      st.cursor = row_idx
    end
    render_tray(st)
  end

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", finish_close, o)
  vim.keymap.set("n", "<Esc>", finish_close, o)
  vim.keymap.set("n", "<C-c>", finish_close, o)
  vim.keymap.set("n", "<C-n>", function() nav.move(1) end, o)
  vim.keymap.set("n", "<C-p>", function() nav.move(-1) end, o)
  local function toggle_current()
    local index = nav.selected()
    if index then toggle_kind(kind_specs[index].kind, index) end
  end
  for _, lhs in ipairs({ "<Space>", "<CR>", "x" }) do
    vim.keymap.set("n", lhs, toggle_current, o)
  end
  for idx, spec in ipairs(kind_specs) do
    vim.keymap.set("n", spec.key, function()
      toggle_kind(spec.kind, idx)
    end, o)
  end
  vim.keymap.set("n", "A", function()
    M.tray_select_all(root, st.tray)
    notify_changed()
    render_tray(st)
  end, o)
  vim.keymap.set("n", "C", function()
    local cur_tray = resolve_tray(st.tray)
    local cnt = type(cur_tray) == "table" and #cur_tray or 0
    if cnt == 0 then
      pcall(vim.api.nvim_echo, { { "[AI] 当前没有已勾选的上下文", "Comment" } }, false, {})
      return
    end
    require("inkstone.plugins.ui").confirm(
      string.format("清空当前已勾选的 %d 项上下文？", cnt),
      {
        confirm_label = "确认清空",
        cancel_label = "取消",
        cancel_msg = "[AI] 已取消清空上下文",
        danger = true,
      },
      function(confirmed)
        if not confirmed then return end
        M.tray_clear(st.tray)
        notify_changed()
        render_tray(st)
      end
    )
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
  local rows = {}
  for i = 1, #kind_specs do rows[i + 2] = i end
  nav.refresh(rows)
  return st
end

M._make_item = make_item
M._tray_state = function() return tray_ui end
M._close_tray = close_tray

return M
