-- Reusable bottom terminal runner for Go (Linux / macOS / Windows ConPTY).
local runner_buf = nil
local runner_win = nil

vim.keymap.set("n", "<leader>r", function()
  if vim.fn.executable("go") == 0 then
    vim.notify("go executable not found in PATH.", vim.log.levels.WARN)
    return
  end
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    vim.notify("Save the Go file before running.", vim.log.levels.WARN)
    return
  end
  vim.cmd("silent update")
  local dir = vim.fn.fnamemodify(file, ":h")

  if runner_win and vim.api.nvim_win_is_valid(runner_win) then
    vim.api.nvim_win_close(runner_win, true)
  end
  if runner_buf and vim.api.nvim_buf_is_valid(runner_buf) then
    vim.api.nvim_buf_delete(runner_buf, { force = true })
  end

  vim.cmd("botright 12split")
  runner_win = vim.api.nvim_get_current_win()
  runner_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(runner_win, runner_buf)
  vim.bo[runner_buf].bufhidden = "wipe"

  local cmd = { "go", "run", file }
  if vim.fn.has("nvim-0.11") == 1 then
    vim.fn.jobstart(cmd, { cwd = dir, term = true })
  else
    vim.fn.termopen(cmd, { cwd = dir })
  end
  vim.cmd("wincmd p")
end, { buffer = 0, desc = "Go: run current file" })
