-- Escribir en el margen: un buffer pequeño a la altura del párrafo. Lo escrito
-- pasa al archivo como líneas `>> …` debajo de ese párrafo.
local page_module = require("margen.page")
local text = require("margen.text")

local api = vim.api
local M = {}

local ns = api.nvim_create_namespace("margen.note")

local serial = 0

---@class margen.Note
local Note = {}
Note.__index = Note

local function encode(lines)
  local first, last = 1, #lines
  while last >= first and lines[last]:match("^%s*$") do
    last = last - 1
  end
  return vim.tbl_map(function(line)
    return line == "" and ">>" or ">> " .. line
  end, vim.list_slice(lines, first, last))
end

function Note:start()
  local mark = api.nvim_buf_get_extmark_by_id(self.page.buf, ns, self.mark, {})
  return mark[1] and mark[1] + self.offset
end

function Note:sync()
  if self.closed or self.lost or not api.nvim_buf_is_valid(self.buf) then
    return
  end
  local typed = api.nvim_buf_get_lines(self.buf, 0, -1, false)
  local lines = encode(typed)
  vim.bo[self.buf].modified = false
  if vim.deep_equal(lines, self.written) or (not self.tick and vim.deep_equal(lines, self.original)) then
    return self:place()
  end
  local src, start = self.page.buf, self:start()
  local current = start and api.nvim_buf_get_lines(src, start, start + #self.written, false)
  if not vim.deep_equal(current, self.written) then
    vim.fn.setreg('"', typed, "l")
    self.lost = true
    vim.notify("margen: el archivo cambió por fuera. Tu nota está en el registro.", vim.log.levels.WARN)
    return
  end
  api.nvim_buf_call(src, function()
    -- Toda la nota se deshace de una vez.
    if self.tick == vim.b[src].changedtick then
      pcall(vim.cmd, "undojoin")
    end
    api.nvim_buf_set_lines(src, start, start + #self.written, false, lines)
  end)
  self.tick = vim.b[src].changedtick
  self.written = lines
  page_module.changed(src)
  page_module.draw()
  self:place()
end

function Note:config()
  local page = self.page
  local cfg = { border = { "", "", "", "", "", "", "", "│" }, height = self.height or 1 }
  if api.nvim_win_is_valid(page.right or -1) and not page.inline then
    local row = 0
    for _, block in ipairs(page.blocks or {}) do
      if block.note.anchor == self.anchor then
        row = block.row
        self.row = row
      end
    end
    cfg.relative, cfg.win = "win", page.right
    cfg.row, cfg.col = math.max(0, self.row or row), 2
    cfg.width =
      math.max(10, math.min(require("margen.config").options.margin.width, api.nvim_win_get_width(page.right)) - 5)
  else
    cfg.relative, cfg.win = "win", page.win
    cfg.bufpos = { self.anchor - 1, 0 }
    cfg.row, cfg.col = 1, 2
    cfg.width = math.max(10, api.nvim_win_get_width(page.win) - 5)
  end
  return cfg
end

function Note:place()
  if self.closed or not api.nvim_win_is_valid(self.win) then
    return
  end
  local room = math.max(1, api.nvim_win_get_height(self.page.win) - 2)
  local height = math.max(1, api.nvim_win_text_height(self.win, {}).all)
  self.height = math.min(height, room)
  api.nvim_win_set_config(self.win, self:config())
  if height <= room then
    -- Al crecer, Neovim deja el principio desplazado aunque ya quepa.
    api.nvim_win_call(self.win, function()
      vim.fn.winrestview({ topline = 1, skipcol = 0 })
    end)
  end
end

function Note:close()
  if self.closed then
    return
  end
  self:sync()
  self.closed = true
  local page = self.page
  page.note = nil
  pcall(api.nvim_del_augroup_by_id, self.events)
  local inside = api.nvim_get_current_win() == self.win
  if inside and api.nvim_win_is_valid(page.win) then
    api.nvim_set_current_win(page.win)
  end
  if api.nvim_win_is_valid(self.win) then
    pcall(api.nvim_win_close, self.win, true)
  end
  if api.nvim_buf_is_valid(page.buf) then
    api.nvim_buf_del_extmark(page.buf, ns, self.mark)
    page_module.changed(page.buf)
  end
  if inside then
    -- Vuelves a la misma letra, y escribiendo si estabas escribiendo.
    local at_end = self.cursor[2] >= #vim.fn.getline(self.cursor[1])
    pcall(api.nvim_win_set_cursor, page.win, self.cursor)
    if self.insert then
      vim.cmd(at_end and "startinsert!" or "startinsert")
    else
      vim.cmd.stopinsert()
    end
  end
  page_module.draw()
end

---Abre el margen del párrafo actual.
function M.open()
  local page = page_module.get()
  if not page then
    return
  end
  if page.note then
    page.note:close()
  end
  if not vim.bo[page.buf].modifiable then
    return
  end
  page_module.changed(page.buf)
  local lines, cursor = page.lines, api.nvim_win_get_cursor(page.win)
  local anchor = cursor[1]
  while anchor > 0 and (not lines[anchor]:match("%S") or page.doc.is_note[anchor]) do
    anchor = anchor - 1
  end
  if anchor == 0 then
    return vim.notify("margen: escribe algo antes de anotar al lado")
  end
  local found
  for _, note in ipairs(page.doc.notes) do
    found = note.anchor == anchor and not found and note or found
  end
  local buf = api.nvim_create_buf(false, true)
  local note = setmetatable({
    page = page,
    buf = buf,
    anchor = anchor,
    offset = found and found.first - anchor or 1,
    written = found and vim.list_slice(lines, found.first, found.last) or {},
    original = encode(found and found.lines or {}),
    cursor = cursor,
    insert = api.nvim_get_mode().mode:sub(1, 1) == "i",
    row = 0,
  }, Note)
  -- `original` evita reescribir `>>texto` solo por abrir la nota.
  api.nvim_buf_set_lines(buf, 0, -1, false, found and found.lines or {})
  note.mark = api.nvim_buf_set_extmark(page.buf, ns, anchor - 1, 0, { right_gravity = false })
  local view = vim.fn.winsaveview()
  local spot = vim.fn.screenpos(page.win, anchor, 1).row
  note.row = math.max(0, spot > 0 and spot - vim.fn.getwininfo(page.win)[1].winrow or vim.fn.winline() - 1)
  vim.fn.winrestview(view)
  serial = serial + 1
  api.nvim_buf_set_name(buf, ("margen-nota://%d/%s"):format(serial, api.nvim_buf_get_name(page.buf)))
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modified = false
  page.note = note
  note.win = api.nvim_open_win(buf, true, note:config())
  for name, value in pairs({
    wrap = true,
    linebreak = true,
    number = false,
    relativenumber = false,
    signcolumn = "no",
    foldcolumn = "1",
    statuscolumn = "",
    foldenable = false,
    cursorline = false,
    colorcolumn = "",
    list = false,
    fillchars = "eob: ",
    winhighlight = "NormalFloat:Normal,FoldColumn:Normal,FloatBorder:MargenTitle1",
  }) do
    vim.wo[note.win][0][name] = value
  end
  vim.bo[buf].filetype = "margennota"
  pcall(vim.treesitter.start, buf, "markdown")
  require("margen.lsp").attach(buf, page.buf)

  local keys = require("margen.config").options.keys
  local function close()
    note:close()
  end
  for _, key in ipairs({ "<Esc>", keys.margin }) do
    vim.keymap.set("n", key, close, { buffer = buf, nowait = true, desc = "Margen: volver al texto" })
  end
  vim.keymap.set({ "n", "i" }, keys.margin_insert, close, { buffer = buf, desc = "Margen: volver al texto" })
  vim.keymap.set({ "n", "i" }, keys.paste, function()
    require("margen").commands.pegar()
  end, { buffer = buf, desc = "Margen: pegar una captura" })
  note.events = api.nvim_create_augroup("margen.note." .. buf, {})
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = note.events,
    buffer = buf,
    callback = function()
      note:sync()
    end,
  })
  -- `:w` en el margen guarda la hoja.
  api.nvim_create_autocmd("BufWriteCmd", {
    group = note.events,
    buffer = buf,
    callback = function()
      note:sync()
      api.nvim_buf_call(page.buf, function()
        vim.cmd("write")
      end)
    end,
  })
  api.nvim_create_autocmd("BufWinLeave", {
    group = note.events,
    buffer = buf,
    callback = function()
      note:sync()
      vim.schedule(close)
    end,
  })
  note:place()
  page_module.draw()
  -- Se llega escribiendo, al final de lo que ya hubiera.
  api.nvim_win_set_cursor(note.win, { api.nvim_buf_line_count(buf), 0 })
  vim.cmd("startinsert!")
  return note
end

---Cierra la nota si el cursor está en ella.
function M.leave()
  local win = api.nvim_get_current_win()
  local sheet = vim.bo.filetype == "margennota" and api.nvim_win_get_config(win).win
  local page = sheet and (page_module.get(sheet) or page_module.get(vim.w[sheet].margen_side))
  if page and page.note then
    page.note:close()
  end
end

M.encode = encode
M.decode = text.note

return M
