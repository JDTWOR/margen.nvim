-- Pegar una captura: la imagen del portapapeles se guarda junto a tus hojas.
local vault = require("margen.vault")

local M = {}

local SOURCES = {
  {
    bin = "wl-paste",
    env = "WAYLAND_DISPLAY",
    types = { "wl-paste", "--list-types" },
    get = { "wl-paste", "--type", "image/png" },
  },
  {
    bin = "xclip",
    env = "DISPLAY",
    types = { "xclip", "-selection", "clipboard", "-t", "TARGETS", "-o" },
    get = { "xclip", "-selection", "clipboard", "-t", "image/png", "-o" },
  },
  { bin = "pngpaste", get = { "pngpaste", "-" } },
}

---Imagen PNG del portapapeles, o nil y el motivo.
function M.image()
  local found
  for _, source in ipairs(SOURCES) do
    if vim.fn.executable(source.bin) == 1 and (not source.env or vim.env[source.env]) then
      found = true
      local types = source.types and vim.system(source.types, { text = true, timeout = 2000 }):wait().stdout
        or "image/png"
      if types:find("image/png", 1, true) then
        local data = vim.system(source.get, { timeout = 5000 }):wait().stdout or ""
        if vim.startswith(data, "\137PNG") then
          return data
        end
      end
    end
  end
  return nil, found and "no hay una imagen en el portapapeles" or "para pegar imágenes instala wl-clipboard o xclip"
end

---Guarda la imagen y devuelve cómo se escribe en la hoja.
function M.save(data, sheet)
  local root = vault.root(sheet)
  local folder = root .. "/img"
  vim.fn.mkdir(folder, "p")
  local name = os.date("captura-%Y-%m-%d-%H%M%S")
  local path, count = folder .. "/" .. name .. ".png", 1
  while vim.uv.fs_stat(path) do
    count = count + 1
    path = ("%s/%s-%d.png"):format(folder, name, count)
  end
  local file = assert(io.open(path, "wb"))
  file:write(data)
  file:close()
  vault.forget()
  return "![[" .. vim.fs.basename(path) .. "]]"
end

---Pega la captura: en la hoja, bajo el párrafo; en el margen, donde estés.
function M.paste(sheet)
  local data, problem = M.image()
  if not data then
    return vim.notify("margen: " .. problem, vim.log.levels.WARN)
  end
  local link = M.save(data, sheet)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row = vim.fn.line(".")
  if not lines[row]:match("%S") then
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { link })
  else
    local last = require("margen.paragraph").last(lines, row)
    local added = vim.bo.filetype == "margennota" and { link } or { "", link }
    if vim.bo.filetype ~= "margennota" and (lines[last + 1] or ""):match("%S") then
      added[#added + 1] = ""
    end
    vim.api.nvim_buf_set_lines(0, last, last, false, added)
    row = last + (added[1] == "" and 2 or 1)
  end
  vim.api.nvim_win_set_cursor(0, { row, vim.fn.mode() == "i" and #link or 0 })
end

return M
