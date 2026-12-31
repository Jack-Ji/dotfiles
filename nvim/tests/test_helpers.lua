-- Shared cross-platform helpers for Inkstone Lua test suites (Linux / macOS / Windows).
-- Zero Python dependency: builds mock CLIs and stdio servers via `nvim -l`.
local M = {}

M.is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1

function M.ensure_dir(dir)
  if dir and dir ~= "" and vim.fn.isdirectory(dir) == 0 then
    vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })
  end
  return dir
end

function M.tempdir()
  local d = vim.fn.tempname()
  vim.fs.mkdir(d, { parents = true, mode = 0x1ed })
  return vim.fs.normalize(vim.uv.fs_realpath(d) or d)
end

function M.check_dir_mode_0755(dir)
  if M.is_win then
    return true
  end
  return vim.fn.getfperm(dir) == "rwxr-xr-x"
end

function M.pty_io_preamble()
  return [[
local pty_in, pty_out = io.stdin, io.stdout
if vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1 then
  local con_out = io.open("CONOUT$", "w")
  local con_in = io.open("CONIN$", "r")
  if con_out and con_in then
    pty_out, pty_in = con_out, con_in
  else
    if con_out then pcall(con_out.close, con_out) end
    if con_in then pcall(con_in.close, con_in) end
  end
end
local function pty_write(s)
  pty_out:write(s)
  pty_out:flush()
end
local function pty_readline()
  return pty_in:read("*l")
end
]]
end

function M.nvim_lua_cmd(script_path, extra_args)
  local cmd = { vim.v.progpath, "--headless", "--clean", "-u", "NONE", "-l", script_path }
  if type(extra_args) == "table" then
    for _, a in ipairs(extra_args) do
      cmd[#cmd + 1] = a
    end
  end
  return cmd
end

function M.write_lua_cmd(dir, filename, lua_src, extra_args)
  M.ensure_dir(dir)
  if not filename:match("%.lua$") then
    filename = filename .. ".lua"
  end
  local path = vim.fs.joinpath(dir, filename)
  vim.fn.writefile(vim.split(lua_src, "\n", { plain = true }), path)
  return M.nvim_lua_cmd(path, extra_args)
end

-- Create an executable wrapper whose basename matches `name` (e.g. "agy", "codex")
-- so basename-based CLI detection works identically on Unix and Windows.
function M.make_mock_cli(dir, name, lua_src)
  M.ensure_dir(dir)
  local script_path = vim.fs.joinpath(dir, name .. "_mock.lua")
  vim.fn.writefile(vim.split(lua_src, "\n", { plain = true }), script_path)
  if M.is_win then
    local wrapper = vim.fs.joinpath(dir, name .. ".cmd")
    local lines = {
      "@echo off",
      string.format('"%s" --headless --clean -u NONE -l "%s" %%*', vim.v.progpath, script_path),
    }
    vim.fn.writefile(lines, wrapper)
    return wrapper
  end
  local wrapper = vim.fs.joinpath(dir, name)
  local sq_prog = vim.v.progpath:gsub("'", "'\\''")
  local sq_script = script_path:gsub("'", "'\\''")
  vim.fn.writefile({
    "#!/bin/sh",
    string.format("exec '%s' --headless --clean -u NONE -l '%s' \"$@\"", sq_prog, sq_script),
  }, wrapper)
  vim.fn.setfperm(wrapper, "rwxr-xr-x")
  return wrapper
end

function M.mock_acp_cmd(tests_dir)
  return M.nvim_lua_cmd(vim.fs.joinpath(tests_dir, "mock_acp.lua"))
end

function M.echo_cmd(dir, filename)
  return M.write_lua_cmd(dir, filename or "mock_echo.lua", M.pty_io_preamble() .. [[
while true do
  local line = pty_readline()
  if not line then break end
  line = line:gsub("\r$", "")
  pty_write("ACK:" .. line .. "\n")
end
]])
end

function M.sleep_cmd(dir, filename, ms)
  return M.write_lua_cmd(dir, filename or "mock_sleep.lua", string.format("vim.uv.sleep(%d)\n", tonumber(ms) or 5000))
end

return M
