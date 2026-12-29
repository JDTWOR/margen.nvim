local M = {}

function M.foreground(group, fallback)
  local fg = vim.api.nvim_get_hl(0, { name = group, link = false }).fg
  return fg and ("#%06x"):format(fg) or fallback
end

function M.background(group, fallback)
  local bg = vim.api.nvim_get_hl(0, { name = group, link = false }).bg
  return bg and ("#%06x"):format(bg) or fallback
end

-- Muchos temas pintan todos los títulos igual, y como los enlaces. Cada nivel
-- toma el primer color del tema que no se confunda con los ya usados.
local TITLES = {
  { "Constant", "Keyword", "Title" },
  { "Special", "String", "Type" },
  { "DiagnosticWarn", "Identifier", "String", "Type" },
  { "Identifier", "Type", "String", "Comment" },
}

local function distance(a, b)
  local total = 0
  for shift = 0, 16, 8 do
    total = total + math.abs(bit.band(bit.rshift(a, shift), 255) - bit.band(bit.rshift(b, shift), 255))
  end
  return total
end

local function color_of(group)
  return vim.api.nvim_get_hl(0, { name = group, link = false }).fg
end

---Un color por nivel de título, distintos entre sí y del de los enlaces.
function M.title_colors()
  local used, out = { color_of("@markup.link") }, {}
  for level, groups in ipairs(TITLES) do
    for _, group in ipairs(groups) do
      local color = color_of(group)
      local clear = color and vim.iter(used):all(function(other)
        return distance(color, other) >= 60
      end)
      if clear then
        out[level] = color
        used[#used + 1] = color
        break
      end
    end
    out[level] = out[level] or color_of("Title")
  end
  return out
end

function M.setup()
  local titles = M.title_colors()
  for level = 1, 4 do
    vim.api.nvim_set_hl(0, "MargenTitle" .. level, { fg = titles[level], bold = true, default = true })
  end
  local links = {
    MargenRule = "Comment",
    MargenNote = "Comment",
    MargenBar = "Comment",
    MargenNoteHere = "Normal",
    MargenBarHere = "MargenTitle1",
    MargenPreview = "Special",
    MargenDim = "NonText",
    MargenLink = "@markup.link",
    MargenBullet = "Special",
    MargenTodo = "DiagnosticWarn",
    MargenDone = "DiagnosticOk",
    MargenQuote = "Comment",
    -- Las usa el dibujado de markdown del margen.
    MargenHeading = "MargenTitle3",
    MargenDoneText = "Comment",
    MargenCallout = "DiagnosticInfo",
    MargenTag = "Special",
    MargenCode = "CursorLine",
    MargenCodeLabel = "Comment",
    MargenInlineCode = "@markup.raw",
    MargenTable = "Comment",
    MargenMark = "Search",
    MargenBorder = "Comment",
  }
  for group, target in pairs(links) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end
  vim.api.nvim_set_hl(0, "MargenCodeText", { fg = color_of("Normal"), default = true })
  vim.api.nvim_set_hl(0, "MargenBold", { bold = true, default = true })
  vim.api.nvim_set_hl(0, "MargenItalic", { italic = true, default = true })
  vim.api.nvim_set_hl(0, "MargenStrike", { strikethrough = true, default = true })
end

return M
