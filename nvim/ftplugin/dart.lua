vim.opt_local.shiftwidth = 2
vim.opt_local.tabstop = 2
vim.opt_local.expandtab = true

local group = vim.api.nvim_create_augroup("InkstoneDartFormat_" .. vim.api.nvim_get_current_buf(), { clear = true })
vim.api.nvim_create_autocmd("BufWritePre", {
  group = group,
  buffer = 0,
  desc = "Format Dart buffer on save via LSP",
  callback = function(ev)
    local clients = vim.lsp.get_clients({ bufnr = ev.buf, method = "textDocument/formatting" })
    if #clients > 0 then
      vim.lsp.buf.format({ bufnr = ev.buf, async = false, timeout_ms = 1500 })
    end
  end,
})
