-- Bloques de código: se editan aparte, en un buffer de su lenguaje, y vuelven
-- a la hoja según escribes.
local page_module = require("margen.page")
local text = require("margen.text")

local api = vim.api
local M = {}

local ns = api.nvim_create_namespace("margen.code")
local serial = 0

-- Nombres habituales en las hojas que Neovim llama de otra forma.
local ALIAS = {
  js = "javascript",
  ts = "typescript",
  py = "python",
  rs = "rust",
  rb = "ruby",
  sh = "bash",
  shell = "bash",
  zsh = "bash",
  console = "bash",
  yml = "yaml",
  md = "markdown",
  ["c++"] = "cpp",
  cs = "c_sharp",
  golang = "go",
  docker = "dockerfile",
}

---Copia el bloque, sin las comillas.
function M.copy()
  local lines = api.nvim_buf_get_lines(0, 0, -1, false)
  local block = text.block(lines, vim.fn.line("."))
  if not block then
    return vim.notify("margen: pon el cursor en un bloque de código")
  end
  vim.fn.setreg(vim.v.register, block.lines, "V")
  vim.notify(#block.lines == 1 and "Copiada 1 línea" or ("Copiadas %d líneas"):format(#block.lines))
end

local Editor = {}
Editor.__index = Editor

function Editor:range()
  local function row(mark)
    return api.nvim_buf_get_extmark_by_id(self.page.buf, ns, mark, {})[1]
  end
  return row(self.open_mark), row(self.close_mark)
end

---Lleva lo escrito a la hoja.
function Editor:sync()
  local src = self.page.buf
  if self.closed or self.lost or not api.nvim_buf_is_valid(self.buf) or not api.nvim_buf_is_valid(src) then
    return
  end
  local lines = api.nvim_buf_get_lines(self.buf, 0, -1, false)
  if #lines == 1 and lines[1] == "" then
    lines = {}
  end
  if vim.deep_equal(lines, self.written) then
    return
  end
  local open, close = self:range()
  local current = open and close and api.nvim_buf_get_lines(src, open + 1, close, false)
  if not vim.deep_equal(current, self.written) then
    self.lost = true
    vim.fn.setreg('"', lines, "l")
    return vim.notify("margen: el bloque cambió por fuera. Tu código está en el registro.", vim.log.levels.WARN)
  end
  api.nvim_buf_call(src, function()
    if self.tick == vim.b[src].changedtick then
      pcall(vim.cmd, "undojoin")
    end
    api.nvim_buf_set_lines(src, open + 1, close, false, lines)
    -- Si el código lleva comillas como las del bloque, las del bloque crecen.
    local longest = #self.mark
    for _, line in ipairs(lines) do
      local run = line:match("^%s*(" .. self.mark:sub(1, 1) .. "+)")
      longest = run and #run >= #self.mark and math.max(longest, #run + 1) or longest
    end
    if longest > #self.mark then
      local fresh = self.mark:sub(1, 1):rep(longest)
      local last = open + 1 + #lines
      for _, row in ipairs({ open, last }) do
        local line = api.nvim_buf_get_lines(src, row, row + 1, false)[1]
        local s, e = line:find(self.mark, 1, true)
        api.nvim_buf_set_text(src, row, s - 1, row, e, { fresh })
      end
      self.mark = fresh
    end
  end)
  self.tick = vim.b[src].changedtick
  self.written = lines
  page_module.changed(src)
  page_module.draw()
end

---Dónde va: un diagrama se escribe en el margen, para ver el dibujo al lado.
---El código, encima de su bloque.
function Editor:config()
  local page = self.page
  local height = math.max(1, api.nvim_buf_line_count(self.buf))
  local room = api.nvim_win_get_height(page.win)
  local cfg = {
    border = "rounded",
    title = " " .. (self.lang ~= "" and self.lang or "texto") .. " ",
    title_pos = "left",
    footer = self.problem and { { " " .. self.problem .. " ", "DiagnosticError" } } or "",
  }
  if self.diagram and page.right and api.nvim_win_is_valid(page.right) and not page.inline then
    cfg.relative, cfg.win = "win", page.right
    cfg.width = math.max(20, api.nvim_win_get_width(page.right) - 4)
    cfg.height = math.min(math.max(6, height), math.max(1, room - 3))
    cfg.col = 1
  else
    cfg.relative, cfg.win = "win", page.win
    cfg.width = math.max(10, api.nvim_win_get_width(page.win) - 2)
    cfg.height = math.min(math.max(3, height), math.max(1, room - 3))
    cfg.col = 0
  end
  cfg.row = math.max(0, math.min(self.row, room - cfg.height - 2))
  return cfg
end

---Lo llama la hoja tras dibujar: enseña el error, si lo hay, en el borde.
function Editor:status(first, problem)
  local open = self:range()
  if not self.closed and open == first - 1 and problem ~= self.problem then
    self.problem = problem
    vim.schedule(function()
      self:place()
    end)
  end
end

function Editor:place()
  if not self.closed and api.nvim_win_is_valid(self.win) then
    api.nvim_win_set_config(self.win, self:config())
  end
end

function Editor:close()
  if self.closed then
    return
  end
  self:sync()
  self.closed = true
  pcall(api.nvim_del_augroup_by_id, self.events)
  local page = self.page
  if page.editor == self then
    page.editor = nil
  end
  if api.nvim_get_current_win() == self.win and api.nvim_win_is_valid(page.win) then
    api.nvim_set_current_win(page.win)
    vim.cmd.stopinsert()
  end
  if api.nvim_win_is_valid(self.win) then
    pcall(api.nvim_win_close, self.win, true)
  end
  if api.nvim_buf_is_valid(page.buf) then
    api.nvim_buf_del_extmark(page.buf, ns, self.open_mark)
    api.nvim_buf_del_extmark(page.buf, ns, self.close_mark)
    page_module.changed(page.buf)
  end
  page_module.draw()
end

---Abre el bloque del cursor. Devuelve nil si no hay ninguno.
function M.open()
  local page = page_module.get()
  if not page or not vim.bo[page.buf].modifiable then
    return
  end
  local lines = api.nvim_buf_get_lines(page.buf, 0, -1, false)
  local block = text.block(lines, vim.fn.line("."))
  if not block then
    return
  end
  if not block.closed then
    return vim.notify("margen: a este bloque le falta la línea que lo cierra: " .. block.mark)
  end
  local buf = api.nvim_create_buf(false, true)
  local offset = math.max(0, vim.fn.line(".") - block.first - 1)
  -- El dibujo tiene que verse entero mientras se escribe: si no cabe, la hoja sube.
  for _, item in ipairs(page.pictures or {}) do
    if item.line == block.first and item.picture then
      local top = vim.fn.screenpos(page.win, block.first, 1).row - vim.fn.getwininfo(page.win)[1].winrow
      if top < 0 or top + item.picture.rows + 2 > api.nvim_win_get_height(page.win) then
        vim.fn.winrestview({ topline = math.max(1, block.first - 1), topfill = 0, skipcol = 0 })
        vim.cmd.redraw()
      end
    end
  end
  local spot = vim.fn.screenpos(page.win, block.first, 1).row
  local editor = setmetatable({
    page = page,
    buf = buf,
    lang = block.lang,
    mark = block.mark,
    written = block.lines,
    diagram = require("margen.diagram").engine(block.lang) ~= nil,
    row = spot > 0 and spot - vim.fn.getwininfo(page.win)[1].winrow or 0,
    open_mark = api.nvim_buf_set_extmark(page.buf, ns, block.first - 1, 0, {}),
    close_mark = api.nvim_buf_set_extmark(page.buf, ns, block.last - 1, 0, {}),
  }, Editor)
  page.editor = editor
  api.nvim_buf_set_lines(buf, 0, -1, false, block.lines)
  serial = serial + 1
  api.nvim_buf_set_name(buf, ("margen-codigo://%d/%s"):format(serial, block.lang ~= "" and block.lang or "texto"))
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].undolevels = -1
  vim.bo[buf].undolevels = vim.go.undolevels
  vim.bo[buf].modified = false
  editor.win = api.nvim_open_win(buf, true, editor:config())
  for name, value in pairs({
    wrap = false,
    number = false,
    relativenumber = false,
    signcolumn = "no",
    foldcolumn = "0",
    statuscolumn = "",
    foldenable = false,
    colorcolumn = "",
    winhighlight = "NormalFloat:Normal,FloatBorder:MargenTitle1,FloatTitle:MargenTitle1",
  }) do
    vim.wo[editor.win][0][name] = value
  end
  local language = ALIAS[block.lang] or block.lang
  local filetype = language ~= "" and (vim.filetype.match({ filename = "x." .. block.lang }) or language) or "text"
  if editor.diagram and block.lang ~= "mermaid" then
    filetype = "margendiagrama" -- Son frases: aquí no hace falta completar código.
  end
  vim.bo[buf].filetype = filetype
  api.nvim_win_set_cursor(editor.win, { math.min(offset + 1, api.nvim_buf_line_count(buf)), 0 })

  local function close()
    editor:close()
  end
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, nowait = true, desc = "Margen: volver a la hoja" })
  editor.events = api.nvim_create_augroup("margen.code." .. buf, {})
  local function on(event, callback)
    api.nvim_create_autocmd(event, { group = editor.events, buffer = buf, callback = callback })
  end
  on({ "TextChanged", "TextChangedI", "TextChangedP" }, function()
    editor:sync()
    editor:place()
  end)
  on("BufWriteCmd", function()
    editor:sync()
    vim.bo[buf].modified = false
    api.nvim_buf_call(page.buf, function()
      vim.cmd("write")
    end)
  end)
  on("BufWinLeave", function()
    editor:sync()
    vim.schedule(close)
  end)
  page_module.draw()
  return editor
end

return M
