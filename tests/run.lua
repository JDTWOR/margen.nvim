-- nvim --clean -l tests/run.lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))))
vim.opt.rtp:prepend(root)
vim.cmd.source(root .. "/plugin/margen.lua")
vim.o.columns, vim.o.lines = 140, 40
vim.o.swapfile = false

local text = require("margen.text")
local page_module = require("margen.page")
local note_module = require("margen.note")
local vault = require("margen.vault")

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
tmp = vim.uv.fs_realpath(tmp)

local passed, failed = 0, 0
local function test(name, run)
  local ok, err = xpcall(run, debug.traceback)
  passed, failed = passed + (ok and 1 or 0), failed + (ok and 0 or 1)
  if not ok then
    print("FALLA " .. name .. "\n" .. err .. "\n")
  end
end
local function eq(expected, actual)
  if not vim.deep_equal(expected, actual) then
    error("\nesperado: " .. vim.inspect(expected) .. "\nobtenido: " .. vim.inspect(actual), 2)
  end
end
local function settle()
  vim.wait(20)
end
local function keys(input)
  vim.api.nvim_feedkeys(vim.keycode(input), "mtx", false)
  settle()
end
local function open(name, lines)
  vim.cmd("silent! only")
  vim.fn.writefile(lines, tmp .. "/" .. name)
  vault.forget()
  vim.cmd.edit(tmp .. "/" .. name)
  settle()
  return assert(page_module.get(), "no se abrió la hoja")
end
local function buffer()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end
local function margin(page)
  page_module.draw()
  return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(page.right), 0, -1, false)
end
local SAMPLE =
  { "# Título", "", "Primer párrafo.", ">> una nota", ">> otra línea", "", "Segundo [[Otra]].", "", "Fin." }

