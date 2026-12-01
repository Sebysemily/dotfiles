-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here
-- -- En tu init.lua
vim.keymap.set("i", "jj", "<Esc>", { desc = "Salir de insert mode con jj" })
vim.keymap.set("i", "jk", "<Esc>", { desc = "Salir de insert mode con jk" })
vim.keymap.set("n", "qw", "<cmd>w | bd<CR>", { desc = "Save and close buffer" })
vim.keymap.set("n", "qq", "<cmd>bd!<CR>", { desc = "Close buffer without saving" })
-- Enviar 'd' (delete) al agujero negro en modo normal y visual
vim.keymap.set({ "n", "v" }, "d", '"_d', { noremap = true, silent = true })


-- Grupo de Escritura Académica (Super + O mayúscula)
local map = vim.keymap.set

-- Función inteligente para <leader>Ol:
-- Si el cursor está sobre una cita [@clave] o @clave, selecciona y abre la entrada directamente en Zotero.
-- Si no, sigue el enlace normal de Obsidian ([[wikilink]] o [texto](url)).
local function follow_link_or_citation()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local citekey = nil

  local init = 1
  while true do
    local s, e, key = line:find("@([%w_%-:%.]+)", init)
    if not s then
      break
    end
    if col >= (s - 1) and col <= e then
      citekey = key
      break
    end
    init = e + 1
  end

  if not citekey then
    vim.cmd("ObsidianFollowLink")
    return
  end

  local zotero_uri = "zotero://select/items/@" .. citekey
  vim.notify("Abriendo en Zotero: @" .. citekey, vim.log.levels.INFO)
  vim.ui.open(zotero_uri)
end

local quarto_live_jobs = {}

local function render_quarto_to(file, fmt, out_dir, on_done)
  local stem = vim.fn.fnamemodify(file, ":t:r")
  local dir = vim.fn.fnamemodify(file, ":h")
  vim.fn.mkdir(out_dir, "p")

  local out_name = stem .. "." .. fmt
  local rendered_in_dir = dir .. "/" .. out_name
  local final_path = out_dir .. "/" .. out_name

  local cmd = { "quarto", "render", file, "--to", fmt }
  if fmt == "html" then
    table.insert(cmd, "-M")
    table.insert(cmd, "embed-resources:true")
  end

  vim.fn.jobstart(cmd, {
    cwd = dir,
    on_exit = function(_, code)
      vim.schedule(function()
        if code ~= 0 then
          vim.notify("Error al compilar con Quarto (código " .. code .. ")", vim.log.levels.ERROR)
          if on_done then on_done(false, nil) end
          return
        end

        if vim.uv.fs_stat(rendered_in_dir) then
          vim.fn.system({ "mv", "-f", rendered_in_dir, final_path })
        end
        local files_dir = dir .. "/" .. stem .. "_files"
        if vim.fn.isdirectory(files_dir) == 1 then
          vim.fn.delete(files_dir, "rf")
        end

        if on_done then on_done(true, final_path) end
      end)
    end,
  })
end

local function add_export_to_frontmatter(bufnr, fmt, out_name)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local link_val = string.format('"[[8-exports/%s/%s|%s]]"', fmt, out_name, fmt:upper())
  local entry_line = "  - " .. link_val

  for _, l in ipairs(lines) do
    if l:find("8-exports/" .. fmt .. "/" .. out_name, 1, true) then
      return
    end
  end

  if lines[1] and lines[1]:match("^%-%-%-%s*$") then
    local fm_end = nil
    local exports_idx = nil
    for i = 2, #lines do
      if lines[i]:match("^%-%-%-%s*$") then
        fm_end = i
        break
      elseif lines[i]:match("^exports:%s*$") then
        exports_idx = i
      end
    end

    if fm_end then
      if exports_idx then
        vim.api.nvim_buf_set_lines(bufnr, exports_idx, exports_idx, false, { entry_line })
      else
        vim.api.nvim_buf_set_lines(bufnr, fm_end - 1, fm_end - 1, false, { "exports:", entry_line })
      end
      vim.cmd("silent write")
      return
    end
  end

  vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "---", "exports:", entry_line, "---", "" })
  vim.cmd("silent write")
