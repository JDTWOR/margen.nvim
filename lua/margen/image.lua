-- Imágenes y títulos grandes con el protocolo gráfico de kitty.
--
-- `vim.ui.img` no permite recortar, y sin recorte una imagen a medio salir de
-- la pantalla se dibujaría encima del resto. Por eso se habla el protocolo aquí.
local config = require("margen.config")

local M = {}

local ESC = "\27"
local MAX_JOBS = 4

local sizes = {} ---@type table<string, { w: integer, h: integer }|false>
local pngs = {} ---@type table<string, { state: string, path: string, w: integer?, h: integer? }>
local queue, running = {}, 0
local sent = {} ---@type table<string, integer> ruta del png -> id en la terminal
local placed = {} ---@type table<string, table>
local next_id = (vim.uv.os_getpid() % 20000) * 10000 + 5001
local on_ready = function() end

function M.on_ready(callback)
  on_ready = callback
end

local supported
function M.supported()
  local wanted = config.options.images.enabled
  if wanted == false then
    return false
  end
  if supported == nil then
    local env = vim.env
    local terminal = (env.TERM or ""):find("kitty", 1, true)
      or (env.TERM or ""):find("ghostty", 1, true)
      or env.KITTY_WINDOW_ID
      or env.TERM_PROGRAM == "ghostty"
      or env.TERM_PROGRAM == "WezTerm"
    supported = (wanted == true or (terminal and not env.TMUX and not env.ZELLIJ))
        and vim.fn.executable("magick") == 1
        and vim.api.nvim_ui_send ~= nil
        and vim.iter(vim.api.nvim_list_uis()):any(function(ui)
          return ui.stdout_tty
        end)
      or false
  end
  return supported
end

function M.reset()
  supported = nil
end

local cell
---Tamaño de una celda en píxeles. Solo importa la proporción si no se puede leer.
function M.cell()
  if cell then
    return cell
  end
  cell = { w = 10, h = 20 }
  local ok, ffi = pcall(require, "ffi")
  if ok and vim.fn.has("win32") == 0 then
    pcall(
      ffi.cdef,
      [[
      typedef struct { unsigned short row, col, xpixel, ypixel; } margen_winsize;
      int ioctl(int, unsigned long, ...);
      ]]
    )
    pcall(function()
      local request = vim.fn.has("linux") == 1 and 0x5413 or 0x40087468
      local size = ffi.new("margen_winsize")
      for fd = 0, 2 do
        if ffi.C.ioctl(fd, request, size) == 0 and size.xpixel > 0 and size.col > 0 then
          cell = { w = size.xpixel / size.col, h = size.ypixel / size.row }
          return
        end
      end
    end)
  end
  return cell
end

local function be(data, at, count)
  local value = 0
  for i = at, at + count - 1 do
    value = value * 256 + (data:byte(i) or 0)
  end
  return value
end

local function le(data, at, count)
  local value = 0
  for i = at + count - 1, at, -1 do
    value = value * 256 + (data:byte(i) or 0)
  end
  return value
end

---Lee formato y tamaño de la cabecera, sin lanzar ningún proceso.
---@return string? format, integer? width, integer? height
function M.probe(data)
  if data:sub(1, 8) == "\137PNG\r\n\26\n" then
    return "png", be(data, 17, 4), be(data, 21, 4)
  elseif data:sub(1, 4) == "GIF8" then
    return "gif", le(data, 7, 2), le(data, 9, 2)
  elseif data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then
    local kind = data:sub(13, 16)
    if kind == "VP8X" then
      return "webp", le(data, 25, 3) + 1, le(data, 28, 3) + 1
    elseif kind == "VP8L" then
      local bits = le(data, 22, 4)
      return "webp", bits % 16384 + 1, math.floor(bits / 16384) % 16384 + 1
    elseif kind == "VP8 " then
      return "webp", le(data, 27, 2) % 16384, le(data, 29, 2) % 16384
    end
  elseif data:sub(1, 2) == "\255\216" then
    local at = 3
    while at + 8 <= #data and data:byte(at) == 255 do
      local marker = data:byte(at + 1)
      if marker == 255 then
        at = at + 1
      elseif marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
        return "jpeg", be(data, at + 7, 2), be(data, at + 5, 2)
      else
        at = at + 2 + be(data, at + 2, 2)
      end
    end
  end
end

local function read(path, limit)
  local file = io.open(path, "rb")
  if not file then
    return nil
  end
  local data = file:read(limit or "*a")
  file:close()
  return data
end

