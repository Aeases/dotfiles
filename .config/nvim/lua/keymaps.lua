-- [[ Basic Keymaps ]]
--  See `:help vim.keymap.set()`
-- hi
-- Clear highlights on search when pressing <Esc> in normal mode
--  See `:help hlsearch`
vim.keymap.set('n', '<Esc>', '<cmd>nohlsearch<CR>')

vim.keymap.set('n', '<leader>wq', function()
  vim.cmd 'wq'
end, { desc = 'save and quit' })

vim.keymap.set('n', '<leader>qq!', function()
  vim.cmd 'q!'
end, { desc = 'quit' })

local s = vim.diagnostic.severity

local icons = {
  [s.ERROR] = '󰅚',
  [s.WARN] = '󰀪',
  [s.INFO] = '󰋽',
  [s.HINT] = '󰌶',
}

local high = { min = s.WARN }
local low = { s.INFO, s.HINT }

-- Diagnostic Config & Keymaps
-- See :help vim.diagnostic.Opts
vim.diagnostic.config {
  update_in_insert = false,
  severity_sort = true,

  signs = {
    severity = { min = s.WARN },
    text = vim.g.have_nerd_font and {
      [s.ERROR] = icons[s.ERROR],
      [s.WARN] = icons[s.WARN],
    } or {},
  },

  virtual_text = {
    severity = low,
    source = false,
    spacing = 2,
    format = function(x)
      return (vim.g.have_nerd_font and icons[x.severity] .. ' ' or '') .. x.message
    end,
  },

  virtual_lines = { severity = high },
  underline = { severity = high },

  float = { border = 'rounded', source = 'if_many' },
  jump = { float = true },
}

vim.keymap.set('n', '<leader>q', vim.diagnostic.setloclist, { desc = 'Open diagnostic [Q]uickfix list' })

-- Exit terminal mode in the builtin terminal with a shortcut that is a bit easier
-- for people to discover. Otherwise, you normally need to press <C-\><C-n>, which
-- is not what someone will guess without a bit more experience.
--
-- NOTE: This won't work in all terminal emulators/tmux/etc. Try your own mapping
-- or just use <C-\><C-n> to exit terminal mode
vim.keymap.set('t', '<Esc><Esc>', '<C-\\><C-n>', { desc = 'Exit terminal mode' })

-- TIP: Disable arrow keys in normal mode
-- vim.keymap.set('n', '<left>', '<cmd>echo "Use h to move!!"<CR>')
-- vim.keymap.set('n', '<right>', '<cmd>echo "Use l to move!!"<CR>')
-- vim.keymap.set('n', '<up>', '<cmd>echo "Use k to move!!"<CR>')
-- vim.keymap.set('n', '<down>', '<cmd>echo "Use j to move!!"<CR>')

-- Keybinds to make split navigation easier.
--  Use CTRL+<hjkl> to switch between windows
--
--  See `:help wincmd` for a list of all window commands
vim.keymap.set('n', '<C-h>', '<C-w><C-h>', { desc = 'Move focus to the left window' })
vim.keymap.set('n', '<C-l>', '<C-w><C-l>', { desc = 'Move focus to the right window' })
vim.keymap.set('n', '<C-j>', '<C-w><C-j>', { desc = 'Move focus to the lower window' })
vim.keymap.set('n', '<C-k>', '<C-w><C-k>', { desc = 'Move focus to the upper window' })

-- NOTE: Some terminals have colliding keymaps or are not able to send distinct keycodes
-- vim.keymap.set("n", "<C-S-h>", "<C-w>H", { desc = "Move window to the left" })
-- vim.keymap.set("n", "<C-S-l>", "<C-w>L", { desc = "Move window to the right" })
-- vim.keymap.set("n", "<C-S-j>", "<C-w>J", { desc = "Move window to the lower" })
-- vim.keymap.set("n", "<C-S-k>", "<C-w>K", { desc = "Move window to the upper" })

-- [[ Basic Autocommands ]]
--  See `:help lua-guide-autocommands`

-- Highlight when yanking (copying) text
--  Try it with `yap` in normal mode
--  See `:help vim.hl.on_yank()`
vim.api.nvim_create_autocmd('TextYankPost', {
  desc = 'Highlight when yanking (copying) text',
  group = vim.api.nvim_create_augroup('kickstart-highlight-yank', { clear = true }),
  callback = function()
    vim.hl.on_yank()
  end,
})

-- in latex or markdown documents use graphical line jumping
vim.api.nvim_create_autocmd('FileType', {
  desc = 'Move by display line instead of logical line in tex/md files',
  group = vim.api.nvim_create_augroup('prose-graphical-motion', { clear = true }),
  pattern = { 'tex', 'markdown' },
  callback = function(event)
    local opts = { buffer = event.buf, silent = true }
    vim.keymap.set({ 'n', 'v' }, 'j', 'gj', opts)
    vim.keymap.set({ 'n', 'v' }, 'k', 'gk', opts)
  end,
})

-- Remember folds (and cursor position) per file across sessions, see `:help :mkview`
vim.o.viewoptions = 'folds,cursor'
local remember_folds = vim.api.nvim_create_augroup('remember-folds', { clear = true })
local function has_view(buf)
  return vim.bo[buf].buftype == ''
    and vim.api.nvim_buf_get_name(buf) ~= ''
    and not vim.tbl_contains({ 'gitcommit', 'gitrebase' }, vim.bo[buf].filetype)
    and not vim.wo.diff
end
vim.api.nvim_create_autocmd({ 'BufWinLeave', 'BufWritePost' }, {
  desc = 'Save folds when leaving or writing a file (writing covers a crash or kill)',
  group = remember_folds,
  callback = function(event)
    if has_view(event.buf) then vim.cmd 'silent! mkview' end
  end,
})
vim.api.nvim_create_autocmd('BufWinEnter', {
  desc = 'Restore folds when opening a file',
  group = remember_folds,
  callback = function(event)
    if has_view(event.buf) then vim.cmd 'silent! loadview' end
  end,
})

-- kitty sends Alt+d for Ctrl+Delete; unmapped it would act as <Esc>d
vim.keymap.set('i', '<M-d>', '<C-o>dw', { desc = 'Delete next word' })
-- vim: ts=2 sts=2 sw=2 et
