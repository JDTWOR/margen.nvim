local M = {}

function M.check()
  local health = vim.health
  health.start("margen.nvim")
  if vim.fn.has("nvim-0.12") == 1 then
    health.ok("Neovim " .. tostring(vim.version()))
  else
    health.error("Necesita Neovim 0.12 o posterior")
  end
  if vim.fn.executable("rg") == 1 then
    health.ok("ripgrep")
  else
    health.warn("Sin ripgrep no funciona `:Margen buscar`")
  end
  for _, lang in ipairs({ "markdown", "markdown_inline" }) do
    if pcall(vim.treesitter.language.inspect, lang) then
      health.ok("Parser " .. lang)
    else
      health.warn("Falta el parser " .. lang .. ": la negrita y la cursiva se ven sin formato")
    end
  end
  if require("margen.image").supported() then
    health.ok("Títulos grandes e imágenes")
  elseif vim.fn.executable("magick") == 0 then
    health.warn("Falta ImageMagick 7 (magick): sin imágenes ni títulos grandes")
  else
    health.info("Esta terminal no muestra imágenes: los títulos se ven en texto")
  end
  if require("margen.diagram").available() then
    health.ok("Diagramas (mmdr)")
  else
    health.info("Para dibujar diagramas: cargo install --locked mermaid-rs-renderer")
  end
  if require("margen.export").browser() then
    health.ok("Navegador para `:Margen pdf`")
  else
    health.info("Sin Chromium ni Chrome no funciona `:Margen pdf`")
  end
  if vim.fn.executable("git") == 0 then
    health.info("Sin git no hay historial")
  end
  if require("margen.config").options.vault then
    health.ok("Tus hojas: " .. require("margen.vault").root())
  else
    health.warn("Sin `vault` en la configuración: las hojas se crean en la carpeta actual")
  end
end

return M