end

local function quarto_export_or_preview()
  local file = vim.fn.expand("%:p")
  if file == "" then
    vim.notify("Guarda el archivo primero.", vim.log.levels.WARN)
    return
  end
  vim.cmd("silent write")

  local bufnr = vim.api.nvim_get_current_buf()
  local options = {
    { label = "Live Preview: PDF (se actualiza al guardar)", fmt = "pdf", live = true },
    { label = "Exportar a 8-exports/pdf/ + Link en header", fmt = "pdf", save = true },
    { label = "Exportar a 8-exports/html/ + Link en header", fmt = "html", save = true },
    { label = "Exportar a 8-exports/docx/ + Link en header", fmt = "docx", save = true },
  }

  vim.ui.select(options, {
    prompt = "Quarto Render:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end

    local stem = vim.fn.fnamemodify(file, ":t:r")
    local vault_root = vim.fn.expand("~/Documents/obsidian_main")

    if choice.live then
      vim.notify("Iniciando Live Preview PDF (se actualizará al guardar)...", vim.log.levels.INFO)
      render_quarto_to(file, "pdf", "/tmp/quarto_preview", function(ok, final_path)
        if ok and final_path then
          vim.ui.open(final_path)
        end
      end)

      local group = vim.api.nvim_create_augroup("QuartoLivePreview_" .. bufnr, { clear = true })
      vim.api.nvim_create_autocmd("BufWritePost", {
        group = group,
        buffer = bufnr,
        callback = function()
          if quarto_live_jobs[bufnr] then
            return
          end
          quarto_live_jobs[bufnr] = true
          vim.notify("Actualizando Live Preview PDF...", vim.log.levels.INFO)
          render_quarto_to(file, "pdf", "/tmp/quarto_preview", function(ok)
            quarto_live_jobs[bufnr] = nil
            if ok then
              vim.notify("PDF actualizado en Okular", vim.log.levels.INFO)
            end
          end)
        end,
      })
      return
    end

    local out_dir = choice.save and (vault_root .. "/8-exports/" .. choice.fmt) or "/tmp/quarto_preview"
    vim.notify("Compilando " .. choice.fmt:upper() .. " con Quarto...", vim.log.levels.INFO)

    render_quarto_to(file, choice.fmt, out_dir, function(ok, final_path)
      if not ok or not final_path then
        return
      end
      if choice.save then
        add_export_to_frontmatter(bufnr, choice.fmt, stem .. "." .. choice.fmt)
      end
      vim.notify("Abriendo: " .. final_path, vim.log.levels.INFO)
      vim.ui.open(final_path)
    end)
  end)
end

map("n", "<leader>op", quarto_export_or_preview, { desc = "Quarto Preview / Export" })
map("n", "<leader>oc", "<cmd>Telescope bibtex<cr>", { desc = "Insertar Cita BibTeX" })
map("n", "<leader>os", "<cmd>ObsidianSearch<cr>", { desc = "Buscar en Obsidian" })
map("n", "<leader>ol", follow_link_or_citation, { desc = "Seguir enlace o cita (@BibTeX)" })
map("n", "<leader>ob", "<cmd>ObsidianBacklinks<cr>", { desc = "Ver Backlinks" })
map("n", "<leader>ot", "<cmd>ObsidianTemplate<cr>", { desc = "Insertar Plantilla" })
map("n", "<leader>oi", "<cmd>ObsidianPasteImg<cr>", { desc = "Pegar Imagen" })

-- Which-key group for Academic / Obsidian
local status_ok, wk = pcall(require, "which-key")
if status_ok then
  wk.add({
    { "<leader>o", group = "Academic / Obsidian" },
  })
end
