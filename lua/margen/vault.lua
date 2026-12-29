-- Búsqueda de notas, enlaces `[[nota]]` y nota diaria.
local config = require("margen.config")
local markdown = require("margen.markdown")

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
  local path = M.resolve(link.target, from)
  if path then
    return vim.cmd.edit(vim.fn.fnameescape(path))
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

---Abre una nota nueva con su título. No escribe nada hasta que guardes.
function M.create(path)
  path = path:gsub("%.margen$", "") .. ".margen"
  vim.cmd.edit(vim.fn.fnameescape(path))
  if vim.uv.fs_stat(path) == nil and vim.api.nvim_buf_line_count(0) == 1 and vim.fn.getline(1) == "" then
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# " .. vim.fs.basename(path):gsub("%.margen$", ""), "", "" })
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    -- Una hoja nueva se abre lista para escribir.
    vim.schedule(function()
      vim.cmd("startinsert!")
    end)
  end
  M.forget()
end

function M.notes()
  local root, is_vault = M.root()
  return root, vim.tbl_filter(function(file)
    return M.note_name(file) ~= nil
  end, (M.files(root, is_vault)))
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
