-- Lee una hoja: títulos, notas al margen, listas y enlaces.
local M = {}

---Texto de una nota al margen (`>> texto`), o nil.
function M.note(line)
  return line:match("^>>%s?(.*)$")
end

---@return table { headings, notes, bullets, quotes, tables, rules, code }, con líneas en base 1
---  notes: { first, last, anchor, lines }; `anchor` es el párrafo que acompaña
function M.parse(lines)
  local doc = { headings = {}, notes = {}, bullets = {}, quotes = {}, is_note = {}, tables = {}, rules = {}, code = {} }
  local fence, anchor, note
  for i, line in ipairs(lines) do
    local mark = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if fence then
      doc.code[i] = doc.code[i - 1]
      note = nil
      anchor = i
      if mark and vim.startswith(mark, fence) then
        fence = nil
      end
    elseif mark then
      fence, anchor, note = mark, i, nil
      doc.code[i] = i -- Cada bloque se distingue por su primera línea.
    elseif M.note(line) then
      if not note then
        note = { first = i, last = i, anchor = anchor, lines = {} }
        doc.notes[#doc.notes + 1] = note
      end
      note.last = i
      note.lines[#note.lines + 1] = M.note(line)
      doc.is_note[i] = true
    else
      note = nil
      if line:match("%S") then
        anchor = i
      elseif i > 1 and M.note(lines[i + 1] or "") and not lines[i - 1]:match("%S") then
        anchor = i -- Un párrafo que acabas de vaciar conserva su nota.
      end
      local hashes, text = line:match("^(#+)%s+(.-)%s*$")
      if hashes and #hashes <= 6 and text ~= "" then
        doc.headings[#doc.headings + 1] = { line = i, level = #hashes, text = text, prefix = #hashes + 1 }
      end
      local pad, state = line:match("^(%s*)[%-%*%+]%s+%[(.)%]%s")
      if pad then
        doc.bullets[#doc.bullets + 1] = { line = i, col = #pad, state = state }
      elseif line:match("^%s*[%-%*%+]%s+%S") then
        doc.bullets[#doc.bullets + 1] = { line = i, col = #line:match("^%s*") }
      elseif line:match("^>%s") then
        doc.quotes[#doc.quotes + 1] = i
      elseif line:match("^%-%-%-+%s*$") and not (lines[i - 1] or ""):match("%S") then
        doc.rules[i] = true
      elseif line:match("^%s*|") then
        local last = doc.tables[#doc.tables]
        if last and last.last == i - 1 then
          last.last = i
        elseif (lines[i + 1] or ""):match("^%s*|[%s|:%-]+$") and lines[i + 1]:find("-", 1, true) then
          doc.tables[#doc.tables + 1] = { first = i, last = i }
        end
      end
    end
  end
  return doc
end

---Lenguaje escrito tras las comillas, en minúsculas.
function M.language(line)
  return (line:match("^%s*[`~]+%s*{?%.?([%w_+#%-]*)") or ""):lower()
end

---Bloque de código que contiene `row`: { first, last, closed, mark, lang, lines }.
---`last` es la línea que lo cierra, o la última si no está cerrado.
function M.block(lines, row, doc)
  doc = doc or M.parse(lines)
  local first = doc.code[row]
  if not first then
    return nil
  end
  local last = first
  while doc.code[last + 1] == first do
    last = last + 1
  end
  local mark = lines[first]:match("^%s*([`~]+)")
  local closed = last > first and vim.startswith(vim.trim(lines[last]), mark)
  return {
    first = first,
    last = last,
    closed = closed,
    mark = mark,
    lang = M.language(lines[first]),
    lines = vim.list_slice(lines, first + 1, closed and last - 1 or last),
  }
end

---Primera y última línea del párrafo que contiene `at`.
function M.paragraph(lines, at)
  local first, last = at, at
  if not (lines[at] or ""):match("%S") then
    return at, at
  end
  while first > 1 and lines[first - 1]:match("%S") do
    first = first - 1
  end
  while last < #lines and lines[last + 1]:match("%S") do
    last = last + 1
  end
  return first, last
end

---Coloca bloques { row, height } sin que se pisen, bajando los que chocan.
---El bloque `pivot` no se mueve: los de encima suben si le estorban.
function M.stack(blocks, pivot)
  local free = -math.huge
  for i, block in ipairs(blocks) do
    block.row = i == pivot and block.row or math.max(block.row, free)
    free = block.row + block.height + 1
  end
  for i = (pivot or 1) - 1, 1, -1 do
    blocks[i].row = math.min(blocks[i].row, blocks[i + 1].row - blocks[i].height - 1)
  end
  return blocks
end

return M
