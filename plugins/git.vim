vim9script
# Git: fugitive (commands, diffs, conflicts), gitgutter (signs and hunks), lazygit, own helpers.
#
# External tools as in the Neovim config: lazygit, delta (diff previews), mergiraf (merge driver, git config).

import autoload 'utils/keys.vim'
import autoload 'utils/git.vim'
import autoload 'utils/terminal.vim'
import autoload 'utils/project.vim'

Plug 'tpope/vim-fugitive'

# --- signs and hunks (gitsigns.nvim in the Neovim config) ---------------------------------------------------
Plug 'airblade/vim-gitgutter'
g:gitgutter_map_keys = 0
g:gitgutter_sign_added = '▎'
g:gitgutter_sign_modified = '▎'
g:gitgutter_sign_modified_removed = '▎'
# a caret (Nerd Font, nf-fa-caret_right) where lines were removed
g:gitgutter_sign_removed = "\uf0da"
g:gitgutter_sign_removed_first_line = "\uf0da"
g:gitgutter_sign_removed_above_and_below = "\uf0da"
g:gitgutter_preview_win_floating = 1
g:gitgutter_sign_priority = 6

keys.Map('n', ']h', '<Plug>(GitGutterNextHunk)', 'Next Hunk', {remap: true})
keys.Map('n', '[h', '<Plug>(GitGutterPrevHunk)', 'Prev Hunk', {remap: true})
keys.Map('nx', '<leader>ghs', '<Plug>(GitGutterStageHunk)', 'Stage Hunk', {remap: true})
keys.Map('n', '<leader>ghr', '<Plug>(GitGutterUndoHunk)', 'Reset Hunk', {remap: true})
keys.Map('n', '<leader>ghp', '<Plug>(GitGutterPreviewHunk)', 'Preview Hunk', {remap: true})
keys.Map('n', '<leader>ghS', '<Cmd>Gwrite<CR>', 'Stage Buffer')
keys.Map('n', '<leader>ghR', '<Cmd>Gread<CR>', 'Reset Buffer')
keys.Map('n', '<leader>ghb', () => git.BlameLine(), 'Blame Line')
keys.Map('n', '<leader>ghB', '<Cmd>Git blame<CR>', 'Blame Buffer')
keys.Map('n', '<leader>ghd', '<Cmd>Gvdiffsplit<CR>', 'Diff This')
keys.Map('n', '<leader>ghD', '<Cmd>Gvdiffsplit ~<CR>', 'Diff This ~')
omap ih <Plug>(GitGutterTextObjectInnerPending)
xmap ih <Plug>(GitGutterTextObjectInnerVisual)

# --- lazygit in a popup; `e` on a file there opens it in this Vim -------------------------------------------
keys.Map('n', '<leader>gg', () => terminal.Lazygit(project.GitRoot(expand('%:p'))), 'Lazygit (Root Dir)')
keys.Map('n', '<leader>gG', () => terminal.Lazygit(), 'Lazygit (cwd)')
keys.Map('n', '<leader>gr', () => terminal.Float(['ec']), 'Open ec (easy-conflict)')

# --- history, blame, links ----------------------------------------------------------------------------------
keys.Map('n', '<leader>gl', '<Cmd>Commits<CR>', 'Git Log')
keys.Map('n', '<leader>gL', '<Cmd>Commits<CR>', 'Git Log (cwd)')
keys.Map('n', '<leader>gf', '<Cmd>BCommits<CR>', 'Git Current File History')
keys.Map('n', '<leader>gM', '<Cmd>0Gclog<CR>', 'Current file history (quickfix)')
keys.Map('n', '<leader>gb', () => git.BlameLine(), 'Git Blame Line')
keys.Map('n', '<leader>gt', () => git.ToggleLineBlame(), 'Toggle Line Blame')
keys.Map('nx', '<leader>gB', () => git.Browse(), 'Git Browse (open)')
keys.Map('nx', '<leader>gY', () => git.Browse(true), 'Git Browse (copy)')
keys.Map('n', '<leader>gs', '<Cmd>Git<CR>', 'Git Status')

# --- review: changed files and the whole diff ---------------------------------------------------------------
#   <leader>ge   changed files, uncommitted          <leader>gE   switch: uncommitted <-> against the default branch
#   <leader>zd   the whole uncommitted diff below    <leader>zD   the same against the default branch
#   :ChangedFiles [ref]   :DiffPanel [ref]           the same with a ref chosen by hand (branch, tag, HEAD~2, ...)
keys.Map('n', '<leader>ge', () => git.ChangedFiles(), 'Git changed files (uncommitted)')
keys.Map('n', '<leader>gE', () => git.ToggleChangedBase(), 'Git changed files (toggle: vs default branch)')
keys.Map('n', '<leader>zd', () => git.DiffPanel(), 'Diff panel (uncommitted)')
keys.Map('n', '<leader>zD', () => git.DiffPanel(git.DefaultBranch()), 'Diff panel (vs default branch)')
command! -nargs=? -complete=customlist,utils#git#CompleteRefs ChangedFiles git.ChangedFiles(<q-args>)
command! -nargs=? -complete=customlist,utils#git#CompleteRefs DiffPanel git.DiffPanel(<q-args>)

# --- merge conflicts (diffview.nvim in the Neovim config) ---------------------------------------------------
#   <leader>gm   conflicted files to the quickfix list + 3-way diff: ours | file with markers | theirs
#   in a diff:   <M-o> take OURS, <M-t> take THEIRS for the hunk under the cursor; ]c / [c next / previous hunk
keys.Map('n', '<leader>gm', () => git.Conflicts(), 'Merge conflicts / status')
keys.Map('n', '<M-o>', () => git.TakeSide(2), 'Conflict: take OURS')
keys.Map('n', '<M-t>', () => git.TakeSide(3), 'Conflict: take THEIRS')