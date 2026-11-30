vim.cmd [[set runtimepath+=.nvim]]
vim.o.autochdir = false

vim.keymap.set('n', '<leader>fn', ':e noctalia.d.luau<cr>')

vim.lsp.enable('luau_lsp')

