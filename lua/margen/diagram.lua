-- Diagramas escritos con frases. Un bloque `flujo`, `secuencia` o `mapa` se
-- traduce a Mermaid y lo dibuja `mmdr`, un programa en Rust que no necesita
-- navegador. Los bloques `mermaid` van tal cual.
local highlights = require("margen.highlights")
local image = require("margen.image")

local M = {}

local KINDS = {
  flujo = "flow",
  flow = "flow",
  secuencia = "sequence",
  sequence = "sequence",
  mapa = "map",
  mindmap = "map",
  mermaid = "mermaid",
}
local BIN = "mmdr"
local WIDE = 760 -- Un flujo más ancho que esto se prueba también hacia abajo.

---Tipo de diagrama de un lenguaje, o nil si es código normal.
function M.engine(lang)
  return KINDS[lang]
end

local function label(value)
  -- Dentro de comillas Mermaid no tiene escapes: se cambia por la tipográfica.
  return '"' .. vim.trim(value):gsub('"', "”"):gsub("[`\\]", "") .. '"'
end

---Texto de una flecha: `mmdr` pinta las comillas, así que va sin ellas.
local function edge(value)
  local swap = { ["|"] = "¦", ['"'] = "”", ["["] = "(", ["]"] = ")", ["{"] = "(", ["}"] = ")", ["`"] = "’" }
  return "|" .. value:gsub('[|"%[%]{}`]', swap) .. "|"
end

local ARROWS = {
  { "<->", "<-->" },
  { "-->", "-.->" },
  { "->", "-->" },
  { "--", "---" },
}

