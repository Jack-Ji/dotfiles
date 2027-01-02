-- Publish complete files only. Never fall back to truncating the destination.
local M = {}
local uv = vim.uv

local function publish(path, data, create_only)
  local st, err, code = uv.fs_lstat(path)
  if not st and code ~= "ENOENT" then return nil, err end
  if st and create_only then return nil, "File already exists: " .. path end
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
  local mode = st and (st.mode % 512) or 0x1a4
  local chmod_ok, chmod_err = uv.fs_chmod(tmp, mode)
  if not chmod_ok then
    uv.fs_unlink(tmp)
    return nil, chmod_err
  end
  if create_only then
    -- A same-directory link publishes complete contents only if the name is free.
    local linked, reason = uv.fs_link(tmp, path)
    uv.fs_unlink(tmp)
    return linked, reason
  end
  local ok, rename_err = uv.fs_rename(tmp, path)
  if not ok then uv.fs_unlink(tmp) end
  return ok, rename_err
end

function M.replace(path, data)
  return publish(path, data, false)
end

function M.create_lines(path, lines)
  return publish(path, table.concat(lines, "\n") .. (#lines > 0 and "\n" or ""), true)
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
  -- Optional preflight before editing a related file. Always check again
  -- under the exclusive lock, since another instance may write in between.
  local function check()
    local current = revision(path)
    if not rev or not current then return false, "Snapshot unreadable: " .. path end
    if current ~= rev then return false, "Snapshot changed: " .. path end
    return true
  end
  local function save(value)
    local payload = value and (vim.json.encode(value) .. "\n")
    local lock = path .. ".lock"
    local fd, err = uv.fs_open(lock, "wx", 384)
    if not fd then return false, err end
    uv.fs_close(fd)
    local called, ok, why = pcall(function()
      local valid, reason = check()
      if not valid then return false, reason end
      if payload then return M.replace(path, payload) end
      if rev == "missing" then return true end
      return uv.fs_unlink(path)
    end)
    if called and ok then rev = revision(path) end
    uv.fs_unlink(lock)
    if not called then return false, ok end
    return ok, why
  end
  return data, save, check
end

return M
