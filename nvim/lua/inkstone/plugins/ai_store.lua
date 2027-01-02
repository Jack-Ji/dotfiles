-- Persistent workspace-scoped JSON store for AI code analysis findings,
-- applied/rollback snapshots, multi-file review progress, and dismissed fingerprints.
local platform = require("inkstone.core.platform")
local M = {}

local MAX_FILES = 80
local MAX_DISMISSED = 200
local STORE_VERSION = 1

local workspaces = {} -- path_key(root) -> workspace table

local function root_key(root)
  return platform.path_key(platform.normalize(root or vim.fn.getcwd()))
end

local function file_key(abs_path)
  return platform.path_key(platform.normalize(abs_path or ""))
end

local function rel_for(root, abs_path, finding)
  if finding and type(finding.rel_file) == "string" and finding.rel_file ~= "" then
    return finding.rel_file
  end
  if abs_path and abs_path ~= "" then
    local norm_abs = platform.normalize(abs_path)
    local norm_root = platform.normalize(root or vim.fn.getcwd())
    return platform.relative_to(norm_abs, norm_root) or norm_abs
  end
  return "[buffer]"
end

function M.store_dir()
  return platform.join(vim.fn.stdpath("state"), "inkstone_ai_findings")
end

function M.store_path(root)
  local key = vim.fn.sha256(root_key(root)):sub(1, 16)
  return platform.join(M.store_dir(), key .. ".json")
end

function M.lines_hash(lines)
  if type(lines) ~= "table" then
    return vim.fn.sha256("")
  end
  return vim.fn.sha256(table.concat(lines, "\n"))
end

