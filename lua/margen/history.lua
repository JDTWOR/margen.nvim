-- Historial de las hojas: un repositorio git local que se guarda solo. Nunca
-- se envía a ningún sitio.
local config = require("margen.config")
local vault = require("margen.vault")

local M = {}

local QUIET = 60 * 1000 -- Tras el último guardado.
local MONTHS = { "ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic" }

local timer
local pending = false
local warned = false

local function warn(message)
  if not warned then
    warned = true
    vim.notify("margen: " .. message, vim.log.levels.WARN)
  end
end

local function command(root, args)
  return vim.list_extend({
    "git",
    "-C",
    root,
    "-c",
    "core.quotepath=off",
    "-c",
    "user.name=margen",
    "-c",
    "user.email=margen@localhost",
    "-c",
    "commit.gpgsign=false",
  }, args)
end

local function run(root, args)
  local ok, result = pcall(function()
    return vim.system(command(root, args), { text = true, timeout = 5000 }):wait()
  end)
  return ok and result or { code = -1, stdout = "", stderr = "" }
end

function M.enabled()
  return config.options.history and config.options.vault and vim.fn.executable("git") == 1
end

function M.date(time)
  local date = os.date("*t", time)
  return ("%d %s %02d:%02d"):format(date.day, MONTHS[date.month], date.hour, date.min)
end

---Prepara el repositorio del vault. No toca uno que lo contenga.
local function ensure(root)
  if vim.uv.fs_stat(root .. "/.git") then
    for _, name in ipairs({ "MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD" }) do
      if vim.uv.fs_stat(root .. "/.git/" .. name) then
        return false
      end
    end
    return true
  end
  if not vim.uv.fs_stat(root) then
    return false
  end
  if run(root, { "rev-parse", "--is-inside-work-tree" }).code == 0 then
    warn("tus hojas ya están dentro de otro repositorio git: no guardo historial aparte")
    return false
  end
  if run(root, { "init", "--quiet" }).code ~= 0 then
    warn("no pude crear el historial en " .. root)
    return false
  end
  local exclude = io.open(root .. "/.git/info/exclude", "a")
  if exclude then
    exclude:write("*.pdf\n")
    exclude:close()
  end
  return true
end

---Guarda ya lo que haya cambiado. Con `wait`, no vuelve hasta terminar.
function M.commit(wait)
  if timer then
    timer:stop()
  end
  if not pending or not M.enabled() then
    return
  end
  local root = vault.root()
  if not ensure(root) then
    return
  end
  pending = false
  local function step(args, done)
    if wait then
      return done(run(root, args))
    end
    vim.system(command(root, args), { text = true }, vim.schedule_wrap(done))
  end
  step({ "add", "--all" }, function(added)
    if added.code ~= 0 then
      pending = true -- Otro nvim lo tiene ocupado: ya se guardará.
      return
    end
    step({ "diff", "--cached", "--quiet" }, function(diff)
      if diff.code == 1 then
        step({ "commit", "--quiet", "--no-verify", "-m", "Hojas del " .. M.date() }, function(result)
          if result.code ~= 0 then
            warn("no pude guardar el historial: " .. vim.trim(result.stderr or ""))
          end
        end)
      end
    end)
  end)
end

---Hubo cambios: se guardarán cuando pares un rato, o al salir.
function M.touch()
  if not M.enabled() then
    return
  end
  pending = true
  timer = timer or assert(vim.uv.new_timer())
  timer:start(QUIET, 0, vim.schedule_wrap(M.commit))
end

---Lee `git log --name-only`: { hash, time, path }.
local function log(root, args)
  local out, hash, time = {}, nil, nil
  local result = run(root, vim.list_extend({ "log", "--name-only", "--format=%x01%h %ct" }, args))
  for line in vim.gsplit(result.stdout or "", "\n", { trimempty = true }) do
    local h, t = line:match("^\1(%x+) (%d+)$")
    if h then
      hash, time = h, tonumber(t)
    elseif line ~= "" then
      out[#out + 1] = { hash = hash, time = time, path = line }
    end
  end
  return out
end

local function show(root, revision, path)
  local result = run(root, { "show", revision .. ":" .. path })
  if result.code ~= 0 then
    return nil
  end
  return vim.split((result.stdout:gsub("\n$", "")), "\n", { plain = true })
end

---Versiones guardadas de una hoja, la última primero.
function M.versions(path)
  local root = vault.root()
  pending = true
  M.commit(true)
  return log(root, { "--follow", "--", path:sub(#root + 2) })
end

---Hojas que ya no están: { hash, time, path }.
function M.deleted()
  local root = vault.root()
  pending = true
  M.commit(true)
  local seen = {}
  return vim.tbl_filter(function(item)
    local gone = not seen[item.path] and vault.note_name(item.path) and not vim.uv.fs_stat(root .. "/" .. item.path)
    seen[item.path] = true
    return gone
  end, log(root, { "--diff-filter=D" }))
end

---Vuelve a crear una hoja borrada, como estaba justo antes.
function M.recover(item)
  local path = vault.root() .. "/" .. item.path
  local lines = show(vault.root(), item.hash .. "^", item.path)
  if not lines or vim.uv.fs_stat(path) then
    return nil
  end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  vault.forget()
  M.touch()
  return path
end

---Pone una versión en la hoja actual, sin guardar: `u` la quita.
function M.restore(buf, item)
  local lines = show(vault.root(), item.hash, item.path)
  if lines then
    vim.bo[buf].undolevels = vim.bo[buf].undolevels -- Un `u` aparte.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end
  return lines ~= nil
end

local function ready()
  if M.enabled() then
    return true
  end
  vim.notify("margen: activa `history = true` y `vault` para tener historial", vim.log.levels.WARN)
end

function M.pick_version()
  local buf = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(buf)
  if not ready() then
    return
  end
  if not vim.startswith(path, vault.root() .. "/") then
    return vim.notify("margen: esta hoja no está en tu carpeta de hojas")
  end
  local versions = M.versions(path)
  if #versions == 0 then
    return vim.notify("margen: esta hoja aún no tiene versiones")
  end
  vim.ui.select(versions, {
    prompt = "Volver a la versión del",
    format_item = function(item)
      return M.date(item.time)
    end,
  }, function(item)
    if item and vim.api.nvim_buf_is_valid(buf) and M.restore(buf, item) then
      vim.notify("Versión del " .. M.date(item.time) .. ". `u` vuelve a la de antes; `:w` se queda con esta")
    end
  end)
end

function M.pick_deleted()
  if not ready() then
    return
  end
  local items = M.deleted()
  if #items == 0 then
    return vim.notify("margen: no hay hojas borradas")
  end
  vim.ui.select(items, {
    prompt = "Recuperar",
    format_item = function(item)
      return vault.note_name(item.path) .. "  (borrada antes del " .. M.date(item.time) .. ")"
    end,
  }, function(item)
    local path = item and M.recover(item)
    if path then
      vim.cmd.edit(vim.fn.fnameescape(path))
    end
  end)
end

return M
