-- Servidor LSP dentro de Neovim: completa `[[`, lista los títulos y dice qué
-- hojas enlazan aquí. Al ser LSP funciona con blink.cmp, los pickers y las
-- teclas que ya uses para eso.
local text = require("margen.text")
local vault = require("margen.vault")

local M = {}

local IMAGES = { png = true, jpg = true, jpeg = true, gif = true, webp = true }
local paths = {} ---@type table<integer, integer> buffer de una nota -> buffer de su hoja

local function path_of(buf)
  return vim.api.nvim_buf_get_name(paths[buf] or buf)
end

local function read(path)
  local buf = vim.fn.bufnr(vim.fn.fnameescape(path))
  if buf > 0 and vim.api.nvim_buf_is_loaded(buf) then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  return ok and lines or {}
end

---@param before string texto hasta el cursor
---@param after string texto desde el cursor
---@param position table posición LSP del cursor, en bytes
function M.items(before, after, position, path)
  local start, typed = before:match("()%[%[([^%[%]|]*)$")
  if not start then
    return {}
  end
  -- Los corchetes que ya puso un autopairs se reemplazan: el cursor queda fuera.
  local last = { line = position.line, character = position.character + #after:match("^%]?%]?") }
  local items, seen = {}, {}
  local function add(label, detail, kind, from)
    if seen[label] then
      return
    end
    seen[label] = true
    items[#items + 1] = {
      label = label,
      detail = detail,
      kind = kind,
      filterText = label,
      textEdit = {
        range = { start = { line = position.line, character = from }, ["end"] = last },
        newText = label .. "]]",
      },
    }
  end

  local sheet = typed:match("^(.-)#")
  if sheet then
    local target = sheet == "" and path or vault.resolve(sheet, path)
    for _, heading in ipairs(target and text.parse(read(target)).headings or {}) do
      add(heading.text, "título", 18, start + 1 + #sheet + 1)
    end
    return items
  end

  local embed = before:sub(start - 1, start - 1) == "!"
  local root, is_vault = vault.root(path)
  local files, by_name = vault.files(root, is_vault)
  for _, file in ipairs(files) do
    local base = vim.fs.basename(file)
    local label
    if embed then
      label = IMAGES[(base:match("%.(%w+)$") or ""):lower()] and base or nil
    else
      label = vault.note_name(base)
    end
    -- Dos hojas con el mismo nombre se distinguen por la carpeta.
    if label and (by_name[base:lower()] ~= file or seen[label]) then
      label = embed and file or vault.note_name(file)
    end
    if label and root .. "/" .. file ~= path then
      add(label, file, 17, start + 1)
    end
  end
  return items
end

local handlers = {}

handlers["initialize"] = function()
  return {
    capabilities = {
      positionEncoding = "utf-8",
      completionProvider = { triggerCharacters = { "[", "#" } },
      documentSymbolProvider = true,
      referencesProvider = true,
    },
    serverInfo = { name = "margen" },
  }
end

handlers["textDocument/completion"] = function(params)
  local buf, position = vim.uri_to_bufnr(params.textDocument.uri), params.position
  local line = vim.api.nvim_buf_get_lines(buf, position.line, position.line + 1, false)[1] or ""
  local before, after = line:sub(1, position.character), line:sub(position.character + 1)
  return { isIncomplete = false, items = M.items(before, after, position, path_of(buf)) }
end

handlers["textDocument/documentSymbol"] = function(params)
  local lines = vim.api.nvim_buf_get_lines(vim.uri_to_bufnr(params.textDocument.uri), 0, -1, false)
  local out, parents = {}, {}
  for _, heading in ipairs(text.parse(lines).headings) do
    local range = {
      start = { line = heading.line - 1, character = 0 },
      ["end"] = { line = heading.line - 1, character = #lines[heading.line] },
    }
    local symbol = { name = heading.text, kind = 15, range = range, selectionRange = range, children = {} }
    while #parents > 0 and parents[#parents].level >= heading.level do
      parents[#parents] = nil
    end
    local siblings = #parents > 0 and parents[#parents].symbol.children or out
    siblings[#siblings + 1] = symbol
    parents[#parents + 1] = { level = heading.level, symbol = symbol }
  end
  return out
end

handlers["textDocument/references"] = function(params)
  return vim.tbl_map(function(link)
    return {
      uri = vim.uri_from_fname(link.file),
      range = {
        start = { line = link.line - 1, character = link.first - 1 },
        ["end"] = { line = link.line - 1, character = link.last },
      },
    }
  end, vault.backlinks(path_of(vim.uri_to_bufnr(params.textDocument.uri))))
end

handlers["shutdown"] = function()
  return nil
end

local function server(dispatchers)
  local closing, id = false, 0
  return {
    request = function(method, params, callback)
      id = id + 1
      if handlers[method] then
        callback(nil, handlers[method](params))
      else
        callback({ code = -32601, message = "no soportado: " .. method }, nil)
      end
      return true, id
    end,
    notify = function(method)
      if method == "exit" then
        closing = true
        dispatchers.on_exit(0, 0)
      end
      return true
    end,
    is_closing = function()
      return closing
    end,
    terminate = function()
      closing = true
    end,
  }
end

---`sheet` es el buffer de la hoja cuando `buf` es una nota de su margen.
function M.attach(buf, sheet)
  paths[buf] = sheet
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      paths[buf] = nil
    end,
  })
  vim.lsp.start({ name = "margen", cmd = server }, { bufnr = buf })
end

return M
