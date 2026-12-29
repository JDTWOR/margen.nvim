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
    vim.ui.select(notes, { prompt = "Hojas" }, function(file)
      if file then
        vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. file))
      end
    end)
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
  action(args)
end

function M.complete(lead)
  local names = vim.tbl_filter(function(name)
    return vim.startswith(name, lead)
  end, vim.tbl_keys(M.commands))
  table.sort(names)
  return names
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
  -- Un párrafo es una sola línea: j y k se mueven por lo que ves.
  for _, key in ipairs({ "j", "k" }) do
    map({ "n", "x" }, key, "v:count == 0 ? 'g" .. key .. "' : '" .. key .. "'", "línea visible", { expr = true })
  end
  vim.bo[buf].textwidth = 0
  vim.bo[buf].formatlistpat = [[^\s*\%(\d\+[.)]\|[-*+]\)\s\+]]
  vim.bo[buf].comments = "b:-,b:*,b:+"
  pcall(vim.treesitter.start, buf, "markdown")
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
  api.nvim_create_autocmd("InsertLeave", { group = group, buffer = buf, callback = page.insert_leave })
  api.nvim_create_autocmd("BufWritePre", {
    group = group,
    buffer = buf,
    callback = function(event)
      vim.fn.mkdir(vim.fs.dirname(vim.fn.fnamemodify(event.match, ":p")), "p")
      require("margen.vault").forget()
    end,
  })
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
