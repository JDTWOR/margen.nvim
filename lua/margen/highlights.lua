local M = {}

function M.foreground(group, fallback)
  local fg = vim.api.nvim_get_hl(0, { name = group, link = false }).fg
  return fg and ("#%06x"):format(fg) or fallback
end

function M.setup()
  local links = {
    MargenTitle1 = "Title",
    MargenTitle2 = "Title",
    MargenTitle3 = "Title",
    MargenRule = "Comment",
    MargenNote = "Comment",
    MargenBar = "Comment",
    MargenPreview = "Special",
    MargenDim = "NonText",
    MargenLink = "@markup.link",
    MargenBullet = "Special",
    MargenTodo = "DiagnosticWarn",
    MargenDone = "DiagnosticOk",
    MargenQuote = "Comment",
    -- Las usa el dibujado de markdown del margen.
    MargenHeading = "Title",
    MargenDoneText = "Comment",
    MargenCallout = "DiagnosticInfo",
    MargenTag = "Special",
    MargenCode = "ColorColumn",
    MargenInlineCode = "@markup.raw",
    MargenTable = "Comment",
    MargenMark = "Search",
    MargenBorder = "Comment",
  }
  for group, target in pairs(links) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end
  vim.api.nvim_set_hl(0, "MargenBold", { bold = true, default = true })
  vim.api.nvim_set_hl(0, "MargenItalic", { italic = true, default = true })
  vim.api.nvim_set_hl(0, "MargenStrike", { strikethrough = true, default = true })
end

return M
