-- Una hoja en PDF, con sus notas al margen. Se maqueta en HTML y la imprime un
-- navegador de la familia de Chromium.
local diagram = require("margen.diagram")
local markdown = require("margen.markdown")
local text = require("margen.text")
local vault = require("margen.vault")

local M = {}

local BROWSERS = { "chromium", "google-chrome-stable", "google-chrome", "chromium-browser", "brave", "microsoft-edge" }

local CSS = [[
@page { size: A4; margin: 20mm 14mm 20mm 20mm; }
* { box-sizing: border-box; }
body { margin: 0; font: 10.5pt/1.55 "Noto Serif", Georgia, serif; color: #1c1a22; }
.row { display: grid; grid-template-columns: 116mm 1fr; column-gap: 9mm; }
.row > div { min-width: 0; overflow-wrap: break-word; }
h1, h2, h3, h4, h5, h6 { font-family: "%s", Georgia, serif; line-height: 1.2; margin: 0; break-after: avoid; }
h1 { font-size: 27pt; margin-bottom: 6mm; }
h2 { font-size: 18pt; margin: 6mm 0 3mm; }
h3 { font-size: 13.5pt; margin: 4mm 0 2mm; }
h4, h5, h6 { font-size: 11pt; margin: 3mm 0 1mm; }
p { margin: 0 0 3.5mm; }
aside { font-size: 8.5pt; line-height: 1.45; font-style: italic; color: #5d5870; border-left: 0.3mm solid #b9b3cc;
  padding-left: 3mm; margin-bottom: 3mm; align-self: start; break-inside: avoid; }
aside div { min-height: 1em; }
.item { display: flex; gap: 2.5mm; margin-bottom: 1.2mm; }
.done { color: #77728a; text-decoration: line-through; }
blockquote { margin: 0 0 3.5mm; padding-left: 4mm; border-left: 0.6mm solid #b9b3cc; font-style: italic; color: #45405a; }
pre { margin: 0 0 3.5mm; padding: 3mm; background: #f4f2f8; font: 8.5pt/1.45 "JetBrains Mono", monospace;
  white-space: pre-wrap; overflow-wrap: anywhere; }
code { font: 0.88em "JetBrains Mono", monospace; background: #f4f2f8; padding: 0 0.25em; }
table { border-collapse: collapse; margin-bottom: 3.5mm; }
th, td { text-align: left; padding: 1mm 4mm 1mm 0; border-bottom: 0.2mm solid #d5d0e2; vertical-align: top; }
img { max-width: 100%%; max-height: 120mm; }
hr { border: 0; border-top: 0.2mm solid #b9b3cc; margin: 4mm 0; }
mark { background: #ffe9a8; }
.link { color: #5b3fb5; text-decoration: none; }
]]

local TAGS = {
  MargenBold = "strong",
  MargenItalic = "em",
  MargenStrike = "s",
  MargenMark = "mark",
  MargenInlineCode = "code",
}

local function escape(value)
  return (
    value:gsub("[&<>\"']", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;" })
  )
end

local function inline(line)
  local urls, out = {}, {}
  for _, link in ipairs(vault.links(line)) do
    urls[#urls + 1] = link.kind == "url" and link.target:match("^https?://") and link.target or false
  end
  local at = 0
  for _, chunk in ipairs(markdown.inline(line)) do
    local body, group = escape(chunk[1]), chunk[2]
    if group == "MargenLink" then
      at = at + 1
      out[#out + 1] = urls[at] and ('<a class="link" href="%s">%s</a>'):format(escape(urls[at]), body)
        or ('<span class="link">%s</span>'):format(body)
    elseif TAGS[group] then
      out[#out + 1] = ("<%s>%s</%s>"):format(TAGS[group], body, TAGS[group])
    else
      out[#out + 1] = body
    end
  end
  return table.concat(out)
end

local function picture(line, from)
  local target = markdown.image_target(line)
  local path = target and vault.resolve(target, from)
  return path and ('<img src="%s">'):format(escape(vim.uri_from_fname(path))) or nil
end

---@param from string ruta de la hoja, para encontrar sus imágenes
function M.html(lines, from)
  local doc = text.parse(lines)
  local font = require("margen.config").options.title.font:gsub('["\\<;{}]', "")
  local out = {
    '<!doctype html><html lang="es"><meta charset="utf-8"><title>',
    escape(vim.fs.basename(from):gsub("%.%w+$", "")),
    "</title><style>",
    CSS:format(font),
    "</style><body>",
  }
  local headings, tables, notes = {}, {}, {}
  for _, heading in ipairs(doc.headings) do
    headings[heading.line] = heading
  end
  for _, item in ipairs(doc.tables) do
    tables[item.first] = item
  end
  for _, note in ipairs(doc.notes) do
    local at = note.anchor or 0
    notes[at] = notes[at] or {}
    vim.list_extend(notes[at], note.lines)
  end
  local function row(first, last, html)
    local side = {}
    for i = first, last do
      for _, line in ipairs(notes[i] or {}) do
        side[#side + 1] = "<div>" .. (picture(line, from) or inline(line)) .. "</div>"
      end
    end
    local aside = #side > 0 and "<aside>" .. table.concat(side) .. "</aside>" or ""
    out[#out + 1] = '<div class="row"><div>' .. html .. "</div>" .. aside .. "</div>\n"
  end
  row(0, 0, "")

  -- Las notas no cuentan: un bloque sigue por debajo de ellas.
  local i = 1
  local function run(matches)
    local first, body = i, {}
    while i <= #lines and (doc.is_note[i] or matches(i)) do
      if not doc.is_note[i] then
        body[#body + 1] = lines[i]
      end
      i = i + 1
    end
    return first, i - 1, body
  end
  while i <= #lines do
    local line = lines[i]
    if doc.is_note[i] or not line:match("%S") then
      i = i + 1
    elseif doc.code[i] then
      local group = doc.code[i]
      local first, last, body = run(function(at)
        return doc.code[at] == group
      end)
      table.remove(body, 1)
      if body[#body] and body[#body]:match("^%s*[`~]+%s*$") then
        table.remove(body)
      end
      local lang = text.language(lines[group])
      local svg = diagram.engine(lang) and diagram.svg(lang, body)
      -- Como imagen, el SVG no puede ejecutar nada ni cargar otros archivos.
      row(
        first,
        last,
        svg and '<p><img src="data:image/svg+xml;base64,' .. vim.base64.encode(svg) .. '"></p>'
          or "<pre>" .. escape(table.concat(body, "\n")) .. "</pre>"
      )
    elseif headings[i] then
      local level = headings[i].level
      row(i, i, ("<h%d>%s</h%d>"):format(level, inline(headings[i].text), level))
      i = i + 1
    elseif doc.rules[i] then
      row(i, i, "<hr>")
      i = i + 1
    elseif tables[i] then
      local item, html = tables[i], {}
      for at = item.first, item.last do
        if at ~= item.first + 1 then
          local tag = at == item.first and "th" or "td"
          local cells = vim.tbl_map(function(cell)
            return ("<%s>%s</%s>"):format(tag, inline(cell), tag)
          end, markdown.split_cells(lines[at]))
          html[#html + 1] = "<tr>" .. table.concat(cells) .. "</tr>"
        end
      end
      row(item.first, item.last, "<table>" .. table.concat(html) .. "</table>")
      i = item.last + 1
    elseif picture(line, from) then
      row(i, i, "<p>" .. picture(line, from) .. "</p>")
      i = i + 1
    elseif line:match("^>%s?") then
      local first, last, body = run(function(at)
        return lines[at]:match("^>") and not doc.code[at]
      end)
      row(first, last, "<blockquote>" .. table.concat(
        vim.tbl_map(function(quote)
          return inline((quote:gsub("^>%s?", "")))
        end, body),
        "<br>"
      ) .. "</blockquote>")
    elseif require("margen.list").next(line) then
      local space, mark, rest = line:match("^(%s*)([%-%*%+%d.)]+)%s+(.*)$")
      if not rest then
        space, mark, rest = line:match("^%s*"), line:match("%S+"), ""
      end
      local state = rest:match("^%[(.)%]")
      local done = state and state:lower() == "x"
      rest = state and rest:sub(5) or rest
      local icon = state and (done and "☑" or "☐") or mark:match("%d") and mark or "•"
      local html = ('<div class="item" style="margin-left:%dmm"><span>%s</span><span%s>%s</span></div>'):format(
        #space * 2.5,
        icon,
        done and ' class="done"' or "",
        inline(rest)
      )
      row(i, i, html)
      i = i + 1
    else
      local special = require("margen.list").next
      local first, last, body = run(function(at)
        local current = lines[at]
        return current:match("%S")
          and not (doc.code[at] or headings[at] or tables[at] or doc.rules[at] or special(current))
          and not current:match("^>%s?")
          and not picture(current, from)
      end)
      row(first, last, "<p>" .. table.concat(vim.tbl_map(inline, body), "<br>") .. "</p>")
    end
  end
  out[#out + 1] = "</body></html>"
  return table.concat(out)
end

function M.browser()
  return vim.iter(BROWSERS):find(function(name)
    return vim.fn.executable(name) == 1
  end)
end

---Escribe el PDF junto a la hoja y llama a `done(ruta)` cuando está.
function M.pdf(buf, done)
  local browser = M.browser()
  local path = vim.api.nvim_buf_get_name(buf)
  if not browser then
    return vim.notify("margen: para crear un PDF hace falta Chromium o Chrome", vim.log.levels.WARN)
  end
  if path == "" then
    return vim.notify("margen: guarda antes la hoja")
  end
  local target = path:gsub("%.%w+$", "") .. ".pdf"
  local folder = vim.fn.tempname()
  vim.fn.mkdir(folder, "p")
  local page = folder .. "/hoja.html"
  local file = assert(io.open(page, "w"))
  file:write(M.html(vim.api.nvim_buf_get_lines(buf, 0, -1, false), path))
  file:close()
  vim.system(
    {
      browser,
      "--headless",
      "--disable-gpu",
      "--no-first-run",
      "--no-pdf-header-footer",
      "--user-data-dir=" .. folder .. "/perfil",
      "--print-to-pdf=" .. folder .. "/hoja.pdf",
      vim.uri_from_fname(page),
    },
    { text = true, timeout = 60000 },
    vim.schedule_wrap(function()
      local ok = vim.uv.fs_stat(folder .. "/hoja.pdf") and vim.uv.fs_copyfile(folder .. "/hoja.pdf", target)
      vim.fn.delete(folder, "rf")
      if not ok then
        return vim.notify("margen: " .. browser .. " no pudo crear el PDF", vim.log.levels.ERROR)
      end
      done(target)
    end)
  )
end

return M
