-- La hoja: el buffer del archivo en una columna centrada, con el margen a la
-- derecha. Los lados son ventanas auxiliares porque en Neovim el texto solo se
-- ajusta al ancho de su ventana. El buffer es el de siempre: nada se copia.
local config = require("margen.config")
local diagram = require("margen.diagram")
local highlights = require("margen.highlights")
local image = require("margen.image")
local markdown = require("margen.markdown")
local tables = require("margen.table")
local text = require("margen.text")
local vault = require("margen.vault")

local api = vim.api
local M = {}

local ns = api.nvim_create_namespace("margen")
local ns_margin = api.nvim_create_namespace("margen.margin")

local GAP = 3 -- Aire entre el texto y la barra del margen.
local TITLE_ROWS = { 3, 2, 2 }
local TITLE_SCALE = { nil, nil, 0.72 }
-- Medir líneas fuera de pantalla obliga a Neovim a analizarlas una a una.
local FAR = 60

---@class margen.Page
---@field win integer
---@field buf integer
---@field left? integer
---@field right? integer
---@field inline? boolean sin sitio para el margen: las notas van debajo
local pages = {} ---@type table<integer, margen.Page>
local busy = false

local function valid(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

function M.get(win)
  return pages[(win == nil or win == 0) and api.nvim_get_current_win() or win]
end

function M.is_side(win)
  return vim.w[win].margen_side ~= nil
end

local function is_page(win)
  local buf = api.nvim_win_get_buf(win)
  return vim.bo[buf].filetype == "margen"
    and vim.bo[buf].buftype == ""
    and not vim.wo[win].diff
    and api.nvim_win_get_config(win).relative == ""
end

local function set_options(win, options)
  for name, value in pairs(options) do
    vim.wo[win][0][name] = value
  end
end

local QUIET = {
  number = false,
  relativenumber = false,
  signcolumn = "no",
  foldcolumn = "0",
  statuscolumn = "",
  foldenable = false,
  cursorline = false,
  cursorcolumn = false,
  colorcolumn = "",
  list = false,
  spell = false,
  fillchars = "eob: ,vert: ,lastline: ",
}

local PAGE = vim.tbl_extend("force", QUIET, {
  wrap = true,
  linebreak = true,
  breakindent = true,
  breakindentopt = "list:-1",
  showbreak = "",
  conceallevel = 2,
  -- Los símbolos solo aparecen en la línea donde escribes.
  concealcursor = "nc",
  smoothscroll = true,
})

local function open_side(page, direction, width)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "margenlado"
  local win = api.nvim_open_win(buf, false, { split = direction, win = page.win, width = math.max(1, width) })
  vim.w[win].margen_side = page.win
  set_options(win, vim.tbl_extend("force", QUIET, { wrap = false }))
  -- El separador derecho es la frontera con otras ventanas: ese sí se ve.
  vim.wo[win][0].fillchars = direction == "left" and "eob: ,vert: " or "eob: "
  vim.wo[win].winfixwidth = true
  vim.wo[win].winhighlight = "StatusLine:Normal,StatusLineNC:Normal"
  vim.wo[win].statusline = " "
  return win
end

---Un lado que se quedó solo, porque su hoja se cerró, pasa a ser una ventana
---normal con el buffer que hubiera antes.
function M.release(win)
  vim.w[win].margen_side = nil
  vim.schedule(function()
    if valid(win) then
      M.revive(win)
    end
  end)
end

function M.revive(win)
  vim.wo[win].winfixwidth = false
  vim.wo[win].winhighlight = ""
  vim.wo[win].statusline = ""
  local buffers = vim.tbl_filter(function(info)
    return info.name ~= ""
  end, vim.fn.getbufinfo({ buflisted = 1 }))
  table.sort(buffers, function(a, b)
    return a.lastused > b.lastused
  end)
  api.nvim_win_set_buf(win, buffers[1] and buffers[1].bufnr or api.nvim_create_buf(true, false))
  M.schedule()
end

function M.close_sides(page)
  local total = valid(page.win) and M.total(page) or nil
  for _, side in ipairs({ "left", "right" }) do
    if valid(page[side]) and not pcall(api.nvim_win_close, page[side], true) then
      M.release(page[side])
    end
    page[side] = nil
  end
  if total and valid(page.win) then
    pcall(api.nvim_win_set_width, page.win, total)
  end
end

function M.total(page)
  local total = api.nvim_win_get_width(page.win)
  for _, side in ipairs({ "left", "right" }) do
    if valid(page[side]) then
      total = total + api.nvim_win_get_width(page[side]) + 1
    end
  end
  return total
end

---Reparte el ancho. Devuelve el de cada lado (nil si no hay) y si cabe el margen.
function M.measure(total)
  local width, margin = config.options.page.width, config.options.margin.width
  if total >= width + margin + 2 then
    local left = math.floor((total - width - margin - 2) / 2)
    return left > 0 and left or nil, total - width - 1 - (left > 0 and left + 1 or 0), true
  end
  if total >= width + 8 then
    local left = math.floor((total - width - 2) / 2)
    return left, total - width - 2 - left, false
  end
  return nil, nil, false
end

local function layout(page)
  local total = M.total(page)
  local left, right, margin = M.measure(total)
  page.inline = not margin
  if (left ~= nil) ~= valid(page.left) or (right ~= nil) ~= valid(page.right) then
    M.close_sides(page)
    page.right = right and open_side(page, "right", right) or nil
    page.left = left and open_side(page, "left", left) or nil
  end
  for _ = 1, 2 do
    if left then
      api.nvim_win_set_width(page.left, left)
    end
    local center = total - (left and left + 1 or 0) - (right and right + 1 or 0)
    if api.nvim_win_get_width(page.win) ~= center then
      api.nvim_win_set_width(page.win, center)
    end
    if right then
      api.nvim_win_set_width(page.right, right)
    end
  end
end

---Pone o quita los lados según lo que muestre cada ventana.
function M.update()
  if busy then
    return
  end
  busy = true
  local equal, ignore = vim.o.equalalways, vim.o.eventignore
  vim.o.equalalways, vim.o.eventignore = false, "all"
  local ok, err = pcall(function()
    for win, page in pairs(pages) do
      if not valid(win) or not is_page(win) then
        M.close_sides(page)
        pages[win] = nil
      end
    end
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      -- Una copia de un lado, hecha por :split, no pertenece a nadie.
      if valid(win) and not M.is_side(win) and is_page(win) then
        local page = pages[win]
        if not page or page.buf ~= api.nvim_win_get_buf(win) then
          page = page or { win = win }
          page.buf = api.nvim_win_get_buf(win)
          M.below_title(win)
          M.refresh_backlinks(page)
        end
        pages[win] = page
        layout(page)
        set_options(win, PAGE)
      end
    end
  end)
  vim.o.equalalways, vim.o.eventignore = equal, ignore
  busy = false
  if not ok then
    vim.notify("margen: " .. err, vim.log.levels.ERROR)
  end
  for _, page in pairs(pages) do
    M.decorate(page)
  end
  M.draw()
end

---Al abrir, el cursor va bajo el título para que la hoja se vea entera.
function M.below_title(win)
  local lines = api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, 50, false)
  if api.nvim_win_get_cursor(win)[1] ~= 1 or not (lines[1] or ""):match("^#+%s") then
    return
  end
  for i = 2, #lines do
    if lines[i]:match("%S") and not text.note(lines[i]) then
      return api.nvim_win_set_cursor(win, { i, 0 })
    end
  end
