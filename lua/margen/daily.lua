-- La hoja de hoy, y apuntar en ella sin salir de lo que estás haciendo.
local config = require("margen.config")
local vault = require("margen.vault")

local M = {}

local DAYS = { "Domingo", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado" }
local MONTHS = {
  "enero",
  "febrero",
  "marzo",
  "abril",
  "mayo",
  "junio",
  "julio",
  "agosto",
  "septiembre",
  "octubre",
  "noviembre",
  "diciembre",
}

---Ruta y título de la hoja de un día.
function M.sheet(time)
  local date = os.date("*t", time)
  local path = ("%s/%s/%s.margen"):format(vault.root(), config.options.daily.folder, os.date("%Y-%m-%d", time))
  return path, ("%s %d de %s"):format(DAYS[date.wday], date.day, MONTHS[date.month])
end

function M.open()
  local path, title = M.sheet()
  vault.create(path, title)
end

---Añade una idea a la hoja de hoy. Dónde estabas queda en su margen.
function M.jot(idea, context)
  idea = vim.trim((idea:gsub("%s*\n%s*", " ")))
  if idea == "" then
    return
  end
  local path, title = M.sheet()
  local added = { idea, ">> " .. os.date("%H:%M") .. (context and context ~= "" and " · " .. context or "") }
  local buf = vim.fn.bufnr("^" .. vim.fn.escape(path, "\\*?[]{},") .. "$")
  local open = buf > 0 and vim.api.nvim_buf_is_loaded(buf)
  local lines
  if open then
    lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  elseif vim.uv.fs_stat(path) then
    lines = vim.fn.readfile(path)
  else
    lines = { "# " .. title }
  end
  local last = #lines
  while last > 0 and not lines[last]:match("%S") do
    last = last - 1
  end
  if last > 0 then
    table.insert(added, 1, "")
  end
  if open then
    -- Si la tienes a medio escribir, no se guarda por ti.
    local dirty = vim.bo[buf].modified
    vim.api.nvim_buf_set_lines(buf, last, -1, false, added)
    if not dirty then
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("silent write")
      end)
    end
    require("margen.page").changed(buf)
  else
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(vim.list_extend(vim.list_slice(lines, 1, last), added), path)
    vault.forget()
    require("margen.history").touch()
  end
  vim.notify("Apuntado en " .. title)
end

return M
