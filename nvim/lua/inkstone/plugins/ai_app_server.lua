-- Short-lived Codex App Server queries. No thread creation or user turns.
local M = {}

-- Keep stdin open until the reply arrives. Closing it with the initial requests
-- can terminate the server before the asynchronous read completes.
-- parse runs in the stdout callback. Return value, error, or nil, nil, next page params.
function M.request(cmd, timeout, method, params, parse, done)
  local job, result, failure
  local pending, partial = 1, ""
  local function request_page(page)
    pending = pending + 1
    job:write(vim.json.encode({ method = method, id = pending, params = page }) .. "\n")
  end
  local function receive(msg)
    if type(msg) ~= "table" or msg.method or msg.id ~= pending then
      return
    end
    if type(msg.error) == "table" then
      failure = type(msg.error.message) == "string" and msg.error.message or "Codex RPC error"
    elseif type(msg.result) ~= "table" then
      failure = "Invalid Codex RPC response"
    elseif pending == 1 then
      job:write('{"method":"initialized"}\n')
      request_page(params)
      return
    else
      local ok, value, err, page = pcall(parse, msg.result)
      if not ok then
        failure = tostring(value)
      elseif page then
        request_page(page)
        return
      else
        result, failure = value, err
      end
    end
    pending = nil
    job:write(nil)
  end

  job = vim.system(cmd, {
    stdin = true, text = true, timeout = timeout,
    stdout = function(_, data)
      if not data or not pending or job:is_closing() then return end
      partial = partial .. data
      while pending do
        local newline = partial:find("\n", 1, true)
        if not newline then break end
        local ok, msg = pcall(vim.json.decode, partial:sub(1, newline - 1))
        partial = partial:sub(newline + 1)
        if ok then receive(msg) end
      end
    end,
  }, vim.schedule_wrap(function(res)
    if pending and res.code == 0 then
      failure = "Codex exited before " .. method .. " response"
    end
    done(res, result, failure)
  end))
  job:write(vim.json.encode({
    method = "initialize", id = 1,
    params = { clientInfo = { name = "inkstone", version = "1.0" } },
  }) .. "\n")
  return job
end

return M