end

local scheduled = false
function M.schedule()
  if scheduled then
    return
  end
  scheduled = true
  vim.schedule(function()
    scheduled = false
    M.update()
  end)
end

---El título se dibuja en grande salvo mientras lo editas, que es texto.
local function title_picture(page, heading)
  local rows = TITLE_ROWS[heading.level]
  if not rows then
    return nil
  end
  local plain = {}
  for _, chunk in ipairs(markdown.inline(heading.text)) do
    plain[#plain + 1] = chunk[1]
  end
  local color = highlights.foreground("MargenTitle" .. heading.level, "#ffffff")
  return image.title(table.concat(plain), rows, api.nvim_win_get_width(page.win), color, TITLE_SCALE[heading.level])
end

---Líneas dibujadas de una nota al margen.
local function render_note(page, lines, width, plain, group)
  local body = markdown.render(lines, width, not plain and function(target, cols)
    local path = image.supported() and vault.resolve(target, api.nvim_buf_get_name(page.buf))
    return path and image.picture(path, cols, config.options.images.max_rows) or nil
  end or nil)
  for _, line in ipairs(body.lines) do
    table.insert(line.hls, 1, { 0, #line.text, group or "MargenNote" })
  end
  return body
end

---Bloques de código con su fondo y su lenguaje, y diagramas ya dibujados.
function M.decorate_code(page, doc, lines, width, mark)
  local drawn = page.drawn or {}
  page.drawn = {}
  local at, index = 1, 0
  while at <= #lines do
    local block = doc.code[at] and text.block(lines, at, doc)
    if block then
      local first, last = block.first, block.last
      local editing = page.reveal and page.reveal >= first and page.reveal <= last
      local picture, problem
      if block.closed and diagram.engine(block.lang) then
        index = index + 1
        picture, problem = diagram.picture(block.lang, block.lines, width, config.options.images.diagram_rows)
        -- Mientras se redibuja, o si hay un error, sigue el último que salió bien.
        picture = picture or drawn[index]
        page.drawn[index] = picture
        if page.editor then
          page.editor:status(first, problem)
        end
      end
      if picture and not editing then
        page.pictures[#page.pictures + 1] = { line = first, picture = picture }
        local below = {}
        for row = 2, picture.rows do
          below[row - 1] = { { " " } }
        end
        if problem then
          below[#below + 1] = { { problem, "DiagnosticError" } }
        end
        mark(first, 0, {
          end_col = #lines[first],
          conceal = "",
          virt_lines = #below > 0 and below or nil,
          priority = 230,
        })
        mark(first + 1, 0, { end_row = last - 1, conceal_lines = "" })
        for i = first + 1, last do
          page.hidden[i] = first
        end
      else
        for i = first, last do
          mark(i, 0, { line_hl_group = "MargenCode", priority = 50 })
          if block.lang == "" and #lines[i] > 0 then
            mark(i, 0, { end_col = #lines[i], hl_group = "MargenCodeText", priority = 150 })
          end
        end
        if first ~= page.reveal then
          mark(first, 0, { end_col = #lines[first], conceal = "", priority = 230 })
        end
        if first ~= page.reveal and block.lang ~= "" then
          mark(first, 0, {
            virt_text = { { block.lang .. " ", { "MargenCode", "MargenCodeLabel" } } },
            virt_text_pos = "right_align",
          })
        end
        if block.closed and last ~= page.reveal then
          mark(last, 0, { end_col = #lines[last], conceal = "", priority = 230 })
          if problem then
            mark(
              last,
              0,
              { virt_text = { { problem, { "MargenCode", "DiagnosticError" } } }, virt_text_pos = "overlay" }
            )
          end
        end
      end
      at = last
    end
    at = at + 1
  end
end

---Líneas que no se ven: las notas y el texto de un diagrama ya dibujado.
local function concealed(page, line)
  return page.doc.is_note[line] or (page.hidden or {})[line] ~= nil
end

---Marca el buffer: títulos, símbolos ocultos y notas fuera del texto.
function M.decorate(page)
  local buf = page.buf
  if not api.nvim_buf_is_valid(buf) or not valid(page.win) then
    return
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local doc = text.parse(lines)
  page.doc, page.lines = doc, lines
  local cursor = api.nvim_win_get_cursor(page.win)[1]
  page.cursor = cursor
  if api.nvim_get_current_win() == page.win and api.nvim_get_mode().mode:match("^[iR]") then
    page.reveal = cursor
  elseif page.reveal ~= cursor then
    -- Dentro del mismo bloque se sigue viendo el texto.
    local block = page.reveal and doc.code[cursor]
    page.reveal = block and doc.code[page.reveal] == block and cursor or nil
  end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local function mark(line, col, opts)
    api.nvim_buf_set_extmark(buf, ns, line - 1, col, opts)
  end

  for _, heading in ipairs(doc.headings) do
    local rows = TITLE_ROWS[heading.level]
    local group = "MargenTitle" .. math.min(heading.level, 4)
    local length = #lines[heading.line]
    local picture = heading.line ~= page.reveal and title_picture(page, heading) or nil
    heading.picture = picture
    -- El hueco es siempre el mismo: la página no salta al pasar el cursor.
    local below = {}
    for i = 2, rows or 1 do
      below[#below + 1] = { { " " } }
      if i == 2 and not image.supported() then
        local rule = heading.level == 1 and "═" or "─"
        below[1] = {
          {
            rule:rep(math.min(markdown.width(heading.text), page.win and api.nvim_win_get_width(page.win))),
            "MargenRule",
          },
        }
      end
    end
    mark(heading.line, 0, {
      end_col = picture and length or heading.prefix,
      conceal = "",
      priority = 200,
      virt_lines = #below > 0 and below or nil,
    })
    mark(heading.line, 0, { end_col = length, hl_group = group, priority = 210 })
    mark(heading.line, 0, { end_col = length, hl_group = "MargenBold", priority = 211 })
  end

  for _, bullet in ipairs(doc.bullets) do
    local done = bullet.state and bullet.state:lower() == "x"
    local icon = not bullet.state and "•" or done and "✓" or "☐"
    local group = not bullet.state and "MargenBullet" or done and "MargenDone" or "MargenTodo"
    local size = bullet.state and #lines[bullet.line]:match("^%s*[%-%*%+]%s+%[.%]") - bullet.col or 1
    mark(bullet.line, bullet.col, { end_col = bullet.col + size, conceal = icon, hl_group = group, priority = 200 })
    if done then
      local length = #lines[bullet.line]
      mark(bullet.line, bullet.col + size, { end_col = length, hl_group = "MargenDoneText", priority = 200 })
    end
  end
  for _, line in ipairs(doc.quotes) do
    mark(line, 0, { end_col = 1, conceal = " ", priority = 200 })
    -- La barra acompaña a la cita aunque ocupe varias filas.
    mark(line, 0, {
      virt_text = { { "▎", "MargenQuote" } },
      virt_text_win_col = 0,
      virt_text_repeat_linebreak = true,
    })
  end

  local width = api.nvim_win_get_width(page.win)
  for _, item in ipairs(doc.tables) do
    local editing = page.reveal and page.reveal >= item.first and page.reveal <= item.last
    local drawn = not editing and tables.render(vim.list_slice(lines, item.first, item.last), width)
    for i = item.first, item.last do
      if drawn then
        local rows = drawn[i - item.first + 1]
        mark(i, 0, {
          end_col = #lines[i],
          conceal = "",
          priority = 220,
          virt_lines = #rows > 1 and vim.list_slice(rows, 2) or nil,
        })
        mark(i, 0, { virt_text = rows[1], virt_text_pos = "overlay", priority = 220 })
      else
        -- Al escribir se ve el texto, con la misma forma que el dibujo.
        for at in lines[i]:gmatch("()|") do
          mark(i, at - 1, { end_col = at, conceal = "│", hl_group = "MargenTable", priority = 220 })
        end
      end
    end
  end
  page.pictures = {}
  page.hidden = {}
  M.decorate_code(page, doc, lines, width, mark)

  for i in pairs(doc.rules) do
    if i ~= page.reveal then
      mark(i, 0, { end_col = #lines[i], conceal = "", priority = 220 })
      mark(i, 0, { virt_text = { { ("─"):rep(width), "MargenRule" } }, virt_text_pos = "overlay", priority = 220 })
    end
  end

  -- Una imagen sola en su línea se ve en el texto.
  for i, line in ipairs(image.supported() and lines or {}) do
    local target = not doc.is_note[i] and not doc.code[i] and line:find("![", 1, true) and markdown.image_target(line)
    local path = target and vault.resolve(target, api.nvim_buf_get_name(buf))
    local picture = path and image.picture(path, width, config.options.images.max_rows)
    if picture then
      page.pictures[#page.pictures + 1] = { line = i, picture = i ~= page.reveal and picture or nil }
      local below = {}
      for row = 2, picture.rows do
        below[row - 1] = { { " " } }
      end
      mark(i, 0, {
        end_col = i ~= page.reveal and #line or 0,
        conceal = i ~= page.reveal and "" or nil,
        virt_lines = #below > 0 and below or nil,
        priority = 230,
      })
    end
  end

  for i, line in ipairs(lines) do
    if not doc.is_note[i] and not doc.code[i] and line:find("==", 1, true) then
      local at = 1
      while true do
        local s, e = line:find("==[^%s=][^=]*==", at)
        if not s then
          break
        end
        mark(i, s - 1, { end_col = s + 1, conceal = "", priority = 200 })
        mark(i, s + 1, { end_col = e - 2, hl_group = "MargenMark", priority = 200 })
        mark(i, e - 2, { end_col = e, conceal = "", priority = 200 })
        at = e + 1
      end
    end
    if not doc.is_note[i] and not doc.code[i] and line:find("[[", 1, true) then
      for _, link in ipairs(vault.links(line)) do
        if link.kind == "note" and line:sub(link.first, link.first + 1) == "[[" then
          local bar = line:sub(link.first, link.last):find("|", 1, true)
          local from = link.first + 1 + (bar and bar - 2 or 0)
          mark(i, link.first - 1, { end_col = from, conceal = "", priority = 200 })
          mark(i, from, { end_col = link.last - 2, hl_group = "MargenLink", priority = 200 })
          mark(i, link.last - 2, { end_col = link.last, conceal = "", priority = 200 })
        end
      end
    end
  end

  for _, note in ipairs(doc.notes) do
    mark(note.first, 0, { end_row = note.last - 1, conceal_lines = "" })
    if page.inline and note.anchor then
      local width = math.max(10, api.nvim_win_get_width(page.win) - 4)
      local virtual = {}
      for _, line in ipairs(render_note(page, note.lines, width, true).lines) do
        virtual[#virtual + 1] = { { "  │ ", "MargenBar" }, { line.text, "MargenNote" } }
      end
      mark(note.anchor, 0, { virt_lines = virtual })
    end
  end

  if page.focus then
    -- En una línea vacía, el foco es el párrafo que viene.
    local at = cursor
    while at < #lines and not lines[at]:match("%S") do
      at = at + 1
    end
    local first, last = text.paragraph(lines, at)
    if first > 1 then
      mark(1, 0, { end_row = first - 1, hl_group = "MargenDim", priority = 4000 })
    end
    if last < #lines then
      mark(last + 1, 0, { end_row = #lines, hl_group = "MargenDim", priority = 4000 })
    end
  end
end

---Fila de pantalla donde empieza una línea, desde el borde de la ventana.
---Es negativa si quedó por encima.
function M.row_of(page, line, view)
  local win = page.win
  if line > view.topline and concealed(page, view.topline) then
    -- `screenpos()` se equivoca si la primera línea está oculta y tiene líneas
    -- virtuales encima; la altura acumulada no.
    local range = { start_row = view.topline - 1, start_vcol = 0, end_row = line - 2 }
    local above = { start_row = line - 1, end_row = line - 1 }
    return view.topfill + api.nvim_win_text_height(win, range).all + api.nvim_win_text_height(win, above).fill
  end
  if line >= view.topline then
    local spot = vim.fn.screenpos(win, line, 1)
    if spot.row > 0 then
      return spot.row - view.row
    end
  end
  local hidden = math.floor((view.skipcol or 0) / api.nvim_win_get_width(win))
  if line == view.topline then
    return view.topfill - hidden
  elseif line < view.topline and view.topline - line <= FAR then
    -- `start_vcol` deja fuera el hueco que haya sobre la propia línea. El que hay
    -- sobre la primera visible cuenta entero, menos lo que aún se ve.
    local range = { start_row = line - 1, start_vcol = 0, end_row = view.topline - 2 }
    local top = { start_row = view.topline - 1, end_row = view.topline - 1 }
    local height = api.nvim_win_text_height(win, range).all + api.nvim_win_text_height(win, top).fill
    return view.topfill - height - hidden
  end
end

---Hojas que enlazan a esta, junto al título. No están en el archivo.
function M.place_backlinks(page, view, blocks, width, height)
  local heading = page.doc.headings[1]
  local row = heading and #(page.backlinks or {}) > 0 and M.row_of(page, heading.line, view)
  if not row then
    return
  end
  local names = vim.list_slice(page.backlinks, 1, 5)
  local more = #page.backlinks - #names
  local line = "← " .. table.concat(names, ", ") .. (more > 0 and (" y %d más"):format(more) or "")
  local body = { images = {}, lines = {} }
  for _, piece in ipairs(markdown.render({ line }, width).lines) do
    body.lines[#body.lines + 1] = { text = piece.text, hls = { { 0, #piece.text, "MargenPreview" } } }
  end
  local limit = height
  for _, block in ipairs(blocks) do
    if block.row <= row and block.row + block.height > row then
      row = block.row + block.height + 1
    elseif block.row > row then
      limit = math.min(limit, block.row - 1)
    end
  end
  body.lines = vim.list_slice(body.lines, 1, math.min(3, limit - row))
  if #body.lines > 0 then
    blocks[#blocks + 1] = { row = row, height = #body.lines, body = body, preview = true }
  end
end

---Vuelve a mirar qué hojas enlazan aquí: al abrir y al guardar cualquiera.
function M.refresh_backlinks(page)
  local names, seen = {}, {}
  local path = api.nvim_buf_get_name(page.buf)
  for _, link in ipairs(path ~= "" and vault.backlinks(path) or {}) do
    local name = vault.note_name(vim.fs.basename(link.file))
    if not seen[link.file] then
      seen[link.file] = true
      names[#names + 1] = name
    end
  end
  page.backlinks = names
end

function M.saved()
  vault.forget()
  for win, page in pairs(pages) do
    if valid(win) and api.nvim_buf_is_valid(page.buf) then
      M.refresh_backlinks(page)
    end
  end
  M.draw()
end

---Párrafo, con notas o sin ellas, donde está el cursor.
local function current_anchor(page)
  local at = page.cursor
  while at < #page.lines and page.lines[at + 1]:match("%S") and not page.doc.is_note[at + 1] do
    at = at + 1
  end
  return at
end

local function draw_margin(page, view, wanted, covers)
  local here = current_anchor(page)
  local width = math.min(config.options.margin.width, api.nvim_win_get_width(page.right)) - GAP - 3
  local height = api.nvim_win_get_height(page.right)
  local bottom = vim.fn.line("w$", page.win)
  local blocks = {}

  -- Empieza un poco antes: una nota larga puede asomar desde arriba.
  local start = 1
  for i, note in ipairs(page.doc.notes) do
    if (note.anchor or note.last) < view.topline then
      start = math.max(1, i - 6)
    end
  end
  for i = start, #page.doc.notes do
    local note = page.doc.notes[i]
    local anchor = note.anchor or note.last + 1
    if anchor > bottom then
      break
    end
    local row = anchor <= #page.lines and M.row_of(page, anchor, view)
    if row then
      -- La nota del párrafo donde estás destaca entre las demás.
      local group = (anchor == here or anchor == page.cursor) and "MargenNoteHere" or nil
      local body = render_note(page, note.lines, width, nil, group)
      blocks[#blocks + 1] =
        { row = row, height = math.max(1, #body.lines), body = body, note = note, here = group ~= nil }
    end
  end
  -- La nota del párrafo actual siempre queda a su altura.
  local pivot
  for i, block in ipairs(blocks) do
    pivot = block.here and i or pivot
  end
  text.stack(blocks, pivot)
  page.blocks = { unpack(blocks) }

  -- La nota enlazada desde el párrafo actual se asoma si queda sitio.
  local line = page.lines[page.cursor] or ""
  local own = api.nvim_buf_get_name(page.buf)
  local row = M.row_of(page, page.cursor, view)
  for _, link in ipairs(row and not page.note and vault.links(line) or {}) do
    local path = link.kind == "note" and vault.resolve(link.target, own)
    if path and path ~= own and vault.note_name(path) then
      local lines = { "→ " .. link.target }
      vim.list_extend(lines, vault.excerpt(path, 2))
      local body = render_note(page, lines, width)
      body.lines = vim.list_slice(body.lines, 1, 6)
      table.insert(body.lines[1].hls, { 0, #body.lines[1].text, "MargenPreview" })
      local limit = height
      for _, block in ipairs(blocks) do
        if block.row <= row then
          row = math.max(row, block.row + block.height + 1)
        else
          limit = math.min(limit, block.row - 1)
        end
      end
      if limit - row >= 2 then
        body.lines = vim.list_slice(body.lines, 1, limit - row)
        body.images = {}
        blocks[#blocks + 1] = { row = row, height = #body.lines, body = body, preview = true }
        row = row + #body.lines + 1
      end
    end
  end

  M.place_backlinks(page, view, blocks, width, height)

  local out, hls = {}, {}
  for i = 1, height do
    out[i] = ""
  end
  local pad = (" "):rep(GAP - 1)
  for _, block in ipairs(blocks) do
    for i = 1, block.height do
      local at = block.row + i
      if at >= 1 and at <= height then
        local content = block.body.lines[i] or { text = "", hls = {} }
        out[at] = pad .. "│ " .. content.text
        local offset = #pad + #"│ "
        hls[#hls + 1] = {
          at,
          #pad,
          #pad + #"│",
          block.preview and "MargenPreview" or block.here and "MargenBarHere" or "MargenBar",
        }
        for _, hl in ipairs(content.hls) do
          hls[#hls + 1] = { at, offset + hl[1], offset + hl[2], hl[3] }
        end
      end
    end
    for i, picture in ipairs(block.body.images) do
      local info = vim.fn.getwininfo(page.right)[1]
      local spot = not (page.note and page.note.anchor == (block.note and block.note.anchor))
        and image.clip(
          { line = block.row + picture.line, col = GAP + 1, cols = picture.cols, rows = picture.rows },
          { top = 0, height = height, row = info.winrow - 1, col = info.wincol - 1, width = info.width },
          covers
        )
      if spot then
        wanted[("%d:m%d:%d"):format(page.win, block.note.first, i)] =
          { path = picture.path, spot = spot, rows = picture.rows }
      end
    end
  end
  local stamp = vim.inspect({ out, hls })
  if stamp ~= page.stamp then
    page.stamp = stamp
    local buf = api.nvim_win_get_buf(page.right)
    api.nvim_buf_set_lines(buf, 0, -1, false, out)
    api.nvim_buf_clear_namespace(buf, ns_margin, 0, -1)
    for i, hl in ipairs(hls) do
      api.nvim_buf_set_extmark(buf, ns_margin, hl[1] - 1, hl[2], {
        end_col = math.min(hl[3], #out[hl[1]]),
        hl_group = hl[4],
        priority = 100 + math.min(i, 3000),
      })
    end
  end
end

local function floats()
  local covers = {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    local cfg = api.nvim_win_get_config(win)
    if cfg.relative ~= "" and not cfg.hide then
      local pos = api.nvim_win_get_position(win)
      local edge = cfg.border and cfg.border ~= "none" and 2 or 0
      covers[#covers + 1] = { row = pos[1], col = pos[2], width = cfg.width + edge, height = cfg.height + edge }
    end
  end
  return covers
end

---Ajusta el margen y las imágenes a lo que se ve ahora mismo.
function M.draw()
  if busy then
    return
  end
  local wanted = {}
  if next(pages) then
    local covers = floats()
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      local page = pages[win]
      if page and page.doc and api.nvim_win_get_buf(win) == page.buf then
        local info = vim.fn.getwininfo(win)[1]
        local view = api.nvim_win_call(win, vim.fn.winsaveview)
        view.row = info.winrow
        local screen =
          { top = 0, height = info.height, row = info.winrow - 1, col = info.wincol - 1, width = info.width }
        for _, heading in ipairs(page.doc.headings) do
          if heading.picture and heading.line >= view.topline - 3 and heading.line <= info.botline + 1 then
            local row = M.row_of(page, heading.line, view)
            local spot = row
              and image.clip(
                { line = row, col = 0, cols = heading.picture.cols, rows = heading.picture.rows },
                screen,
                covers
              )
            if spot then
              wanted[("%d:t%d"):format(win, heading.line)] =
                { path = heading.picture.path, spot = spot, rows = heading.picture.rows }
            end
          end
        end
        for _, item in ipairs(page.pictures or {}) do
          local picture = item.picture
          if picture and item.line >= view.topline - 1 and item.line <= info.botline + 1 then
            local row = M.row_of(page, item.line, view)
            local spot = row
              and image.clip({ line = row, col = 0, cols = picture.cols, rows = picture.rows }, screen, covers)
            if spot then
              wanted[("%d:p%d"):format(win, item.line)] = { path = picture.path, spot = spot, rows = picture.rows }
            end
          end
        end
        if valid(page.right) and not page.inline then
          draw_margin(page, view, wanted, covers)
        elseif valid(page.right) and page.stamp then
          page.stamp = nil
          api.nvim_buf_set_lines(api.nvim_win_get_buf(page.right), 0, -1, false, {})
        end
      end
    end
  end
  if image.supported() then
    image.sync(wanted)
  end
end

---Las notas no están en el texto: el cursor las salta.
function M.skip_notes(page, from)
  local line = api.nvim_win_get_cursor(page.win)[1]
  if not page.doc or not concealed(page, line) then
    return
  end
  local first = page.hidden[line]
  if first and (from == line or not from) then
    return api.nvim_win_set_cursor(page.win, { first, 0 })
  end
  local step = line >= (from or 0) and 1 or -1
  local at = line
  while concealed(page, at) do
    at = at + step
  end
  if at < 1 or at > #page.lines then
    at, step = line, -step
    while concealed(page, at) do
      at = at + step
    end
  end
  if at >= 1 and at <= #page.lines then
    local col = api.nvim_win_get_cursor(page.win)[2]
    api.nvim_win_set_cursor(page.win, { at, math.min(col, #page.lines[at]) })
  end
end

function M.cursor_moved()
  local page = M.get()
  if not page or not page.doc then
    return
  end
  if api.nvim_get_mode().mode == "n" then
    M.skip_notes(page, page.cursor)
  end
  local cursor = api.nvim_win_get_cursor(page.win)
  if cursor[1] ~= page.cursor then
    page.col = cursor[2]
    M.decorate(page)
  elseif cursor[2] ~= page.col then
    -- Moverse dentro de un título es querer editarlo: se muestra como texto.
    page.col = cursor[2]
    if page.reveal ~= cursor[1] then
      page.reveal = cursor[1]
      M.decorate(page)
    end
  end
end

function M.insert_enter()
  local page = M.get()
  if page and page.doc then
    page.reveal = api.nvim_win_get_cursor(page.win)[1]
    M.decorate(page)
  end
end

---Al dejar de escribir, el título vuelve a verse en grande.
function M.insert_leave()
  vim.schedule(function()
    local page = M.get()
    if page and page.doc and api.nvim_get_mode().mode == "n" then
      M.skip_notes(page, page.cursor)
      page.reveal = nil
      page.col = api.nvim_win_get_cursor(page.win)[2]
      M.decorate(page)
      if page.hidden[page.cursor] then
        M.skip_notes(page, page.cursor)
        M.decorate(page)
      end
    end
  end)
end

function M.changed(buf)
  for _, page in pairs(pages) do
    if page.buf == buf then
      M.decorate(page)
    end
  end
end

---Entrar en un lado lleva a la ventana que hay más allá, o vuelve a la hoja.
function M.bounce()
  local side = api.nvim_get_current_win()
  if busy or not M.is_side(side) then
    return
  end
  local page = pages[vim.w[side].margen_side]
  if not page or not valid(page.win) then
    return
  end
  local previous = vim.fn.win_getid(vim.fn.winnr("#"))
  if previous == page.win then
    vim.cmd("noautocmd wincmd " .. (side == page.left and "h" or "l"))
    local beyond = api.nvim_get_current_win()
    if beyond ~= side and beyond ~= page.win and not M.is_side(beyond) then
      vim.cmd("noautocmd call win_gotoid(" .. side .. ")")
      return api.nvim_set_current_win(beyond)
    end
    vim.cmd("noautocmd call win_gotoid(" .. side .. ")")
  end
  api.nvim_set_current_win(page.win)
end

---Antes de `:q`, los lados se van para que la hoja sea una ventana normal.
function M.before_quit()
  local page = M.get()
  if page then
    M.close_sides(page)
    M.schedule()
  end
end

function M.toggle_focus()
  local page = M.get()
  if page then
    page.focus = not page.focus
    M.decorate(page)
  end
end

---Enter: marca la tarea o abre el enlace bajo el cursor.
function M.enter()
  local line = api.nvim_get_current_line()
  local column = api.nvim_win_get_cursor(0)[2] + 1
  for _, link in ipairs(vault.links(line)) do
    if column >= link.first and column <= link.last then
      return M.follow()
    end
  end
  local toggled = require("margen.list").toggle(line)
  if toggled and vim.bo.modifiable then
    return api.nvim_set_current_line(toggled)
  end
  if require("margen.code").open() then
    return
  end
  vim.cmd("normal! " .. vim.v.count1 .. vim.keycode("<CR>"))
end

function M.follow()
  local page = M.get()
  if not page then
    return
  end
  local column = api.nvim_win_get_cursor(0)[2] + 1
  local links = vault.links(api.nvim_get_current_line())
  local chosen = #links == 1 and links[1] or nil
  for _, link in ipairs(links) do
    chosen = column >= link.first and column <= link.last and link or chosen
  end
  if chosen then
    vault.follow(chosen, api.nvim_buf_get_name(page.buf))
  else
    vim.notify("margen: no hay un enlace bajo el cursor")
  end
end

return M
