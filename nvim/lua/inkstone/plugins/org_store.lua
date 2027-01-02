-- Shared Org file snapshots, persistence and reversible subtree moves.
local platform = require("inkstone.core.platform")
local file = require("inkstone.core.file")
local org_parser = require("inkstone.plugins.org_parser")
local M = {}

local file_index = {} -- path_key -> { path, mtime_sec, mtime_nsec, size, buf_tick, lines, parsed, heading_tree, accessed }
local file_index_seq = 0
local MAX_FILE_INDEX = 500

local function find_loaded_buf(abs_path)
  local key = platform.path_key(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and platform.path_key(name) == key then
        return b
      end
    end
  end
  return nil
end

local function remember(key, entry)
  if file_index[key] then file_index[key] = entry; return end
  local count = 0
  for _ in pairs(file_index) do count = count + 1 end
  if count >= MAX_FILE_INDEX then
    local oldest_k, oldest_seq = nil, math.huge
    for k, v in pairs(file_index) do
      if (v.accessed or 0) < oldest_seq then
        oldest_seq = v.accessed or 0
        oldest_k = k
      end
    end
    if oldest_k then file_index[oldest_k] = nil end
  end
  file_index[key] = entry
end

local function get_indexed_file(abs_path)
  if not abs_path or abs_path == "" then
    return nil
  end
  local norm = platform.normalize(abs_path)
  local key = platform.path_key(norm)
  local b = find_loaded_buf(norm)
  file_index_seq = file_index_seq + 1
  if b then
    local tick = vim.b[b].changedtick
    local cached = file_index[key]
    if cached and cached.loaded_buf == b and cached.buf_tick == tick then
      cached.accessed = file_index_seq
      return cached
    end
    local lines = vim.api.nvim_buf_get_lines(b, 0, -1, false)
    local entry = {
      path = norm,
      loaded_buf = b,
      buf_tick = tick,
      lines = lines,
      parsed = org_parser.parse_lines(lines, norm),
      heading_tree = nil,
      accessed = file_index_seq,
    }
    remember(key, entry)
    return entry
  end
  local st = vim.uv.fs_stat(norm)
  if not st or st.type ~= "file" then
    file_index[key] = nil
    return nil
  end
  local msec = st.mtime and st.mtime.sec or 0
  local mnsec = st.mtime and st.mtime.nsec or 0
  local fsize = st.size or 0
  local cached = file_index[key]
  if cached and not cached.loaded_buf and cached.mtime_sec == msec and cached.mtime_nsec == mnsec and cached.size == fsize then
    cached.accessed = file_index_seq
    return cached
  end
  local ok, lines = pcall(vim.fn.readfile, norm)
  if not ok or type(lines) ~= "table" then
    file_index[key] = nil
    return nil
  end
  local entry = {
    path = norm,
    mtime_sec = msec,
    mtime_nsec = mnsec,
    size = fsize,
    lines = lines,
    parsed = org_parser.parse_lines(lines, norm),
    heading_tree = nil,
    accessed = file_index_seq,
  }
  remember(key, entry)
  return entry
end

local function clear_file_index()
  file_index = {}
  file_index_seq = 0
end

local function read_file_lines(abs_path)
  local b = find_loaded_buf(abs_path)
  if b then
    return vim.api.nvim_buf_get_lines(b, 0, -1, false), b
  end
  if vim.fn.filereadable(abs_path) == 1 then
    local ok, lines = pcall(vim.fn.readfile, abs_path)
    if ok and type(lines) == "table" then
      return lines, nil
    end
  end
  return nil, nil
end

local function write_file_lines(abs_path, lines)
  local b = find_loaded_buf(abs_path)
  if b then
    local dirty = vim.bo[b].modified
    if not vim.bo[b].modifiable or vim.bo[b].readonly then return false, "Read-only buffer" end
    local before = vim.api.nvim_buf_get_lines(b, 0, -1, false)
    local ok, err = pcall(vim.api.nvim_buf_set_lines, b, 0, -1, false, lines)
    if not ok then return false, tostring(err) end
    if dirty then
      vim.notify("[Org] 已更新未保存的缓冲区，请保存后再同步: " .. abs_path, vim.log.levels.WARN)
    else
      ok, err = pcall(vim.api.nvim_buf_call, b, function() vim.cmd("silent write") end)
      if not ok then
        vim.api.nvim_buf_set_lines(b, 0, -1, false, before)
        vim.bo[b].modified = false
        return false, tostring(err)
      end
    end
    return true
  end
  return require("inkstone.core.file").write_lines(abs_path, lines)
end

local function persist_lines(path, lines)
  local ok, err = write_file_lines(path, lines)
  if not ok then vim.notify("[Org] 写入失败: " .. tostring(err), vim.log.levels.ERROR) end
  return ok
end

local function read_or_create(path, initial)
  local lines = read_file_lines(path)
  if lines then return lines end
  local _, _, code = vim.uv.fs_lstat(path)
  if code == "ENOENT" then return initial end
  vim.notify("[Org] 无法读取，已停止写入: " .. path, vim.log.levels.ERROR)
end

M.find_loaded_buf = find_loaded_buf
M.get_indexed_file = get_indexed_file
M.clear_file_index = clear_file_index
M.read_file_lines = read_file_lines
M.persist_lines = persist_lines
M.read_or_create = read_or_create

local function is_symlink_path(abs_path)
  local st = vim.uv.fs_lstat(abs_path)
  return st ~= nil and st.type == "link"
end

function M.adjust_block(block, src_kind, dst_level)
  local out = vim.deepcopy(block)
  if #out == 0 then return out end
  if src_kind == "heading" then
    local base_hashes = out[1]:match("^(#+)%s+")
    if base_hashes then
      local target_lvl = (dst_level and dst_level > 0) and math.min(6, dst_level + 1) or math.min(2, #base_hashes)
      local delta = target_lvl - #base_hashes
      if delta ~= 0 then
        for i, line in ipairs(out) do
          local h, rest = line:match("^(#+)%s+(.*)$")
          if h and #h <= 6 and not org_parser.is_ignored_line(out, i) then
            local nl = math.max(1, math.min(6, #h + delta))
            out[i] = string.rep("#", nl) .. " " .. rest
          end
        end
      end
    end
  elseif src_kind == "checkbox" then
    local base_ws = (out[1]:match("^(%s*)") or ""):gsub("\t", "    ")
    local drop = #base_ws
    if drop > 0 then
      for i, line in ipairs(out) do
        if vim.trim(line) ~= "" then
          local ws, rest = line:match("^(%s*)(.*)$")
          local exp = (ws or ""):gsub("\t", "    ")
          if #exp <= drop then
            out[i] = rest
          else
            out[i] = string.rep(" ", #exp - drop) .. rest
          end
        end
      end
    end
  end
  return out
end

-- Recheck both the loaded view and the disk. Never remove the only durable copy.
local function matches(path, expected)
  if is_symlink_path(path) then return false end
  local b = find_loaded_buf(path)
  if expected == false then
    local _, _, code = vim.uv.fs_lstat(path)
    return not b and code == "ENOENT"
  end
  if expected.bytes then
    local st = vim.uv.fs_lstat(path)
    if not st or st.type ~= "file" or st.mode % 512 ~= expected.mode then return false end
    local rev, _, raw = file.revision(path, true)
    if raw ~= expected.bytes then return false end
    if not b then return true, rev end
    if vim.bo[b].modified or vim.bo[b].readonly or not vim.bo[b].modifiable then return false end
    local read, lines = pcall(vim.fn.readfile, path)
    return read and vim.deep_equal(#lines == 0 and { "" } or lines, vim.api.nvim_buf_get_lines(b, 0, -1, false)), rev
  end
  local function equal(lines)
    return vim.deep_equal(lines, expected) or (#expected == 0 and #lines == 1 and lines[1] == "")
  end
  if b and (vim.bo[b].modified or not equal(vim.api.nvim_buf_get_lines(b, 0, -1, false))) then return false end
  local ok, disk = pcall(vim.fn.readfile, path)
  return ok and equal(disk)
end

local function replace(path, before, after, moved_to)
  if not matches(path, before) then return false, "内容已变化或未保存: " .. path end
  if after == false then
    local b = find_loaded_buf(path)
    if b and not (moved_to and before.bytes) then return false, "文件已打开: " .. path end
    if b then
      local ok, err = pcall(vim.api.nvim_buf_set_name, b, moved_to)
      if not ok then return false, tostring(err) end
    end
    -- BufFilePost can change either participant. Never unlink on a mismatch.
    local ok, err
    if not moved_to or not before.bytes or (matches(path, before) and matches(moved_to, before)) then
      ok, err = vim.uv.fs_unlink(path)
    end
    if not ok then
      if b and not pcall(vim.api.nvim_buf_set_name, b, path) then
        return false, "缓冲区名称恢复失败，请核对 " .. path .. " 和 " .. moved_to
      end
      return false, "移除失败 " .. path .. ": " .. tostring(err or "文件已变化")
    end
    if not matches(path, false) then return false, "请核对移除结果: " .. path end
    return true
  end
  if after.bytes then
    local ok, err = file.create_bytes(path, after.bytes, after.mode)
    if not ok then return false, tostring(err) end
    if not matches(path, after) then return false, "写后校验失败，请核对 " .. path end
    return true
  end
  local writer = before == false and file.create_lines or write_file_lines
  local ok, written, err = pcall(writer, path, after)
  if not ok then return false, tostring(written) end
  if not written then return false, tostring(err) end
  if not matches(path, after) then return false, "写后校验失败，请核对 " .. path end
  return true
end

M.replace_lines = replace

-- Copy first, remove second. Undo uses the same protocol in reverse.
-- false denotes a destination that did not exist before the operation.
function M.transfer(to, old_to, new_to, from, old_from, new_from)
  if platform.path_key(to) == platform.path_key(from) then return false, "源和目标不能相同" end
  if not matches(from, old_from) then return false, "请保存并刷新后重试: " .. from end
  local ok, err = replace(to, old_to, new_to)
  if not ok then return false, err end
  local moved_buf = old_from.bytes and find_loaded_buf(from)
  local tick = moved_buf and vim.api.nvim_buf_get_changedtick(moved_buf)
  ok, err = replace(from, old_from, new_from, to)
  if ok then
    local verified, revision = matches(to, new_to)
    if not verified then
      local restored, reason = replace(from, new_from, old_from)
      if restored and moved_buf then
        local can_restore = find_loaded_buf(to) == moved_buf and not vim.bo[moved_buf].modified
          and vim.api.nvim_buf_get_changedtick(moved_buf) == tick
        if not can_restore or not pcall(vim.api.nvim_buf_set_name, moved_buf, from)
          or find_loaded_buf(from) ~= moved_buf or not matches(from, old_from) then
          return false, "源已写回但缓冲区恢复未通过校验，请核对 " .. from .. " 和 " .. to
        end
      end
      local status = restored and "源已恢复" or ("源恢复失败: " .. tostring(reason))
      return false, "目标写后已变化，" .. status .. "，请核对 " .. to .. " 和 " .. from
    end
    return true, revision
  end
  if not matches(from, old_from) then
    return false, err .. "；保留副本，请核对 " .. to
  end
  local restored, reason = replace(to, new_to, old_to)
  if not restored then return false, err .. "；回滚失败: " .. reason .. "，请核对 " .. to end
  return false, err .. "；已回滚 " .. to
end

-- Whole notes move byte-for-byte, including BOM, mixed line endings and final EOL.
-- Reversing the two paths uses the same checks and compensation as the forward move.
function M.move_note(from, to, expected)
  local rev, _, bytes = file.revision(from, true)
  if not bytes or rev ~= expected then return false, "笔记已变化: " .. from end
  local st = vim.uv.fs_lstat(from)
  if not st or vim.fn.filewritable(from) ~= 1 then return false, "笔记不可写: " .. from end
  local snapshot = { bytes = bytes, mode = st.mode % 512 }
  return M.transfer(to, false, snapshot, from, snapshot, false)
end

function M.undo_move(rec)
  if rec.same_file then return replace(rec.src_path, rec.after_src, rec.orig_src) end
  return M.transfer(rec.src_path, rec.after_src, rec.orig_src, rec.dst_path, rec.after_dst, rec.orig_dst)
end

--- Reversible two-file subtree move transaction (supports heading & checkbox subtrees).
--- src_spec: { file, start_lnum, end_lnum, kind }
--- dst_spec: { file, heading_lnum (nil = EOF), level (0 = EOF) }
---@return boolean ok, table|string undo_rec_or_err
function M.move_subtree(src_spec, dst_spec)
  if not src_spec or not dst_spec or not src_spec.file or not dst_spec.file then
    return false, "invalid refile spec"
  end
  local src_path = platform.normalize(src_spec.file)
  local dst_path = platform.normalize(dst_spec.file)
  if is_symlink_path(src_path) or is_symlink_path(dst_path) then
    return false, "拒绝写入符号链接文件"
  end
  local src_lines = read_file_lines(src_path)
  if not src_lines then
    return false, "源文件不可读: " .. src_path
  end
  local s = math.max(1, tonumber(src_spec.start_lnum) or 1)
  local e = math.min(#src_lines, tonumber(src_spec.end_lnum) or s)
  if s > e or not src_lines[s] then
    return false, "源子树范围无效"
  end
  local src_kind = src_spec.kind or (src_lines[s]:match("^#+%s+") and "heading" or "checkbox")
  local same_file = platform.path_key(src_path) == platform.path_key(dst_path)
  local dst_h = dst_spec.heading_lnum and tonumber(dst_spec.heading_lnum) or nil
  if same_file and dst_h and dst_h >= s and dst_h <= e then
    return false, "不能将任务移动至自身子树内部"
  end
  local dst_lines = src_lines
  if not same_file then dst_lines = read_file_lines(dst_path) end
  if not dst_lines or (src_spec.expected and not vim.deep_equal(src_spec.expected, src_lines))
    or (dst_spec.expected and not vim.deep_equal(dst_spec.expected, dst_lines)) then
    return false, "源或目标已变化，请刷新后重试"
  end
  local orig_src = vim.deepcopy(src_lines)
  local orig_dst = vim.deepcopy(dst_lines)

  local raw_block = {}
  for i = s, e do
    raw_block[#raw_block + 1] = src_lines[i]
  end
  while #raw_block > 1 and vim.trim(raw_block[#raw_block]) == "" do
    table.remove(raw_block)
  end
  local dst_level = dst_spec.level or 0
  if dst_h and dst_lines[dst_h] then
    local hs = dst_lines[dst_h]:match("^(#+)%s+")
    if hs then dst_level = #hs end
  end
  local moved_block = M.adjust_block(raw_block, src_kind, dst_level)

  local function compute_insert_at(lines_tbl, h_lnum)
    if not h_lnum then
      return #lines_tbl + 1
    end
    local hs, he = org_parser.subtree_range(lines_tbl, h_lnum)
    if hs and he then
      local pos = he + 1
      while pos > hs + 1 and vim.trim(lines_tbl[pos - 1] or "") == "" do
        pos = pos - 1
      end
      return pos
    end
    return math.min(#lines_tbl + 1, h_lnum + 1)
  end

  if same_file then
    local working = vim.deepcopy(src_lines)
    local insert_at = compute_insert_at(working, dst_h)
    local adj_insert = insert_at
    for i = e, s, -1 do
      table.remove(working, i)
      if i < adj_insert then adj_insert = adj_insert - 1 end
    end
    local ins = {}
    if adj_insert > 1 and vim.trim(working[adj_insert - 1] or "") ~= "" and src_kind == "heading" then
      ins[#ins + 1] = ""
    end
    for _, l in ipairs(moved_block) do ins[#ins + 1] = l end
    if adj_insert <= #working and vim.trim(working[adj_insert] or "") ~= "" and src_kind == "heading" then
      ins[#ins + 1] = ""
    end
    for i = #ins, 1, -1 do
      table.insert(working, adj_insert, ins[i])
    end
    working = org_parser.update_cookies(working, { renumber_lists = true })
    local ok_w, werr = replace(src_path, orig_src, working)
    if not ok_w then
      return false, tostring(werr)
    end
    return true, {
      kind = "refile",
      same_file = true,
      src_path = src_path,
      dst_path = dst_path,
      orig_src = orig_src,
      after_src = working,
    }
  end

  -- Cross-file: write destination FIRST, then source; rollback destination on source write failure.
  local new_dst = vim.deepcopy(dst_lines)
  local insert_at = compute_insert_at(new_dst, dst_h)
  local ins = {}
  if insert_at > 1 and vim.trim(new_dst[insert_at - 1] or "") ~= "" and src_kind == "heading" then
    ins[#ins + 1] = ""
  end
  for _, l in ipairs(moved_block) do ins[#ins + 1] = l end
  if insert_at <= #new_dst and vim.trim(new_dst[insert_at] or "") ~= "" and src_kind == "heading" then
    ins[#ins + 1] = ""
  end
  for i = #ins, 1, -1 do
    table.insert(new_dst, insert_at, ins[i])
  end
  new_dst = org_parser.update_cookies(new_dst, {
    changed_lnums = { [math.max(1, insert_at - 1)] = true, [math.min(#new_dst, insert_at)] = true },
    renumber_lists = true,
  })
  local new_src = vim.deepcopy(src_lines)
  for i = e, s, -1 do
    table.remove(new_src, i)
  end
  local src_ch = #new_src > 0 and {
    [math.max(1, math.min(#new_src, s - 1))] = true,
    [math.min(#new_src, s)] = true,
  } or nil
  new_src = org_parser.update_cookies(new_src, { changed_lnums = src_ch, renumber_lists = true })
  local ok, err = M.transfer(dst_path, orig_dst, new_dst, src_path, orig_src, new_src)
  if not ok then return false, err end
  return true, {
    kind = "refile",
    same_file = false,
    src_path = src_path,
    dst_path = dst_path,
    orig_src = orig_src,
    orig_dst = orig_dst,
    after_src = new_src,
    after_dst = new_dst,
  }
end

return M
