-- Exercise the normal runtime plugin order. A plain -c test exits before VimEnter.
local root = vim.fs.normalize(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":p"))
local function verify()
  assert(vim.v.vim_did_enter == 1)
  local cwd = vim.fn.getcwd()
  local function check_tree(win, path)
    assert(vim.wait(1000, function()
      local buf = vim.api.nvim_win_get_buf(win)
      return vim.bo[buf].filetype == "inkstone_dir"
    end), "expected inkstone_dir, got " .. vim.bo[vim.api.nvim_win_get_buf(win)].filetype)
    local buf = vim.api.nvim_win_get_buf(win)
    assert(require("inkstone.plugins.explorer")._dir_view(buf).root == path)
    vim.cmd("redraw!")
    local pos = vim.fn.screenpos(win, 2, 2)
    local text = ""
    for col = pos.col, pos.col + 2 do
      text = text .. vim.fn.screenstring(pos.row, col)
    end
    assert(text == "../", "missing ../ in " .. path)
  end
  local left = vim.api.nvim_get_current_win()
  check_tree(left, root)
  print("PASS: startup directory shows ../ after VimEnter")
  vim.cmd("rightbelow vnew")
  local right = vim.api.nvim_get_current_win()
  local other = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_win(left)
  vim.cmd("enew")
  vim.cmd("edit " .. vim.fn.fnameescape(vim.fn.fnamemodify(root, ":.")))
  check_tree(left, root)
  vim.api.nvim_feedkeys(vim.keycode("2G<CR>"), "mx", false)
  check_tree(left, vim.fs.dirname(root))
  assert(vim.fn.getcwd() == cwd and vim.api.nvim_win_get_buf(right) == other)
  print("PASS: left split :edit directory and Enter on ../ preserve cwd and right window")

  -- Reproduce an already running instance which loaded the builtin before the fix.
  vim.api.nvim_clear_autocmds({ group = "InkstoneExplorer" })
  vim.g.loaded_nvim_dir_plugin = nil
  vim.cmd("runtime plugin/dir.lua")
  vim.cmd("edit " .. vim.fn.fnameescape(root))
  assert(vim.b.nvim_dir and vim.bo.buftype == "nowrite", "native directory fixture did not load")
  vim.api.nvim_set_current_win(right)
  vim.cmd("InkstoneReload explorer")
  check_tree(left, root)
  assert(vim.api.nvim_get_current_win() == right and vim.api.nvim_get_current_buf() == other)
  assert(#vim.api.nvim_get_autocmds({ group = "nvim.dir" }) == 0)
  print("PASS: hot reload replaces an open native listing without stealing focus")
end

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    vim.schedule(function()
      local ok, err = xpcall(verify, debug.traceback)
      if not ok then
        print("FAIL: " .. err)
        vim.cmd("cquit 1")
      end
      vim.cmd("qa!")
    end)
  end,
})
