vim9script
# Editing: surround, text objects, pairs, multiple cursors, split / join, exchange.

import autoload 'utils/keys.vim'
import autoload 'utils/toggle.vim'

# --- surround (mini.surround in the Neovim config, same keys) -----------------------------------------------
#   gsa{motion}{char}  add          gsaiw)  gsa in visual mode
#   gsd{char}          delete       gsd"
#   gsr{old}{new}      replace      gsr"'
Plug 'machakann/vim-sandwich'
g:sandwich_no_default_key_mappings = 1
g:operator_sandwich_no_default_key_mappings = 1
keys.Map('nxo', 'gsa', '<Plug>(sandwich-add)', 'Add Surrounding', {remap: true})
keys.Map('nx', 'gsd', '<Plug>(sandwich-delete)', 'Delete Surrounding', {remap: true})
keys.Map('nx', 'gsr', '<Plug>(sandwich-replace)', 'Replace Surrounding', {remap: true})

# --- text objects (mini.ai): ia / aa argument, in( an( next bracket, il( al( last, quotes with iq / aq -------
Plug 'wellle/targets.vim'
# ii / ai: lines of the same indent (the scope object of the Neovim config)
Plug 'michaeljsmith/vim-indent-object'
# ig / ag: the whole buffer
xnoremap <silent> ig :<C-u>keepjumps normal! ggVG<CR>
onoremap <silent> ig :<C-u>keepjumps normal! ggVG<CR>
xmap ag ig
omap ag ig

# --- pairs (mini.pairs) -------------------------------------------------------------------------------------
Plug 'cohama/lexima.vim'
# no mapping on <Esc>: it is not needed here and <Esc> is the one key that must never wait or misfire
g:lexima_map_escape = ''

# --- multiple cursors (multicursor.nvim in the Neovim config, same Alt keys) --------------------------------
#   <M-m> / <M-b>  add a cursor below / above        <M-m> in visual mode: one cursor per selected line
#   <M-d>          select the word under the cursor, again for its next occurrence
#   <M-q>          add a cursor at the cursor position (then move and add the next one)
#   <M-r>          bring back the last set of cursors
#   with cursors:  <C-n> / <C-p> next / previous cursor, <M-c> drop the current one, <Tab> cursor <-> selection
#                  mode, n / N next / previous match, q skip, <Esc> leave
Plug 'mg979/vim-visual-multi'
g:VM_default_mappings = 0
g:VM_mouse_mappings = 0
g:VM_maps = {
    'Find Under': '<M-d>',
    'Find Subword Under': '<M-d>',
    'Add Cursor Down': '<M-m>',
    'Add Cursor Up': '<M-b>',
    'Visual Cursors': '<M-m>',
    'Add Cursor At Pos': '<M-q>',
    'Reselect Last': '<M-r>',
    'Mouse Cursor': '<C-LeftMouse>',
    'Goto Next': '<C-n>',
    'Goto Prev': '<C-p>',
    'Remove Region': '<M-c>',
}
g:VM_silent_exit = 1
g:VM_show_warnings = 0

# --- split / join an argument list, a hash, a tag ... (mini.splitjoin): gS splits, gJ joins -----------------
Plug 'AndrewRadev/splitjoin.vim'

# --- register based editing (substitute.nvim in the Neovim config): visual mode only ------------------------
#   s  replace the selection with the register, the register stays as it is (P does exactly that in Vim 9)
#   X  exchange: mark the selection, X on a second selection swaps the two
Plug 'tommcdo/vim-exchange'
g:exchange_no_mappings = 1
keys.Map('x', 's', 'P', 'Substitute (register)')
keys.Map('x', 'X', '<Plug>(Exchange)', 'Exchange', {remap: true})

# --- long URLs out of the way -------------------------------------------------------------------------------
Plug 'qadzek/link.vim'

# --- log files: file type + syntax (the same plugin as in the Neovim config, its Vim part);
# own additions are in after/syntax/log.vim
Plug 'fei6409/log-highlight.nvim'

# --- toggle the word under the cursor (own, autoload/utils/toggle.vim): true -> false, public -> protected --
keys.Map('n', '<C-]>', () => toggle.Word(), 'Toggle word')