test("las notas acompañan al párrafo anterior", function()
  local doc = text.parse(SAMPLE)
  eq(1, #doc.notes)
  eq(3, doc.notes[1].anchor)
  eq({ "una nota", "otra línea" }, doc.notes[1].lines)
  doc = text.parse({ ">> huérfana", "", "a", "", ">> lejos", "```", ">> código", "# no", "```" })
  eq(nil, doc.notes[1].anchor)
  eq(3, doc.notes[2].anchor)
  eq(2, #doc.notes)
  eq({}, doc.headings)
end)

test("las notas apiladas no se pisan", function()
  local blocks = text.stack({ { row = 0, height = 4 }, { row = 2, height = 1 }, { row = 20, height = 1 } })
  eq(
    { 0, 5, 20 },
    vim.tbl_map(function(block)
      return block.row
    end, blocks)
  )
end)

test("la nota del párrafo actual no se mueve", function()
  local blocks = text.stack({ { row = 0, height = 4 }, { row = 2, height = 1 }, { row = 3, height = 1 } }, 2)
  eq({ -3, 2, 4 }, { blocks[1].row, blocks[2].row, blocks[3].row })
end)

test("guardar una hoja nueva crea su carpeta", function()
  vim.cmd("silent! only")
  vim.cmd("Margen nueva " .. tmp .. "/sub/Hoja nueva")
  settle()
  eq({ "# Hoja nueva", "", "" }, buffer())
  eq(nil, vim.uv.fs_stat(tmp .. "/sub"))
  vim.cmd("silent write")
  eq("# Hoja nueva", vim.fn.readfile(tmp .. "/sub/Hoja nueva.margen")[1])
end)

test("cada nivel de título tiene su color, distinto del de los enlaces", function()
  local colors = require("margen.highlights").title_colors
  for name, fg in pairs({ Constant = 0xB57BFF, Special = 0xFF5CC0, DiagnosticWarn = 0xFFA94D, Identifier = 0xD3B5FF }) do
    vim.api.nvim_set_hl(0, name, { fg = fg })
  end
  vim.api.nvim_set_hl(0, "@markup.link", { fg = 0x4FE3FF })
  eq({ 0xB57BFF, 0xFF5CC0, 0xFFA94D, 0xD3B5FF }, colors())
  -- Si dos grupos del tema coinciden, se busca otro.
  vim.api.nvim_set_hl(0, "Special", { fg = 0xB57BFF })
  vim.api.nvim_set_hl(0, "String", { fg = 0xF3FF6B })
  eq(0xF3FF6B, colors()[2])
end)

test("reparte el ancho exacto en cualquier ventana", function()
  for total = 1, 300 do
    local left, right, with_margin = page_module.measure(total)
    local center = total - (left and left + 1 or 0) - (right and right + 1 or 0)
    assert(center > 0 and (not left or left > 0) and (not right or right > 0), "ancho " .. total)
    if with_margin then
      eq(66, center)
      assert(right >= 34)
    end
  end
end)

test("abre la hoja centrada, con la nota al lado y no en el texto", function()
  local page = open("uno.margen", SAMPLE)
  eq(3, #vim.api.nvim_tabpage_list_wins(0))
  eq(66, vim.api.nvim_win_get_width(page.win))
  eq(3, vim.api.nvim_win_get_cursor(0)[1])
  local lines = margin(page)
  local row = vim.fn.screenpos(page.win, 3, 1).row - vim.fn.getwininfo(page.win)[1].winrow
  eq("  │ una nota", vim.trim(lines[row + 1]) ~= "" and lines[row + 1]:gsub("%s+$", "") or "")
  -- Título de 3 filas, vacía, párrafo, vacía: las notas no ocupan sitio.
  eq(row + 2, vim.fn.screenpos(page.win, 7, 1).row - vim.fn.getwininfo(page.win)[1].winrow)
end)

test("el cursor salta las notas en los dos sentidos", function()
  open("saltar.margen", SAMPLE)
  keys("3G")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  page_module.cursor_moved()
  eq(6, vim.api.nvim_win_get_cursor(0)[1])
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  page_module.cursor_moved()
  eq(3, vim.api.nvim_win_get_cursor(0)[1])
end)

test("escribir en el margen y volver a la misma letra", function()
  local page = open("escribir.margen", SAMPLE)
  vim.api.nvim_win_set_cursor(0, { 7, 4 })
  local note = note_module.open()
  vim.api.nvim_buf_set_lines(note.buf, 0, -1, false, { "hola", "", "fin", "" })
  note:sync()
  note:close()
  vim.cmd.stopinsert()
  settle()
  eq({ "Segundo [[Otra]].", ">> hola", ">>", ">> fin", "", "Fin." }, vim.list_slice(buffer(), 7))
  eq({ 7, 4 }, vim.api.nvim_win_get_cursor(0))
  eq(page.win, vim.api.nvim_get_current_win())
  vim.cmd("silent undo")
  eq(SAMPLE, buffer())
end)

test(":wq en el margen guarda la hoja y vuelve a ella", function()
  local page = open("wq.margen", SAMPLE)
  keys("3G")
  local note = note_module.open()
  vim.cmd.stopinsert()
  settle()
  eq(2, vim.api.nvim_win_get_cursor(note.win)[1])
  vim.api.nvim_buf_set_lines(note.buf, 1, 2, false, { "cambiada" })
  vim.cmd("silent wq")
  settle()
  eq(">> cambiada", vim.fn.readfile(tmp .. "/wq.margen")[5])
  eq(page.win, vim.api.nvim_get_current_win())
  eq(nil, page.note)
end)

test("editar y borrar una nota existente", function()
  open("borrar.margen", SAMPLE)
  keys("3G")
  local note = note_module.open()
  eq({ "una nota", "otra línea" }, vim.api.nvim_buf_get_lines(note.buf, 0, -1, false))
  vim.api.nvim_buf_set_lines(note.buf, 0, -1, false, {})
  note:close()
  eq({ "Primer párrafo.", "", "Segundo [[Otra]]." }, vim.list_slice(buffer(), 3, 5))
end)

test("abrir y cerrar el margen sin escribir no cambia nada", function()
  open("nada.margen", { "a", ">>pegada", "b" })
  for _, line in ipairs({ 1, 3 }) do
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    note_module.open():close()
  end
  vim.cmd.stopinsert()
  settle()
  eq({ "a", ">>pegada", "b" }, buffer())
  eq(false, vim.bo.modified)
end)

test("un cambio externo no se pisa", function()
  local page = open("externo.margen", SAMPLE)
  keys("3G")
  local note = note_module.open()
  vim.api.nvim_buf_set_lines(page.buf, 3, 4, false, { ">> de fuera" })
  vim.api.nvim_buf_set_lines(note.buf, 0, -1, false, { "mía" })
  local notify = vim.notify
  vim.notify = function() end
  note:close()
  vim.notify = notify
  eq(">> de fuera", vim.api.nvim_buf_get_lines(page.buf, 3, 4, false)[1])
  eq("mía\n", vim.fn.getreg('"'))
end)

test("los lados se van con la hoja y no atrapan el cursor", function()
  local page = open("lados.margen", SAMPLE)
  vim.api.nvim_set_current_win(page.right)
  settle()
  eq(page.win, vim.api.nvim_get_current_win())
  vim.cmd("topleft 20vnew")
  settle()
  local other = vim.api.nvim_get_current_win()
  vim.api.nvim_set_current_win(page.win)
  settle()
  vim.cmd("wincmd h")
  settle()
  eq(other, vim.api.nvim_get_current_win())
  vim.cmd("bwipeout!")
  settle()
  vim.fn.writefile({ "x" }, tmp .. "/otro.txt")
  vim.cmd.edit(tmp .. "/otro.txt")
  settle()
  eq(1, #vim.api.nvim_tabpage_list_wins(0))
  eq(140, vim.api.nvim_win_get_width(0))
  vim.cmd("edit #")
  settle()
  eq(3, #vim.api.nvim_tabpage_list_wins(0))
end)

test("sin sitio, la nota queda debajo del párrafo", function()
  vim.o.columns = 80
  local page = open("estrecha.margen", SAMPLE)
  eq(true, page.inline)
  local win = vim.fn.getwininfo(page.win)[1]
  local gap = vim.fn.screenpos(page.win, 7, 1).row - vim.fn.screenpos(page.win, 3, 1).row
  eq(4, gap)
  assert(win.width >= 60)
  for _, columns in ipairs({ 30, 70, 101, 103, 200, 140 }) do
    vim.o.columns = columns
    -- Como en un cambio de tamaño real. Neovim 0.12 se cae si se encadenan sin esto.
    settle()
    page_module.update()
    page_module.draw()
    note_module.open():close()
  end
end)

local function vault_with(files)
  local dir = tmp .. "/" .. vim.uv.hrtime()
  for name, lines in pairs(files) do
    vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
    vim.fn.writefile(lines, dir .. "/" .. name)
  end
  vim.cmd("silent! only")
  require("margen").setup({ vault = dir })
  vault.forget()
  return dir
end

test("el margen dice qué hojas enlazan aquí", function()
  local dir = vault_with({
    ["Rust.margen"] = { "# Rust", "", "Texto." },
    ["Diario.margen"] = { "Hoy: [[Rust]] y [[rust#Dueños|otra vez]]." },
    ["sub/Go.margen"] = { "Como [en Rust](../Rust.margen).", "```", "[[Rust]]", "```", "[[Rustico]]" },
  })
  vim.cmd.edit(dir .. "/Rust.margen")
  settle()
  local page = page_module.get()
  eq(3, #vault.backlinks(dir .. "/Rust.margen"))
  assert(margin(page)[1]:find("← ", 1, true), margin(page)[1])
  assert(margin(page)[1]:find("Diario", 1, true) and margin(page)[1]:find("Go", 1, true))
end)

test("renombrar cambia los enlaces y conserva lo demás", function()
  local dir = vault_with({
    ["Rust.margen"] = { "# Rust", "", "Texto." },
    ["Diario.margen"] = { "Hoy: [[Rust]] y [[Rust#Dueños|otra vez]], no [[Rustico]]." },
    ["sub/Go.margen"] = { "Como [en Rust](../Rust.margen)." },
    ["Existe.margen"] = { "x" },
  })
  vim.cmd.edit(dir .. "/Diario.margen")
  vim.cmd.edit(dir .. "/Rust.margen")
  settle()
  assert(vault.rename(dir .. "/Rust.margen", "Existe"):find("ya existe"))
  assert(vault.rename(dir .. "/Rust.margen", "a/b"))
  vim.api.nvim_buf_set_lines(0, 2, 3, false, { "sin guardar" })
  assert(vault.rename(dir .. "/Rust.margen", "Oxido"):find("guarda antes"))
  vim.cmd("silent write")
  eq(nil, vault.rename(dir .. "/Rust.margen", "Óxido (2)"))
  settle()
  eq({ "# Óxido (2)", "", "sin guardar" }, vim.fn.readfile(dir .. "/Óxido (2).margen"))
  eq(dir .. "/Óxido (2).margen", vim.api.nvim_buf_get_name(0))
  eq(nil, vim.uv.fs_stat(dir .. "/Rust.margen"))
  eq(
    { "Hoy: [[Óxido (2)]] y [[Óxido (2)#Dueños|otra vez]], no [[Rustico]]." },
    vim.fn.readfile(dir .. "/Diario.margen")
  )
  vault.forget()
  eq(3, #vault.backlinks(dir .. "/Óxido (2).margen"))
  vim.cmd.edit(dir .. "/Diario.margen")
  assert(buffer()[1]:find("Óxido", 1, true))
  eq(false, vim.bo.modified)
end)

test("completa hojas, títulos e imágenes", function()
  local dir = vault_with({
    ["Rust.margen"] = { "# Rust", "", "## Dueños" },
    ["Diario.margen"] = { "x" },
    ["foto.png"] = { "" },
  })
  local lsp = require("margen.lsp")
  local function labels(before, after)
    local position = { line = 0, character = #before }
    local items = lsp.items(before, after or "", position, dir .. "/Diario.margen")
    return vim.tbl_map(function(item)
      return item.textEdit.newText
    end, items), items[1]
  end
  eq({ "Rust]]" }, (labels("voy a [[Ru")))
  local closed, item = labels("voy a [[Ru", "]] y")
  eq({ "Rust]]" }, closed)
  eq(12, item.textEdit.range["end"].character)
  eq({ "foto.png]]" }, (labels("![[")))
  local titles, first = labels("[[Rust#D")
  eq({ "Rust]]", "Dueños]]" }, titles)
  eq(7, first.textEdit.range.start.character)
  eq({}, (labels("sin enlace")))
  vim.cmd.edit(dir .. "/Rust.margen")
  settle()
  local client = assert(vim.lsp.get_clients({ bufnr = 0, name = "margen" })[1])
  local params = { textDocument = { uri = vim.uri_from_bufnr(0) } }
  local symbols = client:request_sync("textDocument/documentSymbol", params, 1000, 0).result
  eq("Dueños", symbols[1].children[1].name)
end)

test("Enter sigue la lista, la termina y marca tareas", function()
  open("lista.margen", { "Lista", "" })
  keys("Go- [x] uno<CR>dos<CR><CR>fin<Esc>")
  eq({ "Lista", "", "- [x] uno", "- [ ] dos", "fin" }, buffer())
  keys("4G<CR>")
  eq("- [x] dos", buffer()[4])
  keys("4G<CR>")
  eq("- [ ] dos", buffer()[4])
  keys("Go9. nueve<CR>diez<Esc>o11<Esc>")
  eq({ "9. nueve", "10. diez", "11. 11" }, vim.list_slice(buffer(), 6, 8))
  keys("Go<C-u>texto<CR>más<Esc>")
  eq({ "texto", "más" }, vim.list_slice(buffer(), 9, 10))
end)

test("gd llega al título enlazado", function()
  local dir = vault_with({
    ["Rust.margen"] = { "# Rust", "", "Texto.", "", "## Dueños", "", "Uno." },
    ["Diario.margen"] = { "Ver [[Rust#dueños]]." },
  })
  vim.cmd.edit(dir .. "/Diario.margen")
  settle()
  keys("0gd")
  eq(dir .. "/Rust.margen", vim.api.nvim_buf_get_name(0))
  eq(5, vim.api.nvim_win_get_cursor(0)[1])
end)

test("apuntar deja la idea en la hoja de hoy y el contexto al margen", function()
  local dir = vault_with({ ["a.margen"] = { "x" } })
  local daily = require("margen.daily")
  local notify = vim.notify
  vim.notify = function() end
  local path = daily.sheet()
  eq("Martes 29 de diciembre", select(2, daily.sheet(os.time({ year = 2026, month = 12, day = 29 }))))
  eq(dir .. "/diario/", path:sub(1, #dir + 8))
  daily.jot("primera", "main.rs:4")
  local lines = vim.fn.readfile(path)
  eq("primera", lines[3])
  assert(lines[4]:match("^>> %d%d:%d%d · main%.rs:4$"), lines[4])
  -- Abierta y sin cambios se guarda; a medio escribir, solo se añade.
  vim.cmd.edit(path)
  settle()
  daily.jot("segunda")
  eq("segunda", vim.fn.readfile(path)[6])
  eq(false, vim.bo.modified)
  vim.api.nvim_buf_set_lines(0, 2, 3, false, { "a medias" })
  daily.jot("tercera")
  vim.notify = notify
  eq(true, vim.bo.modified)
  eq("tercera", buffer()[9])
  eq("primera", vim.fn.readfile(path)[3])
  vim.cmd("silent write")
end)

test("una nota lejana no obliga a medir toda la hoja", function()
  local lines = { "# Larga", "", "Aquí.", ">> lejana", "" }
  for i = 1, 1500 do
    vim.list_extend(lines, { "Párrafo " .. i .. " con **negrita**.", "" })
  end
  local page = open("larga.margen", lines)
  local measured, original = 0, vim.api.nvim_win_text_height
  vim.api.nvim_win_text_height = function(win, opts)
    measured = math.max(measured, opts.end_row - opts.start_row)
    return original(win, opts)
  end
  keys("G")
  page_module.draw() -- Aún no se ha enterado de que el cursor se movió.
  page_module.cursor_moved()
  page_module.draw()
  vim.api.nvim_win_text_height = original
  assert(measured <= 60, measured)
  eq(#lines, page.cursor)
end)

test("las notas siguen a su párrafo", function()
  local BASE = { "# T", "", "Uno.", ">> n1", "", "Dos.", ">> n2", "", "Tres." }
  local function after(at, input, expected, lines)
    vim.cmd("silent! bwipeout! sigue.margen")
    settle()
    local page = open("sigue.margen", lines or BASE)
    vim.api.nvim_win_set_cursor(0, { at, 0 })
    page_module.cursor_moved()
    for _, part in ipairs(type(input) == "table" and input or { input }) do
      keys(part)
    end
    eq(expected, table.concat(buffer(), "|"))
    return page
  end
  after(6, "dd", "# T||Uno.|>> n1|||Tres.")
  after(6, { "dd", "u" }, table.concat(BASE, "|"))
  after(6, { "dd", "u", "<C-r>" }, "# T||Uno.|>> n1|||Tres.")
  after(3, { "dd", "Gp" }, "# T|||Dos.|>> n2||Tres.|Uno.|>> n1")
  after(3, "ddGp", "# T|||Dos.|>> n2||Tres.|Uno.|>> n1")
  after(3, { '"add', 'G"ap' }, "# T|||Dos.|>> n2||Tres.|Uno.|>> n1")
  after(6, { "yy", "3Gp" }, "# T||Uno.|>> n1|Dos.|>> n2||Dos.|>> n2||Tres.")
  after(6, "Vd", "# T||Uno.|>> n1|||Tres.")
  after(6, "dap", "# T||Uno.|>> n1||Tres.")
  after(6, "ccCambiado<Esc>", "# T||Uno.|>> n1||Cambiado|>> n2||Tres.")
  after(6, "0D", "# T||Uno.|>> n1|||>> n2||Tres.")
  eq(6, page_module.get().doc.notes[2].anchor)
  after(3, "onuevo<Esc>", "# T||Uno.|>> n1|nuevo||Dos.|>> n2||Tres.")
  after(3, "A<CR><CR>nuevo<Esc>", "# T||Uno.|>> n1||nuevo||Dos.|>> n2||Tres.")
  after(1, "0fsi<CR><Esc>", "Uno do|>> n|s.", { "Uno dos.", ">> n" })
  after(1, "J", "Uno. Dos.|>> n1|>> n2|Tres.", { "Uno.", ">> n1", "Dos.", ">> n2", "Tres." })
  after(1, { "J", "u" }, "Uno.|>> n1|Dos.", { "Uno.", ">> n1", "Dos." })
  after(1, "VGJ", "Uno. Dos.|>> n1", { "Uno.", ">> n1", "Dos." })
  after(3, "<M-j>", "# T||Dos.|>> n2||Uno.|>> n1||Tres.")
  after(6, "<M-k>", "# T||Dos.|>> n2||Uno.|>> n1||Tres.")
  after(9, "<M-j>", table.concat(BASE, "|"))
  after(1, "dd", "a|>> b|```|c", { "```", "a", ">> b", "```", "c" })
end)

test("cerrar la hoja con :bd no te deja en el margen", function()
  open("antes.margen", { "Antes." })
  local page = open("cierra.margen", SAMPLE)
  vim.cmd("bdelete")
  settle()
  eq("antes.margen", vim.fn.expand("%:t"))
  assert(page_module.get() and page_module.get() ~= page)
  eq(3, #vim.api.nvim_tabpage_list_wins(0))
end)

test("Tab cambia el nivel de una lista", function()
  open("niveles.margen", { "1. uno", "" })
  keys("jcc2. dos<Tab><CR>tres<S-Tab><CR>x<Tab><CR><CR><CR>fin<Esc>")
  eq({ "1. uno", "  1. dos", "2. tres", "  1. x", "fin" }, buffer())
end)

test("el historial guarda, vuelve atrás y recupera", function()
  local dir = vault_with({ ["Idea.margen"] = { "# Idea", "", "Primera." } })
  require("margen").setup({ vault = dir, history = true })
  local history = require("margen.history")
  vim.cmd.edit(dir .. "/Idea.margen")
  settle()
  eq(1, #history.versions(dir .. "/Idea.margen"))
  vim.api.nvim_buf_set_lines(0, 2, 3, false, { "Segunda «ñ»." })
  vim.cmd("silent write")
  local versions = history.versions(dir .. "/Idea.margen")
  eq(2, #versions)
  eq(nil, vault.rename(dir .. "/Idea.margen", "Otra ñ"))
  versions = history.versions(dir .. "/Otra ñ.margen")
  eq(3, #versions)
  assert(history.restore(0, versions[3]))
  eq({ "# Idea", "", "Primera." }, buffer())
  vim.cmd("silent undo")
  eq("Segunda «ñ».", buffer()[3])
  vim.cmd("bwipeout!")
  vim.fn.delete(dir .. "/Otra ñ.margen")
  local gone = history.deleted()
  eq(1, #gone)
  local path = assert(history.recover(gone[1]))
  eq("Segunda «ñ».", vim.fn.readfile(path)[3])
  -- Dentro de otro repositorio no se crea nada.
  vim.fn.mkdir(dir .. "/dentro")
  require("margen").setup({ vault = dir .. "/dentro", history = true })
  local notify = vim.notify
  vim.notify = function() end
  history.touch()
  history.commit(true)
  vim.notify = notify
  eq(nil, vim.uv.fs_stat(dir .. "/dentro/.git"))
  require("margen").setup({ vault = dir })
end)

test("tablas, líneas y marcas se leen fuera del código", function()
  local doc =
    text.parse({ "| a | b |", "| - | - |", "| 1 | 2 |", "", "---", "```", "| x |", "| - |", "```", "a", "---" })
  eq({ { first = 1, last = 3 } }, doc.tables)
  eq({ [5] = true }, doc.rules)
  eq({ 6, 6, nil }, { doc.code[6], doc.code[9], doc.code[10] })
  local tables = require("margen.table")
  local function plain(lines, width)
    return vim.tbl_map(function(rows)
      return vim.tbl_map(function(line)
        return (
          table
            .concat(vim.tbl_map(function(chunk)
              return chunk[1]
            end, line))
            :gsub("%s+$", "")
        )
      end, rows)
    end, tables.render(lines, width))
  end
  local rows = { "| Tema | **H** |", "|---|--:|", "| Ñandú | 3 |", "| solo |" }
  eq(
    { { "  Tema  │ H" }, { " ───────┼───" }, { "  Ñandú │ 3" }, { "  solo  │" } },
    plain(rows, 40)
  )
  rows = { "| a | total |", "|---|--:|", "| una frase algo larga | 3 |", "| b | 45 |" }
  eq({
    { "  a          │ total" },
    { " ────────────┼───────" },
    { "  una frase  │     3", "  algo larga │", "             │" },
    { "  b          │    45" },
  }, plain(rows, 22))
  eq(nil, tables.render(rows, 8))
end)

test("pegar guarda la captura y la pone bajo el párrafo", function()
  local dir = vault_with({ ["a.margen"] = { "Uno.", ">> n", "Dos." } })
  vim.cmd.edit(dir .. "/a.margen")
  settle()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local clipboard = require("margen.clipboard")
  local image = clipboard.image
  clipboard.image = function()
    return "\137PNG prueba"
  end
  require("margen").commands.pegar()
  require("margen").commands.pegar()
  clipboard.image = image
  local lines = buffer()
  eq({ "Uno.", ">> n", "" }, vim.list_slice(lines, 1, 3))
  local name = assert(lines[4]:match("^!%[%[(captura%-.-%.png)%]%]$"))
  eq(dir .. "/img/" .. name, vault.resolve(name, dir .. "/a.margen"))
  assert(lines[6]:match("^!%[%[captura") and lines[6] ~= lines[4])
  eq("Dos.", lines[8])
  vim.cmd("silent write")
end)

test("el PDF lleva cada nota junto a su párrafo y escapa el texto", function()
  local export = require("margen.export")
  local html = export.html({
    "# T & <b>",
    "",
    "Uno **dos** [web](https://e.com/?a=1&b=2) <script>.",
    ">> nota <i>",
    "",
    "- [x] hecho",
    ">> al punto",
    "- otro",
    "",
    "```lua",
    ">> código",
    "```",
    "> cita",
    "> sigue",
    "| a | b |",
    "| - | - |",
    "| 1 | 2 |",
    "",
    "---",
  }, tmp .. "/x.margen")
  local function has(part)
    assert(html:find(part, 1, true), part .. "\n" .. html)
  end
  has("<h1>T &amp; &lt;b&gt;</h1>")
  has(
    'Uno <strong>dos</strong> <a class="link" href="https://e.com/?a=1&amp;b=2">web</a> &lt;script&gt;.</p></div><aside><div>nota &lt;i&gt;</div></aside>'
  )
  has('<span class="done">hecho</span></div></div><aside><div>al punto</div></aside>')
  has("<pre>&gt;&gt; código</pre>")
  has("<blockquote>cita<br>sigue</blockquote>")
  has("<tr><td>1</td><td>2</td></tr>")
  has("<hr>")
end)

test("títulos e imágenes siguen en su sitio al bajar fila a fila", function()
  local image = require("margen.image")
  local supported, title, picture, sync = image.supported, image.title, image.picture, image.sync
  image.supported = function()
    return true
  end
  image.sync = function() end
  image.title = function(_, rows)
    return { path = "x", cols = 5, rows = rows }
  end
  image.picture = function()
    return { path = "y", cols = 30, rows = 12 }
  end
  local lines = { "# T", "", "Uno.", ">> n", "", "## Dos", "", "![[foto.png]]", "", "Tres.", ">> n", "", "Cuatro." }
  for i = 1, 60 do
    vim.list_extend(lines, { "", "Relleno " .. i })
  end
  vim.fn.writefile({ "" }, tmp .. "/foto.png")
  local page = open("baja.margen", lines)
  local wrong, checked = {}, 0
  vim.cmd("normal! gg0")
  for step = 1, 45 do
    vim.cmd("redraw")
    local view = vim.fn.winsaveview()
    view.row = vim.fn.getwininfo(page.win)[1].winrow
    -- Distancias fijas: 3 + 1 filas del título, 1 + 1, 2 + 1, 12 + 1 y 1 + 1.
    local rows = {}
    for _, line in ipairs({ 1, 3, 6, 8, 10, 13 }) do
      rows[#rows + 1] = page_module.row_of(page, line, view) or false -- Muy lejos.
    end
    for i, gap in ipairs({ 4, 2, 3, 13, 2 }) do
      checked = checked + (rows[i] and rows[i + 1] and 1 or 0)
      if rows[i] and rows[i + 1] and rows[i + 1] - rows[i] ~= gap then
        wrong[#wrong + 1] = { step, i, rows[i + 1] - rows[i], view.topline, view.topfill }
      end
    end
    vim.cmd("normal! " .. vim.keycode("<C-e>"))
  end
  image.supported, image.title, image.picture, image.sync = supported, title, picture, sync
  eq({}, wrong)
  assert(checked > 150, checked)
end)

test("una tabla se escribe con Tab y Enter y queda alineada", function()
  open("tabla.margen", { "Uno.", "" })
  keys("Go| Mes | Gasto |<CR>Enero<Tab>1.200<Tab>Feb<Tab>85<CR><CR>fin<Esc>")
  eq(
    { "Uno.", "", "| Mes   | Gasto |", "| ----- | ----- |", "| Enero | 1.200 |", "| Feb   | 85    |", "", "fin" },
    buffer()
  )
  keys("5G0A<S-Tab><S-Tab><S-Tab> x<Esc>")
  eq("| Mes x | Gasto |", buffer()[3])
  vim.api.nvim_win_set_cursor(0, { 5, 2 })
  require("margen").commands.columna("derecha")
  eq(
    { "| Gasto | Mes x |", "| ----- | ----- |", "| 1.200 | Enero |", "| 85    | Feb   |" },
    vim.list_slice(buffer(), 3, 6)
  )
  require("margen").commands.columna("nueva")
  eq("| 1.200 | Enero |     |", buffer()[5])
  require("margen").commands.columna("borrar")
  eq("| 1.200 | Enero |", buffer()[5])
  local tables = require("margen.table")
  eq(
    { "| a\\|b | número |", "| :--- | -----: |", "| ñ    |      1 |" },
    tables.format({ "|a\\|b|número|", "|:-|-:|", "|ñ|1|" }, 80)
  )
  open("nueva.margen", { "Uno.", ">> n", "", "Dos." })
  require("margen").commands.tabla("2x1")
  eq({
    "Uno.",
    ">> n",
    "",
    "| Columna 1 | Columna 2 |",
    "| --------- | --------- |",
    "|           |           |",
    "",
    "Dos.",
  }, buffer())
  -- En el código, `|` es solo texto.
  open("codigo.margen", { "```", "| a |", "```" })
  keys("2GA<CR>x<Esc>")
  eq({ "```", "| a |", "x", "```" }, buffer())
end)

test("un bloque de código se edita aparte y vuelve a la hoja", function()
  local page = open("bloque.margen", { "Uno.", "", "```lua", "local a = 1", "```", "", "Dos." })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  keys("<CR>")
  eq("lua", vim.bo.filetype)
  keys("olocal b = 2<Esc>")
  vim.cmd.doautocmd("TextChanged") -- Sin bucle principal, Neovim no lo lanza.
  eq(
    { "```lua", "local a = 1", "local b = 2", "```" },
    vim.list_slice(vim.api.nvim_buf_get_lines(page.buf, 0, -1, false), 3, 6)
  )
  -- Si el código trae sus propias comillas, el bloque no se rompe.
  keys("o```<Esc>")
  settle()
  keys("<Esc>")
  settle()
  eq(page.win, vim.api.nvim_get_current_win())
  eq({ "````lua", "local a = 1", "local b = 2", "```", "````" }, vim.list_slice(buffer(), 3, 7))
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  keys("gy")
  eq({ "local a = 1", "local b = 2", "```" }, vim.fn.getreg('"', 1, true))
end)

test("los diagramas se escriben con frases", function()
  local diagram = require("margen.diagram")
  eq(
    'graph LR\n  n1["Idea"]\n  n2{"¿Vale 100%?"}\n  n1 --> n2\n  n3["Hoja"]\n  n2 -.->|sí ¦ claro| n3',
    (diagram.translate("flujo", { "Idea -> ¿Vale 100%?", "", "¿Vale 100%? --> Hoja: sí | claro" }))
  )
  eq(
    "sequenceDiagram\n  participant p1 as Ana\n  participant p2 as Luis\n  p1->>p2: hola: ¿qué tal?\n  p2-->>p1: bien",
    (diagram.translate("secuencia", { "Ana -> Luis: hola: ¿qué tal?", "Luis --> Ana: bien" }))
  )
  eq(
    'mindmap\n  m1(("Rust"))\n    m2["Dueños"]\n    m3["Tipos"]',
    (diagram.translate("mapa", { "Rust", "  - Dueños", "  - Tipos" }))
  )
  local _, problem = diagram.translate("flujo", { "A -> B", "B -> " })
  eq("línea 2: falta un nombre junto a la flecha", problem)
  eq(nil, diagram.engine("rust"))
  if diagram.available() then
    for lang, lines in pairs({ flujo = { "A -> B: x" }, secuencia = { "A -> B: x" }, mapa = { "A", "  B" } }) do
      local svg = diagram.svg(lang, lines)
      eq(true, svg ~= nil and svg:match('^<svg[^>]*width="[%d.]+"') ~= nil)
    end
  end
end)

test("un diagrama dibujado se borra y se salta entero", function()
  local diagram = require("margen.diagram")
  local original = diagram.picture
  diagram.picture = function()
    return { path = "x.png", cols = 10, rows = 4 }
  end
  local page = open("dibujo.margen", { "Uno.", "", "```flujo", "A -> B", "```", "", "Dos." })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  settle()
  local seen = { page.hidden[3] or 0, page.hidden[4], page.hidden[5] }
  keys("j")
  require("margen.page").cursor_moved()
  local after = vim.fn.line(".")
  keys("k")
  require("margen.page").cursor_moved()
  local back = vim.fn.line(".")
  keys("dd")
  settle()
  local rest = buffer()
  diagram.picture = original
  eq({ 0, 3, 3 }, seen)
  eq({ 6, 3 }, { after, back })
  eq({ "Uno.", "", "", "Dos." }, rest)
end)

vim.fn.delete(tmp, "rf")
print(("%d bien, %d mal"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
