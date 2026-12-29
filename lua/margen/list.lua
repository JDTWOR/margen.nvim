-- Listas: Enter continúa la lista, o la termina si el punto está vacío.
local M = {}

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

---Enter al escribir. No es un mapeo `expr` porque Neovim los evalúa antes de
---terminar de insertar lo tecleado deprisa, y vería la línea a medias.
function M.enter()
  local line, col = vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2]
  local prefix, empty = M.next(line)
  local input = "<CR>"
  -- Con el cursor dentro del propio símbolo, Enter solo parte la línea.
  if prefix and vim.fn.pumvisible() == 0 and (empty or M.next(line:sub(1, col))) then
    input = empty and "<Esc>0C" or "<CR>" .. prefix
  end
  vim.api.nvim_feedkeys(vim.keycode(input), "ni", false)
end

function M.below()
  local prefix, empty = M.next(vim.api.nvim_get_current_line())
  return "o" .. (prefix and not empty and prefix or "")
end

return M
