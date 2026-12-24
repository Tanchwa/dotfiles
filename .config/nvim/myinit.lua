-- disable netrw at the very start of your init.lua
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
-- set termguicolors to enable highlight groups
--vim.opt.termguicolors = true
-- configure nvim-tree to still allow other netrw features
-- nvim-tree.disable_netrw = false
-- nvim-tree.hijack_netrw = true
-- empty setup using defaults



-- config for completion ---
local cmp = require'cmp'
local luasnip = require'luasnip'

  cmp.setup({
    snippet = {
      -- REQUIRED - you must specify a snippet engine
      expand = function(args)
        -- vim.fn["vsnip#anonymous"](args.body) -- For `vsnip` users.
        require('luasnip').lsp_expand(args.body) -- For `luasnip` users.
        -- require('snippy').expand_snippet(args.body) -- For `snippy` users.
        -- vim.fn["UltiSnips#Anon"](args.body) -- For `ultisnips` users.
      end,
    },
    window = {
      -- completion = cmp.config.window.bordered(),
      -- documentation = cmp.config.window.bordered(),
    },
    mapping = cmp.mapping.preset.insert({
      -- Navigate completion menu
      ["<C-j>"] = cmp.mapping(function(fallback)
        if cmp.visible() then
          cmp.select_next_item()
        elseif luasnip.expand_or_jumpable() then
          luasnip.expand_or_jump()
        else
          fallback()
        end
      end, { "i", "s" }),
    
      ["<C-k>"] = cmp.mapping(function(fallback)
        if cmp.visible() then
          cmp.select_prev_item()
        elseif luasnip.jumpable(-1) then
          luasnip.jump(-1)
        else
          fallback()
        end
      end, { "i", "s" }),
      ['<C-b>'] = cmp.mapping.scroll_docs(-4),
      ['<C-f>'] = cmp.mapping.scroll_docs(4),
      ['<C-Space>'] = cmp.mapping.complete(),
      ['<C-e>'] = cmp.mapping.abort(),
      ['<CR>'] = cmp.mapping.confirm({ select = true }), -- Accept currently selected item. Set `select` to `false` to only confirm explicitly selected items.
    }),
    sources = cmp.config.sources({
      { name = 'nvim_lsp' },
      { name = 'vsnip' }, -- For vsnip users.
      { name = 'luasnip' }, -- For luasnip users.
      -- { name = 'ultisnips' }, -- For ultisnips users.
      -- { name = 'snippy' }, -- For snippy users.
    }, {
      { name = 'buffer' },
    })
  })

  -- Set configuration for specific filetype.
  cmp.setup.filetype('gitcommit', {
    sources = cmp.config.sources({
      { name = 'git' }, -- You can specify the `git` source if [you were installed it](https://github.com/petertriho/cmp-git).
    }, {
      { name = 'buffer' },
    })
  })

  -- Use buffer source for `/` and `?` (if you enabled `native_menu`, this won't work anymore).
  cmp.setup.cmdline({ '/', '?' }, {
    mapping = cmp.mapping.preset.cmdline(),
    sources = {
      { name = 'buffer' }
    }
  })

  -- Use cmdline & path source for ':' (if you enabled `native_menu`, this won't work anymore).
  cmp.setup.cmdline(':', {
    mapping = cmp.mapping.preset.cmdline(),
    sources = cmp.config.sources({
      { name = 'path' }
    }, {
      { name = 'cmdline' }
    })
  })

-- Set up lspconfig.
--
-- Use LspAttach so buffer keymaps apply to every server (even servers like
-- roslyn_ls that define their own on_attach in nvim-lspconfig).
vim.api.nvim_create_autocmd('LspAttach', {
  callback = function(ev)
    local opts = { noremap = true, silent = true, buffer = ev.buf }
    vim.keymap.set('n', 'K', vim.lsp.buf.hover, opts)
    vim.keymap.set('n', 'gd', vim.lsp.buf.definition, opts)
  end,
})

-- Make diagnostics visible
vim.diagnostic.config({
  virtual_text = true,
  signs = true,
  underline = true,
  update_in_insert = false,
})

-- can change these into the new format by
-- making a file for each, and calling the file with vim.lsp.enable('file_name')
-- example for gopls
-- return {
--     capabilities = capabilities,
--     on_attach = on_attach,
--     settings = {
--       gopls = {
--         gofumpt = true,
--         analyses = {
--           unusedparams = true,
--         },
--         staticcheck = true,
--       },
--     },
--   }
--
--   vim.lsp.enable('gopls')
--
--   for global capabilities and on_attach 
--   keep the line below, but also add
--   vim.lspc.config("*", {
        --   capabilities = capabilities,
        --   on_attach = on_attach
---  })

  local capabilities = require('cmp_nvim_lsp').default_capabilities()
  -- Replace <YOUR_LSP_SERVER> with each lsp server you've enabled.
  vim.lsp.config("*", {
    capabilities = capabilities,
  })

  -- Custom servers live in lsp/<name>.lua; nvim-lspconfig overrides live in after/lsp/<name>.lua.
  vim.lsp.enable({
    'yaml_lsp',
    'terraformls',
    'tflint',
    'pylsp',
    'gopls',
    'roslyn_ls',
  })

-- setup generic linter
local lint = require("lint")

lint.linters_by_ft = {
  python = { "pylint" },
  go = { "golangcilint" },
  yaml = { "yamllint" },
  -- terraform = { "tflint" },
}

-- Prefer a project-local golangci-lint (custom build with module plugins),
-- falling back to the one on $PATH.
local golangci_candidates = {
  "custom-gcl",            -- `golangci-lint custom` default output
  "bin/golangci-lint",     -- kubebuilder Makefile (custom build when .custom-gcl.yml exists)
}
lint.linters.golangcilint.cmd = function()
  local root = vim.fs.root(0, { ".custom-gcl.yml", ".golangci.yml", ".golangci.yaml", "go.mod" })
  if root then
    for _, rel in ipairs(golangci_candidates) do
      local path = root .. "/" .. rel
      if vim.fn.executable(path) == 1 then
        return path
      end
    end
  end
  return "golangci-lint"
end

-- Auto-run linters
vim.api.nvim_create_autocmd({ "BufWritePost", "InsertLeave" }, {
  callback = function()
    lint.try_lint()
  end,
})

-- setup Claude
require("claudecode").setup()
-- Keymaps
vim.keymap.set("n", "<leader>ac", "<cmd>ClaudeCode<cr>",            { desc = "Toggle Claude" })
vim.keymap.set("n", "<leader>af", "<cmd>ClaudeCodeFocus<cr>",       { desc = "Focus Claude" })
vim.keymap.set("n", "<leader>ar", "<cmd>ClaudeCode --resume<cr>",   { desc = "Resume Claude" })
vim.keymap.set("n", "<leader>aC", "<cmd>ClaudeCode --continue<cr>", { desc = "Continue Claude" })
vim.keymap.set("n", "<leader>am", "<cmd>ClaudeCodeSelectModel<cr>", { desc = "Select Claude model" })
vim.keymap.set("n", "<leader>ab", "<cmd>ClaudeCodeAdd %<cr>",       { desc = "Add current buffer" })
vim.keymap.set("v", "<leader>as", "<cmd>ClaudeCodeSend<cr>",        { desc = "Send to Claude" })
vim.keymap.set("n", "<leader>aa", "<cmd>ClaudeCodeDiffAccept<cr>",  { desc = "Accept diff" })
vim.keymap.set("n", "<leader>ad", "<cmd>ClaudeCodeDiffDeny<cr>",    { desc = "Deny diff" })

-- Filetype-specific mapping for tree/file explorers
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "NvimTree", "neo-tree", "oil", "minifiles", "netrw", "snacks_picker_list" },
  callback = function(ev)
    vim.keymap.set("n", "<leader>as", "<cmd>ClaudeCodeTreeAdd<cr>",
      { desc = "Add file", buffer = ev.buf })
  end,
})

-- setup Arduino IDE
-- Floating windows (LSP hover, dap widgets, etc.): same background as the
-- cmp/snippet popup menu, with a thin visible border around it.
vim.o.winborder = 'rounded'
vim.api.nvim_set_hl(0, 'NormalFloat', { link = 'Pmenu' })
vim.api.nvim_set_hl(0, 'FloatBorder', { link = 'GruvboxFg4' })
