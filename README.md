# margen.nvim

Una hoja para escribir y un margen para pensar, dentro de Neovim.

*A quiet page to write on and a living margin to think in, inside Neovim.*

```text
     Por qué Rust me cuesta

     Llevo dos semanas peleando con el      │ Releer el capítulo 4
     borrow checker. Creo que el problema   │ con calma.
     no es la sintaxis, sino que pienso     │ ¿Me pasó igual con Go?
     en objetos y no en dueños.
```

- **Es tu buffer de siempre.** Texto centrado, sin cajas ni modos nuevos. Deshacer, `:w` y tus motions funcionan igual.
- **Títulos con letra de libro.** Son grandes de verdad y vuelven a ser texto mientras los editas. Cada nivel toma un color distinto de tu tema.
- **El margen acompaña.** Notas, imágenes y un trozo de la hoja enlazada, a la altura del párrafo.
- **Los símbolos desaparecen** salvo en la línea que estás escribiendo.

- **Las hojas se conocen.** Escribe `[[` y se completan; junto al título ves cuáles enlazan aquí.
- **Apuntas sin salir del código.** La idea cae en la hoja de hoy, y en su margen, la hora y el archivo donde estabas.

## Instalación

Necesita Neovim 0.12+. Los títulos grandes y las imágenes piden ImageMagick 7 y una terminal con el protocolo gráfico de kitty; sin ellos se ven en texto. Buscar usa ripgrep. `:checkhealth margen` dice qué falta.

```lua
{
  "JDTWOR/margen.nvim",
  lazy = false,
  opts = { vault = "~/Documents/Margen" },
  keys = {
    { "<leader>mm", "<cmd>Margen notas<cr>", desc = "Hojas" },
    { "<leader>mn", "<cmd>Margen nueva<cr>", desc = "Hoja nueva" },
    { "<leader>mh", "<cmd>Margen hoy<cr>", desc = "Hoja de hoy" },
    { "<leader>ma", "<cmd>Margen apunta<cr>", desc = "Apuntar en la hoja de hoy" },
    { "<leader>ms", "<cmd>Margen buscar<cr>", desc = "Buscar en las hojas" },
    { "<leader>ml", "<cmd>Margen enlaces<cr>", desc = "Quién enlaza aquí" },
    { "<leader>mr", "<cmd>Margen renombrar<cr>", desc = "Renombrar la hoja" },
    { "<leader>mf", "<cmd>Margen foco<cr>", desc = "Foco en el párrafo" },
  },
}
```

Los enlaces se completan por LSP, así que sirven blink.cmp, nvim-cmp o el completado nativo. Si tu Enter acepta sugerencias, conviene que en una hoja solo salgan enlaces. Con blink.cmp:

```lua
local function links()
  local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
  return before:find("%[%[[^%]]*$") and { "lsp" } or {}
end
-- opts de blink.cmp
{ sources = { per_filetype = { margen = links, margennota = links } } }
```

## El formato

Archivos `.margen`: markdown con una sola idea nueva. `>>` manda la línea al margen del párrafo anterior.

```text
# Por qué Rust me cuesta

Llevo dos semanas peleando con el borrow checker.
>> Releer el capítulo 4 con calma.
>> ![[captura.png]]
```

Cada párrafo es una sola línea; la hoja la ajusta al ancho.

## Teclas

| Tecla | Acción |
| --- | --- |
| `Tab` | Escribir al lado de este párrafo. `Tab` o `Esc` vuelven |
| `Alt-m` | Lo mismo sin dejar de escribir |
| `gd` | Abrir el enlace `[[hoja]]` o `[[hoja#título]]`, o crear la hoja |
| `Enter` | En una tarea, marcarla. En un enlace, abrirlo |
| `Enter` y `o` en una lista | Seguirla. En un punto vacío, `Enter` la termina |

También responden las teclas de LSP que ya uses para títulos (`gO`) y referencias (`grr`).

## Órdenes

| Orden | Qué hace |
| --- | --- |
| `:Margen notas` | Tus hojas, la última que tocaste primero |
| `:Margen nueva {título}` | Hoja nueva |
| `:Margen hoy` | La hoja de hoy |
| `:Margen apunta {idea}` | Añadirla a la hoja de hoy desde cualquier archivo |
| `:Margen buscar {texto}` | Buscar en todas las hojas |
| `:Margen enlaces` | Hojas que enlazan a esta |
| `:Margen renombrar {nombre}` | Cambiar el nombre de la hoja y los enlaces que apuntan a ella |
| `:Margen nota`, `:Margen foco` | Escribir al lado, atenuar el resto |

## Configuración

```lua
require("margen").setup({
  vault = nil,
  daily = { folder = "diario" },
  page = { width = 66 },
  margin = { width = 34 },
  title = { font = "Noto Serif Display", weight = "bold" },
  images = { enabled = "auto", max_rows = 12 },
  keys = { margin = "<Tab>", margin_insert = "<M-m>", toggle = "<CR>" },
})
```

Los colores de los títulos son los grupos `MargenTitle1` a `MargenTitle4`:

```lua
vim.api.nvim_set_hl(0, "MargenTitle1", { fg = "#b57bff", bold = true })
```

## Límites

- En ventanas estrechas las notas van debajo del párrafo, sin imágenes.
- Neovim ajusta las líneas contando los símbolos ocultos: una línea con un enlace largo puede quedar más corta.
