local config = require("margen.config")

local M = {}
local api = vim.api

function M.setup(opts)
  config.setup(opts)
  require("margen.image").reset()
  require("margen.page").schedule()
end

M.commands = {
  nueva = function(args)
    local vault = require("margen.vault")
    local function create(name)
      name = name and vim.trim(name) or ""
      if name ~= "" then
        vault.create((vim.startswith(name, "/") and "" or vault.root() .. "/") .. name)
      end
    end
    if args ~= "" then
      create(args)
    else
      vim.ui.input({ prompt = "Título de la hoja: " }, create)
    end
  end,
  notas = function()
    local root, notes = require("margen.vault").notes()
    local function name(file)
      return require("margen.vault").note_name(file)
    end
    vim.ui.select(notes, { prompt = "Hojas", format_item = name }, function(file)
      if file then
        vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. file))
      end
    end)
  end,
  hoy = function()
    require("margen.daily").open()
  end,
  apunta = function(args)
    -- Se mira ahora: al escribir la idea, el buffer actual es otro.
    local file = vim.bo.buftype == "" and vim.fn.expand("%:t") or ""
    local context = file ~= "" and file .. ":" .. vim.fn.line(".") or ""
    if args ~= "" then
      return require("margen.daily").jot(args, context)
    end
    vim.ui.input({ prompt = "Apunta: " }, function(idea)
      if idea then
        require("margen.daily").jot(idea, context)
      end
    end)
  end,
  buscar = function(args)
    require("margen.vault").search(args)
  end,
  enlaces = function()
    local vault = require("margen.vault")
    local links = vault.backlinks(api.nvim_buf_get_name(0))
    if #links == 0 then
      return vim.notify("margen: ninguna hoja enlaza aquí")
    end
    vim.ui.select(links, {
      prompt = "Enlazan aquí",
      format_item = function(link)
        return vault.note_name(vim.fs.basename(link.file)) .. "  " .. vim.trim(link.text)
      end,
    }, function(link)
      if link then
        vim.cmd.edit(vim.fn.fnameescape(link.file))
        api.nvim_win_set_cursor(0, { link.line, link.first - 1 })
      end
    end)
  end,
  renombrar = function(args)
    local vault = require("margen.vault")
    local path = api.nvim_buf_get_name(0)
    if not require("margen.page").get() or not vim.uv.fs_stat(path) then
      return vim.notify("margen: abre y guarda antes la hoja que quieres renombrar")
    end
    local function rename(name)
      local err = name and vault.rename(path, name)
      if err then
        vim.notify("margen: " .. err, vim.log.levels.WARN)
      end
    end
    if args ~= "" then
      return rename(args)
    end
    vim.ui.input({ prompt = "Nuevo nombre: ", default = vault.note_name(vim.fs.basename(path)) }, rename)
  end,
  historial = function()
    require("margen.history").pick_version()
  end,
  recuperar = function()
    require("margen.history").pick_deleted()
  end,
  pegar = function()
    -- Desde el margen, la hoja es la que lo contiene.
    local sheet = api.nvim_buf_get_name(0):gsub("^margen%-nota://%d+/", "")
    require("margen.clipboard").paste(sheet)
  end,
  pdf = function()
    vim.notify("Creando el PDF…")
    require("margen.export").pdf(api.nvim_get_current_buf(), function(path)
      vim.notify("PDF listo: " .. vim.fn.fnamemodify(path, ":~"))
      vim.ui.open(path)
    end)
  end,
  codigo = function()
    if not require("margen.code").open() then
      vim.notify("margen: pon el cursor en un bloque de código")
    end
  end,
  copiar = function()
    require("margen.code").copy()
  end,
  tabla = function(args)
    require("margen.table").insert(args)
  end,
  columna = function(args)
    require("margen.table").column(args)
  end,
  nota = function()
    require("margen.note").open()
  end,
  foco = function()
    require("margen.page").toggle_focus()
  end,
}

function M.command(input)
  local name, args = vim.trim(input.args):match("^(%S*)%s*(.*)$")
  local action = M.commands[name == "" and "notas" or name]
  if not action then
    return vim.notify("margen: no conozco " .. name, vim.log.levels.WARN)
  end
  -- Desde el margen, estas órdenes hablan de la hoja.
  if vim.tbl_contains({ "enlaces", "renombrar", "foco", "historial", "pdf" }, name) then
    require("margen.note").leave()
  end
  action(args)
end

function M.complete(lead)
  local names = vim.tbl_filter(function(name)
    return vim.startswith(name, lead)
  end, vim.tbl_keys(M.commands))
  table.sort(names)
  return names
end

