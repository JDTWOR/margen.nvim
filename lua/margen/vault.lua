-- Búsqueda de notas, enlaces `[[nota]]` y nota diaria.
local config = require("margen.config")
local markdown = require("margen.markdown")
local text = require("margen.text")

local M = {}

local TTL = 5000
local cache = {}
local NOTES = { margen = true, md = true }

local function configured()
  local vault = config.options.vault
  return vault and vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(vault), ":p")):gsub("(.)/$", "%1") or nil
end

local function inside(path, root)
  return path == root or vim.startswith(path, root .. "/")
end

---Raíz de las notas de `path`, y si es un vault de verdad o solo su carpeta.
function M.root(path)
  local vault = configured()
  if not path or path == "" then
    return vault or vim.uv.cwd(), vault ~= nil
  end
  path = vim.fs.normalize(path)
  if vault and inside(path, vault) then
    return vault, true
  end
  local found = vim.fs.root(path, ".obsidian")
  if found then
    return found, true
  end
  return vim.fs.dirname(path), false
end

---Archivos de la raíz, relativos a ella.
function M.files(root, is_vault)
  local now = vim.uv.now()
  local entry = cache[root]
  if entry and now - entry.time < TTL then
    return entry.files, entry.by_name
  end
  local files = {}
  -- Fuera de un vault la carpeta puede ser enorme: se limita la profundidad.
  local depth = is_vault and 20 or 3
  if vim.fn.executable("rg") == 1 then
    local ok, result = pcall(function()
      return vim
        .system(
          { "rg", "--files", "--no-messages", "--max-depth", tostring(depth) },
          { cwd = root, text = true, timeout = 3000 }
        )
        :wait()
    end)
    if ok and result.stdout then
      files = vim.split(result.stdout, "\n", { trimempty = true })
    end
  else
    for name, kind in
      vim.fs.dir(root, {
        depth = depth,
        skip = function(dir)
          return not vim.fs.basename(dir):match("^%.")
        end,
      })
    do
      if kind == "file" then
        files[#files + 1] = name
      end
    end
  end
  table.sort(files, function(a, b)
    if #a ~= #b then
      return #a < #b
    end
    return a < b
  end)
  local by_name = {}
  for _, file in ipairs(files) do
    local base = vim.fs.basename(file):lower()
    by_name[base] = by_name[base] or file
  end
  cache[root] = { time = now, files = files, by_name = by_name }
  return files, by_name
end

function M.forget()
  cache = {}
end

---Nota sin extensión, como se escribe en un enlace.
function M.note_name(file)
  local stem, ext = file:match("^(.*)%.(%w+)$")
  return ext and NOTES[ext:lower()] and stem or nil
end

---Ruta absoluta del archivo al que apunta un enlace, o nil.
function M.resolve(target, from)
  target = vim.trim((target:gsub("#.*$", "")))
  if target == "" then
    return nil
  end
  local function exists(path)
    local stat = vim.uv.fs_stat(path)
    return stat and stat.type == "file" and vim.fs.normalize(path) or nil
  end
  local root, is_vault = M.root(from)
  local names = { target }
  for _, ext in ipairs({ "margen", "md" }) do
    names[#names + 1] = target .. "." .. ext
  end
  local dirs = { root }
  if from and from ~= "" then
    table.insert(dirs, 1, vim.fs.dirname(from))
  end
  for _, name in ipairs(names) do
    if vim.startswith(name, "/") or vim.startswith(name, "~/") then
      local found = exists(vim.fs.normalize(name))
      if found then
        return found
      end
    end
    for _, dir in ipairs(dirs) do
      local found = exists(dir .. "/" .. name)
      if found then
        return found
      end
    end
  end
  if target:find("/", 1, true) then
    return nil
  end
  local _, by_name = M.files(root, is_vault)
  for _, name in ipairs(names) do
    local file = by_name[name:lower()]
    if file then
      return root .. "/" .. file
    end
  end
end

---Enlaces de un texto, en orden: { kind = "note"|"url", target, first, last }.
function M.links(line)
  local out = {}
  local at = 1
  while true do
    local s, e, raw = line:find("%[%[([^%]]+)%]%]", at)
    if not s then
      break
    end
    out[#out + 1] = { kind = "note", target = (markdown.link_parts(raw)), first = s, last = e }
    at = e + 1
  end
  at = 1
  while true do
    local s, e, target = line:find("%[[^%]%[]*%]%(([^%)%s]+)%)", at)
    if not s then
      break
    end
    local url = target:match("^%a[%w+.-]*:") ~= nil
    out[#out + 1] =
      { kind = url and "url" or "note", target = url and target or vim.uri_decode(target), first = s, last = e }
    at = e + 1
  end
  at = 1
  while true do
    local s, e = line:find("https?://[^%s<>%)%]]+", at)
    if not s then
      break
    end
    local nested = vim.iter(out):any(function(link)
      return s >= link.first and e <= link.last
    end)
    if not nested then
      out[#out + 1] = { kind = "url", target = line:sub(s, e), first = s, last = e }
    end
    at = e + 1
  end
  table.sort(out, function(a, b)
    return a.first < b.first
  end)
  return out
end

---Abre un enlace, o propone crear la nota si no existe.
function M.follow(link, from)
  if link.kind == "url" then
    if link.target:match("^https?://") or link.target:match("^mailto:") then
      vim.ui.open(link.target)
    end
    return
  end
  local heading = link.target:match("#(.+)$")
  local own = link.target:sub(1, 1) == "#"
  local path = own and from or M.resolve(link.target, from)
  if path then
    if not own then
      vim.cmd.edit(vim.fn.fnameescape(path))
    end
    return heading and M.jump(heading)
  end
  local name = vim.trim((link.target:gsub("#.*$", "")))
  if name == "" then
    return
  end
  vim.ui.select({ "Crear " .. name, "Cancelar" }, { prompt = "La nota no existe" }, function(_, choice)
    if choice == 1 then
      M.create(vim.fs.dirname(from) .. "/" .. name)
    end
  end)
end

---Lleva el cursor a un título de la hoja actual.
function M.jump(title)
  title = vim.trim(title):lower()
  for _, heading in ipairs(text.parse(vim.api.nvim_buf_get_lines(0, 0, -1, false)).headings) do
    if heading.text:lower() == title then
      vim.cmd("normal! m'")
      vim.api.nvim_win_set_cursor(0, { heading.line, 0 })
      return vim.cmd("normal! zt")
    end
  end
  vim.notify("margen: no hay un título «" .. title .. "»")
end

---Abre una nota nueva con su título. No escribe nada hasta que guardes.
function M.create(path, title)
  path = path:gsub("%.margen$", "") .. ".margen"
  vim.cmd.edit(vim.fn.fnameescape(path))
  if vim.uv.fs_stat(path) == nil and vim.api.nvim_buf_line_count(0) == 1 and vim.fn.getline(1) == "" then
    vim.api.nvim_buf_set_lines(
      0,
      0,
      -1,
      false,
      { "# " .. (title or vim.fs.basename(path):gsub("%.margen$", "")), "", "" }
    )
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    -- Una hoja nueva se abre lista para escribir.
    vim.schedule(function()
      vim.cmd("startinsert!")
    end)
  end
  M.forget()
end

---Hojas del vault, la última que tocaste primero.
function M.notes()
  local root, is_vault = M.root()
  local notes, times = {}, {}
  for _, file in ipairs((M.files(root, is_vault))) do
    if M.note_name(file) then
      local stat = vim.uv.fs_stat(root .. "/" .. file)
      notes[#notes + 1], times[file] = file, stat and stat.mtime.sec + stat.mtime.nsec / 1e9 or 0
    end
  end
  table.sort(notes, function(a, b)
    if times[a] ~= times[b] then
      return times[a] > times[b]
    end
    return a < b
  end)
  return root, notes
end

---Enlaces de otras hojas hacia `path`: { file, line, first, last, text }.
function M.backlinks(path)
  local out = {}
  local root, is_vault = M.root(path)
  local stem = vim.fs.basename(path):gsub("%.%w+$", ""):lower()
  for _, file in ipairs((M.files(root, is_vault))) do
    local full = root .. "/" .. file
    local handle = full ~= path and M.note_name(file) and io.open(full, "r")
    if handle then
      local content = handle:read("*a")
      handle:close()
      -- Resolver un enlace mira el disco: solo se hace con los que pueden ser.
      local number, fence = 0, false
      for line in vim.gsplit(content:find("[", 1, true) and content or "", "\n", { plain = true }) do
        number = number + 1
        if line:match("^%s*```") or line:match("^%s*~~~") then
          fence = not fence
        elseif not fence and line:find("[", 1, true) then
          for _, link in ipairs(M.links(line)) do
            local name = link.kind == "note" and vim.fs.basename((link.target:gsub("#.*$", ""))):lower() or ""
            if vim.startswith(vim.trim(name), stem) and M.resolve(link.target, full) == path then
              link.file, link.line, link.text = full, number, line
              out[#out + 1] = link
            end
          end
        end
      end
    end
  end
  return out
end

---Cambia el nombre de una hoja y los enlaces que apuntan a ella.
---@return string? error
function M.rename(path, name)
  name = vim.trim(name):gsub("%.margen$", "")
  if name == "" or name:find("[/%[%]|#%c]") then
    return "un nombre no puede llevar / [ ] | ni #"
  end
  local ext = path:match("%.(%w+)$")
  local target = ("%s/%s.%s"):format(vim.fs.dirname(path), name, ext)
  if target == path then
    return nil
  end
  local old = vim.fs.basename(path):gsub("%.%w+$", "")
  M.forget()
  -- Con otra hoja del mismo nombre, los enlaces podrían acabar en ella.
  if vim.uv.fs_stat(target) or (name:lower() ~= old:lower() and M.resolve(name, path)) then
    return "ya existe una hoja llamada " .. name
  end
  local by_file = {}
  for _, link in ipairs(M.backlinks(path)) do
    by_file[link.file] = by_file[link.file] or {}
    table.insert(by_file[link.file], link)
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local file = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].modified and (file == path or by_file[file]) then
      return "guarda antes " .. vim.fs.basename(file)
    end
  end

  -- Primero se prepara todo; si algo no se puede leer, no se toca nada.
  local writes = {}
  for file, links in pairs(by_file) do
    local lines = vim.fn.readfile(file, "b")
    table.sort(links, function(a, b)
      return a.line > b.line or a.line == b.line and a.first > b.first
    end)
    for _, link in ipairs(links) do
      local line = lines[link.line]
      local raw = line:sub(link.first, link.last)
      local head, inside_link, tail
      if vim.startswith(raw, "[[") then
        head, inside_link, tail = raw:match("^(%[%[)([^#|%]]*)(.*)$")
      else
        head, inside_link, tail = raw:match("^(.*%]%()([^#)]*)(.*)$")
        inside_link = vim.uri_decode(inside_link)
      end
      local folder = inside_link:match("^(.*/)") or ""
      local suffix = inside_link:lower():match("%." .. ext:lower() .. "%s*$") and "." .. ext or ""
      local fresh = folder .. name .. suffix
      if head ~= "[[" then
        fresh = vim.uri_encode(fresh):gsub("[()]", { ["("] = "%28", [")"] = "%29" })
      end
      lines[link.line] = line:sub(1, link.first - 1) .. head .. fresh .. tail .. line:sub(link.last + 1)
    end
    writes[file] = lines
  end
  local ok, err = vim.uv.fs_rename(path, target)
  if not ok then
    return err
  end
  local failed = {}
  for file, lines in pairs(writes) do
    if not pcall(vim.fn.writefile, lines, file, "b") then
      failed[#failed + 1] = vim.fs.basename(file)
    end
  end
  M.forget()

  local buf = vim.fn.bufnr("^" .. vim.fn.escape(path, "\\*?[]{},") .. "$")
  if buf > 0 and vim.api.nvim_buf_is_loaded(buf) then
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent keepalt file " .. vim.fn.fnameescape(target))
      -- El título sigue al nombre si eran iguales.
      local first = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
      if first == "# " .. old then
        vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "# " .. name })
      end
      vim.cmd("silent write!")
    end)
    -- `:file` deja el nombre viejo como un buffer vacío.
    local ghost = vim.fn.bufnr("^" .. vim.fn.escape(path, "\\*?[]{},") .. "$")
    if ghost > 0 and ghost ~= buf then
      pcall(vim.api.nvim_buf_delete, ghost, {})
    end
  end
  for _, other in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(other) and writes[vim.api.nvim_buf_get_name(other)] then
      vim.api.nvim_buf_call(other, function()
        vim.cmd("silent edit!")
      end)
    end
  end
  if #failed > 0 then
    return "no pude actualizar los enlaces de " .. table.concat(failed, ", ")
  end
end

---Busca un texto en todas las hojas.
function M.search(query)
  local root = M.root()
  local ok, snacks = pcall(require, "snacks")
  if ok and snacks.picker then
    return snacks.picker.grep({ cwd = root, glob = { "*.margen", "*.md" }, search = query })
  end
  if query == "" then
    return vim.ui.input({ prompt = "Buscar en las hojas: " }, function(input)
      if input and input ~= "" then
        M.search(input)
      end
    end)
  end
  if vim.fn.executable("rg") == 0 then
    return vim.notify("margen: buscar necesita ripgrep", vim.log.levels.WARN)
  end
  local args =
    { "rg", "--vimgrep", "--smart-case", "--fixed-strings", "-g", "*.margen", "-g", "*.md", "--", query, root }
  local result = vim.system(args, { text = true, timeout = 5000 }):wait()
  vim.fn.setqflist({}, " ", {
    title = "Hojas: " .. query,
    lines = vim.split(result.stdout or "", "\n", { trimempty = true }),
    efm = "%f:%l:%c:%m",
  })
  if #vim.fn.getqflist() == 0 then
    vim.notify("margen: sin resultados para " .. query)
  else
    vim.cmd("botright copen")
  end
end

---Primeras líneas de texto de una nota, para asomarla en el margen.
function M.excerpt(path, count)
  local out = {}
  local file = io.open(path, "r")
  if not file then
    return out
  end
  for line in file:lines() do
    if
      line:match("%S")
      and not line:match("^#")
      and not line:match("^>>")
      and not line:match("^@")
      and not line:match("^%-%-%-")
    then
      out[#out + 1] = line
      if #out >= count then
        break
      end
    elseif #out > 0 and not line:match("%S") then
      break
    end
  end
  file:close()
  return out
end

return M
