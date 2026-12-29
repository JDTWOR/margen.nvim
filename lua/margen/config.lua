local M = {}

M.defaults = {
  -- Carpeta de tus notas. La usan `:Margen nueva` y `:Margen notas`.
  vault = nil,
  history = false, -- Guarda versiones de `vault` con git, solo en tu equipo.
  daily = { folder = "diario" }, -- Dentro de `vault`.
  page = { width = 66 },
  margin = { width = 34 },
  title = { font = "Noto Serif Display", weight = "bold" }, -- Se busca con fc-match.
  images = { enabled = "auto", max_rows = 12, diagram_rows = 24 },
  keys = {
    margin = "<Tab>", -- En modo normal: ir al margen y volver.
    margin_insert = "<M-m>", -- Lo mismo sin dejar de escribir.
    move_down = "<M-j>", -- Mover el párrafo con sus notas.
    move_up = "<M-k>",
    paste = "<M-p>", -- Pegar la imagen del portapapeles.
    copy = "gy", -- Copiar el bloque de código.
    toggle = "<CR>", -- En una tarea: marcarla. En un enlace: abrirlo.
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

return M
