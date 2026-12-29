-- Un párrafo y sus notas son una sola cosa, aunque Vim vea líneas sueltas: se
-- copian, borran, pegan, unen, parten y mueven juntos.
local text = require("margen.text")

local api = vim.api
local M = {}

local ns = api.nvim_create_namespace("margen.paragraph")

local function all(buf)
  return api.nvim_buf_get_lines(buf or 0, 0, -1, false)
end

---Última línea de las notas de `row`; es `row` si no tiene. Todo en base 1.
---@param doc? table el resultado de `text.parse(lines)`
function M.last(lines, row, doc)
  -- Un diagrama dibujado también es una sola cosa: su texto está oculto.
  local page = require("margen.page").get()
  local hidden = page and page.hidden or {}
  while hidden[row + 1] do
    row = row + 1
  end
  local following = lines[row + 1]
  if not following or not text.note(following) then
    return row
  end
  doc = doc or text.parse(lines)
  if not doc.is_note[row + 1] then
    return row -- Está dentro de un bloque de código.
  end
  if not doc.is_note[row] then
    local note = vim.iter(doc.notes):find(function(item)
      return item.first == row + 1
    end)
    if not note or note.anchor ~= row then
      return row
    end
  end
  while doc.is_note[row + 1] do
    row = row + 1
  end
  return row
end

---Tras copiar o borrar líneas enteras, sus notas van detrás.
function M.yanked()
  local event = vim.v.event
  if event.regtype ~= "V" or (event.operator ~= "y" and event.operator ~= "d") then
    return
  end
  local buf = api.nvim_get_current_buf()
  local row = vim.fn.line("']")
  local lines = all(buf)
  local last = M.last(lines, row)
  if last == row then
    return
  end
  local notes = vim.list_slice(lines, row + 1, last)
  local whole = vim.list_extend(vim.deepcopy(event.regcontents), notes)
  local name = event.regname ~= "" and event.regname or vim.v.register
  if name:match("%u") then
    vim.fn.setreg(name, notes, "V") -- Una mayúscula añade a lo que ya hay.
  else
    local numbered = event.operator == "d" and vim.deep_equal(vim.fn.getreg("1", 1, true), event.regcontents)
    vim.fn.setreg(name, whole, "V")
    if numbered and name ~= "1" then
      vim.fn.setreg("1", whole, "V")
      vim.fn.setreg(name, whole, "V")
    end
  end
  if event.operator == "y" then
    return
  end
  -- Aquí el texto aún no se puede tocar: las notas se marcan y se borran luego.
  local before = vim.fn.undotree(buf).seq_cur
  local mark = api.nvim_buf_set_extmark(buf, ns, row, 0, { right_gravity = false })
  vim.schedule(function()
    if not api.nvim_buf_is_valid(buf) then
      return
    end
    local at = api.nvim_buf_get_extmark_by_id(buf, ns, mark, {})[1]
    api.nvim_buf_del_extmark(buf, ns, mark)
    if
      not at
      or vim.fn.undotree(buf).seq_cur <= before
      or not vim.deep_equal(api.nvim_buf_get_lines(buf, at, at + #notes, false), notes)
    then
      return
    end
    api.nvim_buf_call(buf, function()
      -- Un solo `u` devuelve el párrafo con sus notas.
      pcall(vim.cmd, "undojoin")
      api.nvim_buf_set_lines(buf, at, at + #notes, false, {})
    end)
  end)
end

---`p` de líneas enteras: detrás de las notas, no entre ellas y su párrafo.
function M.put()
  local register, count = vim.v.register, vim.v.count1
  if vim.fn.getregtype(register) == "V" then
    local row = vim.fn.line(".")
    local last = M.last(all(), row)
    if last > row then
      api.nvim_win_set_cursor(0, { last, 0 })
    end
  end
  vim.cmd.normal({ ('%d"%sp'):format(count, register), bang = true })
end

---`J`: une el texto y junta las notas debajo.
function M.join(command, first, count)
  local lines = all()
  local doc = text.parse(lines)
  local body, notes, row = {}, {}, first
  while row <= #lines and (#body < count or doc.is_note[row]) do
    table.insert(doc.is_note[row] and notes or body, lines[row])
    row = row + 1
  end
  if #body < 2 then
    return
  end
  if #notes > 0 then
    local whole = vim.list_extend(vim.deepcopy(body), notes)
    api.nvim_buf_set_lines(0, first - 1, row - 1, false, whole)
  end
  api.nvim_win_set_cursor(0, { first, 0 })
  vim.cmd.normal({ #body .. command, bang = true })
end

---`J` en modo visual: cuenta las líneas de texto, no las notas ocultas.
function M.join_visual(command)
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  first, last = math.min(first, last), math.max(first, last)
  vim.cmd.normal({ vim.keycode("<Esc>"), bang = true })
  local doc, count = text.parse(all()), 0
  for row = first, last do
    count = count + (doc.is_note[row] and 0 or 1)
  end
  M.join(command, first, math.max(2, count))
end

---Parte el párrafo en el cursor. Las notas se quedan con la primera parte.
---@param prefix string lo que empieza la línea nueva
---@return boolean false si la línea no tiene notas
function M.split(prefix)
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local lines = all()
  local last = M.last(lines, row)
  if last == row then
    return false
  end
  local line = lines[row]
  prefix = line:match("^%s*") .. prefix
  api.nvim_buf_set_lines(0, last, last, false, { prefix .. line:sub(col + 1):gsub("^%s+", "") })
  if col < #line then
    api.nvim_buf_set_lines(0, row - 1, row, false, { line:sub(1, col) })
  end
  api.nvim_win_set_cursor(0, { last + 1, #prefix })
  return true
end

---Intercambia el párrafo (o el punto de una lista) con el de arriba o abajo.
function M.move(step)
  local lines = all()
  local doc = text.parse(lines)
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local function blank(at)
    return not lines[at]:match("%S")
  end
  if blank(row) or doc.is_note[row] then
    return
  end
  local first, last = row, M.last(lines, row, doc)
  local other_first, other_last
  if step > 0 then
    other_first = last + 1
    while lines[other_first] and blank(other_first) do
      other_first = other_first + 1
    end
    if not lines[other_first] then
      return
    end
    other_last = M.last(lines, other_first, doc)
  else
    other_last = first - 1
    while other_last > 0 and blank(other_last) do
      other_last = other_last - 1
    end
    if other_last < 1 then
      return
    end
    other_first = other_last
    local page = require("margen.page").get()
    local hidden = page and page.hidden or {}
    while other_first > 1 and (doc.is_note[other_first] or hidden[other_first]) do
      other_first = other_first - 1
    end
  end
  local a_first, a_last = math.min(first, other_first), math.min(last, other_last)
  local b_first, b_last = math.max(first, other_first), math.max(last, other_last)
  local out = vim.list_slice(lines, b_first, b_last)
  vim.list_extend(out, lines, a_last + 1, b_first - 1)
  vim.list_extend(out, lines, a_first, a_last)
  api.nvim_buf_set_lines(0, a_first - 1, b_last, false, out)
  local target = step > 0 and b_last - (last - first) or a_first
  api.nvim_win_set_cursor(0, { target, col })
end

return M