---Parte `A -> B -> C: texto` en nombres y flechas.
local function links(line)
  local names, arrows, rest = {}, {}, " " .. line .. " "
  while true do
    local best
    for _, arrow in ipairs(ARROWS) do
      local s, e = rest:find("%s" .. vim.pesc(arrow[1]) .. "%s")
      if s and (not best or s < best.s) then
        best = { s = s, e = e, arrow = arrow }
      end
    end
    if not best then
      break
    end
    names[#names + 1] = vim.trim(rest:sub(1, best.s))
    arrows[#arrows + 1] = best.arrow
    rest = rest:sub(best.e)
  end
  local last, note = rest:match("^(.-):%s+(.*)$")
  if #arrows == 0 then
    last, note = nil, nil
  end
  names[#names + 1] = vim.trim(last or rest)
  return names, arrows, note and vim.trim(note) or ""
end

local function each(lines, run)
  for i, line in ipairs(lines) do
    if line:match("%S") and not line:match("^%s*#") then
      local problem = run(vim.trim(line), line, i)
      if problem then
        return ("línea %d: %s"):format(i, problem)
      end
    end
  end
end

local function flow(lines, down)
  local ids, out, count, auto = {}, {}, 0, true
  local function node(name)
    if not ids[name] then
      count = count + 1
      ids[name] = "n" .. count
      local shape = name:match("%?$") and "{%s}" or "[%s]"
      local round = name:match("^%((.+)%)$")
      out[#out + 1] = "  " .. ids[name] .. (round and "([%s])" or shape):format(label(round or name))
    end
    return ids[name]
  end
  local problem = each(lines, function(line)
    local way = ({ abajo = true, derecha = false })[line:lower()]
    if way ~= nil then
      down, auto = way, false
      return
    end
    local names, arrows, note = links(line)
    for _, name in ipairs(names) do
      if name == "" then
        return "falta un nombre junto a la flecha"
      end
    end
    for i, name in ipairs(names) do
      node(name)
      if i > 1 then
        local text = i == #names and note ~= "" and edge(note) or ""
        out[#out + 1] = ("  %s %s%s %s"):format(ids[names[i - 1]], arrows[i - 1][2], text, ids[name])
      end
    end
  end)
  if problem or count == 0 then
    return nil, problem or "aún no hay nada que dibujar"
  end
  table.insert(out, 1, "graph " .. (down and "TD" or "LR"))
  return table.concat(out, "\n"), nil, auto
end

local function sequence(lines)
  local ids, people, out = {}, {}, {}
  local function person(name)
    if not ids[name] then
      ids[name] = "p" .. (#people + 1)
      people[#people + 1] = ("  participant %s as %s"):format(ids[name], (name:gsub("[;#]", " ")))
    end
    return ids[name]
  end
  local problem = each(lines, function(line)
    local names, arrows, note = links(line)
    if #arrows ~= 1 or names[1] == "" or names[2] == "" then
      return "escribe algo como `Ana -> Luis: hola`"
    end
    if arrows[1][1] == "--" or arrows[1][1] == "<->" then
      return "en una secuencia usa -> o -->"
    end
    local arrow = arrows[1][1] == "-->" and "-->>" or "->>"
    note = note ~= "" and note:gsub("[;#]", " ") or " "
    out[#out + 1] = ("  %s%s%s: %s"):format(person(names[1]), arrow, person(names[2]), note)
  end)
  if problem or #out == 0 then
    return nil, problem or "aún no hay nada que dibujar"
  end
  return "sequenceDiagram\n" .. table.concat(people, "\n") .. "\n" .. table.concat(out, "\n")
end

local function map(lines)
  local out, stack, count = {}, {}, 0
  local problem = each(lines, function(line, raw)
    local indent = #raw:gsub("\t", "  "):match("^%s*")
    while #stack > 0 and stack[#stack] >= indent do
      stack[#stack] = nil
    end
    if count > 0 and #stack == 0 then
      return "solo puede haber una idea central: dale sangría a las demás"
    end
    stack[#stack + 1] = indent
    count = count + 1
    local name = label((line:gsub("^[-*+]%s+", "")))
    local shape = count == 1 and "((%s))" or "[%s]"
    out[#out + 1] = ("  "):rep(#stack) .. "m" .. count .. shape:format(name)
  end)
  if problem or count == 0 then
    return nil, problem or "aún no hay nada que dibujar"
  end
  return "mindmap\n" .. table.concat(out, "\n")
end

---Traduce un bloque a Mermaid.
---@return string? source, string? problem, boolean? auto la dirección es libre
function M.translate(lang, lines, down)
  local kind = KINDS[lang]
  if kind == "flow" then
    return flow(lines, down)
  elseif kind == "sequence" then
    return sequence(lines)
  elseif kind == "map" then
    return map(lines)
  end
  local source = table.concat(lines, "\n")
  if not source:match("%S") then
    return nil, "aún no hay nada que dibujar"
  end
  return source
end

local family
local function font()
  if not family then
    family = "sans-serif"
    if vim.fn.executable("fc-match") == 1 then
      local result = vim
        .system({ "fc-match", "-f", "%{family[0]}", "sans-serif" }, { text = true, timeout = 2000 })
        :wait()
      family = result.code == 0 and result.stdout ~= "" and result.stdout or family
    end
  end
  return family
end

local function mix(a, b, amount)
  local function part(color, at)
    return tonumber(color:sub(at, at + 1), 16)
  end
  local out = "#"
  for at = 2, 6, 2 do
    out = out .. ("%02x"):format(math.floor(part(a, at) * (1 - amount) + part(b, at) * amount + 0.5))
  end
  return out
end

---Colores del diagrama: los de tu tema, o tinta sobre papel para el PDF.
function M.theme(paper)
  local fg = paper and "#1c1a22"
    or highlights.foreground("Normal", vim.o.background == "light" and "#222222" or "#eeeeee")
  local bg = paper and "#ffffff"
    or highlights.background("Normal", vim.o.background == "light" and "#ffffff" or "#14141e")
  local main = paper and "#5b3fb5" or highlights.foreground("MargenTitle1", fg)
  local line = paper and "#77728a" or mix(fg, main, 0.55)
  local fill = mix(bg, main, 0.12)
  local vars = {
    background = "transparent",
    primaryColor = fill,
    primaryTextColor = fg,
    primaryBorderColor = main,
    secondaryColor = mix(bg, main, 0.2),
    tertiaryColor = fill,
    lineColor = line,
    textColor = fg,
    edgeLabelBackground = bg,
    fontFamily = font(),
    actorBkg = fill,
    actorBorder = main,
    actorTextColor = fg,
    actorLineColor = line,
    signalColor = line,
    signalTextColor = fg,
    noteBkgColor = fill,
    noteTextColor = fg,
    noteBorderColor = main,
  }
  return vim.json.encode({ theme = "base", themeVariables = vars })
end

function M.available()
  return vim.fn.executable(BIN) == 1
end

local themes = {}
local function theme_file(theme)
  local path = themes[theme]
  if not path then
    path = vim.fn.tempname() .. ".json"
    vim.fn.writefile({ theme }, path)
    themes[theme] = path
  end
  return path
end

local function command(theme)
  return { BIN, "--input", "-", "--outputFormat", "svg", "--configFile", theme_file(theme) }
end

local function size(svg)
  local tag = svg:match("<svg[^>]*>") or ""
  local w, h = tonumber(tag:match('%swidth="([%d.]+)"')), tonumber(tag:match('%sheight="([%d.]+)"'))
  if w and h then
    return w, h, svg
  end
  -- Algunos tipos dicen `width="100%"`: la medida real está en viewBox.
  w, h = tag:match('viewBox="%S+%s+%S+%s+([%d.]+)%s+([%d.]+)"')
  if not w then
    return
  end
  local fixed = tag:gsub('%swidth="[^"]*"', ""):gsub('%sheight="[^"]*"', "")
  fixed = fixed:gsub("^<svg", ('<svg width="%s" height="%s"'):format(w, h))
  return tonumber(w), tonumber(h), fixed .. svg:sub(select(2, svg:find(tag, 1, true)) + 1)
end

---`mmdr` pinta las ramas de un mapa con colores fijos, muy vivos. Aquí cada
---rama toma el de un nivel de título: el borde entero y el fondo suave.
local function tint(svg, paper)
  local fg = paper and "#1c1a22" or highlights.foreground("Normal", "#eeeeee")
  local bg = paper and "#ffffff" or highlights.background("Normal", "#14141e")
  local tones, count = {}, 0
  local function tone(color)
    if not tones[color] then
      local ink = { "#5b3fb5", "#b0357c", "#b5651d", "#2c7a7b" }
      tones[color] = paper and ink[count % 4 + 1] or highlights.foreground("MargenTitle" .. (count % 4 + 1), fg)
      count = count + 1
    end
    return tones[color]
  end
  svg = svg:gsub('(%a+)="(hsl%([^"]*%))"', function(name, color)
    return ('%s="%s"'):format(name, mix(bg, tone(color), name == "fill" and 0.22 or 0.6))
  end)
  return (svg:gsub('(<text[^>]*)fill="[^"]*"', function(start)
    return start .. 'fill="' .. fg .. '"'
  end))
end

local function outcome(result)
  local svg = result.code == 0 and result.stdout or ""
  local w, h, sized = size(svg)
  if w and h and w > 0 and h > 0 then
    return { svg = sized, w = w, h = h }
  end
  local message = vim.trim(result.stderr or ""):match("[^\n]+") or "no se pudo dibujar"
  return { problem = (message:gsub("^[Ee]rror:%s*", "")) }
end

local drawings = {}

---Dibuja sin esperar. Mientras tanto devuelve `{ pending = true }`.
---@return table { svg, w, h } | { problem } | { pending }
function M.draw(lang, lines)
  local theme = M.theme()
  local key = table.concat({ lang, theme, table.concat(lines, "\n") }, "\1")
  local entry = drawings[key]
  if entry then
    return entry
  end
  local source, problem, auto = M.translate(lang, lines)
  if not source then
    drawings[key] = { problem = problem }
    return drawings[key]
  end
  entry = { pending = true }
  drawings[key] = entry
  local function finish(result)
    entry.pending = nil
    for name, value in pairs(result) do
      entry[name] = value
    end
    image.ready()
  end
  local function run(input, done)
    local ok = pcall(
      vim.system,
      command(theme),
      { stdin = input, text = true, timeout = 10000 },
      vim.schedule_wrap(function(result)
        done(outcome(result))
      end)
    )
    if not ok then
      done({ problem = "no encuentro " .. BIN })
    end
  end
  run(source, function(result)
    if KINDS[lang] == "map" and result.svg then
      result.svg = tint(result.svg)
    end
    if auto and result.w and result.w > WIDE then
      -- No cabe a lo ancho: hacia abajo se lee mejor.
      return run((M.translate(lang, lines, true)), function(tall)
        finish(tall.w and tall.w < result.w and tall or result)
      end)
    end
    finish(result)
  end)
  return entry
end

---Lo mismo, esperando y con colores para papel.
function M.svg(lang, lines)
  local source, problem, auto = M.translate(lang, lines)
  if not source or not M.available() then
    return nil, problem
  end
  local theme = M.theme(true)
  local function run(input)
    return outcome(vim.system(command(theme), { stdin = input, text = true, timeout = 10000 }):wait())
  end
  local result = run(source)
  if auto and result.w and result.w > WIDE then
    local tall = run((M.translate(lang, lines, true)))
    result = tall.w and tall.w < result.w and tall or result
  end
  if KINDS[lang] == "map" and result.svg then
    result.svg = tint(result.svg, true)
  end
  return result.svg, result.problem
end

---Imagen lista para la hoja, o nil y el motivo.
function M.picture(lang, lines, width, max_rows)
  if not image.supported() or not M.available() then
    return nil
  end
  local entry = M.draw(lang, lines)
  if not entry.svg then
    return nil, entry.problem
  end
  return image.svg(entry, width, max_rows)
end

return M
