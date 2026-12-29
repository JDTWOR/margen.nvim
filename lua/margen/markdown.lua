-- Convierte el markdown de una tarjeta en líneas ya dibujadas con un ancho fijo.
local M = {}

local fn = vim.fn

-- `strdisplaywidth()` no sirve: mide según el `linebreak` de la ventana actual.
function M.width(text)
  if not text:find("[\128-\255]") then
    return #text
  end
  return vim.api.nvim_strwidth(text)
end

---Quita tabuladores y caracteres de control, que ocupan más de una celda.
function M.clean(text)
  return (text:gsub("\t", "  "):gsub("%c", "·"))
end

local function chars(text)
  if not text:find("[\128-\255]") then
    return vim.split(text, "")
  end
  return fn.split(text, "\\zs")
end

---Corta a `width` columnas y rellena con espacios.
function M.fit(text, width)
  local w = M.width(text)
  if w > width then
    local out, used = {}, 0
    for _, ch in ipairs(chars(text)) do
      local cw = M.width(ch)
      if used + cw > width - 1 then
        break
      end
      out[#out + 1], used = ch, used + cw
    end
    text = table.concat(out) .. (width > 0 and "…" or "")
    w = used + (width > 0 and 1 or 0)
  end
  return text .. (" "):rep(width - w)
end

function M.link_parts(raw)
  local target, alias = raw:match("^(.-)|(.*)$")
  return vim.trim(target or raw), alias
end

local function is_word(ch)
  return ch ~= "" and ch:match("[%w\128-\255]") ~= nil
end

---Divide una línea en trozos { texto, grupo }.
function M.inline(text, base)
  local out, plain = {}, {}
  local function flush()
    if #plain > 0 then
      out[#out + 1] = { table.concat(plain), base }
      plain = {}
    end
  end
  local function push(chunk, group)
    flush()
    out[#out + 1] = { chunk, group }
  end
  local function nested(inner, group)
    flush()
    vim.list_extend(out, M.inline(inner, group))
  end

  local i = 1
  while i <= #text do
    local rest = text:sub(i)
    local prev = i > 1 and text:sub(i - 1, i - 1) or ""
    local ch = rest:sub(1, 1)
    local a, b
    if ch == "\\" and rest:match("^\\%p") then
      plain[#plain + 1] = rest:sub(2, 2)
      i = i + 2
      goto continue
    elseif ch == "`" then
      local ticks = rest:match("^`+")
      local close = rest:find(ticks, #ticks + 1, true)
      if close then
        push(rest:sub(#ticks + 1, close - 1), "MargenInlineCode")
        i = i + close + #ticks - 1
        goto continue
      end
    elseif ch == "!" or ch == "[" then
      a = rest:match("^!?%[%[(.-)%]%]")
      if a then
        local target, alias = M.link_parts(a)
        push(alias or target:gsub("^#", ""), "MargenLink")
        i = i + #rest:match("^!?%[%[.-%]%]")
        goto continue
      end
      a, b = rest:match("^!?%[([^%]]*)%]%(([^%)]*)%)")
      if a then
        push(a ~= "" and a or b, "MargenLink")
        i = i + #rest:match("^!?%[[^%]]*%]%([^%)]*%)")
        goto continue
      end
    elseif ch == "h" and not is_word(prev) then
      a = rest:match("^https?://[^%s<>]+")
      if a then
        push(a, "MargenLink")
        i = i + #a
        goto continue
      end
    elseif ch == "*" then
      a = rest:match("^%*%*(%S.-)%*%*")
      if a then
        nested(a, "MargenBold")
        i = i + #a + 4
        goto continue
      end
      a = rest:match("^%*([^%s%*][^%*]*)%*")
      if a then
        nested(a, "MargenItalic")
        i = i + #a + 2
        goto continue
      end
    elseif ch == "_" and not is_word(prev) then
      a = rest:match("^_([^%s_][^_]*)_")
      if a and not is_word(rest:sub(#a + 3, #a + 3)) then
        nested(a, "MargenItalic")
        i = i + #a + 2
        goto continue
      end
    elseif ch == "~" or ch == "=" then
      a = rest:match("^~~(.-)~~")
      b = rest:match("^==(%S.-)==")
      if a or b then
        nested(a or b, a and "MargenStrike" or "MargenMark")
        i = i + #(a or b) + 4
        goto continue
      end
    elseif ch == "#" and (prev == "" or prev:match("[%s%(]")) then
      a = rest:match("^#[%w_/%-\128-\255]+")
      if a and not a:match("^#%d+$") then
        push(a, "MargenTag")
        i = i + #a
        goto continue
      end
    end
    plain[#plain + 1] = ch
    i = i + 1
    ::continue::
  end
  flush()
  return out
end

-- Une trozos en una línea { text, hls } de ancho exacto.
local function build(chunks, width)
  local parts, hls, bytes, used = {}, {}, 0, 0
  for _, chunk in ipairs(chunks) do
    local text, group = chunk[1], chunk[2]
    if text ~= "" then
      parts[#parts + 1] = text
      if group then
        hls[#hls + 1] = { bytes, bytes + #text, group }
      end
      bytes = bytes + #text
      used = used + M.width(text)
    end
  end
  parts[#parts + 1] = (" "):rep(width - used)
  return { text = table.concat(parts), hls = hls }
end

---Parte los trozos por palabras. `first` y `rest` son prefijos { texto, grupo }.
function M.wrap(chunks, width, first, rest)
  first, rest = first or { "" }, rest or { "" }
  local lines = {}
  local current, used, space = {}, 0, nil
  local prefix = first
  local room = math.max(1, width - M.width(prefix[1]))

  local function emit(count)
    local pieces, group, buffer = { prefix }, nil, {}
    for i = 1, count do
      local cell = current[i]
      if cell.group ~= group and #buffer > 0 then
        pieces[#pieces + 1] = { table.concat(buffer), group }
        buffer = {}
      end
      group = cell.group
      buffer[#buffer + 1] = cell.text
    end
    pieces[#pieces + 1] = { table.concat(buffer), group }
    lines[#lines + 1] = build(pieces, width)
    prefix = rest
    room = math.max(1, width - M.width(prefix[1]))
  end

  for _, chunk in ipairs(chunks) do
    for _, ch in ipairs(chars(chunk[1])) do
      local w = M.width(ch)
      if used + w > room and #current > 0 then
        local cut = space or #current
        emit(space and space - 1 or cut)
        local left = {}
        for i = cut + 1, #current do
          left[#left + 1] = current[i]
        end
        current, used, space = left, 0, nil
        for i, cell in ipairs(current) do
          used = used + cell.w
          space = cell.text == " " and i or space
        end
      end
      if not (ch == " " and #current == 0 and #lines > 0) then
        current[#current + 1] = { text = ch, w = w, group = chunk[2] }
        used = used + w
        if ch == " " then
          space = #current
        end
      end
    end
  end
  emit(#current)
  return lines
end

-- Colorea un bloque de código con tree-sitter, si está el parser.
local function code_highlights(code, lang)
  local by_line = {}
  if lang == "" or #code == 0 then
    return by_line
  end
  local source = table.concat(code, "\n") .. "\n"
  local name = vim.treesitter.language.get_lang(lang) or lang
  local ok, parser = pcall(vim.treesitter.get_string_parser, source, name)
  if not ok or not parser then
    return by_line
  end
  local ok_query, query = pcall(vim.treesitter.query.get, name, "highlights")
  local tree = ok_query and query and parser:parse()[1]
  if not tree then
    return by_line
  end
  for id, node in query:iter_captures(tree:root(), source) do
    local capture = query.captures[id]
    if not capture:match("^_") and capture ~= "spell" and capture ~= "nospell" then
      local sr, sc, er, ec = node:range()
      for row = sr, math.min(er, #code - 1) do
        local from, to = row == sr and sc or 0, row == er and ec or #code[row + 1]
        if to > from then
          by_line[row + 1] = by_line[row + 1] or {}
          table.insert(by_line[row + 1], { from, to, "@" .. capture .. "." .. name })
        end
      end
    end
  end
  return by_line
end

local function split_cells(line)
  local cells = {}
  line = vim.trim(line):gsub("^|", ""):gsub("|$", "")
  -- `\|` es una barra literal dentro de la celda.
  for _, cell in ipairs(vim.split(line:gsub("\\|", "\1"), "|", { plain = true })) do
    cells[#cells + 1] = (vim.trim(cell):gsub("\1", "|"))
  end
  return cells
end

M.split_cells = split_cells

local function chunks_width(chunks)
  local total = 0
  for _, chunk in ipairs(chunks) do
    total = total + M.width(chunk[1])
  end
  return total
end

local function render_table(rows, width)
  local cells, sizes = {}, {}
  for r, line in ipairs(rows) do
    if r ~= 2 then
      local row = {}
      for c, cell in ipairs(split_cells(line)) do
        row[c] = M.inline(cell, r == 1 and "MargenBold" or nil)
        sizes[c] = math.max(sizes[c] or 1, chunks_width(row[c]))
      end
      cells[#cells + 1] = row
    end
  end
  local available = width - (#sizes - 1) * 3
  if available < #sizes * 3 then
    return nil
  end
  local function total()
    local sum = 0
    for _, size in ipairs(sizes) do
      sum = sum + size
    end
    return sum
  end
  while total() > available do
    local widest = 1
    for c, size in ipairs(sizes) do
      widest = size > sizes[widest] and c or widest
    end
    sizes[widest] = sizes[widest] - 1
  end
  local out = {}
  for r, row in ipairs(cells) do
    local pieces = {}
    for c, size in ipairs(sizes) do
      if c > 1 then
        pieces[#pieces + 1] = { " │ ", "MargenTable" }
      end
      local cell = row[c] or {}
      local w = chunks_width(cell)
      if w > size then
        local text = table.concat(vim.tbl_map(function(chunk)
          return chunk[1]
        end, cell))
        pieces[#pieces + 1] = { M.fit(text, size), cell[1][2] }
      else
        vim.list_extend(pieces, cell)
        pieces[#pieces + 1] = { (" "):rep(size - w) }
      end
    end
    out[#out + 1] = build(pieces, width)
    if r == 1 then
      local rule = vim.tbl_map(function(size)
        return ("─"):rep(size)
      end, sizes)
      out[#out + 1] = build({ { table.concat(rule, "─┼─"), "MargenTable" } }, width)
    end
  end
  return out
end

---Una tabla alineada con una línea dibujada por cada línea del archivo, o nil
---si no cabe. Cada línea es una lista de trozos { texto, grupo }.
function M.align_table(lines, width)
  local rows, widths = {}, {}
  for i, line in ipairs(lines) do
    rows[i] = i == 2 and {}
      or vim.tbl_map(function(cell)
        return M.inline(cell, i == 1 and "MargenBold" or nil)
      end, split_cells(line))
    for column, cell in ipairs(rows[i]) do
      widths[column] = math.max(widths[column] or 1, chunks_width(cell))
    end
  end
  local total = 3 * (#widths - 1)
  for _, size in ipairs(widths) do
    total = total + size
  end
  if #widths == 0 or total > width then
    return nil
  end
  local out = {}
  for i, row in ipairs(rows) do
    local line = {}
    for column, size in ipairs(widths) do
      if i == 2 then
        line[#line + 1] = { (column > 1 and "─┼─" or "") .. ("─"):rep(size), "MargenTable" }
      else
        if column > 1 then
          line[#line + 1] = { " │ ", "MargenTable" }
        end
        local cell = row[column] or {}
        vim.list_extend(line, cell)
        line[#line + 1] = { (" "):rep(size - chunks_width(cell)) }
      end
    end
    out[i] = vim.tbl_map(function(chunk)
      return chunk[2] and chunk or { chunk[1] }
    end, line)
  end
  return out
end

---Destino si la línea es solo una imagen: `![[a.png]]` o `![](a.png)`.
function M.image_target(line)
  local target = line:match("^%s*!%[%[([^%]]+)%]%]%s*$")
  if target then
    return (M.link_parts(target))
  end
  target = line:match("^%s*!%[[^%]]*%]%((.-)%)%s*$")
  return target and vim.uri_decode((target:gsub("^<(.*)>$", "%1"))) or nil
end

---@param body string[]
---@param width integer
---@param image? fun(target: string, width: integer): table? { path, cols, rows }
---@return { lines: table[], images: table[] }
function M.render(body, width, image)
  local lines, images = {}, {}
  body = vim.tbl_map(M.clean, body)
  local function add(list)
    vim.list_extend(lines, list)
  end
  local i = 1
  while i <= #body do
    local line = body[i]
    local indent, fence, info = line:match("^(%s*)([`~][`~][`~]+)%s*([^%s`]*)")
    local hashes, heading = line:match("^(#+)%s+(.-)%s*#*$")
    local target = M.image_target(line)
    local picture = target and image and image(target, width)

    if fence then
      local code, j = {}, i + 1
      while body[j] and not vim.startswith(vim.trim(body[j]), fence) do
        code[#code + 1] = (body[j]:gsub("^" .. indent, "", 1))
        j = j + 1
      end
      local marks = code_highlights(code, info:lower())
      for n, text in ipairs(code) do
        local fitted = " " .. M.fit(text, width - 1)
        local hls = { { 0, #fitted, "MargenCode" } }
        local limit = M.width(text) > width - 1 and #fitted - #"…" or #text + 1
        for _, mark in ipairs(marks[n] or {}) do
          if mark[1] + 1 < limit then
            hls[#hls + 1] = { mark[1] + 1, math.min(mark[2] + 1, limit), mark[3] }
          end
        end
        lines[#lines + 1] = { text = fitted, hls = hls }
      end
      i = j
    elseif picture then
      images[#images + 1] = { line = #lines, path = picture.path, cols = picture.cols, rows = picture.rows }
      for _ = 1, picture.rows do
        lines[#lines + 1] = { text = (" "):rep(width), hls = {} }
      end
    elseif hashes and #hashes <= 6 then
      add(M.wrap(M.inline(heading, "MargenHeading"), width))
      if #hashes == 1 then
        lines[#lines + 1] = build({ { ("─"):rep(width), "MargenBorder" } }, width)
      end
    elseif line:match("^%s*%-%-%-+%s*$") or line:match("^%s*%*%*%*+%s*$") then
      lines[#lines + 1] = build({ { ("─"):rep(width), "MargenBorder" } }, width)
    elseif line:match("^%s*>") then
      local text = line:gsub("^%s*>%s?", "")
      local kind, title = text:match("^%[!(%w+)%][+-]?%s*(.*)$")
      local bar = { "▎ ", kind and "MargenCallout" or "MargenQuote" }
      if kind then
        add(
          M.wrap(
            { { title ~= "" and title or kind:sub(1, 1):upper() .. kind:sub(2):lower(), "MargenCallout" } },
            width,
            bar,
            bar
          )
        )
      else
        add(M.wrap(M.inline(text), width, bar, bar))
      end
    elseif line:match("^%s*|") and (body[i + 1] or ""):match("^%s*|?[%s:|%-]*%-[%s:|%-]*$") then
      local rows, j = {}, i
      while body[j] and body[j]:match("^%s*|") do
        rows[#rows + 1] = body[j]
        j = j + 1
      end
      local rendered = render_table(rows, width)
      if rendered then
        add(rendered)
      else
        for _, row in ipairs(rows) do
          add(M.wrap({ { row } }, width))
        end
      end
      i = j - 1
    else
      local pad, bullet, text = line:match("^(%s*)([%-%*%+])%s+(.*)$")
      local number
      if not bullet then
        pad, number, text = line:match("^(%s*)(%d+[%.%)])%s+(.*)$")
      end
      if bullet or number then
        local mark, content = text:match("^%[(.)%]%s*(.*)$")
        local icon, group, base = number and number .. " " or "• ", "MargenBullet", nil
        if mark then
          local done = mark:lower() == "x"
          icon, group = done and "✓ " or "☐ ", done and "MargenDone" or "MargenTodo"
          base, text = done and "MargenDoneText" or nil, content
        end
        pad = pad:sub(1, math.max(0, width - 12))
        add(M.wrap(M.inline(text, base), width, { pad .. icon, group }, { pad .. (" "):rep(M.width(icon)) }))
      else
        add(M.wrap(M.inline(line), width))
      end
    end
    i = i + 1
  end
  return { lines = lines, images = images }
end

return M
