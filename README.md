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

> Primera versión, para probar cómo se siente escribir. Aún no tiene enlaces entrantes, nota diaria ni autocompletado.

## Instalación

Necesita Neovim 0.12+. Los títulos grandes y las imágenes piden ImageMagick 7 y una terminal con el protocolo gráfico de kitty; sin ellos se ven en texto.

```lua
{
  "JDTWOR/margen.nvim",
  lazy = false,
  opts = { vault = "~/Documents/Margen" },
  keys = {
    { "<leader>mm", "<cmd>Margen notas<cr>", desc = "Hojas" },
    { "<leader>mn", "<cmd>Margen nueva<cr>", desc = "Hoja nueva" },
    { "<leader>mf", "<cmd>Margen foco<cr>", desc = "Foco en el párrafo" },
  },
}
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
| `gd` | Abrir el enlace `[[hoja]]`, o crearla |

`:Margen nueva {título}`, `:Margen notas`, `:Margen nota` y `:Margen foco`.

## Configuración

```lua
require("margen").setup({
  vault = nil,
  page = { width = 66 },
  margin = { width = 34 },
  title = { font = "Noto Serif Display", weight = "bold" },
  images = { enabled = "auto", max_rows = 12 },
  keys = { margin = "<Tab>", margin_insert = "<M-m>" },
})
```

Los colores de los títulos son los grupos `MargenTitle1` a `MargenTitle4`:

```lua
vim.api.nvim_set_hl(0, "MargenTitle1", { fg = "#b57bff", bold = true })
```

## Límites

- En ventanas estrechas las notas van debajo del párrafo, sin imágenes.
- Neovim ajusta las líneas contando los símbolos ocultos: una línea con un enlace largo puede quedar más corta.