local function pump()
  while running < MAX_JOBS and #queue > 0 do
    local job = table.remove(queue, 1)
    running = running + 1
    local temp = job.entry.path .. "." .. vim.uv.os_getpid() .. ".tmp"
    local command = vim.list_extend({ "magick" }, job.args)
    command[#command + 1] = "png:" .. temp
    local ok = pcall(vim.system, command, { stdin = job.stdin(), timeout = 20000 }, function(result)
      local good = result.code == 0 and vim.uv.fs_rename(temp, job.entry.path)
      vim.schedule(function()
        running = running - 1
        if good then
          M.finish(job.entry)
        else
          vim.uv.fs_unlink(temp)
          job.entry.state = "error"
        end
        on_ready()
        pump()
      end)
    end)
    if not ok then
      running = running - 1
      job.entry.state = "error"
    end
  end
end

function M.finish(entry)
  local _, w, h = M.probe(read(entry.path, 64) or "")
  entry.state = w and "ready" or "error"
  entry.w, entry.h = w, h
end

local cache_dir
local function png(key, args, stdin)
  local name = vim.fn.sha256(key)
  if pngs[name] then
    return pngs[name]
  end
  if not cache_dir then
    cache_dir = vim.fn.stdpath("cache") .. "/margen"
    vim.fn.mkdir(cache_dir, "p", "0700")
  end
  local entry = { state = "pending", path = cache_dir .. "/" .. name .. ".png" }
  pngs[name] = entry
  if vim.uv.fs_stat(entry.path) then
    M.finish(entry)
  else
    queue[#queue + 1] = { entry = entry, args = args, stdin = stdin }
    vim.schedule(pump)
  end
  return entry
end

function M.ready()
  on_ready()
end

---Prepara un dibujo vectorial { svg, w, h }. La letra queda del tamaño del texto.
function M.svg(drawing, width, max_rows)
  local unit = M.cell()
  local scale = math.min(unit.h / 21, width * unit.w / drawing.w, max_rows * unit.h / drawing.h)
  local density = math.max(24, math.floor(96 * scale + 0.5))
  local entry = png(table.concat({ "svg", density, drawing.svg }, "\n"), {
    "-background",
    "none",
    "-density",
    tostring(density),
    "svg:-",
  }, function()
    return drawing.svg
  end)
  if entry.state == "error" then
    return nil, "ImageMagick no pudo leer el dibujo"
  end
  return entry.state == "ready"
      and {
        path = entry.path,
        cols = math.max(1, math.min(width, math.ceil(drawing.w * scale / unit.w))),
        rows = math.max(1, math.min(max_rows, math.ceil(drawing.h * scale / unit.h))),
      }
    or nil
end

---Prepara una imagen. Devuelve el hueco aunque aún se convierta.
function M.picture(path, width, max_rows)
  if not M.supported() then
    return nil
  end
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil
  end
  local key = ("%s\n%d\n%d"):format(path, stat.mtime.sec, stat.size)
  if sizes[key] == nil then
    local format, w, h = M.probe(read(path, 512 * 1024) or "")
    sizes[key] = format and w > 0 and h > 0 and { format = format, w = w, h = h } or false
  end
  local size = sizes[key]
  if not size then
    return nil
  end
  -- El contenido va por stdin y con formato explícito: así ImageMagick nunca
  -- interpreta el nombre del archivo ni elige otro decodificador.
  local entry = png(key, { size.format .. ":-[0]", "-auto-orient", "-strip", "-resize", "1200x1200>" }, function()
    return read(path)
  end)
  if entry.state == "error" then
    return nil
  end
  local w, h = entry.w or size.w, entry.h or size.h
  local unit = M.cell()
  local ratio = (h / unit.h) / (w / unit.w) -- filas por columna
  local cols = math.min(width, math.ceil(w / unit.w))
  local rows = math.max(1, math.floor(cols * ratio + 0.5))
  if rows > max_rows then
    rows = max_rows
    cols = math.min(width, math.max(1, math.floor(rows / ratio + 0.5)))
  end
  return { path = entry.path, cols = cols, rows = rows }
end

local font
local function title_font()
  if font == nil then
    local result =
      vim.fn.system({ "fc-match", "-f", "%{file}", config.options.title.font .. ":" .. config.options.title.weight })
    font = vim.v.shell_error == 0 and vim.uv.fs_stat(result) and result or false
  end
  return font
end

---Título como imagen. Devuelve nil mientras no esté listo: se ve en texto.
---@param scale? number alto de la letra respecto a las filas que ocupa
function M.title(text, rows, max_cols, color, scale)
  if not M.supported() then
    return nil
  end
  local unit = M.cell()
  local height = math.floor(rows * unit.h + 0.5)
  local file = title_font()
  local args = { "-background", "none", "-fill", color, "-size", "x" .. math.floor(height * (scale or 1)) }
  if file then
    vim.list_extend(args, { "-font", file })
  end
  -- `label:@-` lee el texto por stdin, así un título como `@/etc/hosts` es solo texto.
  args[#args + 1] = "label:@-"
  if scale then
    vim.list_extend(args, { "-gravity", "NorthWest", "-extent", "x" .. height })
  end
  local entry = png(table.concat({ "title", text, height, color, file or "", scale or 1 }, "\n"), args, function()
    return (text:gsub("\\", "\\\\"):gsub("%%", "%%%%"))
  end)
  if entry.state ~= "ready" then
    return nil
  end
  local cols = math.max(1, math.floor(entry.w / entry.h * height / unit.w + 0.5))
  return cols <= max_cols and { path = entry.path, cols = cols, rows = rows } or nil
end

local function command(keys, payload)
  local parts = {}
  for key, value in pairs(keys) do
    parts[#parts + 1] = key .. "=" .. value
  end
  return ESC .. "_G" .. table.concat(parts, ",") .. (payload and ";" .. payload or "") .. ESC .. "\\"
end

local function transmit(path)
  local id = next_id
  next_id = next_id + 1
  sent[path] = id
  if not (vim.env.SSH_CONNECTION or vim.env.SSH_TTY) then
    return command({ a = "t", f = 100, t = "f", i = id, q = 2 }, vim.base64.encode(path))
  end
  -- Por SSH la terminal no ve nuestros archivos: hay que mandar los bytes.
  local data, out = vim.base64.encode(read(path) or ""), {}
  for at = 1, #data, 4096 do
    local keys = at == 1 and { a = "t", f = 100, t = "d", i = id, q = 2 } or {}
    keys.m = at + 4096 <= #data and 1 or 0
    out[#out + 1] = command(keys, data:sub(at, at + 4095))
  end
  return table.concat(out)
end

---Recorta una imagen a la ventana y a lo que tapan los flotantes.
---@param item table { line, col, cols, rows }
---@param view table { top, height, row, col, width } en celdas, con base 0
---@param covers table[] { row, col, width, height }
---@return table? { row, col, cols, rows, skip }
function M.clip(item, view, covers)
  local first = math.max(item.line, view.top)
  local last = math.min(item.line + item.rows, view.top + view.height)
  if last <= first or item.col + item.cols > view.width then
    return nil
  end
  local spot = {
    row = view.row + first - view.top,
    col = view.col + item.col,
    cols = item.cols,
    rows = last - first,
    skip = first - item.line,
  }
  for _, cover in ipairs(covers) do
    if
      spot.row < cover.row + cover.height
      and cover.row < spot.row + spot.rows
      and spot.col < cover.col + cover.width
      and cover.col < spot.col + spot.cols
    then
      return nil
    end
  end
  return spot
end

---Deja en pantalla exactamente `wanted`: { [clave] = { path, spot, rows } }.
function M.sync(wanted)
  local out = {}
  for key, old in pairs(placed) do
    if not wanted[key] or wanted[key].path ~= old.path then
      out[#out + 1] = command({ a = "d", d = "i", i = old.id, p = old.pid, q = 2 })
      placed[key] = nil
    end
  end
  for key, item in pairs(wanted) do
    local spot, old = item.spot, placed[key]
    local place = table.concat({ spot.row, spot.col, spot.cols, spot.rows, spot.skip }, ":")
    -- Se repite aunque no cambie nada: si la pantalla se limpió, la terminal
    -- ya no la tiene y Neovim no avisa. Con el mismo id no parpadea.
    do
      -- Si aún se está convirtiendo no hay archivo que mandar: se reintenta al terminar.
      local _, w, h = M.probe(read(item.path, 64) or "")
      if w then
        if not sent[item.path] then
          out[#out + 1] = transmit(item.path)
        end
        local id = sent[item.path]
        local pid = old and old.pid or next_id
        next_id = old and next_id or next_id + 1
        local scale = h / item.rows
        out[#out + 1] = ESC
          .. "7"
          .. ESC
          .. ("[%d;%dH"):format(spot.row + 1, spot.col + 1)
          .. command({
            a = "p",
            i = id,
            p = pid,
            c = spot.cols,
            r = spot.rows,
            x = 0,
            y = math.floor(spot.skip * scale),
            w = w,
            h = math.max(1, math.floor(spot.rows * scale)),
            z = -1, -- Encima del fondo y debajo del texto.
            C = 1,
            q = 1, -- Solo responde si falla: ver M.lost.
          })
          .. ESC
          .. "8"
        placed[key] = { id = id, pid = pid, place = place, path = item.path }
      end
    end
  end
  if #out > 0 then
    vim.api.nvim_ui_send(table.concat(out))
  end
end

local retries = {}

---La terminal responde ENOENT si ya no tiene la imagen: hay que reenviarla.
---@return boolean si conviene volver a dibujar
function M.lost(response)
  local id = tonumber(response:match("^\27_G[^;]*i=(%d+)[^;]*;ENOENT"))
  for path, known in pairs(sent) do
    if known == id then
      sent[path] = nil
      for key, item in pairs(placed) do
        if item.path == path then
          placed[key] = nil
        end
      end
      retries[path] = (retries[path] or 0) + 1
      return retries[path] <= 20
    end
  end
  return false
end

---Olvida lo que hay en la terminal: tras limpiar la pantalla hay que repetirlo.
function M.forget()
  cell = nil
  M.clear()
end

function M.clear()
  local out = {}
  for _, id in pairs(sent) do
    out[#out + 1] = command({ a = "d", d = "I", i = id, q = 2 })
  end
  sent, placed = {}, {}
  if #out > 0 then
    vim.api.nvim_ui_send(table.concat(out))
  end
end

function M.info()
  return { sent = vim.tbl_count(sent), placed = vim.tbl_count(placed), jobs = running + #queue }
end

return M