---Colores de tree-sitter, sin que esconda las líneas ``` de un bloque: ahí va
---el nombre del lenguaje.
function M.highlight(buf)
  local ok = pcall(function()
    local source = {}
    for _, file in ipairs(vim.treesitter.query.get_files("markdown", "highlights")) do
      vim.list_extend(source, vim.fn.readfile(file))
    end
    local query = table.concat(source, "\n"):gsub('%(#set! conceal_lines "[^"]*"%)', "")
    vim.treesitter.highlighter.new(vim.treesitter.get_parser(buf, "markdown"), { queries = { markdown = query } })
    vim.b[buf].ts_highlight = true
  end)
  if not ok then
    pcall(vim.treesitter.start, buf, "markdown")
  end
end

---Teclas y opciones de una hoja.
function M.attach(buf)
  M.start()
  local page = require("margen.page")
  local keys = config.options.keys
  local function map(mode, lhs, rhs, desc, opts)
    vim.keymap.set(
      mode,
      lhs,
      rhs,
      vim.tbl_extend("force", { buffer = buf, silent = true, desc = "Margen: " .. desc }, opts or {})
    )
  end
  map("n", keys.margin, function()
    require("margen.note").open()
  end, "escribir al lado")
  map({ "n", "i" }, keys.margin_insert, function()
    require("margen.note").open()
  end, "escribir al lado")
  map("n", "gd", page.follow, "abrir enlace")
  map("n", keys.toggle, page.enter, "marcar la tarea o abrir el enlace")
  local list = require("margen.list")
  map("i", "<CR>", list.enter, "seguir la lista")
  map("i", "<Tab>", function()
    list.tab(1, "<Tab>")
  end, "bajar de nivel en la lista")
  map("i", "<S-Tab>", function()
    list.tab(-1, "<S-Tab>")
  end, "subir de nivel en la lista")
  local paragraph = require("margen.paragraph")
  map("n", "p", paragraph.put, "pegar tras las notas")
  for _, key in ipairs({ "J", "gJ" }) do
    map("n", key, function()
      paragraph.join(key, vim.fn.line("."), math.max(2, vim.v.count1))
    end, "unir párrafos")
    map("x", key, function()
      paragraph.join_visual(key)
    end, "unir párrafos")
  end
  map("n", keys.copy, function()
    require("margen.code").copy()
  end, "copiar el bloque de código")
  map({ "n", "i" }, keys.paste, M.commands.pegar, "pegar una captura")
  map({ "n", "i" }, keys.move_down, function()
    paragraph.move(1)
  end, "bajar el párrafo")
  map({ "n", "i" }, keys.move_up, function()
    paragraph.move(-1)
  end, "subir el párrafo")
  map("n", "o", list.below, "seguir la lista", { expr = true })
  -- Un párrafo es una sola línea: j y k se mueven por lo que ves.
  for _, key in ipairs({ "j", "k" }) do
    map({ "n", "x" }, key, "v:count == 0 ? 'g" .. key .. "' : '" .. key .. "'", "línea visible", { expr = true })
  end
  vim.bo[buf].textwidth = 0
  vim.bo[buf].formatlistpat = [[^\s*\%(\d\+[.)]\|[-*+>]\)\s\+]]
  vim.bo[buf].autoindent = true
  vim.bo[buf].expandtab = true
  vim.bo[buf].shiftwidth = 2
  -- Las listas las sigue `margen.list`, que también entiende tareas y números.
  vim.bo[buf].comments = ""
  M.highlight(buf)
  require("margen.lsp").attach(buf)
  local group = api.nvim_create_augroup("margen.buffer." .. buf, {})
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = group,
    buffer = buf,
    callback = function()
      page.changed(buf)
    end,
  })
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = group,
    buffer = buf,
    callback = page.cursor_moved,
  })
  api.nvim_create_autocmd("InsertEnter", { group = group, buffer = buf, callback = page.insert_enter })
  api.nvim_create_autocmd("InsertLeave", {
    group = group,
    buffer = buf,
    callback = function()
      require("margen.table").tidy()
      page.insert_leave()
    end,
  })
  api.nvim_create_autocmd("BufWritePre", {
    group = group,
    buffer = buf,
    callback = function(event)
      vim.fn.mkdir(vim.fs.dirname(vim.fn.fnamemodify(event.match, ":p")), "p")
    end,
  })
  api.nvim_create_autocmd("TextYankPost", { group = group, buffer = buf, callback = paragraph.yanked })
  api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = buf,
    callback = function()
      page.saved()
      require("margen.history").touch()
    end,
  })
  require("margen.history").touch()
  page.schedule()
end

local started = false
function M.start()
  if started then
    return
  end
  started = true
  local page, image, highlights = require("margen.page"), require("margen.image"), require("margen.highlights")
  highlights.setup()
  image.on_ready(page.schedule)
  local group = api.nvim_create_augroup("margen.ui", {})
  local function on(event, callback)
    api.nvim_create_autocmd(event, { group = group, callback = callback })
  end
  on("ColorScheme", function()
    highlights.setup()
    page.schedule()
  end)
  on({ "BufWinEnter", "WinResized", "WinClosed", "TabEnter", "VimResume" }, page.schedule)
  on("TermResponse", function(event)
    local sequence = type(event.data) == "table" and event.data.sequence or ""
    if image.lost(sequence) then
      vim.schedule(page.draw)
    end
  end)
  on("VimResized", function()
    image.forget()
    page.schedule()
  end)
  on("WinEnter", function()
    vim.schedule(page.bounce)
  end)
  on("QuitPre", page.before_quit)
  on("VimLeavePre", function()
    require("margen.history").commit(true)
  end)
  on({ "VimLeavePre", "VimSuspend" }, image.clear)

  local pending = false
  api.nvim_set_decoration_provider(api.nvim_create_namespace("margen.draw"), {
    on_end = function()
      if not pending then
        pending = true
        vim.schedule(function()
          pending = false
          page.draw()
        end)
      end
    end,
  })
end

return M