function M.snippet_hash(lines, l1, l2)
  if type(lines) ~= "table" or #lines == 0 then
    return vim.fn.sha256(""):sub(1, 16)
  end
  local a = math.max(1, math.min(#lines, tonumber(l1) or 1))
  local b = math.max(a, math.min(#lines, tonumber(l2) or a))
  local parts = {}
  for i = a, b do
    parts[#parts + 1] = vim.trim(tostring(lines[i] or ""))
  end
  return vim.fn.sha256(table.concat(parts, "\n")):sub(1, 16)
end

function M.stamp_snippet_hash(finding, lines)
  if not finding then
    return nil
  end
  local sh
  if finding.accepted and type(finding.orig_lines) == "table" and #finding.orig_lines > 0 then
    sh = M.snippet_hash(finding.orig_lines, 1, #finding.orig_lines)
  else
    sh = M.snippet_hash(lines, finding.line, finding.end_line)
  end
  finding.snippet_hash = sh
  return sh
end

function M.fingerprint(rel, finding, lines)
  if not finding then
    return ""
  end
  local sh = finding.snippet_hash
  if type(sh) ~= "string" or sh == "" then
    if finding.accepted and type(finding.orig_lines) == "table" and #finding.orig_lines > 0 then
      sh = M.snippet_hash(finding.orig_lines, 1, #finding.orig_lines)
    else
      sh = M.snippet_hash(lines, finding.line, finding.end_line)
    end
  end
  local rel_k = platform.is_win and tostring(rel or ""):lower() or tostring(rel or "")
  local raw = table.concat({
    rel_k,
    tostring(finding.category or "suggestion"):lower(),
    tostring(finding.title or ""):lower(),
    sh,
  }, "|")
  return vim.fn.sha256(raw):sub(1, 16)
end

local function lines_equal(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then
    return false
  end
  for i = 1, #a do
    if a[i] ~= b[i] then
      return false
    end
  end
  return true
end

local function copy_string_list(list)
  if type(list) ~= "table" then
    return nil
  end
  local out = {}
  for i = 1, #list do
    out[i] = tostring(list[i] or "")
  end
  return out
end

local function serialize_finding(f)
  if type(f) ~= "table" then
    return nil
  end
  local item = {
    file = type(f.file) == "string" and f.file or nil,
    rel_file = type(f.rel_file) == "string" and f.rel_file or nil,
    line = math.max(1, tonumber(f.line) or 1),
    end_line = math.max(1, tonumber(f.end_line) or tonumber(f.line) or 1),
    severity = tonumber(f.severity) or vim.diagnostic.severity.HINT,
    severity_label = type(f.severity_label) == "string" and f.severity_label or "hint",
    category = type(f.category) == "string" and f.category or "suggestion",
    title = type(f.title) == "string" and f.title or "Suggestion",
    message = type(f.message) == "string" and f.message or "",
    suggestion = (type(f.suggestion) == "string" and f.suggestion ~= "") and f.suggestion or nil,
    accepted = f.accepted == true,
    feedback_id = f.feedback_id,
    l1_session = f.l1_session,
    l1_turn = f.l1_turn,
    applied_at = f.applied_at,
    snippet_hash = (type(f.snippet_hash) == "string" and f.snippet_hash ~= "") and f.snippet_hash or nil,
  }
  if item.accepted then
    item.orig_lines = copy_string_list(f.orig_lines)
    item.applied_lines = copy_string_list(f.applied_lines)
  end
  return item
end

local function hydrate_finding(raw)
  if type(raw) ~= "table" or (not raw.message and not raw.title) then
    return nil
  end
  local l1 = math.max(1, tonumber(raw.line) or 1)
  local l2 = math.max(l1, tonumber(raw.end_line) or l1)
  local accepted = raw.accepted == true
  return {
    file = (type(raw.file) == "string" and raw.file ~= "") and raw.file or nil,
    rel_file = (type(raw.rel_file) == "string" and raw.rel_file ~= "") and raw.rel_file or nil,
    line = l1,
    end_line = l2,
    severity = tonumber(raw.severity) or vim.diagnostic.severity.HINT,
    severity_label = type(raw.severity_label) == "string" and raw.severity_label or "hint",
    category = type(raw.category) == "string" and raw.category or "suggestion",
    title = type(raw.title) == "string" and raw.title or "Suggestion",
    message = type(raw.message) == "string" and raw.message or "",
    suggestion = (type(raw.suggestion) == "string" and raw.suggestion ~= "") and raw.suggestion or nil,
    accepted = accepted,
    feedback_id = type(raw.feedback_id) == "string" and raw.feedback_id or nil,
    applied_at = tonumber(raw.applied_at),
    l1_session = type(raw.l1_session) == "string" and raw.l1_session or nil,
    l1_turn = tonumber(raw.l1_turn),
    orig_lines = accepted and copy_string_list(raw.orig_lines) or nil,
    applied_lines = accepted and copy_string_list(raw.applied_lines) or nil,
    snippet_hash = (type(raw.snippet_hash) == "string" and raw.snippet_hash ~= "") and raw.snippet_hash or nil,
  }
end

local function empty_workspace(root)
  return {
    version = STORE_VERSION,
    root = platform.normalize(root or vim.fn.getcwd()),
    files = {},
    review = {
      mode = nil,
      updated_at = 0,
      items = {},
    },
    dismissed = {},
  }
end

local function prune_files(ws)
  local keys = {}
  for k, rec in pairs(ws.files) do
    keys[#keys + 1] = { key = k, ts = tonumber(rec.updated_at) or 0 }
  end
  if #keys <= MAX_FILES then
    return
  end
  table.sort(keys, function(a, b)
    return a.ts > b.ts
  end)
  for i = MAX_FILES + 1, #keys do
    ws.files[keys[i].key] = nil
  end
end

local function prune_dismissed(ws)
  if #ws.dismissed <= MAX_DISMISSED then
    return
  end
  table.sort(ws.dismissed, function(a, b)
    return (tonumber(a.ts) or 0) > (tonumber(b.ts) or 0)
  end)
  while #ws.dismissed > MAX_DISMISSED do
    table.remove(ws.dismissed)
  end
end

local function is_workspace_empty(ws)
  return next(ws.files) == nil
    and (not ws.review or #ws.review.items == 0)
    and #ws.dismissed == 0
end

function M.load_workspace(root, opts)
  opts = opts or {}
  local rk = root_key(root)
  if not opts.reload and workspaces[rk] then
    return workspaces[rk]
  end

  local ws = empty_workspace(root)
  local path = M.store_path(root)
  local decoded, save, _, snapshot = require("inkstone.core.file").snapshot(path, function(data)
    if data.version ~= STORE_VERSION or type(data.root) ~= "string" or root_key(data.root) ~= rk
      or type(data.files) ~= "table" or type(data.review) ~= "table"
      or not vim.islist(data.review.items) or not vim.islist(data.dismissed) then return false end
    for key, rec in pairs(data.files) do
      if type(key) ~= "string" or type(rec) ~= "table" or type(rec.path) ~= "string"
        or not vim.islist(rec.suggestions) then return false end
    end
    return true
  end)
  ws.save = save
  ws.snapshot = snapshot
  if decoded then
    if type(decoded.files) == "table" then
      for fk, rec in pairs(decoded.files) do
        if type(rec) == "table" and type(rec.suggestions) == "table" then
          local sugs = {}
          for _, rf in ipairs(rec.suggestions) do
            local hf = hydrate_finding(rf)
            if hf then
              sugs[#sugs + 1] = hf
            end
          end
          ws.files[fk] = {
            path = type(rec.path) == "string" and rec.path or nil,
            hash = type(rec.hash) == "string" and rec.hash or nil,
            updated_at = tonumber(rec.updated_at) or 0,
            suggestions = sugs,
          }
        end
      end
    end
    if type(decoded.review) == "table" and type(decoded.review.items) == "table" then
      local items = {}
      for _, rf in ipairs(decoded.review.items) do
        local hf = hydrate_finding(rf)
        if hf then
          items[#items + 1] = hf
        end
      end
      ws.review = {
        mode = type(decoded.review.mode) == "string" and decoded.review.mode or nil,
        updated_at = tonumber(decoded.review.updated_at) or 0,
        items = items,
      }
    end
    if type(decoded.dismissed) == "table" then
      for _, d in ipairs(decoded.dismissed) do
        if type(d) == "table" and type(d.fp) == "string" and d.fp ~= "" then
          ws.dismissed[#ws.dismissed + 1] = {
            fp = d.fp,
            rel = type(d.rel) == "string" and d.rel or "",
            category = type(d.category) == "string" and d.category or "",
            title = type(d.title) == "string" and d.title or "",
            line = tonumber(d.line) or 1,
            snippet_hash = type(d.snippet_hash) == "string" and d.snippet_hash or "",
            ts = tonumber(d.ts) or 0,
          }
        end
      end
    end
  end

  workspaces[rk] = ws
  return ws
end

local function workspace_payload(ws)
  local out_files = {}
  for fk, rec in pairs(ws.files) do
    local sugs = {}
    for _, f in ipairs(rec.suggestions or {}) do
      local sf = serialize_finding(f)
      if sf then
        sugs[#sugs + 1] = sf
      end
    end
    out_files[fk] = {
      path = rec.path,
      hash = rec.hash,
      updated_at = rec.updated_at or os.time(),
      suggestions = sugs,
    }
  end

  local out_review_items = {}
  for _, f in ipairs(ws.review and ws.review.items or {}) do
    local sf = serialize_finding(f)
    if sf then
      out_review_items[#out_review_items + 1] = sf
    end
  end

  return {
    version = STORE_VERSION,
    root = ws.root,
    files = out_files,
    review = {
      mode = ws.review and ws.review.mode or nil,
      updated_at = ws.review and ws.review.updated_at or 0,
      items = out_review_items,
    },
    dismissed = ws.dismissed,
  }
end

function M.save_workspace(root)
  local ws = M.load_workspace(root)
  ws.generation = (ws.generation or 0) + 1
  if is_workspace_empty(ws) then return ws.save(nil) end
  prune_files(ws)
  prune_dismissed(ws)
  local dir = M.store_dir()
  local ok, err = pcall(function()
    if vim.fn.isdirectory(dir) == 0 then
      vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
    end
    assert(ws.save(workspace_payload(ws)))
  end)
  if not ok then vim.notify("AI findings: " .. tostring(err), vim.log.levels.ERROR) end
  return ok, err
end

function M.get_all_file_records(root)
  local ws = M.load_workspace(root)
  local out = {}
  for _, rec in pairs(ws.files or {}) do
    if type(rec) == "table" and type(rec.path) == "string" and rec.path ~= ""
      and type(rec.suggestions) == "table" and #rec.suggestions > 0 then
      out[#out + 1] = rec
    end
  end
  table.sort(out, function(a, b)
    return (tonumber(a.updated_at) or 0) > (tonumber(b.updated_at) or 0)
  end)
  return out
end

function M.get_file_record(root, abs_path)
  if not abs_path or abs_path == "" then
    return nil
  end
  local ws = M.load_workspace(root)
  local rec = ws.files[file_key(abs_path)]
  if not rec then
    return nil
  end
  return rec
end

function M.set_file_record(root, abs_path, hash, suggestions)
  if not abs_path or abs_path == "" then
    return false
  end
  local ws = M.load_workspace(root)
  local fk = file_key(abs_path)
  local list = {}
  for _, f in ipairs(suggestions or {}) do
    local sf = serialize_finding(f)
    if sf then
      list[#list + 1] = hydrate_finding(sf)
    end
  end
  ws.files[fk] = {
    path = platform.normalize(abs_path),
    hash = hash,
    updated_at = os.time(),
    suggestions = list,
  }
  return M.save_workspace(root)
end

function M.clear_file_record(root, abs_path)
  if not abs_path or abs_path == "" then
    return false
  end
  local ws = M.load_workspace(root)
  local fk = file_key(abs_path)
  if ws.files[fk] == nil then
    return true
  end
  ws.files[fk] = nil
  return M.save_workspace(root)
end

function M.get_review(root)
  local ws = M.load_workspace(root)
  return ws.review or { mode = nil, updated_at = 0, items = {} }
end

function M.set_review(root, mode, items)
  local ws = M.load_workspace(root)
  local list = {}
  for _, f in ipairs(items or {}) do
    local sf = serialize_finding(f)
    if sf then
      list[#list + 1] = hydrate_finding(sf)
    end
  end
  ws.review = {
    mode = mode,
    updated_at = os.time(),
    items = list,
  }
  return M.save_workspace(root)
end

function M.clear_review(root)
  local ws = M.load_workspace(root)
  ws.review = { mode = nil, updated_at = 0, items = {} }
  return M.save_workspace(root)
end

function M.add_dismissed(root, abs_path, finding, lines)
  if not finding then
    return false
  end
  local ws = M.load_workspace(root)
  local rel = rel_for(root, abs_path, finding)
  local sh = M.stamp_snippet_hash(finding, lines)
  local fp = M.fingerprint(rel, finding, lines)

  for i = #ws.dismissed, 1, -1 do
    if ws.dismissed[i].fp == fp then
      table.remove(ws.dismissed, i)
    end
  end
  ws.dismissed[#ws.dismissed + 1] = {
    fp = fp,
    rel = rel,
    category = tostring(finding.category or "suggestion"):lower(),
    title = tostring(finding.title or ""),
    line = tonumber(finding.line) or 1,
    snippet_hash = sh or "",
    ts = os.time(),
  }
  return M.save_workspace(root)
end

function M.filter_dismissed(root, default_abs_path, findings, get_lines_fn)
  local ws = M.load_workspace(root)
  local fp_set = {}
  for _, d in ipairs(ws.dismissed) do
    fp_set[d.fp] = true
  end

  local kept = {}
  local suppressed = 0
  for _, f in ipairs(findings or {}) do
    local abs_p = f.file or default_abs_path
    local lines = get_lines_fn and get_lines_fn(abs_p, f) or nil
    if lines then
      M.stamp_snippet_hash(f, lines)
    end
    local rel = rel_for(root, abs_p, f)
    local fp = M.fingerprint(rel, f, lines)
    if fp_set[fp] then
      suppressed = suppressed + 1
    else
      kept[#kept + 1] = f
    end
  end
  return kept, suppressed
end

function M.validate_restored_findings(findings, cur_lines)
  if type(findings) ~= "table" or type(cur_lines) ~= "table" then
    return {}
  end
  local total = #cur_lines
  local kept = {}
  for _, f in ipairs(findings) do
    if type(f) == "table" and f.line >= 1 and f.end_line >= f.line and f.end_line <= total then
      if f.accepted then
        if type(f.applied_lines) == "table" then
          local slice = {}
          for i = f.line, f.end_line do
            slice[#slice + 1] = cur_lines[i]
          end
          if lines_equal(slice, f.applied_lines) then
            kept[#kept + 1] = f
          end
        end
      else
        if type(f.snippet_hash) == "string" and f.snippet_hash ~= "" then
          local cur_sh = M.snippet_hash(cur_lines, f.line, f.end_line)
          if cur_sh == f.snippet_hash then
            kept[#kept + 1] = f
          end
        end
      end
    end
  end
  return kept
end

function M.prepare_clear(roots, path)
  local targets, snapshots = {}, {}
  for _, root in ipairs(roots) do
    local ws = M.load_workspace(root)
    local target = { ws = ws, generation = ws.generation }
    targets[#targets + 1] = target
    if not path then
      snapshots[#snapshots + 1] = ws.snapshot
    else
      local key = file_key(path)
      local kept = vim.tbl_filter(function(f) return not f.file or file_key(f.file) ~= key end, ws.review.items)
      if ws.files[key] or #kept ~= #ws.review.items then
        local staged = { root = ws.root, files = vim.tbl_extend("force", {}, ws.files),
          dismissed = ws.dismissed, review = vim.tbl_extend("force", ws.review, { items = kept }) }
        staged.files[key] = nil
        target.staged = staged
        local update = vim.tbl_extend("force", {}, ws.snapshot)
        if not is_workspace_empty(staged) then update.payload = vim.json.encode(workspace_payload(staged)) .. "\n" end
        snapshots[#snapshots + 1] = update
      end
    end
  end
  return function()
    for _, target in ipairs(targets) do
      local ws = target.ws
      if workspaces[root_key(ws.root)] ~= ws or ws.generation ~= target.generation then
        return false, "建议已变化，请重新确认: " .. ws.root
      end
    end
    local ok, err = require("inkstone.core.file").update_snapshots(snapshots)
    if ok then
      for _, target in ipairs(targets) do
        if not path then
          workspaces[root_key(target.ws.root)] = nil
        elseif target.staged then
          local ws = target.ws
          ws.files, ws.review = target.staged.files, target.staged.review
          ws.generation = (ws.generation or 0) + 1
        end
      end
    end
    return ok, err
  end
end

function M.dismissed_count(root)
  local ws = M.load_workspace(root)
  return #ws.dismissed
end

return M
