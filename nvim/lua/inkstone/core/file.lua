-- Publish complete files only. Never fall back to truncating the destination.
local M = {}
local uv = vim.uv

function M.replace(path, data)
  local st, err, code = uv.fs_lstat(path)
  if not st and code ~= "ENOENT" then return nil, err end
  if st and st.type ~= "file" then return nil, "Not a regular file: " .. path end
  if st and vim.fn.filewritable(path) ~= 1 then return nil, "Read-only file: " .. path end
  local fd, tmp = uv.fs_mkstemp(path .. ".XXXXXX")
  if not fd then return nil, tmp end
  local n, why = uv.fs_write(fd, data, 0)
  local closed, cerr = uv.fs_close(fd)
  if n ~= #data or not closed then
    uv.fs_unlink(tmp)
    return nil, why or cerr or "Incomplete write"
  end
  local ok = true
  if st then ok, why = uv.fs_chmod(tmp, st.mode % 512) end
  if ok then ok, why = uv.fs_rename(tmp, path) end
  if not ok then uv.fs_unlink(tmp) end
  return ok, why
end

function M.write_lines(path, lines)
  local eol, tail = "\n", true
  if vim.uv.fs_lstat(path) then
    local ok, old = pcall(vim.fn.readfile, path, "b")
    if not ok then return nil, old end
    if #old > 1 and old[1]:sub(-1) == "\r" then eol = "\r\n" end
    tail = old[#old] == ""
  end
  return M.replace(path, table.concat(lines, eol) .. (#lines > 0 and tail and eol or ""))
end

-- Each reader owns a revision. Reject stale saves under a short exclusive lock.
local function revision(path)
  local st, _, code = uv.fs_stat(path)
  if not st then return code == "ENOENT" and "missing" or nil end
  return table.concat({ st.ino, st.size, st.mtime.sec, st.mtime.nsec }, ":")
end

function M.snapshot(path)
  local rev = revision(path)
  local data
  if rev and rev ~= "missing" then
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok then
      local decoded, value = pcall(vim.json.decode, table.concat(lines, "\n"))
      if decoded and type(value) == "table" then data = value end
    end
    if not data then rev = nil end
  end
  local function save(value)
    local payload = value and (vim.json.encode(value) .. "\n")
    local lock = path .. ".lock"
    local fd, err = uv.fs_open(lock, "wx", 384)
    if not fd then return false, err end
    uv.fs_close(fd)
    local ok, why
    if not rev or revision(path) ~= rev then
      why = "Snapshot changed or unreadable: " .. path
    elseif payload then
      ok, why = M.replace(path, payload)
    else
      ok, why = rev == "missing" or uv.fs_unlink(path)
    end
    if ok then rev = revision(path) end
    uv.fs_unlink(lock)
    return ok, why
  end
  return data, save
end

return M
