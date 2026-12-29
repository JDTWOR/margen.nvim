if vim.g.loaded_margen then
  return
end
vim.g.loaded_margen = true

vim.filetype.add({ extension = { margen = "margen" } })

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("margen", {}),
  pattern = "margen",
  callback = function(event)
    if vim.bo[event.buf].buftype == "" then
      require("margen").attach(event.buf)
    end
  end,
})

vim.api.nvim_create_user_command("Margen", function(input)
  require("margen").command(input)
end, {
  nargs = "*",
  desc = "Hojas con margen",
  complete = function(lead)
    return require("margen").complete(lead)
  end,
})
