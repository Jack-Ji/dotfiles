-- Publish complete files only. Never fall back to truncating the destination.
local M = {}
local uv = vim.uv

-- Identify the directory entry itself, including a link rather than its target.
local function stamp(st)
  return table.concat({ st.type, st.dev, st.ino, st.size, st.mtime.sec, st.mtime.nsec,
    st.ctime.sec, st.ctime.nsec }, ":")
end

-- Pass true for complete snapshots or a byte ceiling for arbitrary Explorer files.
function M.revision(path, content)
  local st, err, code = uv.fs_lstat(path)
  -- Equal-length rewrites can share even the nanosecond timestamp.
  if st and st.type == "file" and (content == true or (content and st.size <= content)) then
    local ok, bytes = pcall(vim.fn.readblob, path)
    if not ok or #bytes ~= st.size then return nil, "Cannot read: " .. path end
    return stamp(st) .. ":" .. vim.fn.sha256(bytes), st.type, bytes
  end
  if st then return stamp(st), st.type end
  if code == "ENOENT" then return "missing" end
  return nil, err
end

local function publish(path, data, opts)
  opts = opts or {}
  local generate = opts.generate
  local st, err, code = uv.fs_lstat(path)
  if not st and code ~= "ENOENT" then return nil, err end
  if st and opts.exclusive then return nil, "File already exists: " .. path end
  if st and st.type ~= "file" then return nil, "Not a regular file: " .. path end
  if st and vim.fn.filewritable(path) ~= 1 then return nil, "Read-only file: " .. path end
  local fd, tmp = uv.fs_mkstemp(path .. ".XXXXXX")
  if not fd then return nil, tmp end
  local n, why
  if not generate then n, why = uv.fs_write(fd, data, 0) end
  local closed, cerr = uv.fs_close(fd)
  if not closed or (not generate and n ~= #data) then
    uv.fs_unlink(tmp)
    return nil, why or cerr or "Incomplete write"
  end
  if generate then
    local ok, reason = pcall(generate, tmp)
    if not ok then
      uv.fs_unlink(tmp)
      return nil, reason
    end
  end
  local mode = st and (st.mode % 512) or opts.mode or 0x1a4
  local chmod_ok, chmod_err = uv.fs_chmod(tmp, mode)
  if not chmod_ok then
    uv.fs_unlink(tmp)
    return nil, chmod_err
  end
  if opts.expected and M.revision(path, true) ~= opts.expected then
    uv.fs_unlink(tmp)
    return nil, "Snapshot changed: " .. path
  end
  if opts.exclusive or opts.expected == "missing" then
    -- A same-directory link publishes complete contents only if the name is free.
    local linked, reason = uv.fs_link(tmp, path)
    uv.fs_unlink(tmp)
    return linked, reason
  end
  local ok, rename_err = uv.fs_rename(tmp, path)
  if not ok then uv.fs_unlink(tmp) end
  return ok, rename_err
end

function M.replace(path, data, expected, mode)
  return publish(path, data, { expected = expected, mode = mode })
end

-- For native Ex writers such as :mksession. The callback must throw on failure.
function M.generate(path, expected, writer)
  return publish(path, nil, { generate = writer, expected = expected })
end

function M.create_bytes(path, data, mode)
  return publish(path, data, { exclusive = true, mode = mode })
end

function M.create_lines(path, lines)
  return M.create_bytes(path, table.concat(lines, "\n") .. (#lines > 0 and "\n" or ""))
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
function M.snapshot(path, validate)
  local rev, _, bytes = M.revision(path, true)
  local data
  if rev and rev ~= "missing" then
    if bytes then
      local decoded, value = pcall(vim.json.decode, bytes)
      if decoded and type(value) == "table" and (not validate or validate(value)) then data = value end
    end
    if not data then rev = nil end
  end
  -- Optional preflight before editing a related file. Always check again
  -- under the exclusive lock, since another instance may write in between.
  local function check()
    local current, _, raw = M.revision(path, true)
    if not rev or not current then return false, "Snapshot unreadable: " .. path end
    if current ~= rev then return false, "Snapshot changed: " .. path end
    return true, nil, raw
  end
  local function commit(payload, mode)
    local lock = path .. ".lock"
    local fd, err = uv.fs_open(lock, "wx", 384)
    if not fd then return false, err end
    uv.fs_close(fd)
    local called, ok, why = pcall(function()
      local valid, reason = check()
      if not valid then return false, reason end
      if payload then
        local written, err = M.replace(path, payload, rev, mode)
        if not written then return false, err end
      elseif rev ~= "missing" then
        local removed, err = uv.fs_unlink(path)
        if not removed then return false, err end
      end
      local next_rev, _, actual = M.revision(path, true)
      if (payload and actual ~= payload) or (not payload and next_rev ~= "missing") then
        return false, "Snapshot verification failed: " .. path
      end
      rev = next_rev
      return true
    end)
    uv.fs_unlink(lock)
    if not called then return false, ok end
    return ok, why
  end
  local function save(value)
    return commit(value and (vim.json.encode(value) .. "\n"))
  end
  return data, save, check, { path = path, check = check, commit = commit }
end

-- Keep recovery copies until every replacement or removal verifies.
-- Compensation uses the same revision and lock as the forward write.
function M.update_snapshots(snapshots)
  local copies = {}
  local function preflight(s)
    if vim.fn.bufloaded(s.path) == 1 then error("Close snapshot buffer: " .. s.path) end
    local ok, err, raw = s.check()
    if not ok then error(err) end
    return raw
  end
  local ok, err = pcall(function()
    for _, s in ipairs(snapshots) do
      local raw = preflight(s)
      assert(raw or not s.payload, "Missing snapshot: " .. s.path)
      local backup = s.path .. ".clear-pending"
      assert(M.revision(backup) == "missing", "Check recovery file before clearing: " .. backup)
      if raw then
        assert(vim.fn.filewritable(s.path) == 1, "Read-only snapshot: " .. s.path)
        local mode = assert(uv.fs_lstat(s.path)).mode % 512
        assert(M.create_bytes(backup, raw, mode))
        local copy = { snapshot = s, backup = backup, raw = raw, mode = mode }
        copies[#copies + 1] = copy
        local rev, _, saved = M.revision(backup, true)
        assert(saved == raw, "Check recovery file: " .. backup)
        copy.rev = rev
      end
    end
    for _, s in ipairs(snapshots) do preflight(s) end
    for _, c in ipairs(copies) do
      assert(M.revision(c.backup, true) == c.rev, "Recovery file changed: " .. c.backup)
      preflight(c.snapshot)
      local written, reason = c.snapshot.commit(c.snapshot.payload)
      if not written then error(c.snapshot.path .. ": " .. tostring(reason)) end
      c.written = true
    end
    for _, s in ipairs(snapshots) do preflight(s) end
  end)
  local issues = {}
  if not ok then issues[1] = tostring(err) end
  for i = #copies, 1, -1 do
    local c = copies[i]
    local s = c.snapshot
    local restored, why = pcall(function()
      if not ok then
        if c.written then
          preflight(s)
          assert(s.commit(c.raw, c.mode))
        end
        assert(preflight(s) == c.raw, "Snapshot changed: " .. s.path)
      end
      assert(c.rev and M.revision(c.backup, true) == c.rev, "Recovery file changed")
      assert(uv.fs_unlink(c.backup))
    end)
    if not restored then
      issues[#issues + 1] = tostring(why) .. "；请核对 " .. s.path .. " 和 " .. c.backup
    end
  end
  return ok, #issues > 0 and table.concat(issues, "\n") or nil
end

return M
