-- Tablas: se dibujan alineadas, con el texto partido dentro de su celda si no
-- cabe, y se escriben con Tab y Enter. El archivo también queda alineado.
local markdown = require("margen.markdown")
local text = require("margen.text")

local api = vim.api
local M = {}

local MIN = 6 -- Ancho por debajo del cual una celda ya no se lee.

---Celdas tal como están escritas: `\|` sigue siendo `\|`.
local function split(line)
  local cells = {}
  line = vim.trim(line):gsub("^|", ""):gsub("\\|", "\1"):gsub("|$", "")
  for _, cell in ipairs(vim.split(line, "|", { plain = true })) do
    cells[#cells + 1] = (vim.trim(cell):gsub("\1", "\\|"))
  end
  return cells
end

local function join(cells)
  return "| " .. table.concat(cells, " | ") .. " |"
end

---Alineación de cada columna: "left", "right" o "center".
local function alignment(line)
  return vim.tbl_map(function(cell)
    local left, right = cell:match("^:") ~= nil, cell:match(":$") ~= nil
    return right and (left and "center" or "right") or "left"
  end, split(line))
end

local function pad(size, used, side)
  local free = math.max(0, size - used)
  local left = side == "right" and free or side == "center" and math.floor(free / 2) or 0
  return (" "):rep(left), (" "):rep(free - left)
end

---Reparte el ancho: las columnas estrechas quedan enteras y las demás ceden.
local function fit(widths, room)
  local total = 0
  for _, size in ipairs(widths) do
    total = total + size
  end
  if total <= room then
    return widths
  end
  local out, open, left = {}, #widths, room
  local order = {}
  for column in ipairs(widths) do
    order[column] = column
  end
  table.sort(order, function(a, b)
    return widths[a] < widths[b] or widths[a] == widths[b] and a < b
  end)
  for _, column in ipairs(order) do
    out[column] = math.min(widths[column], math.floor(left / open))
    if out[column] < math.min(MIN, widths[column]) then
      return nil
    end
    left, open = left - out[column], open - 1
  end
  return out
end

---Trozos { texto, grupo } de una línea ya partida por `markdown.wrap`.
local function pieces(line)
  local out, at = {}, 0
  local body = line.text:gsub("%s+$", "")
  for _, hl in ipairs(line.hls) do
    local first, last = hl[1], math.min(hl[2], #body)
    if last > first then
      if first > at then
        out[#out + 1] = { body:sub(at + 1, first) }
      end
      out[#out + 1] = { body:sub(first + 1, last), hl[3] }
      at = last
    end
  end
  if #body > at then
    out[#out + 1] = { body:sub(at + 1) }
  end
  return out, markdown.width(body)
end

---Lo que se dibuja por cada línea del archivo: una lista de filas de pantalla,
---y cada fila una lista de trozos. Es nil si no cabe de ninguna forma.
function M.render(lines, width)
  local sides = alignment(lines[2])
  local rows, widths = {}, {}
  for i, line in ipairs(lines) do
    rows[i] = i == 2 and {}
      or vim.tbl_map(function(cell)
        return markdown.inline(cell, i == 1 and "MargenBold" or nil)
      end, markdown.split_cells(line))
    for column, cell in ipairs(rows[i]) do
      local size = 0
      for _, chunk in ipairs(cell) do
        size = size + markdown.width(chunk[1])
      end
      widths[column] = math.max(widths[column] or 1, size)
    end
  end
  local count = #widths
  -- La misma forma que al escribirla: ` celda │ celda `, para que no salte.
  local sizes = count > 0 and fit(widths, width - 3 * count - 1)
  if not sizes then
    return nil
  end
  local tall = false
  local out = {}
  for i, row in ipairs(rows) do
    if i == 2 then
      local parts = {}
      for column, size in ipairs(sizes) do
        parts[column] = ("─"):rep(size + 2)
      end
      out[i] = { { { " " }, { table.concat(parts, "┼"), "MargenTable" } } }
    else
      local cells, height = {}, 1
      for column, size in ipairs(sizes) do
        cells[column] = markdown.wrap(row[column] or {}, size)
        height = math.max(height, #cells[column])
      end
      tall = tall or height > 1
      out[i] = {}
      for at = 1, height do
        local line = { { "  " } }
        for column, size in ipairs(sizes) do
          if column > 1 then
            line[#line + 1] = { " │ ", "MargenTable" }
          end
          local body, used = {}, 0
          if cells[column][at] then
            body, used = pieces(cells[column][at])
          end
          local before, after = pad(size, used, sides[column])
          if before ~= "" then
            line[#line + 1] = { before }
          end
          vim.list_extend(line, body)
          if after ~= "" then
            line[#line + 1] = { after }
          end
        end
        out[i][at] = line
      end
    end
  end
  -- Con celdas de varias líneas, un poco de aire separa las filas.
  if tall then
    for i = 3, #out - 1 do
      local line = { { "  " } }
      for column, size in ipairs(sizes) do
        if column > 1 then
          line[#line + 1] = { " │ ", "MargenTable" }
        end
        line[#line + 1] = { (" "):rep(size) }
      end
      table.insert(out[i], line)
    end
  end
  return out
end

---Alinea el texto de la tabla. Si no cabe en `width`, la deja compacta.
function M.format(lines, width)
  local indent = lines[1]:match("^%s*")
  local rows, widths = {}, {}
  local columns = 0
  for i, line in ipairs(lines) do
    rows[i] = split(line)
    if i ~= 2 then
      columns = math.max(columns, #rows[i])
      for column, cell in ipairs(rows[i]) do
        widths[column] = math.max(widths[column] or 3, markdown.width(cell))
      end
    end
  end
  columns = math.max(columns, #rows[2])
  local total = 3 * columns + 1
  for column = 1, columns do
    widths[column] = widths[column] or 3
    total = total + widths[column]
  end
  local sides = alignment(lines[2])
  local wide = total + #indent > width
  local out = {}
  for i, row in ipairs(rows) do
    local cells = {}
    for column = 1, columns do
      local size = wide and 3 or widths[column]
      if i == 2 then
        local mark = row[column] or "---"
        local left, right = mark:match("^:") or "", mark:match(":$") or ""
        cells[column] = left .. ("-"):rep(size - #left - #right) .. right
      else
        local cell = row[column] or ""
        local before, after = "", ""
        if not wide then
          before, after = pad(size, markdown.width(cell), sides[column])
        end
        cells[column] = before .. cell .. after
      end
    end
    out[i] = indent .. join(cells)
  end
  return out
end

---Tabla que contiene `row`: { first, last }, o nil.
function M.at(lines, row, doc)
  if not (lines[row] or ""):match("^%s*|") then
    return nil
  end
  for _, item in ipairs((doc or text.parse(lines)).tables) do
    if row >= item.first and row <= item.last then
      return item
    end
  end
end

local function all()
  return api.nvim_buf_get_lines(0, 0, -1, false)
end

---Posición, en bytes, de cada celda de una línea: { first, last } sin espacios.
local function spans(line)
  local out, from = {}, line:find("|", 1, true) + 1
  local at = from
  while at <= #line do
    local ch = line:sub(at, at)
    if ch == "\\" then
      at = at + 1
    elseif ch == "|" then
      local cell = line:sub(from, at - 1)
      local lead = cell:match("%S") and #cell:match("^%s*") or math.min(1, #cell)
      local body = vim.trim(cell)
      out[#out + 1] = { first = from + lead - 1, last = from + lead - 1 + #body, stop = at }
      from = at + 1
    end
    at = at + 1
  end
  if vim.trim(line:sub(from)) ~= "" then
    local lead = #line:sub(from):match("^%s*")
    out[#out + 1] = { first = from + lead - 1, last = #line, stop = #line + 1 }
  end
  return out
end

---Columna de la tabla donde está el cursor.
local function column_at(line, col)
  local cells = spans(line)
  for i, cell in ipairs(cells) do
    if col < cell.stop then
      return i, cells
    end
  end
  return math.max(1, #cells), cells
end

local function width()
  local page = require("margen.page").get()
  return page and api.nvim_win_get_width(page.win) or 80
end

local function replace(item, lines)
  if not vim.deep_equal(api.nvim_buf_get_lines(0, item.first - 1, item.last, false), lines) then
    api.nvim_buf_set_lines(0, item.first - 1, item.last, false, lines)
  end
end

---Cursor al final de lo escrito en una celda.
local function go(row, column)
  local cells = spans(vim.fn.getline(row))
  local cell = cells[math.min(column, #cells)]
  api.nvim_win_set_cursor(0, { row, cell and cell.last or 0 })
end

---Alinea la tabla del cursor, que se queda en su celda.
function M.tidy()
  local lines = all()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local item = M.at(lines, row)
  if not item or item.last == item.first then
    return
  end
  local column, cells = column_at(lines[row], col)
  local offset = cells[column] and math.max(0, col - cells[column].first) or 0
  local fresh = M.format(vim.list_slice(lines, item.first, item.last), width())
  if vim.deep_equal(fresh, vim.list_slice(lines, item.first, item.last)) then
    return
  end
  pcall(vim.cmd, "undojoin")
  replace(item, fresh)
  local now = spans(fresh[row - item.first + 1])[column]
  if now then
    local line = fresh[row - item.first + 1]
    api.nvim_win_set_cursor(0, { row, math.min(now.first + offset, math.max(now.last, now.first), #line) })
  end
end

---La primera línea de una tabla nueva, `| a | b |`, todavía sin separador.
local function is_header(lines, row)
  local line = lines[row]
  return line:match("^%s*|.*[^%s|].*|%s*$") ~= nil and not line:match("\\|%s*$")
end

local function empty_row(columns, indent)
  local cells = {}
  for column = 1, columns do
    cells[column] = "   "
  end
  return indent .. join(cells)
end

---Tab: celda siguiente o anterior. Pasada la última, fila nueva.
---@return boolean false si el cursor no está en una tabla
function M.tab(step)
  local lines = all()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local item = M.at(lines, row)
  if not item then
    return false
  end
  local column, cells = column_at(lines[row], col)
  local count = #split(lines[item.first])
  M.tidy()
  local target = column + step
  if target > math.max(count, #cells) then
    row, target = row + 1, 1
  elseif target < 1 then
    row, target = row - 1, count
  end
  if row == item.first + 1 then
    row = row + step -- El separador no se escribe.
  end
  if row < item.first then
    return true
  end
  if row > item.last then
    api.nvim_buf_set_lines(0, item.last, item.last, false, { empty_row(count, lines[item.first]:match("^%s*")) })
    M.tidy_at(item.first, item.last + 1)
  end
  go(row, target)
  return true
end

function M.tidy_at(first, last)
  local lines = api.nvim_buf_get_lines(0, first - 1, last, false)
  replace({ first = first, last = last }, M.format(lines, width()))
end

---Enter: fila nueva. En una vacía, termina la tabla.
---@return boolean false si el cursor no está en una tabla
function M.enter()
  local lines = all()
  local row = vim.fn.line(".")
  local item = M.at(lines, row)
  if not item then
    local doc = text.parse(lines)
    if doc.code[row] or doc.is_note[row] or not is_header(lines, row) then
      return false
    end
    local count, indent = #split(lines[row]), lines[row]:match("^%s*")
    local rule = indent .. join(vim.fn["repeat"]({ "---" }, count))
    api.nvim_buf_set_lines(0, row, row, false, { rule, empty_row(count, indent) })
    M.tidy_at(row, row + 2)
    go(row + 2, 1)
    return true
  end
  local count, indent = #split(lines[item.first]), lines[item.first]:match("^%s*")
  if row == item.last and row > item.first + 1 and not lines[row]:match("[^%s|]") then
    -- La fila vacía sobra: se sigue escribiendo debajo de la tabla.
    local out = { "", "" }
    if (lines[row + 1] or ""):match("%S") then
      out[3] = ""
    end
    api.nvim_buf_set_lines(0, row - 1, row, false, out)
    api.nvim_win_set_cursor(0, { row + 1, 0 })
    return true
  end
  local at = math.max(row, item.first + 1)
  api.nvim_buf_set_lines(0, at, at, false, { empty_row(count, indent) })
  M.tidy_at(item.first, item.last + 1)
  go(at + 1, 1)
  return true
end

---Líneas de una tabla vacía.
function M.new(columns, rows)
  local function row(value)
    return join(vim.fn["repeat"]({ value }, columns))
  end
  local names = {}
  for column = 1, columns do
    names[column] = "Columna " .. column
  end
  local lines = { join(names), row("---") }
  for _ = 1, rows do
    lines[#lines + 1] = row("")
  end
  return M.format(lines, math.huge)
end

---`:Margen tabla 3x4`: tres columnas y cuatro filas, bajo el párrafo.
function M.insert(size)
  local columns, rows = vim.trim(size):match("^(%d+)%s*[xX×]%s*(%d+)$")
  local valid = columns ~= nil or vim.trim(size) == ""
  columns, rows = tonumber(columns or 2), tonumber(rows or 2)
  if not valid or columns < 1 or columns > 12 or rows < 1 or rows > 100 then
    return vim.notify("margen: escribe columnas por filas, como :Margen tabla 3x4")
  end
  local lines, row = all(), vim.fn.line(".")
  local fresh = M.new(columns, rows)
  if lines[row]:match("%S") then
    local last = require("margen.paragraph").last(lines, row)
    while (lines[last + 1] or ""):match("%S") do
      last = last + 1
    end
    table.insert(fresh, 1, "")
    if lines[last + 1] then
      fresh[#fresh + 1] = ""
    end
    -- La línea en blanco que ya seguía hace de separación.
    local swallow = lines[last + 1] and 1 or 0
    api.nvim_buf_set_lines(0, last, last + swallow, false, fresh)
    row = last + 2
  else
    if (lines[row - 1] or ""):match("%S") then
      table.insert(fresh, 1, "")
      row = row + 1
    end
    if (lines[vim.fn.line(".") + 1] or ""):match("%S") then
      fresh[#fresh + 1] = ""
    end
    api.nvim_buf_set_lines(0, vim.fn.line(".") - 1, vim.fn.line("."), false, fresh)
  end
  go(row, 1)
end

---Añade, borra o mueve la columna del cursor.
function M.column(action)
  local lines = all()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local item = M.at(lines, row)
  if not item then
    return vim.notify("margen: pon el cursor en una tabla")
  end
  local column = column_at(lines[row], col)
  local count = #split(lines[item.first])
  local target = ({
    nueva = column + 1,
    borrar = math.min(column, count - 1),
    izquierda = column - 1,
    derecha = column + 1,
  })[action]
  if not target then
    return vim.notify("margen: usa :Margen columna nueva, borrar, izquierda o derecha")
  end
  if action == "borrar" and count == 1 then
    return vim.notify("margen: es la única columna; borra la tabla con dap")
  end
  if (action == "izquierda" or action == "derecha") and (target < 1 or target > count) then
    return
  end
  local out = {}
  for i = item.first, item.last do
    local cells = split(lines[i])
    while #cells < count do
      cells[#cells + 1] = i == item.first + 1 and "---" or ""
    end
    if action == "nueva" then
      table.insert(cells, target, i == item.first + 1 and "---" or "")
    else
      local cell = table.remove(cells, column)
      if action ~= "borrar" then
        table.insert(cells, target, cell)
      end
    end
    out[#out + 1] = lines[i]:match("^%s*") .. join(cells)
  end
  replace(item, M.format(out, width()))
  go(row, target)
end

return M
