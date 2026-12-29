-- Listas: Enter continúa la lista, o la termina si el punto está vacío. Tab y
-- S-Tab cambian el nivel del punto.
local paragraph = require("margen.paragraph")
local tables = require("margen.table")

local api = vim.api
local M = {}

local STEP = 2

---Lo que empieza el punto siguiente, o nil si la línea no es de lista.
---@return string? prefix sin la sangría
---@return boolean? empty el punto no tiene texto
function M.next(line)
  local mark, rest = line:match("^%s*([%-%*%+]%s+)(.*)$")
  if mark then
    local after = rest:match("^%[.%]%s+(.*)$") or rest:match("^%[.%]$") and ""
    return mark .. (after and "[ ] " or ""), (after or rest) == ""
  end
  local number, sep, body = line:match("^%s*(%d+)([.)]%s+)(.*)$")
  if number then
    return (tonumber(number) + 1) .. sep, body == ""
  end
end

---Marca o desmarca una tarea. Devuelve nil si la línea no lo es.
function M.toggle(line)
  local before, state, after = line:match("^(%s*[%-%*%+]%s+%[)(.)(%].*)$")
  return before and before .. (state == " " and "x" or " ") .. after or nil
end

---Número que toca en `row` con esa sangría, según el punto anterior del nivel.
local function number_at(row, indent)
  for at = row - 1, 1, -1 do
    local line = vim.fn.getline(at)
    if not require("margen.text").note(line) then
      local width = #line:match("^%s*")
      if not line:match("%S") or width < indent then
        return 1
      elseif width == indent then
        local number = line:match("^%s*(%d+)[.)]%s")
        return number and tonumber(number) + 1 or 1
      end
    end
  end
  return 1
end

---Cambia el nivel del punto actual. Devuelve false si no es de lista.
function M.indent(step)
  local line = api.nvim_get_current_line()
  if not M.next(line) then
    return false
  end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local space, rest = line:match("^(%s*)(.*)$")
  local indent = math.max(0, #space + step * STEP)
  if indent ~= #space then
    rest = rest:gsub("^%d+", function()
      return tostring(number_at(row, indent))
    end)
    local changed = (" "):rep(indent) .. rest
    api.nvim_set_current_line(changed)
    api.nvim_win_set_cursor(0, { row, math.max(0, col + #changed - #line) })
  end
  return true
end

---Tecla de sangría al escribir; fuera de una lista hace lo de siempre.
function M.tab(step, key)
  if vim.fn.pumvisible() == 1 or not (tables.tab(step) or M.indent(step)) then
    api.nvim_feedkeys(vim.keycode(key), "ni", false)
  end
end

---Enter al escribir. No es un mapeo `expr` porque Neovim los evalúa antes de
---terminar de insertar lo tecleado deprisa, y vería la línea a medias.
function M.enter()
  local line, col = api.nvim_get_current_line(), api.nvim_win_get_cursor(0)[2]
  local prefix, empty = M.next(line)
  local input = "<CR>"
  if vim.fn.pumvisible() == 0 then
    if tables.enter() then
      return
    end
    -- Con el cursor dentro del propio símbolo, Enter solo parte la línea.
    if prefix and not empty and not M.next(line:sub(1, col)) then
      prefix = nil
    end
    if prefix and empty then
      if line:match("^%s") then
        return M.indent(-1) -- Primero sale del subnivel.
      end
      input = "<Esc>0C"
    elseif col > 0 and paragraph.split(prefix or "") then
      return
    else
      input = "<CR>" .. (prefix or "")
    end
  end
  api.nvim_feedkeys(vim.keycode(input), "ni", false)
end

function M.below()
  local row = vim.fn.line(".")
  local prefix, empty = M.next(api.nvim_get_current_line())
  local last = paragraph.last(api.nvim_buf_get_lines(0, 0, -1, false), row)
  local keys = "o" .. (prefix and not empty and prefix or "")
  if last > row then
    -- Bajo las notas, con la sangría de este punto y no la de ellas.
    local space = api.nvim_get_current_line():match("^%s*")
    return ("<Esc><Cmd>call cursor(%d, 1)<CR>o"):format(last) .. space .. keys:sub(2)
  end
  return keys
end

return M
